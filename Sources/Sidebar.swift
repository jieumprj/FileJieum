import AppKit

// The same URL can occur in several subtrees. Use a stable anchor rather than
// a row number or an object reference, both of which change during reloads.
struct SidebarRoot: Equatable {
    enum Section { case favorites, home, volumes, trash }
    let section: Section
    let path: String

    func contains(_ destination: String) -> Bool {
        destination == path || destination.hasPrefix(path == "/" ? "/" : path + "/")
    }
}

private final class Branch: NSObject {
    var title: String
    var url: URL?
    var server: NetworkHost?
    var shareNames = [String]()
    var remote: URL?
    var connecting = false
    var status = false
    let icon: String
    let group: Bool
    var children: [Branch]?
    var loading = false
    var request = 0
    init(_ title: String, _ url: URL?, _ icon: String = "folder", group: Bool = false) {
        self.title = title
        self.url = url
        self.icon = icon
        self.group = group
    }
}

private final class SidebarRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let color: NSColor = dark ? .white : .black
        color.withAlphaComponent(contrast ? 0.24 : (dark ? 0.14 : 0.09)).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 7, dy: 0), xRadius: 8, yRadius: 8).fill()
    }
}

final class Sidebar: NSObject, NSOutlineViewDelegate, NSOutlineViewDataSource, NSMenuDelegate {
    let view = NSView()
    let outline = NSOutlineView()
    weak var browser: Browser?
    private let favorites = Branch("즐겨찾기", nil, "", group: true)
    private let user = Branch("홈", home, "house")
    private let locations = Branch("위치", nil, "", group: true)
    private let network = Branch("네트워크", nil, "network")
    private let connect = Branch("서버에 연결…", nil, "network")
    private let bin = Branch("휴지통", trash, "trash")
    private lazy var roots = [favorites, user, locations, network, bin]
    let catalog = NetworkCatalog()
    private var otherVolumes = [Branch]()
    private var servers: [Branch] { (network.children ?? []).filter { $0.server != nil } }
    private var target: URL?
    private var origin: SidebarRoot?
    private var revealing = false
    private var hidden = false
    private var context: Branch?
    private let queue = OperationQueue()
    override init() {
        super.init()
        queue.maxConcurrentOperationCount = 3
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        // A single background for the whole tree, independent of window activation.
        scroll.backgroundColor = NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(srgbRed: 0.145, green: 0.157, blue: 0.165, alpha: 1)
            }
            return NSColor(srgbRed: 0.949, green: 0.953, blue: 0.961, alpha: 1)
        }
        scroll.drawsBackground = true
        let column = NSTableColumn(identifier: .init("branch"))
        column.minWidth = 70
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.headerView = nil
        outline.style = .inset
        outline.backgroundColor = .clear
        outline.indentationPerLevel = 16
        outline.indentationMarkerFollowsCell = true
        outline.rowSizeStyle = .custom
        outline.intercellSpacing = NSSize(width: 0, height: 2)
        outline.focusRingType = .none
        outline.delegate = self
        outline.dataSource = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.doubleAction = #selector(doubleClicked)
        outline.registerForDraggedTypes([.fileURL])
        outline.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: false)
        outline.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu
        scroll.documentView = outline
        view.fill(scroll)
        hidden = defaults.bool(forKey: "hidden")
        catalog.serversChanged = { [weak self] in self?.updateServers() }
        catalog.sharesChanged = { [weak self] server, names in self?.updateShares(server, names: names) }
        reloadFavorites()
        volumes()
        outline.expandItem(favorites)
        outline.expandItem(user)
        outline.expandItem(locations)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadFavorites), name: .favoritesChanged, object: nil)
        for event in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(volumes), name: event, object: nil)
        }
    }
    // NSOutlineView replays expansion notifications while restoring expanded
    // descendants. A reload must never initiate another SMB request or mount.
    private var restoringTree = false
    private func reloadBranch(_ node: Branch) {
        let previous = restoringTree
        restoringTree = true
        defer { restoringTree = previous }
        outline.reloadItem(node, reloadChildren: true)
    }

    @objc private func reloadFavorites() {
        let existing = favorites.children ?? []
        favorites.children = Favorites.paths.map { path in
            if let previous = existing.first(where: { $0.url?.path == path }) { return previous }
            let url = URL(fileURLWithPath: path, isDirectory: true)
            return Branch(url.lastPathComponent, url, url == home.appendingPathComponent("Downloads", isDirectory: true) ? "arrow.down.circle" : "folder")
        }
        reloadBranch(favorites)
        outline.expandItem(favorites)
        sync()
    }
    @objc func volumes() {
        let keys: Set<URLResourceKey> = [.volumeLocalizedNameKey, .volumeIsLocalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
        catalog.volumesChanged()
        var disks = [Branch]()
        otherVolumes = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: keys)
            let name = values?.volumeLocalizedName ?? url.lastPathComponent
            if values?.volumeIsLocal == false {
                if !catalog.mounts.contains(where: { $0.volume.path == url.path }) {
                    otherVolumes.append(Branch(name, url, "externaldrive.connected.to.line.below"))
                }
            }
            else { disks.append(Branch(name, url, "internaldrive")) }
        }
        let cloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        if FileManager.default.fileExists(atPath: cloud.path) { disks.append(Branch("iCloud Drive", cloud, "icloud")) }
        locations.children = disks
        reloadBranch(locations)
        updateServers(force: true)
    }

    private func serverNode(_ host: NetworkHost) -> Branch? {
        servers.first { $0.server?.aliases.isDisjoint(with: host.aliases) == false }
    }

    private func updateServers(force: Bool = false) {
        var hosts = catalog.hosts
        if let current = browser?.active.network?.server,
           !hosts.contains(where: { !$0.aliases.isDisjoint(with: current.aliases) }) {
            hosts.append(current)
        }
        let old = servers
        var changed = force || old.count != hosts.count
        let nodes = hosts.enumerated().map { index, host -> Branch in
            let node = serverNode(host) ?? Branch(host.name, nil, "server.rack")
            if !old.indices.contains(index) || old[index] !== node || node.title != host.name { changed = true }
            node.title = host.name
            node.server = host
            if force || node.children == nil || changed { buildShares(node) }
            return node
        }
        guard changed else { return }
        network.children = nodes + otherVolumes + [connect]
        reloadBranch(network)
        if outline.isItemExpanded(network) {
            for node in nodes where !old.contains(node) && isConnected(node) { outline.expandItem(node) }
        }
        sync()
    }

    private func isConnected(_ node: Branch) -> Bool {
        guard let host = node.server else { return false }
        return !catalog.connections(to: host).isEmpty
    }

    private func buildShares(_ node: Branch, failure: Bool = false) {
        guard let host = node.server else { return }
        let mounted = catalog.connections(to: host)
        let address = mounted.first?.host.address ?? host.address
        let previous = node.children ?? []
        node.children = ServerShare.rows(names: node.shareNames, mounts: mounted).map { share in
            let item = previous.first { !$0.status && $0.title == share.name } ?? Branch(share.name, nil)
            if item.url != share.volume {
                item.request += 1
                item.loading = false
                item.children = nil
                item.url = share.volume
            }
            item.remote = address.flatMap { ServerShare.url(on: $0, name: share.name) }
            return item
        }
        if failure || node.children?.isEmpty == true || (node.loading && node.shareNames.isEmpty) {
            let label = failure ? "연결 옵션…" : (node.loading ? "불러오는 중…" : "공유 폴더 없음")
            let status = Branch(label, nil, failure ? "person.crop.circle" : "info.circle")
            status.status = true
            if failure { status.remote = address }
            node.children?.append(status)
        }
    }

    private func fetchShares(_ node: Branch) {
        guard let host = node.server, !node.loading else { return }
        node.loading = true
        buildShares(node)
        reloadBranch(node)
        catalog.fetch(host)
    }

    private func updateShares(_ host: NetworkHost, names: [String]?) {
        guard let node = serverNode(host) else { return }
        node.loading = false
        node.shareNames = names ?? []
        buildShares(node, failure: names == nil)
        if outline.row(forItem: node) >= 0 {
            reloadBranch(node)
            sync()
            if outline.isItemExpanded(node), browser?.active.isNetwork == true { revealChildren(node) }
        }
    }

    private func revealChildren(_ node: Branch) {
        let row = outline.row(forItem: node)
        guard row >= 0, outline.rows(in: outline.visibleRect).contains(row) else { return }
        let count = max(1, Int(outline.visibleRect.height / 31) - 2)
        let last = min(row + min(count, node.children?.count ?? 0), outline.numberOfRows - 1)
        if last > row { outline.scrollRowToVisible(last) }
    }

    private func openShare(_ node: Branch) {
        guard let address = node.remote, let browser, !node.connecting else { return }
        node.connecting = true
        browser.mount(address.absoluteString, fromTree: true) { [weak self, weak node] volume in
            guard let self, let node else { return }
            node.connecting = false
            if self.outline.isItemExpanded(node) {
                if volume != nil && node.url != nil { self.load(node) }
                else { self.outline.collapseItem(node) }
            }
        }
    }

    func refresh(hidden: Bool, all: Bool = false, directory: URL? = nil) {
        let force = self.hidden != hidden || all
        self.hidden = hidden
        let visible = (0..<outline.numberOfRows).compactMap { outline.item(atRow: $0) as? Branch }
        for node in visible where outline.isItemExpanded(node) && !node.group {
            if node.server != nil {
                if all && outline.isItemExpanded(network) { fetchShares(node) }
            } else if force || node.url?.path == (directory ?? target)?.path { load(node) }
        }
    }
    private func load(_ node: Branch) {
        guard let url = node.url else { return }
        node.request += 1
        let id = node.request, showHidden = hidden
        node.loading = true
        queue.addOperation { [weak self] in
            let urls = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey], options: showHidden ? [] : [.skipsHiddenFiles])) ?? []
            let folders = urls.filter {
                guard let r = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]) else { return false }
                return r.isDirectory == true && r.isPackage != true && r.isSymbolicLink != true
            }.map { url.appendingPathComponent($0.lastPathComponent, isDirectory: true) }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            OperationQueue.main.addOperation { [weak self] in
                guard let self, id == node.request else { return }
                let old = Dictionary((node.children ?? []).compactMap { child in child.url.map { ($0.path, child) } }, uniquingKeysWith: { first, _ in first })
                node.children = folders.map { old[$0.path] ?? Branch($0.lastPathComponent, $0) }
                if self.outline.row(forItem: node) >= 0 {
                    self.reloadBranch(node)
                    self.sync()
                }
                node.loading = false
            }
        }
    }
    func show(_ url: URL, from root: SidebarRoot?) {
        if let server = browser?.active.network?.server, serverNode(server) == nil { updateServers() }
        target = url.isFileURL ? url : nil
        origin = root
        revealing = true
        sync()
    }
    private func sync() {
        if browser?.active.isNetwork == true {
            let current = browser?.active.network?.server.flatMap { serverNode($0) }
            if revealing && current != nil { outline.expandItem(network) }
            let row = outline.row(forItem: outline.isItemExpanded(network) ? current ?? network : network)
            if row >= 0 {
                outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                if revealing { outline.scrollRowToVisible(row) }
            }
            revealing = false
            return
        }
        guard let path = target?.standardizedFileURL.path else { return }
        func contains(_ node: Branch) -> Bool {
            guard let parent = node.url?.path else { return false }
            return path == parent || path.hasPrefix(parent == "/" ? "/" : parent + "/")
        }
        let volumes = (locations.children ?? []) + otherVolumes + servers.flatMap { $0.children ?? [] }
        let pins = favorites.children ?? []
        let preferred: Branch?
        switch origin?.section {
        case .home: preferred = user
        case .trash: preferred = bin
        case .favorites: preferred = pins.first { $0.url?.path == origin?.path }
        case .volumes: preferred = volumes.first { $0.url?.path == origin?.path }
        case nil: preferred = nil
        }
        let chosen: Branch?
        if let preferred, contains(preferred) {
            chosen = preferred
        } else if outline.isItemExpanded(favorites), let exact = pins.first(where: { $0.url?.path == path }) {
            chosen = exact
        } else {
            chosen = ([user, bin] + volumes).filter(contains).max { ($0.url?.path.count ?? 0) < ($1.url?.path.count ?? 0) }
        }
        guard var branch = chosen else { outline.deselectAll(nil); return }
        if revealing, let server = servers.first(where: { $0.children?.contains(branch) == true }) {
            outline.expandItem(network)
            outline.expandItem(server)
        } else if revealing, let parent = outline.parent(forItem: branch) { outline.expandItem(parent) }
        while branch.url?.path != path {
            if revealing && !outline.isItemExpanded(branch) { outline.expandItem(branch) }
            guard outline.isItemExpanded(branch), let next = branch.children?.first(where: contains) else { break }
            branch = next
        }
        let row = outline.row(forItem: branch)
        if let column = outline.outlineTableColumn {
            let depth = row >= 0 ? outline.level(forRow: row) : 0
            column.minWidth = max(100, CGFloat(depth) * 16 + 126)
        }
        guard row >= 0, branch.url?.path == path else { outline.deselectAll(nil); return }
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        if revealing { outline.scrollRowToVisible(row) }
        revealing = false
    }
    @objc private func clicked() { openRow(outline.clickedRow) }

    @objc private func doubleClicked() {
        let row = outline.clickedRow
        guard row >= 0, let branch = outline.item(atRow: row) as? Branch,
              !branch.group, outline.isExpandable(branch) else { return }
        // AppKit may send the last single action after doubleAction. Collapsing
        // a scrolled tree before then changes which item is under the pointer.
        DispatchQueue.main.async { [weak self, weak branch] in
            guard let self, let branch, self.outline.row(forItem: branch) >= 0 else { return }
            self.toggleExpansion(branch)
        }
    }

    private func toggleExpansion(_ branch: Branch) {
        if outline.isItemExpanded(branch) { outline.collapseItem(branch) }
        else { outline.expandItem(branch) }
    }

    func openRow(_ row: Int) {
        guard row >= 0, let branch = outline.item(atRow: row) as? Branch else { return }
        if branch === network { browser?.showNetwork() }
        else if branch === connect { browser?.connectServer() }
        else if let server = branch.server { browser?.active.go(Pane.networkURL, server: server) }
        else if branch.url == nil && branch.remote != nil { openShare(branch) }
        else if let url = branch.url {
            var root = branch
            while let parent = outline.parent(forItem: root) as? Branch, parent.url != nil { root = parent }
            guard let path = root.url?.path else { return }
            let section: SidebarRoot.Section
            if root === user { section = .home }
            else if root === bin { section = .trash }
            else if inFavorites(root) { section = .favorites }
            else { section = .volumes }
            browser?.active.go(url, from: SidebarRoot(section: section, path: path))
            browser?.terminal?.focus()
        } else if !branch.status { toggleExpansion(branch) }
    }
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let branch = item as? Branch { return branch.children?.count ?? 0 }
        return roots.count
    }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? Branch)?.children ?? roots)[index]
    }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let branch = item as? Branch else { return false }
        return branch !== connect && branch !== bin && !branch.status
    }
    func outlineViewItemWillExpand(_ notification: Notification) {
        guard !restoringTree else { return }
        guard let node = notification.userInfo?["NSObject"] as? Branch, !node.group && !node.loading else { return }
        if node.url != nil { load(node) }
        else if node.remote != nil && NSApp.currentEvent?.modifierFlags.contains(.option) != true { openShare(node) }
    }
    func outlineViewItemDidExpand(_ notification: Notification) {
        guard !restoringTree else { return }
        guard let node = notification.userInfo?["NSObject"] as? Branch else { return }
        if node === network {
            // Expanding the root lists shares only for servers already connected.
            // Other discovered servers wait for an explicit click or expansion.
            catalog.setTreeOpen(true)
            for server in servers where isConnected(server) {
                if outline.isItemExpanded(server) { fetchShares(server) }
                else { outline.expandItem(server) }
            }
            revealChildren(node)
        } else if node.server != nil { fetchShares(node) }
    }
    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !restoringTree else { return }
        if let node = notification.userInfo?["NSObject"] as? Branch, node === network { catalog.setTreeOpen(false) }
    }
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        let branch = item as! Branch
        return !branch.group && (!branch.status || branch.remote != nil)
    }
    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        let node = item as! Branch
        return node.group || node === user ? 37 : 30
    }
    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        SidebarRow()
    }
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let node = item as! Branch
        let cell = FileCell(withIcon: !node.group, indent: node.group ? 38 : (node === user || node === bin ? 12 : 11))
        cell.title.stringValue = node.title
        cell.title.font = .systemFont(ofSize: node.group ? 12 : 13, weight: node.group || node === user ? .semibold : .regular)
        cell.title.textColor = node.group ? .secondaryLabelColor : .labelColor
        cell.icon.image = node.group ? nil : symbol(node.icon, 14)
        cell.icon.contentTintColor = .secondaryLabelColor
        cell.badge.isHidden = true
        cell.toolTip = node.url?.path ?? node.remote?.absoluteString ?? node.server?.address?.absoluteString
        if node === user || node === locations || node === network {
            let line = NSBox()
            line.boxType = .separator
            line.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(line)
            NSLayoutConstraint.activate([line.leadingAnchor.constraint(equalTo: cell.leadingAnchor), line.trailingAnchor.constraint(equalTo: cell.trailingAnchor), line.topAnchor.constraint(equalTo: cell.topAnchor)])
        }
        return cell
    }
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? { (item as? Branch)?.url as NSURL? }
    private func inFavorites(_ node: Branch) -> Bool { node === favorites || outline.parent(forItem: node) as? Branch === favorites }
    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard let node = item as? Branch else { return [] }
        if inFavorites(node) {
            guard readFiles(info.draggingPasteboard).contains(where: { Entry($0).folder }) else { return [] }
            if node !== favorites { outline.setDropItem(favorites, dropChildIndex: outline.childIndex(forItem: node)) }
            return .copy
        }
        guard let url = node.url, node !== bin, index == NSOutlineViewDropOnItemIndex else { return [] }
        return dragMode(info, into: url)
    }
    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let node = item as? Branch else { return false }
        let files = readFiles(info.draggingPasteboard)
        if inFavorites(node) { Favorites.add(files, at: index < 0 ? nil : index); return true }
        guard let url = node.url, node !== bin else { return false }
        browser?.transfer(files, into: url, move: dragMode(info, into: url) == .move)
        return true
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard outline.clickedRow >= 0, let node = outline.item(atRow: outline.clickedRow) as? Branch else { return }
        context = node
        if node === network || node === connect { menuItem(menu, "서버에 연결…", browser, #selector(Browser.connectServer)); return }
        guard let url = node.url else { return }
        menuItem(menu, "새 윈도우에서 열기", self, #selector(newWindow))
        menuItem(menu, "Finder에서 열기", self, #selector(finder))
        if node !== bin {
            let title = Favorites.paths.contains(url.path) ? "즐겨찾기에서 제거" : "즐겨찾기에 추가"
            menuItem(menu, title, self, #selector(toggleFavorite))
        }
        let parent = outline.parent(forItem: node) as? Branch
        if (parent === network || parent === locations || parent?.server != nil) && url.path != "/" && node.icon != "icloud" {
            menuItem(menu, "추출", self, #selector(eject))
        }
    }
    @objc private func toggleFavorite() {
        guard let url = context?.url else { return }
        if Favorites.paths.contains(url.path) { Favorites.paths = Favorites.paths.filter { $0 != url.path } }
        else { Favorites.add([url]) }
    }
    @objc private func newWindow() { if let url = context?.url { appDelegate.openWindow(url) } }
    @objc private func finder() { if let url = context?.url { NSWorkspace.shared.open(url) } }
    @objc private func eject() {
        guard let url = context?.url else { return }
        do { try NSWorkspace.shared.unmountAndEjectDevice(at: url) } catch { reportIssue("추출할 수 없습니다", error.localizedDescription) }
    }
}
