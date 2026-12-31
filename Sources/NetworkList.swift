import AppKit

private final class ComputerRow: NSObject {
    let server: NetworkHost
    let volume: URL?
    let connect: Bool
    let share: ServerShare?
    var children = [ComputerRow]()
    init(_ server: NetworkHost, volume: URL? = nil, connect: Bool = false, share: ServerShare? = nil) {
        self.server = server
        self.share = share
        self.volume = share?.volume ?? volume
        self.connect = connect
        if volume == nil && !connect && share == nil {
            children = server.shares.map { ComputerRow(server, volume: $0) }
            if server.address != nil { children.append(ComputerRow(server, connect: true)) }
        }
    }
    var title: String {
        if let share { return share.name }
        if let volume { return volume.lastPathComponent }
        return connect ? "공유 폴더 보기…" : server.name
    }
    var detail: String {
        if share != nil { return "" }
        if volume != nil { return "연결됨" }
        if connect { return "" }
        return server.shares.isEmpty ? server.address?.scheme?.uppercased() ?? "" : "연결됨 · \(server.shares.count)"
    }
}

final class ComputerOutline: NSOutlineView {
    weak var list: NetworkList?
    override func becomeFirstResponder() -> Bool {
        list?.pane?.activate()
        return super.becomeFirstResponder()
    }
    override func mouseDown(with event: NSEvent) {
        list?.pane?.activate()
        super.mouseDown(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { list?.open(selectedRow) }
        else if event.keyCode == 48 { list?.pane?.browser?.switchPane() }
        else { super.keyDown(with: event) }
    }
}

final class NetworkList: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    weak var pane: Pane?
    let outline = ComputerOutline()
    let server: NetworkHost?
    private weak var catalog: NetworkCatalog?
    private var mounts = [ShareMount]()
    private var shareNames = [String]()
    private var serverAddress: URL? { mounts.first?.host.address ?? server?.address }
    private let identity = label("", .systemFont(ofSize: 12, weight: .medium), .secondaryLabelColor)
    private let note = label("", .systemFont(ofSize: 11), .secondaryLabelColor)
    private let empty = label("", .systemFont(ofSize: 13), .secondaryLabelColor)
    private let header = NSView()
    private var nodes = [ComputerRow]()
    private var devices = [NetworkHost]()
    private var warning: String?
    private var timeout: DispatchWorkItem?
    private var searching = false
    var query = "" { didSet { reload() } }

    init(_ pane: Pane, server: NetworkHost?) {
        self.server = server
        self.pane = pane
        self.catalog = pane.browser?.sidebar.catalog
        super.init(frame: .zero)
        header.wantsLayer = true
        let title = label(server?.name ?? "네트워크", .systemFont(ofSize: 14, weight: .semibold))
        let refresh = button("arrow.clockwise", "다시 검색 (⌘R)", self, #selector(restart))
        let connect = NSButton(title: server == nil ? "서버에 연결…" : "연결 옵션…", target: self, action: #selector(manual))
        connect.bezelStyle = .rounded
        connect.controlSize = .small
        let bar = NSStackView(views: [title, NSView(), refresh, connect])
        if server != nil {
            identity.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            identity.lineBreakMode = .byTruncatingMiddle
            identity.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(identity)
            NSLayoutConstraint.activate([
                identity.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 13),
                identity.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -13),
                identity.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -7)
            ])
        }
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 13, bottom: 0, right: 10)
        bar.spacing = 6
        bar.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: header.topAnchor), bar.heightAnchor.constraint(equalToConstant: 32),
            bar.leadingAnchor.constraint(equalTo: header.leadingAnchor), bar.trailingAnchor.constraint(equalTo: header.trailingAnchor)
        ])
        let column = NSTableColumn(identifier: .init("server"))
        column.title = "이름"
        column.minWidth = 100
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.list = self
        outline.delegate = self
        outline.dataSource = self
        outline.style = .inset
        outline.rowHeight = 18
        outline.intercellSpacing = NSSize(width: 6, height: 2)
        if server != nil { outline.indentationPerLevel = 0 }
        outline.usesAlternatingRowBackgroundColors = true
        outline.target = self
        outline.doubleAction = #selector(choose)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = outline
        empty.alignment = .center
        empty.lineBreakMode = .byWordWrapping
        empty.maximumNumberOfLines = 5
        for child in [header, scroll, note, empty] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor), header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor), header.heightAnchor.constraint(equalToConstant: server == nil ? 32 : 56),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor), scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor), scroll.bottomAnchor.constraint(equalTo: note.topAnchor),
            note.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), note.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            note.heightAnchor.constraint(equalToConstant: 28), note.bottomAnchor.constraint(equalTo: bottomAnchor),
            empty.centerYAnchor.constraint(equalTo: centerYAnchor), empty.centerXAnchor.constraint(equalTo: centerXAnchor),
            empty.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -36)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    func mark(_ color: CGColor?) { header.layer?.backgroundColor = color }
    func stop() {
        timeout?.cancel()
        catalog?.stop(self)
    }
    func updateVolumes() {
        guard let server else { return }
        mounts = catalog?.connections(to: server) ?? []
        if let account = mounts.first?.account { identity.stringValue = "다음으로 연결됨: " + account }
        else { identity.stringValue = mounts.isEmpty ? "공유 폴더" : "연결됨" }
        reload()
    }
    func receiveShares(_ names: [String]?) {
        searching = false
        shareNames = names ?? []
        if names == nil {
            warning = "공유 목록을 가져오지 못했습니다. ‘연결 옵션…’에서 로그인한 뒤 다시 시도하세요."
        } else if names?.isEmpty == true {
            warning = "표시할 공유 폴더가 없습니다."
        } else { warning = nil }
        reload()
    }
    @objc func restart() {
        timeout?.cancel()
        searching = true
        warning = nil
        catalog?.start(self)
        if server != nil { return }
        let end = DispatchWorkItem { [weak self] in self?.searching = false; self?.reload() }
        timeout = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: end)
    }
    func receive(_ hosts: [NetworkHost], warning: String?) {
        devices = hosts
        self.warning = warning
        reload()
    }

    private func reloadShares(_ server: NetworkHost) {
        let previous = outline.selectedRow >= 0 ? (outline.item(atRow: outline.selectedRow) as? ComputerRow)?.share?.name : nil
        nodes = ServerShare.rows(names: shareNames, mounts: mounts)
            .filter { query.isEmpty || $0.name.localizedStandardContains(query) }
            .map { ComputerRow(server, share: $0) }
        outline.reloadData()
        outline.deselectAll(nil)
        if let previous, let index = nodes.firstIndex(where: { $0.share?.name == previous }) {
            outline.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        }
        empty.isHidden = !nodes.isEmpty
        if searching { empty.stringValue = "공유 폴더를 불러오는 중…" }
        else { empty.stringValue = warning ?? "일치하는 공유 폴더가 없습니다." }
        let status = searching ? "  ·  불러오는 중…" : (warning.map { "  ·  " + $0 } ?? "")
        note.stringValue = "공유 폴더 " + String(nodes.count) + "개" + status
        note.toolTip = warning
    }

    private func reload() {
        if let server { reloadShares(server); return }
        let expanded = nodes.filter { outline.isItemExpanded($0) }.map { $0.server.aliases }
        let selection = outline.selectedRow >= 0 ? outline.item(atRow: outline.selectedRow) as? ComputerRow : nil
        nodes = devices.filter { host in
            query.isEmpty || host.name.localizedStandardContains(query) ||
                host.aliases.contains { $0.localizedStandardContains(query) } ||
                host.shares.contains { $0.lastPathComponent.localizedStandardContains(query) }
        }.map { ComputerRow($0) }
        outline.reloadData()
        outline.deselectAll(nil)
        for node in nodes {
            if expanded.contains(where: { !$0.isDisjoint(with: node.server.aliases) }) {
                outline.expandItem(node)
            }
            guard let selection, !selection.server.aliases.isDisjoint(with: node.server.aliases) else { continue }
            if let target = ([node] + node.children).first(where: { $0.volume == selection.volume && $0.connect == selection.connect }) {
                let index = outline.row(forItem: target)
                if index >= 0 { outline.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false) }
            }
        }
        empty.isHidden = !nodes.isEmpty
        if !query.isEmpty { empty.stringValue = "일치하는 기기가 없습니다." }
        else if let warning { empty.stringValue = warning }
        else if searching { empty.stringValue = "주변의 컴퓨터와 파일 서버를 찾는 중…" }
        else { empty.stringValue = "검색된 기기가 없습니다.\n파일 공유와 로컬 네트워크 권한을 확인하거나\n⌘K로 서버 주소를 입력하세요." }
        note.stringValue = "\(nodes.count)대" + (searching ? "  ·  검색 중…" : warning.map { "  ·  " + $0 } ?? "")
        note.toolTip = warning
    }

    @objc private func manual() {
        pane?.activate()
        if let serverAddress { pane?.browser?.mount(serverAddress.absoluteString) }
        else { pane?.browser?.connectServer() }
    }
    @objc private func choose() { open(outline.clickedRow) }
    func open(_ row: Int) {
        guard row >= 0, let node = outline.item(atRow: row) as? ComputerRow, let pane else { return }
        pane.activate()
        if let volume = node.volume { pane.go(volume) }
        else if let share = node.share, let serverAddress, let url = ServerShare.url(on: serverAddress, name: share.name) {
            pane.browser?.mount(url.absoluteString)
        }
        else if node.server.address?.scheme == "smb" { pane.go(Pane.networkURL, server: node.server) }
        else if !node.connect && !node.server.shares.isEmpty { outline.expandItem(node) }
        else if let url = node.server.address { pane.browser?.mount(url.absoluteString) }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? ComputerRow)?.children.count ?? nodes.count
    }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? ComputerRow)?.children ?? nodes)[index]
    }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? ComputerRow)?.children.isEmpty == false
    }
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? ComputerRow else { return nil }
        let cell = NSTableCellView()
        let icon = NSImageView()
        if node.share != nil {
            icon.image = NSImage(named: NSImage.folderName)
            icon.imageScaling = .scaleProportionallyDown
            icon.heightAnchor.constraint(equalToConstant: 16).isActive = true
        }
        else if node.volume != nil { icon.image = symbol("externaldrive.connected.to.line.below", 16) }
        else if node.connect { icon.image = symbol("folder.badge.plus", 16) }
        else { icon.image = symbol(node.server.shares.isEmpty ? "desktopcomputer" : "server.rack", 17) }
        if node.share == nil { icon.contentTintColor = node.server.shares.isEmpty || node.connect ? .systemBlue : .secondaryLabelColor }
        icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        let title = label(node.title, .systemFont(ofSize: 13, weight: node.children.isEmpty ? .regular : .medium))
        let state = label(node.detail, .systemFont(ofSize: 11), .secondaryLabelColor)
        state.setContentHuggingPriority(.required, for: .horizontal)
        state.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let stack = NSStackView(views: node.share == nil ? [icon, title, state] : [icon, title])
        stack.spacing = node.share == nil ? 7 : 4
        stack.edgeInsets.right = 10
        cell.fill(stack)
        cell.textField = title
        cell.imageView = icon
        cell.toolTip = node.volume?.path ?? node.server.address?.absoluteString
        return cell
    }
}
