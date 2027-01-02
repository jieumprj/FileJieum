import AppKit
import PDFKit
import AVKit

private func check(_ expression: @autoclosure () -> Bool, _ message: String) {
    if !expression() { print("FAIL", message); exit(1) }
    print("OK", message)
}
private func settle(_ seconds: Double = 0.38) async {
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
}
private func snapshot(_ view: NSView, _ name: String) {
    view.layoutSubtreeIfNeeded()
    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/\(name).png"))
}
private func hasView<T: NSView>(_ view: NSView, _ kind: T.Type) -> Bool {
    view is T || view.subviews.contains { hasView($0, kind) }
}

@MainActor
private func checkLayout(_ pane: Pane, _ projects: URL, _ archive: URL) async throws {
    let sample = URL(fileURLWithPath: "/Users/example/Documents", isDirectory: true)
    pane.path.show(sample)
    await settle(0.1)
    snapshot(pane.path, "path")
    let parts = pane.path.documentView!.subviews.compactMap { $0 as? NSButton }
    print("path", parts.map(\.title), "width", pane.path.documentView!.frame.width)
    check(parts.count == 4 && parts.suffix(3).map(\.title) == ["Users", "example", "Documents"] &&
          parts.allSatisfy { $0.image == nil }, "text-only path")
    pane.path.show(projects)
    let buttons = pane.path.documentView!.subviews.compactMap { $0 as? NSButton }
    buttons.dropLast().last!.performClick(nil)
    await settle()
    check(pane.dir.path == home.path, "path click navigates to parent")
    pane.previous()
    await settle()

    @MainActor func sort(_ key: String, _ forward: Bool) {
        pane.table.sortDescriptors = [NSSortDescriptor(key: key, ascending: forward)]
    }
    for key in ["name", "date", "size", "kind"] {
        for ascending in [true, false] {
            sort(key, ascending)
            check(pane.rows[0].folder && pane.rows.dropFirst().allSatisfy { !$0.folder }, "folders first, \(key), ascending=\(ascending)")
        }
    }
    sort("size", false)
    let expected = pane.rows.map(\.name)
    pane.go(archive)
    await settle()
    check(pane.table.sortDescriptors.first?.key == "name" && pane.table.sortDescriptors.first?.ascending == true, "independent folder default")
    sort("date", true)
    pane.previous()
    await settle()
    check(pane.rows.map(\.name) == expected && pane.table.sortDescriptors.first?.key == "size" &&
          pane.table.sortDescriptors.first?.ascending == false, "back restores ordering and header direction")
    let peer = Pane(archive)
    peer.view.frame.size = NSSize(width: 1050, height: 520)
    let widths: [String: CGFloat] = ["name": 423, "date": 189, "size": 102, "kind": 131]
    check(defaults.object(forKey: "columnWidth.name") == nil, "automatic widths are not saved")
    for column in pane.table.tableColumns {
        let key = column.identifier.rawValue
        column.width = widths[key]!
        // AppKit posts this notification after a header drag.
        NotificationCenter.default.post(name: NSTableView.columnDidResizeNotification,
            object: pane.table, userInfo: ["NSTableColumn": column])
    }
    check(peer.table.tableColumns.allSatisfy { widths[$0.identifier.rawValue] == $0.width }, "widths shared with existing pane")
    pane.browser!.toggleSplit()
    pane.browser!.togglePreview()
    await settle()
    pane.browser!.togglePreview()
    pane.browser!.toggleSplit()
    await settle()
    check(pane.table.tableColumns.allSatisfy { widths[$0.identifier.rawValue] == $0.width }, "restored all widths after split and preview")
    let reopened = Pane(archive)
    reopened.view.frame.size = NSSize(width: 1050, height: 520)
    check(reopened.table.sortDescriptors.first?.key == "date" && reopened.table.sortDescriptors.first?.ascending == true, "new pane restores archive order")
    check(reopened.table.tableColumns.allSatisfy { widths[$0.identifier.rawValue] == $0.width }, "new pane restores widths by identifier")
    sort("name", true)
    let mounted = URL(fileURLWithPath: "/Volumes/사진 자료/보관/가을", isDirectory: true)
    reopened.path.show(mounted)
    let shareParts = reopened.path.documentView!.subviews.compactMap { $0 as? NSButton }
    check(shareParts.map(\.title) == ["사진 자료", "보관", "가을"], "mounted volume path with spaces")
}

// AppKit consumes the first click for activation in a background window.
@MainActor private func doubleClick(_ outline: NSOutlineView, _ row: Int) async {
    let window = outline.window!
    if !window.isKeyWindow {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        for _ in 0..<20 {
            if window.isKeyWindow { break }
            await settle(0.05)
        }
    }
    outline.scrollRowToVisible(row)
    outline.layoutSubtreeIfNeeded()
    let cell = outline.frameOfCell(atColumn: 0, row: row)
    let point = outline.convert(NSPoint(x: cell.midX, y: cell.midY), to: nil)
    let throughWindow = window.isKeyWindow
    for count in 1...2 {
        let now = ProcessInfo.processInfo.systemUptime
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: now,
                windowNumber: window.windowNumber, context: nil, eventNumber: count,
                clickCount: count, pressure: 1)!
        }
        NSApp.postEvent(event(.leftMouseUp), atStart: true)
        if throughWindow { window.sendEvent(event(.leftMouseDown)) }
        else { outline.mouseDown(with: event(.leftMouseDown)) }
    }
}

@MainActor
private func checkSidebarSelection(_ browser: Browser) async throws {
    let sidebar = browser.sidebar, outline = sidebar.outline
    let downloads = home.appendingPathComponent("Downloads", isDirectory: true)
    let child = downloads.appendingPathComponent("Subfolder", isDirectory: true)
    @MainActor func rows(_ url: URL) -> [Int] {
        (0..<outline.numberOfRows).filter { index in
            guard let item = outline.item(atRow: index),
                  let location = sidebar.outlineView(outline, pasteboardWriterForItem: item) as? NSURL else { return false }
            return location.path == url.path
        }
    }
    if browser.window?.isKeyWindow != true {
        NSApp.activate(ignoringOtherApps: true)
        browser.window?.makeKeyAndOrderFront(nil)
        await settle()
    }
    let original = browser.active.dir
    check(rows(downloads).count == 2, "same Downloads in favorites and home")
    sidebar.openRow(rows(downloads).last!)
    await settle()
    check(browser.active.dir.path == downloads.path && outline.selectedRow == rows(downloads).last, "home click stays under home")
    check(!outline.isItemExpanded(outline.item(atRow: outline.selectedRow)), "single click keeps folder collapsed")
    await doubleClick(outline, rows(downloads).last!)
    await settle()
    check(outline.isItemExpanded(outline.item(atRow: rows(downloads).last!)), "double-click expands home folder")
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
    await settle(0.8)
    check(rows(child).count == 1 && outline.selectedRow == rows(downloads).last, "home selection after automatic reload")
    await doubleClick(outline, rows(downloads).last!)
    await settle()
    check(rows(child).isEmpty && outline.selectedRow == rows(downloads).last, "double-click collapses home folder, keeps selection")
    await doubleClick(outline, rows(downloads).last!)
    await settle()
    check(rows(child).count == 1 && outline.selectedRow == rows(downloads).last, "double-click reopens home folder")
    await doubleClick(outline, rows(downloads).first!)
    await settle()
    check(rows(child).count == 2 && outline.selectedRow == rows(downloads).first, "double-click expands favorite only")
    await doubleClick(outline, rows(downloads).first!)
    await settle()
    check(rows(child).count == 1 && outline.selectedRow == rows(downloads).first, "double-click collapses favorite only")
    browser.filesChanged()
    await settle()
    check(outline.selectedRow == rows(downloads).first, "same path switches to favorite and survives reload")
    browser.active.go(child)
    await settle()
    check(rows(child).count == 2 && outline.selectedRow == rows(child).first, "favorite subtree remains selected")
    sidebar.openRow(rows(child).last!)
    check(outline.selectedRow == rows(child).last, "home subtree selected for duplicate nested folder")
    browser.previous()
    await settle()
    check(outline.selectedRow == rows(downloads).first, "back restores favorite branch")
    browser.next()
    await settle()
    check(outline.selectedRow == rows(child).last, "forward restores home branch")
    sidebar.openRow(rows(downloads).last!)
    browser.toggleSplit()
    browser.switchPane()
    sidebar.openRow(rows(downloads).first!)
    await settle()
    check(outline.selectedRow == rows(downloads).first, "right pane favorite")
    browser.switchPane()
    check(outline.selectedRow == rows(downloads).last, "left pane home")
    browser.toggleSplit()
    Favorites.add([downloads], at: 0)
    await settle()
    check(outline.selectedRow == rows(downloads).last, "reordering favorites keeps home selected")
    browser.active.go(original)
    await settle()
}

@MainActor private func checkNetwork(_ browser: Browser, share: URL) async throws {
    let packet = Data("""
    <s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery">
      <s:Header><RelatesTo>urn:uuid:abc</RelatesTo></s:Header>
      <s:Body><d:ProbeMatches><d:ProbeMatch><d:Types>device:Device pub:Computer</d:Types></d:ProbeMatch></d:ProbeMatches></s:Body>
    </s:Envelope>
    """.utf8)
    check(WindowsDiscovery.isComputer(packet, request: "urn:uuid:abc"), "computer announcement")
    check(!WindowsDiscovery.isComputer(packet, request: "urn:uuid:other"), "ignore unrelated announcements")
    let otherDevice = Data(String(decoding: packet, as: UTF8.self).replacingOccurrences(of: "pub:Computer", with: "printer:Printer").utf8)
    check(!WindowsDiscovery.isComputer(otherDevice, request: "urn:uuid:abc"), "exclude non-computer devices")
    let sources = [
        NetworkHost(name: "Studio NAS", host: "studio.local.", addresses: ["192.0.2.20"]),
        NetworkHost(name: "studio", host: "studio", shares: [share]),
        NetworkHost(name: "Desktop", host: "192.0.2.20", windows: true),
        NetworkHost(name: "Office PC", host: "192.0.2.44", windows: true),
        NetworkHost(name: "MacBook", host: "macbook.local.")
    ]
    let devices = NetworkHost.merged(sources)
    check(devices.count == 3 && devices.last?.shares == [share] && devices.last?.name == "Studio NAS", "merge service, share and Windows rows")
    check(devices.last?.address?.absoluteString == "smb://studio.local", "SMB address for system share picker")
    let reversed = NetworkHost.merged(sources.reversed())
    check(reversed.map(\.name) == devices.map(\.name), "device names independent of discovery order")
    let serviceMount = NetworkHost(name: "studio._smb._tcp.local", host: "studio._smb._tcp.local", shares: [share])
    check(serviceMount.name == "studio" && NetworkHost.merged([sources[0], serviceMount]).count == 1,
          "Bonjour mount shows a short name and joins its server")
    let mounted = NetworkHost.mounted()
    check(mounted.allSatisfy { $0.address?.user == nil && $0.address?.password == nil }, "mounted shares omit login information")
    print("Current mounted network share count:", mounted.count)
    let pane = browser.active
    let directory = pane.dir
    let tree = browser.sidebar.outline
    // Reloading mounted volumes can move the Network row during the test.
    var row: Int { (0..<tree.numberOfRows).first { title($0) == "네트워크" }! }
    let catalog = browser.sidebar.catalog
    if browser.window?.isKeyWindow != true {
        NSApp.activate(ignoringOtherApps: true)
        browser.window?.makeKeyAndOrderFront(nil)
        await settle()
    }
    func title(_ i: Int) -> String {
        guard let item = tree.item(atRow: i),
              let cell = browser.sidebar.outlineView(tree, viewFor: tree.outlineTableColumn, item: item) as? FileCell else { return "" }
        return cell.title.stringValue
    }
    func serverRow() -> Int { (0..<tree.numberOfRows).first { title($0) == "Studio NAS" } ?? -1 }
    func children() -> [String] {
        guard serverRow() >= 0, let server = tree.item(atRow: serverRow()) as? NSObject else { return [] }
        return (0..<tree.numberOfRows).filter { tree.parent(forItem: tree.item(atRow: $0)) as? NSObject == server }.map(title)
    }
    catalog.receive(devices, warning: nil)
    await doubleClick(tree, row)
    await settle()
    check(tree.isItemExpanded(tree.item(atRow: row)), "double click expands Network")
    check(serverRow() > row && tree.isItemExpanded(tree.item(atRow: serverRow())), "connected NAS expanded with network")
    guard let network = pane.network else { throw FileIssue("Network panel missing") }
    check(tree.selectedRow == row && pane.selected.isEmpty, "sidebar opens the network location")
    catalog.receive(devices, warning: nil)
    await settle()
    check(network.outline.numberOfRows == 3, "computer rows")
    if let frame = browser.split.superview { snapshot(frame, "network") }
    pane.query = "192.0.2.20"
    check(network.outline.numberOfRows == 1, "filter by address")
    pane.query = "office"
    check(network.outline.numberOfRows == 1, "filter by computer name")
    pane.query = ""
    network.outline.expandItem(network.outline.item(atRow: 2))
    check(network.outline.numberOfRows == 5, "connected share and connect action")
    catalog.receive(devices, warning: nil)
    check(network.outline.numberOfRows == 5, "discovery update preserves expanded row")
    func shareLine(_ name: String, _ type: String) -> String {
        name + String(repeating: " ", count: 48 - name.utf8.count) + type + "    comment"
    }
    let names = ["web_packages", "Download", "Backup", share.lastPathComponent, "음악 자료", "팀 #1", "web", "photo", "video", "gitea-share"]
    let sample = (names.map { shareLine($0, "Disk") } + [shareLine("IPC$", "IPC"), shareLine("print", "Printer"), shareLine("C$", "Disk")]).joined(separator: "\n")
    check(ShareRequest.names(in: sample) == names, "parse SMB disks including Unicode and spaces, ignore IPC, printers and hidden shares")
    let remote = ServerShare.url(on: devices[2].address!, name: "자료 #1 100%")
    check(remote?.lastPathComponent == "자료 #1 100%" && remote?.fragment == nil, "URL-encode only the chosen share")
    check(ServerShare.url(on: devices[2].address!, name: "../other") == nil, "reject invalid share paths")
    let collision = ShareMount(host: devices[2], name: "home", volume: share, account: nil)
    let mapped = ServerShare.rows(names: ["HOME", "Photos"], mounts: [collision])
    check(mapped.count == 2 && mapped.first?.volume == share, "mount point need not match share name")
    let queries = catalog.fetchCount
    catalog.receiveShares(names, for: devices[2])
    await settle()
    check(queries == 1 && catalog.fetchCount == queries, "share results do not trigger another lookup")
    check(Set(children()) == Set(names) && children().count == 10, "tree includes every unmounted share and mounted share once")
    let shareRow = (serverRow()+1..<tree.numberOfRows).first { title($0) == "Backup" }!
    check(browser.sidebar.outlineView(tree, pasteboardWriterForItem: tree.item(atRow: shareRow)!) == nil, "unmounted share is not a local file")
    catalog.receive(devices, warning: nil)
    check(children().count == 10, "discovery refresh keeps remote shares")
    browser.sidebar.volumes()
    check(children().count == 10, "volume changes keep expanded tree and unmounted shares")
    check(catalog.fetchCount == queries, "tree restoration does not requery connected servers")
    catalog.receiveShares(nil, for: devices[2])
    check(children().contains("연결 옵션…") && catalog.fetchCount == queries, "failed share lookup ends with a manual connection option")
    catalog.receiveShares(names, for: devices[2])
    await settle()
    await doubleClick(tree, row)
    await settle()
    check(serverRow() == -1 && pane.isNetwork && tree.selectedRow == row, "double click collapses Network without changing selection")
    await doubleClick(tree, row)
    await settle()
    catalog.receiveShares(names, for: devices[2])
    check(children().count == 10, "reopen Network with all shares")
    await doubleClick(tree, serverRow())
    await settle()
    check(children().isEmpty && tree.selectedRow == serverRow(), "NAS double click collapses and selects server")
    await doubleClick(tree, serverRow())
    await settle()
    check(children().count == 10 && tree.selectedRow == serverRow(), "NAS double click reopens all shares")
    guard let serverView = pane.network, serverView.server?.name == "Studio NAS" else { throw FileIssue("Server view missing") }
    check(serverView.outline.numberOfRows == 1 && pane.isNetwork, "server opens even with one mounted share")
    catalog.receiveShares(ShareRequest.names(in: sample), for: devices[2])
    await settle()
    check(serverView.outline.numberOfRows == 10, "all server shares with mounted folder shown once")
    if let frame = browser.split.superview { snapshot(frame, "shares") }
    pane.query = "음악"
    check(serverView.outline.numberOfRows == 1, "filter remote share names")
    check(children().count == 10, "filter in main pane leaves tree unchanged")
    pane.query = ""
    catalog.receiveShares(nil, for: devices[2])
    check(serverView.outline.numberOfRows == 1, "unavailable listing keeps mounted folders")
    catalog.receiveShares(names, for: devices[2])
    pane.query = share.lastPathComponent
    let localRow = (serverRow()+1..<tree.numberOfRows).first { title($0) == share.lastPathComponent }!
    browser.sidebar.openRow(localRow)
    check(tree.selectedRow == localRow, "mounted tree row retains selection instead of favorite")
    await settle()
    check(pane.dir.path == share.path && !pane.isNetwork && !pane.rows.isEmpty, "open connected share")
    browser.previous()
    check(pane.network?.server?.name == "Studio NAS", "back from share to server")
    browser.previous()
    check(pane.isNetwork && pane.network?.server == nil, "back to network")
    browser.next()
    check(pane.network?.server?.name == "Studio NAS", "forward to server")
    browser.previous()
    browser.toggleSplit()
    check(browser.right?.dir.path == home.path && !browser.canCompare, "network split cannot receive file transfers")
    browser.switchPane()
    browser.showNetwork()
    check(browser.right?.isNetwork == true && browser.left.isNetwork, "network in both panes")
    browser.toggleSplit()
    browser.previous()
    await settle()
    check(!pane.isNetwork && pane.dir == directory && !pane.rows.isEmpty, "network back to previous folder")
    tree.collapseItem(tree.item(atRow: row))
    catalog.receive([], warning: nil)
}

func runTests() {
    setbuf(stdout, nil)
    Task { @MainActor in
      do {
        let fm = FileManager.default
        try checkUpdates()
        let projects = home.appendingPathComponent("Project", isDirectory: true)
        let archive = home.appendingPathComponent("Archive", isDirectory: true)
        for name in ["Project/Design/Assets", "Archive", "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music", "Public", "Applications", "Virtual Machines"] {
            try fm.createDirectory(at: home.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let md = projects.appendingPathComponent("프로젝트 안내.md")
        let markdown = "# 프로젝트 안내\n\n두 폴더의 **변경 사항**을 확인하세요.\n\n## 검토 목록\n- [x] 이미지 확인\n- [ ] 보고서 정리\n\n> 자료는 이번 주까지 공유해 주세요.\n\n```swift\nlet name = \"FileJieum\"\n```"
        try markdown.write(to: md, atomically: true, encoding: .utf8)
        let html = projects.appendingPathComponent("index.html")
        try "<html></html>".write(to: html, atomically: true, encoding: .utf8)
        try "new".write(to: archive.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try "note".write(to: archive.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        try "note".write(to: projects.appendingPathComponent(".hidden"), atomically: true, encoding: .utf8)
        let pdf = projects.appendingPathComponent("2026 보고서.pdf")
        let image = projects.appendingPathComponent("sample.png")
        let im = NSImage(size: NSSize(width: 320, height: 240))
        im.lockFocus()
        NSColor.systemTeal.setFill()
        NSBezierPath(ovalIn: NSRect(x: 20, y: 10, width: 220, height: 220)).fill()
        im.unlockFocus()
        try NSBitmapImageRep(data: im.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: image)
        let doc = PDFDocument()
        doc.insert(PDFPage(image: im)!, at: 0)
        check(doc.write(to: pdf), "PDF fixture")
        let video = projects.appendingPathComponent("clip.mp4")
        try fm.copyItem(at: URL(fileURLWithPath: ".build/clip.mp4"), to: video)
        let nested = projects.appendingPathComponent("Design/Assets/recursive")
        do { _ = try Change.copy(projects, nested).run(); check(false, "recursive copy") }
        catch { check(!fm.fileExists(atPath: nested.path), "blocked recursive copy") }
        check(availableName(md).lastPathComponent.hasSuffix(" 2.md"), "conflict naming")
        check(!validName("../outside") && !validName(".."), "path validation")
        let board = NSPasteboard.withUniqueName()
        board.writeObjects([html as NSURL])
        check(readFiles(board).first?.path == html.path, "file URL pasteboard")
        board.releaseGlobally()
        defaults.set([home.appendingPathComponent("Pictures").path, "/Applications", home.appendingPathComponent("Downloads").path], forKey: "favorites")
        let rich = Markdown.render(markdown)
        check(rich.string.contains("변경 사항") && !rich.string.contains("**") && rich.string.contains("☑"), "Markdown")
        NSApp.activate(ignoringOtherApps: true)
        appDelegate.openWindow(projects)
        let browser = appDelegate.windows[0]
        let pane = browser.left
        let window = browser.window!
        window.setContentSize(NSSize(width: 1350, height: 740))
        window.appearance = NSAppearance(named: .darkAqua)
        await settle(0.9)
        snapshot(browser.split, "single")
        print(home.path, pane.dir.path, "items", browser.sidebar.outline.numberOfRows, "pane", pane.view.frame, "sidebar", browser.sidebar.view.frame)
        check(pane.rows.count == 6 && pane.rows[0].folder, "list, folders first, hidden files excluded")
        check(browser.sidebar.outline.numberOfRows > 18 && browser.sidebar.outline.selectedRow >= 0, "tree expanded to current path")
        check(window.toolbar!.items.last?.itemIdentifier.rawValue == "split", "rightmost split button")
        print(NSApp.keyWindow as Any, window.firstResponder as Any, window.windowController as Any, NSApp.target(forAction: #selector(Browser.toggleSplit)) as Any)
        if window.isKeyWindow {
            check(NSApp.target(forAction: #selector(Browser.toggleSplit)) as? Browser === browser, "responder chain")
        }
        Favorites.add([archive, archive])
        check(Favorites.paths.filter { $0 == archive.path }.count == 1, "favorites deduplication")
        pane.go(projects.appendingPathComponent("Design/Assets", isDirectory: true))
        await settle()
        check(browser.sidebar.outline.selectedRow >= 0 && browser.sidebar.outline.level(forRow: browser.sidebar.outline.selectedRow) == 3, "nested tree reveal")
        pane.previous()
        await settle()
        browser.toggleSplit()
        let other = browser.right!
        other.go(archive)
        browser.activate(pane)
        await settle()
        var external = [URL]()
        let note = archive.appendingPathComponent("notes.txt")
        let noteIndex = other.rows.firstIndex { $0.url == note }!
        other.doubleClickItem(at: -1) { external.append($0) }
        check(!browser.previewVisible && external.isEmpty, "empty space leaves preview closed")
        other.table.selectRowIndexes(IndexSet(other.rows.indices), byExtendingSelection: false)
        other.doubleClickItem(at: noteIndex) { external.append($0) }
        await settle()
        check(browser.active === other && browser.previewVisible && other.selected == [note] &&
              hasView(browser.preview.view, NSTextView.self) && external.isEmpty,
              "list double click previews only the clicked file in the right pane")
        other.doubleClickItem(at: noteIndex) { external.append($0) }
        check(browser.previewVisible && external == [note], "second double click opens default app, keeps preview")
        browser.activate(pane)
        pane.doubleClickItem(at: pane.rows.firstIndex { $0.url == pdf }!) { external.append($0) }
        check(external == [note, pdf] && browser.previewVisible, "different file opens externally with preview already visible")
        browser.compareFolders()
        check(pane.differences["index.html"] == .changed && other.differences["notes.txt"] == .missing, "directory comparison")
        @MainActor func select(_ url: URL) {
            let index = pane.rows.firstIndex { $0.url.path == url.path }!
            pane.table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        }
        select(md)
        await settle()
        snapshot(browser.split, "dual")
        if let frame = browser.split.superview { snapshot(frame, "full") }
        print("layout", browser.split.arrangedSubviews.map { $0.frame })
        check(hasView(browser.preview.view, NSTextView.self), "Markdown preview")
        select(image)
        await settle()
        check(hasView(browser.preview.view, NSImageView.self), "image preview")
        select(pdf)
        await settle()
        check(hasView(browser.preview.view, PDFView.self), "PDF preview")
        select(video)
        await settle(0.7)
        check(hasView(browser.preview.view, AVPlayerView.self), "video preview")
        select(md)
        browser.copyAcross()
        await settle(0.8)
        check(other.rows.contains { $0.name == md.lastPathComponent }, "copy across panes")
        select(image)
        browser.moveAcross()
        await settle(0.8)
        check(!fm.fileExists(atPath: image.path) && other.rows.contains { $0.name == image.lastPathComponent }, "move across panes")
        browser.undoFiles()
        await settle(0.7)
        check(fm.fileExists(atPath: image.path), "undo move")
        browser.togglePreview()
        browser.iconMode()
        await settle()
        snapshot(browser.split, "grid")
        check(pane.grid.numberOfItems(inSection: 0) == 6, "icon view")
        external.removeAll()
        let folderIndex = pane.rows.firstIndex { $0.folder }!
        let folder = pane.rows[folderIndex].url
        pane.doubleClickItem(at: folderIndex) { external.append($0) }
        await settle()
        check(pane.dir.path == folder.path && !browser.previewVisible && external.isEmpty, "folder double click still navigates")
        pane.previous()
        await settle()
        pane.query = "안내"
        check(pane.rows.count == 1, "filter")
        pane.doubleClickItem(at: 0) { external.append($0) }
        await settle()
        check(pane.selected == [md] && browser.previewVisible && external.isEmpty &&
              hasView(browser.preview.view, NSTextView.self), "filtered icon double click reopens preview")
        pane.doubleClickItem(at: 0) { external.append($0) }
        check(browser.previewVisible && external == [md], "icon double click with preview uses default app")
        browser.togglePreview()
        pane.query = ""
        browser.listMode()
        browser.toggleSplit()
        browser.toggleSide()
        browser.toggleSide()
        browser.toggleHidden()
        await settle()
        check(pane.rows.count == 7 && browser.split.arrangedSubviews.count == 2, "hidden files and restored layout")
        pane.go(archive)
        pane.previous()
        await settle()
        check(pane.dir.path == projects.path && pane.rows.count == 7, "navigation history")
        try await checkNetwork(browser, share: archive)
        try await checkSidebarSelection(browser)
        try await checkLayout(pane, projects, archive)
        try await checkRefresh(pane)
        try await checkTerminal(browser)
        window.close()
        try fm.removeItem(at: home)
        defaults.removePersistentDomain(forName: home.lastPathComponent)
        print("All checks passed")
        exit(0)
      } catch { print(error); exit(1) }
    }
}
