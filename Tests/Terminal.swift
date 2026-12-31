import AppKit
import WebKit

@MainActor func checkTerminal(_ browser: Browser) async throws {
    let pane = browser.active
    let original = pane.dir
    let folder = home.appendingPathComponent("한글 ' $HOME # 자료")
    let files = home.appendingPathComponent("Documents")
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try fm.createDirectory(at: files, withIntermediateDirectories: true)
    for i in 0..<100 { try Data().write(to: files.appendingPathComponent("한글 파일 \(i).txt")) }
    func check(_ success: Bool, _ name: String) throws {
        if !success { throw FileIssue("FAIL " + name) }
        print("OK", name)
    }
    @MainActor func wait(_ name: String, _ ready: () -> Bool) async throws {
        for _ in 0..<120 {
            if ready() { print("OK", name); return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw FileIssue("Timeout " + name)
    }
    @MainActor func firstVisible(_ context: String) throws {
        let t = pane.table
        t.layoutSubtreeIfNeeded()
        let first = t.convert(t.rect(ofRow: 0), to: nil)
        let head = t.headerView!.convert(t.headerView!.bounds, to: nil)
        try check(first.maxY <= head.minY && head.minY - first.maxY < 10, "first row clear of header " + context)
        try check(t.rect(ofRow: 1).minY - t.rect(ofRow: 0).minY == 20, "Finder 20 point row spacing")
    }
    pane.go(files)
    try await wait("long file list") { pane.rows.count == 100 }
    try firstVisible("on navigation")
    if let rep = pane.view.bitmapImageRepForCachingDisplay(in: pane.view.bounds) {
        pane.view.cacheDisplay(in: pane.view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/list-spacing.png"))
    }
    pane.table.scrollRowToVisible(99)
    pane.go(original)
    try await wait("restore initial folder") { !pane.rows.isEmpty }
    browser.toggleSplit()
    browser.togglePreview()
    browser.compareFolders()
    pane.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    let selection = pane.selected
    let oldRight = browser.right
    let preview = browser.preview.view
    let originalPreview = preview.convert(preview.bounds, to: nil)
    browser.toggleTerminal()
    guard let panel = browser.terminal else { throw FileIssue("No terminal") }
    try await wait("real interactive zsh starts in selected folder") { panel.currentPath == original.path }
    let pid = panel.session.pid
    try check(pid > 0, "PTY launched")
    guard let splitItem = browser.window?.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "split" }),
          let action = splitItem.action else { throw FileIssue("Missing split button") }
    @MainActor func pressSplit() throws {
        try check(splitItem.isEnabled && NSApp.sendAction(action, to: splitItem.target, from: splitItem),
                  "split toolbar button works with terminal open")
    }
    let workspace = browser.workspace
    let filesArea = browser.files
    try check(browser.right === oldRight && workspace.arrangedSubviews.count == 2 && workspace.arrangedSubviews.last === panel, "split cannot duplicate terminal")
    try check(browser.previewVisible && browser.comparing && browser.canCompare && filesArea.arrangedSubviews.count == 2, "preview and comparison stay visible with terminal")
    @MainActor func checkPreview(_ context: String) throws {
        let frame = preview.convert(preview.bounds, to: nil)
        let area = browser.split.convert(browser.split.bounds, to: nil)
        let lists = filesArea.convert(filesArea.bounds, to: nil)
        let shell = panel.convert(panel.bounds, to: nil)
        try check(preview.window === panel.window && frame.minY == area.minY && frame.maxY == area.maxY &&
                  frame.maxX == area.maxX && frame.width >= 220 && frame.minX == shell.maxX + browser.split.dividerThickness &&
                  lists.maxX == shell.maxX, "full-height preview beside files and terminal " + context)
    }
    try check(preview.convert(preview.bounds, to: nil) == originalPreview, "opening terminal preserves preview frame")
    try checkPreview("in split mode")
    try check(!selection.isEmpty && pane.selected == selection, "file selection survives opening terminal")
    try check(pane.view.window === panel.window && oldRight?.view.window === panel.window && panel.window != nil, "both file panes remain attached")
    let top = filesArea.convert(filesArea.bounds, to: nil)
    let bottom = panel.convert(panel.bounds, to: nil)
    try check(top.minY == bottom.maxY + workspace.dividerThickness && top.width == bottom.width && bottom.height >= 140 && top.height >= 170, "terminal spans both lists below divider")
    try check(browser.sidebar.view.frame.height == workspace.bounds.height, "tree spans full window")
    try firstVisible("with terminal")
    workspace.setPosition(300, ofDividerAt: 0)
    try check(filesArea.frame.height == 300 && panel.frame.height > bottom.height, "terminal divider resizes both panels")
    try checkPreview("after terminal resize")
    browser.split.setPosition(browser.split.bounds.width - 301, ofDividerAt: 1)
    try checkPreview("after preview resize")
    browser.toggleSide()
    try checkPreview("without sidebar")
    browser.toggleSide()
    browser.togglePreview()
    browser.toggleSide()
    try check(panel.frame.width == browser.split.bounds.width && filesArea.arrangedSubviews.count == 2, "terminal expands with hidden sidebar")
    browser.toggleSide()
    pane.focus()
    try check(!browser.terminalFocused && browser.window?.firstResponder === pane.table, "file list can take focus while terminal is open")
    panel.focus()
    try check(browser.terminalFocused, "terminal regains keyboard focus")
    browser.compareFolders()
    browser.togglePreview()
    try check(browser.terminalFocused, "opening preview preserves shell focus")
    try checkPreview("when preview opens second")
    let web = panel.web
    @MainActor func js(_ source: String) async throws -> Any? {
        try await web.evaluateJavaScript(source)
    }
    let metrics = try await js("""
    (() => {
        const el = document.querySelector('.xterm-rows > div');
        const screen = document.querySelector('.xterm-screen').getBoundingClientRect();
        return [getComputedStyle(el).fontFamily, getComputedStyle(el).fontSize, getComputedStyle(el).fontWeight,
                screen.width/term.cols, screen.height/term.rows].map(String);
    })()
    """) as? [String] ?? []
    print("Terminal font and cell", metrics)
    try check(metrics.first?.hasPrefix("Monaco") == true && metrics[1] == "12px" && metrics[2] == "400", "Monaco Regular 12 at native macOS scale")
    try check(metrics.count == 5 && metrics[4] == "17", "iTerm 17-point cell height")
    _ = try await js("term.input('print -r -- ', true)")
    _ = try await js("""
    (() => {
        const el = term.textarea;
        el.focus();
        el.dispatchEvent(new CompositionEvent('compositionstart', {data:'',bubbles:true}));
        el.value += '한글입력';
        el.dispatchEvent(new CompositionEvent('compositionupdate',{data:'한글입력',bubbles:true}));
        el.dispatchEvent(new CompositionEvent('compositionend',{data:'한글입력',bubbles:true}));
    })()
    """)
    try await Task.sleep(nanoseconds: 250_000_000)
    let terminalFrame = panel.frame
    try pressSplit()
    try check(browser.right == nil && filesArea.arrangedSubviews.count == 1 && browser.terminalFocused,
              "close right pane without stealing focus from shell")
    try checkPreview("with one list")
    try pressSplit()
    guard let newRight = browser.right else { throw FileIssue("Split did not open above terminal") }
    try check(filesArea.arrangedSubviews.count == 2 && newRight.view.window === panel.window && browser.terminalFocused,
              "open right pane without stealing focus from shell")
    try checkPreview("after reopening right pane")
    try check(browser.terminal === panel && panel.session.pid == pid && panel.frame == terminalFrame &&
              workspace.arrangedSubviews.count == 2 && workspace.arrangedSubviews.last === panel,
              "split changes only the file panes and preserves the live terminal")
    pane.go(folder)
    try await wait("cd preserves quoted Korean directory name") { panel.currentPath == folder.path }
    _ = try await js("term.input('완료 > result.txt\\r', true)")
    let result = folder.appendingPathComponent("result.txt")
    try await wait("Hangul composition and partial command survive split toggles and cd") {
        (try? String(contentsOf: result, encoding: .utf8)) == "한글입력완료\n"
    }
    _ = try await js("term.input('sleep 0.7; pwd > before.txt\\r', true)")
    try await wait("foreground job owns terminal") { panel.session.hasForegroundJob }
    let tree = browser.sidebar.outline
    guard let row = (0..<tree.numberOfRows).first(where: { row in
        guard let item = tree.item(atRow: row) else { return false }
        return (browser.sidebar.outlineView(tree, pasteboardWriterForItem: item) as? NSURL)?.path == files.path
    }) else { throw FileIssue("Documents missing") }
    browser.sidebar.openRow(row)
    try await wait("sidebar cd after foreground job") { panel.currentPath == files.path }
    try check(fm.fileExists(atPath: folder.appendingPathComponent("before.txt").path), "foreground command kept old directory")
    _ = try await js("term.input('print FJ-DRAG-TEST\\r', true)")
    try await Task.sleep(nanoseconds: 450_000_000)
    _ = try await js("""
    (() => {
      const b=term.buffer.active, screen=root.querySelector('.xterm-screen').getBoundingClientRect();
      let row = -1;
      for (let i=0; i<term.rows; i++) if (b.getLine(b.viewportY+i)?.translateToString(true)==='FJ-DRAG-TEST') row=i;
      if (row<0) throw new Error('missing terminal output');
      const x = screen.left + 1, y = screen.top + (row+0.5)*screen.height/term.rows;
      const down = document.elementFromPoint(x,y);
      down.dispatchEvent(new MouseEvent('mousedown',{bubbles:true,button:0,buttons:1,clientX:x,clientY:y,detail:1}));
      const end = x+12*screen.width/term.cols;
      document.dispatchEvent(new MouseEvent('mousemove',{bubbles:true,button:0,buttons:1,clientX:end,clientY:y}));
      document.dispatchEvent(new MouseEvent('mouseup',{bubbles:true,button:0,buttons:0,clientX:end,clientY:y}));
    })()
    """)
    try await wait("drag selection automatically copied to test clipboard") { panel.pasteboard.string(forType: .string) == "FJ-DRAG-TEST" }
    let image = try await panel.web.takeSnapshot(configuration: nil)
    if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/terminal.png"))
    }
    panel.session.send(Data("sleep 15\r".utf8))
    try await wait("interactive foreground process") { panel.session.hasForegroundJob }
    panel.session.send(Data([3]))
    try await wait("Ctrl-C interrupts the foreground process") { !panel.session.hasForegroundJob }
    browser.toggleTerminal()
    try await Task.sleep(nanoseconds: 300_000_000)
    try check(browser.right === newRight && filesArea.arrangedSubviews.count == 2 && filesArea.frame == workspace.bounds && panel.superview == nil, "previous split restored")
    try check(preview.convert(preview.bounds, to: nil) == originalPreview, "closing terminal preserves preview frame")
    browser.togglePreview()
    try firstVisible("after terminal")
    browser.toggleTerminal()
    try check(browser.terminal === panel && panel.session.pid == pid, "existing shell reused")
    let second = Browser(home)
    second.toggleTerminal()
    try check(browser.terminal == nil && second.terminal === panel && panel.session.pid == pid, "one session across windows")
    second.toggleTerminal()
    second.window?.close()
    browser.toggleTerminal()
    panel.session.send(Data("exit\r".utf8))
    try await wait("shell exit") { panel.session.pid == 0 }
    try check(!fm.fileExists(atPath: TerminalResources.root.appendingPathComponent("Shell/.zsh_history").path), "no shell history inside application")
    browser.toggleTerminal()
    browser.toggleSplit()
    pane.go(original)
    try await wait("return to files") { !pane.rows.isEmpty }
}
