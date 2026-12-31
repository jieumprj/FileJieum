import AppKit

final class Browser: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSSplitViewDelegate, NSSearchFieldDelegate {
    let sidebar = Sidebar()
    let split = NSSplitView()
    // The sidebar and preview flank the workspace. Only the file lists share height with the terminal.
    let workspace = NSSplitView()
    let files = NSSplitView()
    private var terminalHeight: CGFloat?
    private let minFilesHeight: CGFloat = 170
    private let minTerminalHeight: CGFloat = 140
    let left: Pane
    var right: Pane?
    var active: Pane
    var other: Pane? { active === left ? right : left }
    private(set) var terminal: TerminalPanel?
    var canCompare: Bool { !left.isNetwork && right?.isNetwork == false }
    let preview = Preview()
    var floating: PreviewWindow?
    private(set) var previewVisible = false
    private(set) var sidebarVisible = true
    private(set) var comparing = false
    private var sideWidth: CGFloat = 236
    private var previewWidth: CGFloat = 320
    private let minSideWidth: CGFloat = 165
    private let minPreviewWidth: CGFloat = 220
    private var ratio: CGFloat = 0.5
    private var arranging = false
    private var items: [String: NSToolbarItem] = [:]
    private let search = NSSearchToolbarItem(itemIdentifier: .init("search"))
    private let modes = NSSegmentedControl(images: [symbol("square.grid.2x2"), symbol("list.bullet")], trackingMode: .selectOne, target: nil, action: nil)
    private let nav = NSSegmentedControl(images: [symbol("chevron.left"), symbol("chevron.right"), symbol("arrow.up")], trackingMode: .momentary, target: nil, action: nil)
    private let busy = NSProgressIndicator()
    var running = 0 { didSet { if running > 0 { busy.startAnimation(nil) } else { busy.stopAnimation(nil) } } }
    var undoStack = [[Change]]()

    init(_ url: URL, server: NetworkHost? = nil) {
        let pane = Pane(url)
        left = pane
        active = pane
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1400, height: 900)
        let rect = NSRect(x: 0, y: 0, width: min(1220, screen.width * 0.9), height: min(775, screen.height * 0.83))
        let win = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: win)
        pane.browser = self
        sidebar.browser = self
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.title = url.lastPathComponent
        win.titleVisibility = .hidden
        win.toolbarStyle = .unified
        win.tabbingMode = .automatic
        win.tabbingIdentifier = "FileJieum"
        win.center()
        for divider in [split, workspace, files] {
            divider.isVertical = divider !== workspace
            divider.dividerStyle = .thin
        }
        files.addArrangedSubview(left.view)
        workspace.addArrangedSubview(files)
        split.addArrangedSubview(sidebar.view)
        split.addArrangedSubview(workspace)
        win.contentView = split
        for divider in [split, workspace, files] { divider.delegate = self }
        let toolbar = NSToolbar(identifier: "FileJieumToolbar")
        toolbar.displayMode = .iconOnly
        toolbar.delegate = self
        win.toolbar = toolbar
        search.searchField.delegate = self
        search.searchField.placeholderString = "현재 폴더 검색"
        configureSplit()
        NotificationCenter.default.addObserver(self, selector: #selector(filesChanged), name: .filesChanged, object: nil)
        pane.go(url, server: server)
    }
    required init?(coder: NSCoder) { fatalError() }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if running > 0 { reportIssue("파일 작업이 끝난 뒤 창을 닫으세요."); return false }
        return true
    }
    func windowWillClose(_ notification: Notification) {
        terminal?.owner = nil
        terminal?.removeFromSuperview()
        terminal = nil
        left.network?.stop()
        right?.network?.stop()
        floating?.close()
        preview.stop()
        appDelegate.remove(self)
    }
    func windowDidBecomeKey(_ notification: Notification) { updateToolbar() }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        ["side","nav","modes","new","action","busy","NSToolbarFlexibleSpaceItem","search","compare","preview","terminal","split"].map { .init($0) }
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        items[id.rawValue] = item
        item.target = self
        item.autovalidates = false
        func setup(_ title: String, _ icon: String, _ selector: Selector) {
            item.label = title
            item.toolTip = title
            item.image = symbol(icon)
            item.action = selector
        }
        switch id.rawValue {
        case "side": setup("사이드바 표시 또는 가리기", "sidebar.left", #selector(toggleSide))
        case "nav":
            nav.target = self
            nav.action = #selector(navigate)
            for (i, tip) in ["뒤로 (⌘[)", "앞으로 (⌘])", "상위 폴더 (⌘↑)"].enumerated() { nav.setToolTip(tip, forSegment: i) }
            item.view = nav
            item.label = "이동"
        case "modes":
            modes.target = self
            modes.action = #selector(changeLayoutMode)
            modes.setToolTip("아이콘 보기 (⌘1)", forSegment: 0)
            modes.setToolTip("목록 보기 (⌘2)", forSegment: 1)
            item.view = modes
            item.label = "보기"
        case "new": setup("새로운 폴더 (⇧⌘N)", "folder.badge.plus", #selector(createFolder))
        case "action": setup("동작", "ellipsis.circle", #selector(actions))
        case "search": return search
        case "busy":
            busy.style = .spinning
            busy.controlSize = .small
            busy.isDisplayedWhenStopped = false
            busy.toolTip = "파일 작업 중…"
            busy.sizeToFit()
            item.view = busy
            item.label = "파일 작업"
        case "compare": setup("폴더 비교 · 파랑은 한쪽에만 있음, 주황은 종류·크기·수정일이 다름", "arrow.left.arrow.right", #selector(compareFolders))
        case "preview": setup("미리보기 (⇧⌘P)", "eye", #selector(togglePreview))
        case "terminal":
            setup("터미널 (⌃`)", "terminal", #selector(toggleTerminal))
            item.visibilityPriority = .high
        case "split":
            setup("화면 분할 (⌘\\)", "rectangle.split.2x1", #selector(toggleSplit))
            item.visibilityPriority = .high
        default: return nil
        }
        return item
    }
    private func updateToolbar() {
        nav.setEnabled(!active.back.isEmpty, forSegment: 0)
        nav.setEnabled(!active.forward.isEmpty, forSegment: 1)
        nav.setEnabled(active.network?.server != nil || (!active.isNetwork && active.dir.path != "/"), forSegment: 2)
        let shell = terminal != nil
        items["terminal"]?.image = symbol(shell ? "terminal.fill" : "terminal")
        items["terminal"]?.isBordered = shell
        items["terminal"]?.toolTip = shell ? "터미널 숨기기 (⌃`)" : "터미널 열기 (⌃`)"
        modes.isEnabled = !active.isNetwork
        modes.selectedSegment = active.isNetwork ? 1 : (active.icons ? 0 : 1)
        search.searchField.placeholderString = active.network?.server != nil ? "공유 폴더 검색" : active.isNetwork ? "기기 검색" : "현재 폴더 검색"
        items["new"]?.isEnabled = !active.isNetwork
        if search.searchField.stringValue != active.query { search.searchField.stringValue = active.query }
        items["compare"]?.isEnabled = canCompare
        items["compare"]?.isBordered = comparing
        items["compare"]?.image = symbol(comparing ? "arrow.left.arrow.right.circle.fill" : "arrow.left.arrow.right")
        items["preview"]?.image = symbol(previewVisible ? "eye.fill" : "eye")
        items["split"]?.image = symbol(right == nil ? "rectangle.split.2x1" : "rectangle.split.2x1.fill")
        items["split"]?.toolTip = right == nil ? "화면 분할 (⌘\\)" : "오른쪽 창 닫기 (⌘\\)"
        left.mark(active === left)
        right?.mark(active === right)
        window?.title = active.isNetwork ? (active.network?.server?.name ?? "네트워크") : (active.dir.path == "/" ? "Macintosh HD" : active.dir.lastPathComponent)
        window?.representedURL = active.isNetwork ? nil : active.dir
    }
    @objc private func navigate() {
        switch nav.selectedSegment { case 0: previous(); case 1: next(); default: up() }
    }
    @objc private func changeLayoutMode() { if modes.selectedSegment == 0 { iconMode() } else { listMode() } }
    @objc private func actions() {
        let mouse = NSEvent.mouseLocation
        fileMenu().popUp(positioning: nil, at: mouse, in: nil)
    }
    @objc func previous() { active.previous() }
    @objc func next() { active.next() }
    @objc func up() { active.up() }
    @objc func goHome() { active.go(home) }
    @objc func downloads() { active.go(home.appendingPathComponent("Downloads", isDirectory: true)) }
    @objc func showNetwork() { active.go(Pane.networkURL) }
    @objc func iconMode() { guard !active.isNetwork else { return }; active.icons = true; defaults.set(true, forKey: "icons"); updateToolbar() }
    @objc func listMode() { guard !active.isNetwork else { return }; active.icons = false; defaults.set(false, forKey: "icons"); updateToolbar() }
    @objc func searchFiles() {
        search.beginSearchInteraction()
        window?.makeFirstResponder(search.searchField)
        search.searchField.selectText(nil)
    }
    func controlTextDidChange(_ obj: Notification) { active.query = search.searchField.stringValue }
    @objc func toggleHidden() {
        defaults.set(!defaults.bool(forKey: "hidden"), forKey: "hidden")
        NotificationCenter.default.post(name: .filesChanged, object: nil)
    }
    @objc func filesChanged() {
        left.load()
        right?.load()
        sidebar.refresh(hidden: defaults.bool(forKey: "hidden"), all: true)
    }
    func activate(_ pane: Pane) {
        guard pane !== active, pane === left || pane === right else { return }
        active = pane
        navigated(pane)
        selectionChanged(pane)
    }
    func navigated(_ pane: Pane) {
        if let terminal, active === pane, !pane.isNetwork { terminal.follow(pane.dir) }
        if comparing && !canCompare { comparing = false; applyComparison() }
        if active === pane {
            sidebar.show(pane.dir, from: pane.sidebarRoot)
            updateToolbar()
        }
    }
    func loaded(_ pane: Pane, foldersChanged: Bool) {
        if comparing { applyComparison() }
        if foldersChanged { sidebar.refresh(hidden: defaults.bool(forKey: "hidden"), directory: pane.dir) }
    }
    func selectionChanged(_ pane: Pane) {
        guard pane === active else { return }
        if previewVisible { preview.show(pane.selected) }
        if let floating, floating.isVisible { floating.preview.show(pane.selected) }
    }
    var terminalFocused: Bool {
        guard let terminal, let responder = window?.firstResponder as? NSView else { return false }
        return responder === terminal || responder.isDescendant(of: terminal)
    }
    @objc func toggleTerminal() {
        if let panel = terminal {
            panel.owner = nil
            terminal = nil
            configureSplit()
            active.focus()
        } else {
            let panel = TerminalPanel.shared
            panel.owner?.toggleTerminal()
            panel.owner = self
            terminal = panel
            configureSplit()
            panel.show(in: active.dir)
        }
    }
    @objc func switchPane() { if let other { activate(other); other.focus() } }
    @objc func toggleSide() { sidebarVisible.toggle(); configureSplit() }
    @objc func toggleSplit() {
        let keepTerminalFocus = terminalFocused
        if right != nil {
            activate(left)
            right?.network?.stop()
            right = nil
            if comparing { comparing = false; left.compare(nil) }
        } else {
            let pane = Pane(left.isNetwork ? home : left.dir, sidebarRoot: left.sidebarRoot)
            pane.browser = self
            right = pane
            pane.load()
        }
        configureSplit()
        if !keepTerminalFocus { active.focus() }
    }
    @objc func compareFolders() {
        guard canCompare else { return }
        comparing.toggle()
        applyComparison()
        updateToolbar()
    }
    private func applyComparison() {
        left.compare(comparing ? right : nil)
        right?.compare(comparing ? left : nil)
    }
    @objc func togglePreview() {
        let keepTerminalFocus = terminalFocused
        previewVisible.toggle()
        configureSplit()
        if previewVisible { preview.show(active.selected) } else { preview.stop() }
        if !keepTerminalFocus { active.focus() }
    }
    @objc func showQuickLook() {
        if let floating, floating.isVisible { floating.close(); return }
        guard !active.selected.isEmpty else { return }
        let w = floating ?? PreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 610), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        if floating == nil {
            w.isReleasedWhenClosed = false
            w.contentView = w.preview.view
            w.center()
            floating = w
        }
        w.title = "미리보기"
        w.makeKeyAndOrderFront(nil)
        w.preview.show(active.selected)
    }
    private var workspaceMinWidth: CGFloat {
        right == nil ? 330 : 560 + files.dividerThickness
    }
    private func minimumWidth(of view: NSView) -> CGFloat {
        if view === sidebar.view { return minSideWidth }
        if view === preview.view { return minPreviewWidth }
        if view === workspace { return workspaceMinWidth }
        return 280
    }
    private func configureSplit() {
        arranging = true
        if sidebarVisible {
            if sidebar.view.superview == nil { split.insertArrangedSubview(sidebar.view, at: 0) }
        } else { sidebar.view.removeFromSuperview() }
        if previewVisible {
            if preview.view.superview == nil { split.addArrangedSubview(preview.view) }
        } else { preview.view.removeFromSuperview() }
        if let right {
            if right.view.superview == nil { files.addArrangedSubview(right.view) }
        } else if files.arrangedSubviews.count > 1 {
            files.arrangedSubviews.last?.removeFromSuperview()
        }
        if let terminal {
            if terminal.superview == nil { workspace.addArrangedSubview(terminal) }
        } else if let panel = workspace.arrangedSubviews.last as? TerminalPanel {
            panel.removeFromSuperview()
        }
        let width = workspaceMinWidth + (sidebarVisible ? minSideWidth + split.dividerThickness : 0)
            + (previewVisible ? minPreviewWidth + split.dividerThickness : 0)
        window?.contentMinSize = NSSize(width: width, height: 330)
        if let win = window, win.frame.width < width {
            var rect = win.frame
            rect.size.width = width
            if let maxX = win.screen?.visibleFrame.maxX { rect.origin.x = min(rect.origin.x, maxX - rect.width) }
            win.setFrame(rect, display: true)
        }
        arrange(split)
        arranging = false
        left.alignListTop()
        right?.alignListTop()
        updateToolbar()
    }

    // Resize only the affected subtree so a nested divider drag does not reset its parent.
    private func arrange(_ divider: NSSplitView) {
        if divider === split {
            let gap = split.dividerThickness
            var center = split.bounds
            if sidebarVisible {
                let reserved = workspaceMinWidth + gap + (previewVisible ? minPreviewWidth + gap : 0)
                let width = max(minSideWidth, min(sideWidth, center.width - reserved))
                sidebar.view.frame = center.divided(atDistance: width, from: .minXEdge).slice
                center = center.divided(atDistance: width + gap, from: .minXEdge).remainder
            }
            if previewVisible {
                let width = max(minPreviewWidth, min(previewWidth, center.width - workspaceMinWidth - gap))
                preview.view.frame = center.divided(atDistance: width, from: .maxXEdge).slice
                center = center.divided(atDistance: width + gap, from: .maxXEdge).remainder
            }
            workspace.frame = center
        }
        if divider !== files {
            if let terminal {
                let height = workspace.bounds.height - workspace.dividerThickness
                let bottom = max(minTerminalHeight, min(terminalHeight ?? (height * 0.36).rounded(), height - minFilesHeight))
                let top = max(0, height - bottom)
                files.frame = NSRect(x: 0, y: 0, width: workspace.bounds.width, height: top)
                terminal.frame = NSRect(x: 0, y: top + workspace.dividerThickness, width: workspace.bounds.width, height: bottom)
            } else { files.frame = workspace.bounds }
        }
        guard let right else { left.view.frame = files.bounds; return }
        let usable = files.bounds.width - files.dividerThickness
        let first = max(280, min(usable * ratio, usable - 280)).rounded()
        left.view.frame = files.bounds.divided(atDistance: first, from: .minXEdge).slice
        right.view.frame = files.bounds.divided(atDistance: first + files.dividerThickness, from: .minXEdge).remainder
    }
    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        // AppKit synchronously resizes nested split views as their parent changes.
        let previous = arranging
        arranging = true
        arrange(splitView)
        arranging = previous
    }
    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !arranging, split.window != nil, NSApp.currentEvent?.type == .leftMouseDragged,
              let divider = notification.object as? NSSplitView else { return }
        if divider === workspace {
            terminalHeight = terminal?.frame.height
        } else if divider === split {
            if sidebarVisible { sideWidth = max(minSideWidth, sidebar.view.frame.width) }
            if previewVisible { previewWidth = max(minPreviewWidth, preview.view.frame.width) }
        } else if divider === files {
            if let right { ratio = left.view.frame.width / max(1, left.view.frame.width + right.view.frame.width) }
        }
    }
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        if splitView === workspace { return minFilesHeight }
        let before = splitView.arrangedSubviews[index]
        return before.frame.minX + minimumWidth(of: before)
    }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        if splitView === workspace { return workspace.bounds.height - minTerminalHeight - workspace.dividerThickness }
        let next = splitView.arrangedSubviews[index + 1]
        return next.frame.maxX - minimumWidth(of: next) - splitView.dividerThickness
    }
}
