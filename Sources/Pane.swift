import AppKit
import QuickLookThumbnailing

final class ListView: NSTableView {
    weak var pane: Pane?
    override func mouseDown(with event: NSEvent) { pane?.activate(); super.mouseDown(with: event) }
    override func becomeFirstResponder() -> Bool { pane?.activate(); return super.becomeFirstResponder() }
    override func keyDown(with event: NSEvent) {
        if pane?.key(event) != true { super.keyDown(with: event) }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        return pane?.contextMenu(row)
    }
}

final class GridView: NSCollectionView {
    weak var pane: Pane?
    override func mouseDown(with event: NSEvent) {
        pane?.activate()
        let index = indexPathForItem(at: convert(event.locationInWindow, from: nil))
        super.mouseDown(with: event)
        if event.clickCount == 2, let index { pane?.doubleClickItem(at: index.item) }
    }
    override func becomeFirstResponder() -> Bool { pane?.activate(); return super.becomeFirstResponder() }
    override func keyDown(with event: NSEvent) {
        if pane?.key(event) != true { super.keyDown(with: event) }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        pane?.contextMenu(indexPathForItem(at: convert(event.locationInWindow, from: nil))?.item ?? -1)
    }
}

final class Tile: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("file")
    private let icon = NSImageView()
    private let caption = label("", .systemFont(ofSize: 12))
    private let badge = NSImageView()
    private var request: QLThumbnailGenerator.Request?
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 110, height: 118))
        view.wantsLayer = true
        view.layer?.cornerRadius = 9
        caption.alignment = .center
        caption.maximumNumberOfLines = 2
        caption.lineBreakMode = .byTruncatingMiddle
        icon.imageScaling = .scaleProportionallyUpOrDown
        for v in [caption, icon, badge] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: view.centerXAnchor), icon.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            icon.widthAnchor.constraint(equalToConstant: 72), icon.heightAnchor.constraint(equalToConstant: 72),
            caption.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4), caption.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            caption.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 4), caption.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -3),
            badge.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4), badge.topAnchor.constraint(equalTo: view.topAnchor, constant: 4)
        ])
    }
    override var isSelected: Bool { didSet { highlight() } }
    private func highlight() {
        view.layer?.backgroundColor = isSelected ? NSColor(calibratedRed: 0.2, green: 0.55, blue: 1, alpha: 0.2).cgColor : nil
    }
    func configure(_ entry: Entry, comparison: Difference?) {
        if let request { QLThumbnailGenerator.shared.cancel(request) }
        request = nil
        caption.stringValue = entry.name
        view.toolTip = entry.name
        icon.image = NSWorkspace.shared.icon(forFile: entry.url.path)
        badge.image = comparison?.image
        badge.contentTintColor = comparison?.color
        badge.toolTip = comparison?.tip
        highlight()
        guard !entry.folder else { return }
        let req = QLThumbnailGenerator.Request(fileAt: entry.url, size: NSSize(width: 72, height: 72), scale: 2, representationTypes: .thumbnail)
        request = req
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] result, _ in
            DispatchQueue.main.async {
                if let self, self.request === req, let result { self.icon.image = result.nsImage }
            }
        }
    }
}

enum Difference {
    case missing, changed
    var image: NSImage { symbol(self == .missing ? "plus.circle.fill" : "exclamationmark.circle.fill", 13) }
    var color: NSColor { self == .missing ? .systemBlue : .systemOrange }
    var tip: String { self == .missing ? "이쪽에만 있음" : "종류, 크기 또는 수정일이 다름" }
}

final class PaneContainer: NSView {
    var resized: ((CGFloat) -> Void)?
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        resized?(newSize.width)
    }
}

final class Pane: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSCollectionViewDelegate, NSCollectionViewDataSource {
    weak var browser: Browser?
    static let networkURL = URL(string: "network:///")!
    let view = PaneContainer()
    private let filesView = NSView()
    private(set) var network: NetworkList?
    var isNetwork: Bool { network != nil }
    let table = ListView()
    let grid = GridView()
    let scroll = NSScrollView()
    let gridScroll = NSScrollView()
    let path = PathBar(frame: .zero)
    private let header = NSView()
    private let status = label("", .systemFont(ofSize: 11), .secondaryLabelColor)
    private let free = label("", .systemFont(ofSize: 11), .secondaryLabelColor)
    private lazy var copyButton = NSButton(title: "복사", target: self, action: #selector(sendCopy))
    private lazy var moveButton = NSButton(title: "이동", target: self, action: #selector(sendMove))
    private let message = label("", .systemFont(ofSize: 13), .secondaryLabelColor)
    private let progress = NSProgressIndicator()
    private let watch = DirectoryWatch()
    private let volumeIsLocal: (URL) -> Bool
    private var needsRefresh = false
    private var debounce: DispatchWorkItem?
    private var generation = 0
    private(set) var dir: URL
    private(set) var sidebarRoot: SidebarRoot?
    typealias Visit = (url: URL, root: SidebarRoot?, server: NetworkHost?)
    private var currentVisit: Visit { (dir, sidebarRoot, network?.server) }
    private func changedLocation(_ next: Visit) -> Bool {
        next.url.isFileURL != dir.isFileURL || next.url.path != dir.path || next.server?.address != network?.server?.address
    }
    private(set) var back = [Visit]()
    private(set) var forward = [Visit]()
    private(set) var entries = [Entry]()
    private(set) var rows = [Entry]()
    private(set) var differences = [String: Difference]()
    private var failure: String?
    private var ordering = Ordering()
    private var applyingWidths = false
    private var updating = false
    private(set) var loading = false
    private var needsFirstRow = true
    private var selectAfterLoad = Set<String>()
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            if let network { network.query = query } else { filter() }
        }
    }
    var icons = defaults.bool(forKey: "icons") {
        didSet {
            let old = oldValue ? grid.selectionIndexes : table.selectedRowIndexes
            scroll.isHidden = icons
            gridScroll.isHidden = !icons
            refreshViews(old)
            alignListTop()
            focus()
        }
    }
    var indexes: IndexSet { icons ? grid.selectionIndexes : table.selectedRowIndexes }
    var selected: [URL] { isNetwork ? [] : indexes.compactMap { rows.indices.contains($0) ? rows[$0].url : nil } }

    init(_ url: URL, sidebarRoot: SidebarRoot? = nil, volumeIsLocal: @escaping (URL) -> Bool = DirectoryWatch.isLocal) {
        self.sidebarRoot = sidebarRoot
        self.volumeIsLocal = volumeIsLocal
        dir = url.isFileURL ? url : home
        super.init()
        view.fill(filesView)
        let view = filesView
        view.wantsLayer = true
        header.wantsLayer = true
        path.navigate = { [weak self] url in
            self?.activate()
            self?.go(url)
        }
        path.edit = { [weak self] in self?.editPath() }
        path.show(dir)
        header.fill(path)
        for button in [copyButton, moveButton] {
            button.controlSize = .small
            button.bezelStyle = .accessoryBarAction
            button.font = .systemFont(ofSize: 11, weight: .medium)
            button.imagePosition = .imageTrailing
            button.isHidden = true
        }
        copyButton.toolTip = "선택한 항목을 반대쪽 창으로 복사 (⇧⌘C)"
        moveButton.toolTip = "선택한 항목을 반대쪽 창으로 이동 (⇧⌘M)"
        let bottom = NSStackView(views: [status, NSView(), free, copyButton, moveButton])
        bottom.spacing = 6
        let divider = NSBox()
        divider.boxType = .separator
        for v in [header, scroll, gridScroll, divider, bottom, message, progress] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        message.alignment = .center
        message.maximumNumberOfLines = 5
        message.lineBreakMode = .byWordWrapping
        message.isHidden = true
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor), header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor), header.heightAnchor.constraint(equalToConstant: 32),
            bottom.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12), bottom.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            bottom.bottomAnchor.constraint(equalTo: view.bottomAnchor), bottom.heightAnchor.constraint(equalToConstant: 28),
            divider.bottomAnchor.constraint(equalTo: bottom.topAnchor), divider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            message.centerXAnchor.constraint(equalTo: view.centerXAnchor), message.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -36),
            progress.centerXAnchor.constraint(equalTo: view.centerXAnchor), progress.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        for v in [scroll, gridScroll] {
            v.hasVerticalScroller = true
            v.autohidesScrollers = true
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: header.bottomAnchor), v.bottomAnchor.constraint(equalTo: divider.topAnchor),
                v.leadingAnchor.constraint(equalTo: view.leadingAnchor), v.trailingAnchor.constraint(equalTo: view.trailingAnchor)
            ])
        }
        scroll.hasHorizontalScroller = true
        scroll.isHidden = icons
        gridScroll.isHidden = !icons
        table.pane = self
        table.style = .inset
        table.rowHeight = 18
        table.intercellSpacing = NSSize(width: 6, height: 2)
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        for (key, title, width) in [("name","이름",260),("date","수정일",164),("size","크기",82),("kind","종류",105)] {
            let c = NSTableColumn(identifier: .init(key))
            c.title = title
            c.minWidth = key == "name" ? 128 : 62
            c.width = Self.savedWidth(key) ?? CGFloat(width)
            c.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: key == "name" || key == "kind")
            c.resizingMask = .userResizingMask
            table.addTableColumn(c)
        }
        self.view.resized = { [weak self] width in self?.fitColumns(to: width) }
        NotificationCenter.default.addObserver(self, selector: #selector(syncColumnWidths(_:)),
                                               name: .columnWidthsChanged, object: nil)
        restoreOrdering()
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        scroll.documentView = table
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 110, height: 118)
        layout.sectionInset = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        layout.minimumInteritemSpacing = 5
        layout.minimumLineSpacing = 8
        grid.collectionViewLayout = layout
        grid.pane = self
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.delegate = self
        grid.dataSource = self
        grid.register(Tile.self, forItemWithIdentifier: Tile.id)
        gridScroll.documentView = grid
        table.registerForDraggedTypes([.fileURL])
        grid.registerForDraggedTypes([.fileURL])
        for local in [true, false] {
            let ops: NSDragOperation = local ? [.move, .copy] : [.copy, .link, .move, .generic]
            table.setDraggingSourceOperationMask(ops, forLocal: local)
            grid.setDraggingSourceOperationMask(ops, forLocal: local)
        }
    }
    @objc private func sendCopy() { activate(); browser?.copyAcross() }
    @objc private func sendMove() { activate(); browser?.moveAcross() }
    private func updateTransfers() {
        let dual = browser?.canCompare == true
        free.isHidden = dual
        for button in [copyButton, moveButton] {
            button.isHidden = !dual
            button.isEnabled = !indexes.isEmpty
            button.image = symbol(browser?.left === self ? "arrow.right" : "arrow.left", 10, .medium)
            button.imagePosition = browser?.left === self ? .imageTrailing : .imageLeading
        }
    }
    func mark(_ active: Bool) {
        updateTransfers()
        header.layer?.backgroundColor = (active && browser?.right != nil ? NSColor(calibratedRed: 0.2, green: 0.55, blue: 1, alpha: 0.13) : NSColor.clear).cgColor
        network?.mark(header.layer?.backgroundColor)
    }
    func activate() { browser?.activate(self) }
    func focus() {
        if let network { view.window?.makeFirstResponder(network.outline) }
        else { view.window?.makeFirstResponder(icons ? grid : table) }
    }
    @objc private func editPath() { activate(); browser?.goTo() }
    private func restoreOrdering() {
        ordering = Ordering.saved(for: dir)
        table.sortDescriptors = [NSSortDescriptor(key: ordering.field, ascending: ordering.ascending)]
    }

    private static func savedWidth(_ key: String) -> CGFloat? {
        let value = defaults.double(forKey: "columnWidth." + key)
        return value.isFinite && value > 0 ? CGFloat(value) : nil
    }

    private func fitColumns(to width: CGFloat) {
        guard width > 0, !applyingWidths else { return }
        applyingWidths = true
        defer { applyingWidths = false }
        // Narrow panes may hide columns temporarily. Never persist those adjustments.
        var remaining = width - 24
        var nameColumn: NSTableColumn?
        for column in table.tableColumns {
            let key = column.identifier.rawValue
            if key == "name" { nameColumn = column; continue }
            let threshold: CGFloat = key == "kind" ? 620 : key == "date" ? 495 : 330
            if column.isHidden != (width < threshold) { column.isHidden = width < threshold }
            if !column.isHidden { remaining -= column.width + table.intercellSpacing.width }
        }
        if let column = nameColumn {
            let fitting = max(column.minWidth, remaining - table.intercellSpacing.width)
            let preferred = Self.savedWidth("name") ?? fitting
            column.width = width < 620 ? min(preferred, fitting) : preferred
        }
    }

    func tableViewColumnDidResize(_ notification: Notification) {
        guard !applyingWidths, let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn,
              !column.isHidden, column.width >= column.minWidth else { return }
        let key = column.identifier.rawValue
        defaults.set(Double(column.width), forKey: "columnWidth." + key)
        if key != "name" && Self.savedWidth("name") == nil { fitColumns(to: view.bounds.width) }
        NotificationCenter.default.post(name: .columnWidthsChanged, object: self)
    }

    @objc private func syncColumnWidths(_ note: Notification) {
        guard note.object as? Pane !== self else { return }
        applyingWidths = true
        for column in table.tableColumns {
            if let preferred = Self.savedWidth(column.identifier.rawValue), column.width != preferred {
                column.width = preferred
            }
        }
        applyingWidths = false
        fitColumns(to: view.bounds.width)
    }

    func go(_ url: URL, from root: SidebarRoot? = nil, select: [URL] = [], server: NetworkHost? = nil) {
        let next = url.isFileURL ? url.standardizedFileURL : Self.networkURL
        let inherited = next.isFileURL && sidebarRoot?.contains(next.path) == true ? sidebarRoot : nil
        let destination: Visit = (next, root ?? inherited, server)
        if changedLocation(destination) {
            back.append(currentVisit)
            forward.removeAll()
        }
        visit(destination, select: select)
    }

    private func visit(_ visit: Visit, select: [URL] = []) {
        let next = visit.url
        // A click can switch branches without changing the open folder.
        sidebarRoot = visit.root
        if changedLocation(visit) {
            selectAfterLoad.removeAll()
            watch.stop()
            generation += 1
            needsRefresh = false
            debounce?.cancel()
            debounce = nil
            loading = false
            progress.stopAnimation(nil)
            network?.stop()
            network?.removeFromSuperview()
            network = nil
            dir = next
            filesView.isHidden = !next.isFileURL
            if !next.isFileURL {
                let list = NetworkList(self, server: visit.server)
                network = list
                view.fill(list)
                entries = []
                rows = []
                table.reloadData()
                grid.reloadData()
                query = ""
                browser?.navigated(self)
                browser?.selectionChanged(self)
                list.restart()
                focus()
                return
            }
            restoreOrdering()
            entries.removeAll()
            query = ""
            filter()
            path.show(next)
            free.stringValue = ""
            needsFirstRow = true
            alignListTop()
            gridScroll.contentView.scroll(to: .zero)
        }
        browser?.navigated(self)
        load(select: select)
        focus()
    }
    func previous() { if let item = back.popLast() { forward.append(currentVisit); visit(item) } }
    func next() { if let item = forward.popLast() { back.append(currentVisit); visit(item) } }
    func up() {
        if network?.server != nil { go(Self.networkURL) }
        else if !isNetwork && dir.path != "/" { go(dir.deletingLastPathComponent(), select: [dir]) }
    }
    func load(select: [URL] = []) {
        if let network { network.restart(); return }
        if !select.isEmpty { selectAfterLoad = Set(select.map(\.path)) }
        read(.requested)
    }

    private enum Refresh { case requested, notification, poll }

    /// Coalesce notifications during a read without repeatedly abandoning a slow NAS scan.
    private func read(_ reason: Refresh) {
        guard !isNetwork else { return }
        if loading && reason != .requested {
            if reason == .notification { needsRefresh = true }
            return
        }
        debounce?.cancel()
        debounce = nil
        generation += 1
        let token = generation, url = dir, hidden = defaults.bool(forKey: "hidden")
        let previous = entries, wasUnavailable = failure != nil
        let classify = volumeIsLocal
        loading = true
        needsRefresh = false
        if reason == .requested && entries.isEmpty { progress.startAnimation(nil); message.isHidden = true }
        DispatchQueue.global(qos: reason == .requested ? .userInitiated : .utility).async { [weak self] in
            let result = Result { () throws -> [Entry]? in
                if reason == .poll && !wasUnavailable {
                    guard try Entry.hasChanges(in: url, hidden: hidden, since: previous) else { return nil }
                }
                let files = try Entry.list(url, hidden: hidden)
                if reason != .requested && !wasUnavailable && files == previous { return nil }
                return files
            }
            let local: Bool
            let space: Int?
            if case .success(.some) = result {
                local = classify(url)
                space = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
            } else {
                local = false
                space = nil
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.generation else { return }
                self.loading = false
                self.progress.stopAnimation(nil)
                if self.needsRefresh { self.scheduleReload() }
                let reveal = !self.selectAfterLoad.isEmpty
                let selected = reveal ? self.selectAfterLoad : Set(self.selected.map(\.path))
                self.selectAfterLoad.removeAll()
                switch result {
                case .success(nil): return
                case .success(.some(let files)):
                    self.failure = nil
                    self.entries = files
                    self.watch.start(url, local: local, change: { [weak self] in
                        self?.scheduleReload()
                    }, poll: { [weak self] in
                        guard let self, self.debounce == nil else { return }
                        self.read(.poll)
                    })
                case .failure(let error):
                    // Keep an existing timer alive while a mounted server is temporarily unavailable.
                    self.entries = []
                    self.failure = url.path == trash.path ? "휴지통을 읽을 수 없습니다.\n시스템 설정에서 전체 디스크 접근 권한을 확인하세요." : error.localizedDescription
                }
                self.free.stringValue = space.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) + " 사용 가능" } ?? ""
                self.filter(keeping: selected)
                if self.needsFirstRow {
                    self.alignListTop()
                    if reveal { self.needsFirstRow = false }
                }
                if reveal, let first = self.indexes.first {
                    if self.icons { self.grid.scrollToItems(at: [IndexPath(item: first, section: 0)], scrollPosition: .nearestVerticalEdge) }
                    else { self.table.scrollRowToVisible(first) }
                }
                let foldersChanged = reason == .requested ||
                    Set(previous.filter(\.folder).map(\.name)) != Set(self.entries.filter(\.folder).map(\.name))
                self.browser?.loaded(self, foldersChanged: foldersChanged)
            }
        }
    }
    // With a floating NSTableHeaderView, clip-view y=0 puts the first row
    // under the header. Use AppKit's actual inset, including after reattachment.
    func alignListTop() {
        guard needsFirstRow, !icons, !isNetwork, view.window != nil else { return }
        filesView.layoutSubtreeIfNeeded()
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: -clip.contentInsets.top))
        scroll.reflectScrolledClipView(clip)
        if table.numberOfRows > 0 {
            table.scrollRowToVisible(0)
            needsFirstRow = false
        }
    }

    private func scheduleReload() {
        guard debounce == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.debounce = nil
            self?.read(.notification)
        }
        debounce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: item)
    }
    private func filter(keeping: Set<String>? = nil) {
        let keep = keeping ?? Set(selected.map(\.path))
        rows = entries.filter { query.isEmpty || $0.name.localizedStandardContains(query) || $0.tags.contains(where: { $0.localizedStandardContains(query) }) }.sorted(by: ordering.before)
        refreshViews(IndexSet(rows.indices.filter { keep.contains(rows[$0].url.path) }))
    }
    func refreshViews(_ selection: IndexSet) {
        updating = true
        if icons { grid.reloadData(); grid.selectionIndexes = selection }
        else { table.reloadData(); table.selectRowIndexes(selection, byExtendingSelection: false) }
        updating = false
        message.stringValue = failure ?? (query.isEmpty ? "빈 폴더" : "검색 결과 없음")
        message.isHidden = !rows.isEmpty || loading
        changed()
    }
    func compare(_ other: Pane?) {
        differences.removeAll()
        guard !isNetwork else { return }
        if let other {
            let byName = Dictionary(other.entries.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            for file in entries {
                guard let peer = byName[file.name] else { differences[file.name] = .missing; continue }
                if file.folder != peer.folder || (!file.folder && (file.size != peer.size || file.date != peer.date)) { differences[file.name] = .changed }
            }
        }
        refreshViews(indexes)
    }
    func changed() {
        guard !updating else { return }
        updateTransfers()
        status.stringValue = indexes.isEmpty ? "\(rows.count)개 항목" : "\(rows.count)개 중 \(indexes.count)개 선택"
        if browser?.comparing == true {
            status.stringValue += "  ·  차이 \(differences.count)개"
            status.toolTip = "파란색 +   이쪽에만 있음\n주황색 !   파일과 폴더 구분, 크기 또는 수정일이 다름"
        } else { status.toolTip = nil }
        browser?.selectionChanged(self)
    }
    func doubleClickItem(at index: Int, openExternally: (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        guard rows.indices.contains(index) else { return }
        let entry = rows[index]
        if entry.folder { go(entry.url); return }
        guard let browser, !browser.previewVisible else {
            openExternally(entry.url)
            return
        }

        // A double-click inside a multiple selection should preview just that file.
        activate()
        let selection = IndexSet(integer: index)
        if indexes != selection {
            if icons { grid.selectionIndexes = selection }
            else { table.selectRowIndexes(selection, byExtendingSelection: false) }
            changed()
        }
        browser.togglePreview()
    }
    @objc private func doubleClicked() { doubleClickItem(at: table.clickedRow) }
    func key(_ event: NSEvent) -> Bool {
        guard let browser, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch event.keyCode {
        case 36, 76: browser.rename()
        case 49: browser.showQuickLook()
        case 48: browser.switchPane()
        default: return false
        }
        return true
    }
    func contextMenu(_ index: Int) -> NSMenu? {
        activate()
        if index < 0 || !indexes.contains(index) {
            let new = index < 0 ? IndexSet() : IndexSet(integer: index)
            if icons { grid.selectionIndexes = new } else { table.selectRowIndexes(new, byExtendingSelection: false) }
            changed()
        }
        return browser?.fileMenu()
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableViewSelectionDidChange(_ notification: Notification) { if !icons { changed() } }
    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let descriptor = table.sortDescriptors.first, let field = descriptor.key else { return }
        let newOrder = Ordering(field: field, ascending: descriptor.ascending)
        guard newOrder != ordering else { return }
        ordering = newOrder
        ordering.save(for: dir)
        filter()
        // Show the first group even when the previous order was scrolled far down.
        if !rows.isEmpty && !icons { table.scrollRowToVisible(0) }
    }
    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? { rows[row].name }
    private let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy. MM. dd. HH:mm:ss"
        return f
    }()
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let id = column?.identifier, rows.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? FileCell ?? FileCell(withIcon: id.rawValue == "name", iconSize: 16)
        cell.identifier = id
        let file = rows[row]
        cell.title.textColor = id.rawValue == "name" ? .labelColor : .secondaryLabelColor
        cell.title.font = .systemFont(ofSize: id.rawValue == "name" ? 13 : 12)
        switch id.rawValue {
        case "name":
            cell.title.stringValue = file.name
            cell.title.lineBreakMode = .byTruncatingMiddle
            cell.icon.image = NSWorkspace.shared.icon(forFile: file.url.path)
            let diff = differences[file.name]
            cell.badge.isHidden = diff == nil
            cell.badge.image = diff?.image
            cell.badge.contentTintColor = diff?.color
            cell.toolTip = ([file.name] + file.tags + [diff?.tip].compactMap { $0 }).joined(separator: " · ")
        case "date": cell.title.stringValue = file.date.map(dateFormat.string) ?? "—"
        case "size":
            cell.title.stringValue = file.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
            cell.title.alignment = .right
        default: cell.title.stringValue = file.kind
        }
        return cell
    }
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { rows.count }
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: Tile.id, for: indexPath) as! Tile
        let file = rows[indexPath.item]
        item.configure(file, comparison: differences[file.name])
        return item
    }
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { changed() }
    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { changed() }

    // Publish the original file URLs so Finder and document apps get native file drags.
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? { rows[row].url as NSURL }
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? { rows[indexPath.item].url as NSURL }
    private func dropTarget(_ index: Int) -> URL {
        rows.indices.contains(index) && rows[index].folder ? rows[index].url : dir
    }
    private func validate(_ info: NSDraggingInfo, _ target: URL) -> NSDragOperation {
        let files = readFiles(info.draggingPasteboard)
        guard !files.isEmpty, !files.contains(where: { $0.path == target.path }) else { return [] }
        let mode = dragMode(info, into: target)
        if mode == .move && files.allSatisfy({ $0.deletingLastPathComponent().path == target.path }) { return [] }
        return mode
    }
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        let url = dropTarget(op == .on ? row : -1)
        if url == dir { tableView.setDropRow(-1, dropOperation: .on) }
        return validate(info, url)
    }
    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation op: NSTableView.DropOperation) -> Bool {
        accept(info, dropTarget(op == .on ? row : -1))
    }
    func collectionView(_ collectionView: NSCollectionView, validateDrop info: NSDraggingInfo, proposedIndexPath indexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>, dropOperation op: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        let url = dropTarget(op.pointee == .on ? indexPath.pointee.item : -1)
        if url == dir { op.pointee = .before }
        return validate(info, url)
    }
    func collectionView(_ collectionView: NSCollectionView, acceptDrop info: NSDraggingInfo, indexPath: IndexPath, dropOperation op: NSCollectionView.DropOperation) -> Bool {
        accept(info, dropTarget(op == .on ? indexPath.item : -1))
    }
    private func accept(_ info: NSDraggingInfo, _ target: URL) -> Bool {
        let mode = validate(info, target)
        guard !mode.isEmpty else { return false }
        browser?.transfer(readFiles(info.draggingPasteboard), into: target, move: mode == .move)
        return true
    }
}
