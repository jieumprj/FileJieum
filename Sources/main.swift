import AppKit

extension Browser: NSMenuItemValidation {
    // Keep file shortcuts from acting on a visible selection while typing in zsh.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard terminalFocused, menuItem.target == nil else { return true }
        switch menuItem.action {
        case #selector(copy(_:)), #selector(paste(_:)), #selector(undo(_:)), #selector(openFiles),
             #selector(duplicate), #selector(moveToTrash), #selector(copyPath), #selector(moveHere),
             #selector(copyAcross), #selector(moveAcross): return false
        default: return true
        }
    }
    @objc func copy(_ sender: Any?) { copyFiles() }
    @objc func paste(_ sender: Any?) { pasteFiles() }
    @objc func undo(_ sender: Any?) { undoFiles() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var windows = [Browser]()
    @MainActor private lazy var updater = Updater()
    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenu()
        #if TESTING
        runTests()
        #else
        if windows.isEmpty { openWindow(home) }
        NSApp.activate(ignoringOtherApps: true)
        updater.onLaunch()
        #endif
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openWindow(home) }
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if windows.contains(where: { $0.running > 0 }) { reportIssue("파일 작업이 끝난 뒤 종료하세요."); return .terminateCancel }
        if TerminalPanel.existing?.session.hasForegroundJob == true {
            let alert = NSAlert()
            alert.messageText = "터미널에서 실행 중인 작업이 있습니다."
            alert.informativeText = "FileJieum을 종료하면 작업이 중단될 수 있습니다."
            alert.addButton(withTitle: "취소")
            alert.addButton(withTitle: "종료")
            if alert.runModal() != .alertSecondButtonReturn { return .terminateCancel }
        }
        TerminalPanel.existing?.session.stop()
        updater.finishOnQuit()
        return .terminateNow
    }
    func openWindow(_ url: URL, tabOf parent: NSWindow? = nil, server: NetworkHost? = nil) {
        let browser = Browser(url, server: server)
        windows.append(browser)
        guard let win = browser.window else { return }
        if let parent { parent.addTabbedWindow(win, ordered: .above) }
        else if let last = windows.dropLast().last?.window {
            win.setFrame(last.frame.offsetBy(dx: 20, dy: -20), display: false)
        }
        win.makeKeyAndOrderFront(nil)
        browser.left.focus()
    }
    func remove(_ browser: Browser) { windows.removeAll(where: { $0 === browser }) }
    @objc func newWindow() { openWindow(home) }
    @objc func newTab() {
        if let current = NSApp.mainWindow?.windowController as? Browser { openWindow(current.active.dir, tabOf: current.window, server: current.active.network?.server) }
        else { newWindow() }
    }
    @MainActor func makeMenu() {
        let menu = NSMenu()
        func group(_ name: String) -> NSMenu {
            let sub = NSMenu(title: name)
            let item = NSMenuItem()
            item.submenu = sub
            menu.addItem(item)
            return sub
        }
        let app = group("FileJieum")
        menuItem(app, "FileJieum 정보", NSApp, #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        updater.addMenu(to: app)
        app.addItem(.separator())
        menuItem(app, "FileJieum 가리기", NSApp, #selector(NSApplication.hide(_:)), "h")
        menuItem(app, "기타 가리기", NSApp, #selector(NSApplication.hideOtherApplications(_:)), "h", [.option,.command])
        menuItem(app, "모두 보기", NSApp, #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        menuItem(app, "FileJieum 종료", NSApp, #selector(NSApplication.terminate(_:)), "q")
        let file = group("파일")
        menuItem(file, "새로운 윈도우", self, #selector(newWindow), "n")
        menuItem(file, "새로운 탭", self, #selector(newTab), "t")
        menuItem(file, "새로운 폴더…", nil, #selector(Browser.createFolder), "n", [.shift,.command])
        menuItem(file, "닫기", nil, #selector(NSWindow.performClose(_:)), "w")
        file.addItem(.separator())
        menuItem(file, "열기", nil, #selector(Browser.openFiles), "o")
        menuItem(file, "선택 항목 열기", nil, #selector(Browser.openFiles), "\u{f701}")
        menuItem(file, "이름 변경…", nil, #selector(Browser.rename))
        menuItem(file, "복제", nil, #selector(Browser.duplicate), "d")
        menuItem(file, "즐겨찾기에 추가", nil, #selector(Browser.favorite), "t", [.control,.command])
        menuItem(file, "Finder에서 보기", nil, #selector(Browser.reveal), "r", [.shift,.command])
        menuItem(file, "휴지통으로 이동", nil, #selector(Browser.moveToTrash), "\u{8}")
        let edit = group("편집")
        menuItem(edit, "실행 취소", nil, #selector(Browser.undo(_:)), "z")
        edit.addItem(.separator())
        menuItem(edit, "오려두기", nil, #selector(NSText.cut(_:)), "x")
        menuItem(edit, "복사", nil, #selector(NSText.copy(_:)), "c")
        menuItem(edit, "경로 복사", nil, #selector(Browser.copyPath), "c", [.command,.option])
        menuItem(edit, "붙여넣기", nil, #selector(NSText.paste(_:)), "v")
        menuItem(edit, "여기로 이동", nil, #selector(Browser.moveHere), "v", [.command,.option])
        menuItem(edit, "모두 선택", nil, #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        menuItem(edit, "반대쪽 창으로 복사", nil, #selector(Browser.copyAcross), "c", [.command,.shift])
        menuItem(edit, "반대쪽 창으로 이동", nil, #selector(Browser.moveAcross), "m", [.command,.shift])
        menuItem(edit, "현재 폴더 검색", nil, #selector(Browser.searchFiles), "f")
        let view = group("보기")
        menuItem(view, "아이콘", nil, #selector(Browser.iconMode), "1")
        menuItem(view, "목록", nil, #selector(Browser.listMode), "2")
        menuItem(view, "새로 고침", nil, #selector(Browser.filesChanged), "r")
        menuItem(view, "숨김 파일 표시 전환", nil, #selector(Browser.toggleHidden), ".", [.command,.shift])
        view.addItem(.separator())
        menuItem(view, "사이드바 전환", nil, #selector(Browser.toggleSide), "s", [.control,.command])
        menuItem(view, "미리보기 전환", nil, #selector(Browser.togglePreview), "p", [.command,.shift])
        menuItem(view, "터미널 전환", nil, #selector(Browser.toggleTerminal), "`", [.control])
        menuItem(view, "화면 분할 전환", nil, #selector(Browser.toggleSplit), "\\")
        menuItem(view, "폴더 비교 전환", nil, #selector(Browser.compareFolders), "b", [.command,.shift])
        menuItem(view, "전체 화면 전환", nil, #selector(NSWindow.toggleFullScreen(_:)), "f", [.command,.control])
        let go = group("이동")
        menuItem(go, "뒤로", nil, #selector(Browser.previous), "[")
        menuItem(go, "앞으로", nil, #selector(Browser.next), "]")
        menuItem(go, "상위 폴더", nil, #selector(Browser.up), "\u{f700}")
        menuItem(go, "홈", nil, #selector(Browser.goHome), "h", [.shift,.command])
        menuItem(go, "다운로드", nil, #selector(Browser.downloads), "l", [.option,.command])
        menuItem(go, "폴더로 이동…", nil, #selector(Browser.goTo), "g", [.shift,.command])
        menuItem(go, "네트워크", nil, #selector(Browser.showNetwork), "k", [.shift,.command])
        menuItem(go, "서버에 연결…", nil, #selector(Browser.connectServer), "k")
        let window = group("윈도우")
        menuItem(window, "최소화", nil, #selector(NSWindow.performMiniaturize(_:)), "m")
        menuItem(window, "확대/축소", nil, #selector(NSWindow.performZoom(_:)))
        menuItem(window, "이전 탭 보기", nil, #selector(NSWindow.selectPreviousTab(_:)), "[", [.shift,.command])
        menuItem(window, "다음 탭 보기", nil, #selector(NSWindow.selectNextTab(_:)), "]", [.shift,.command])
        NSApp.windowsMenu = window
        NSApp.mainMenu = menu
    }
}
TerminalSession.enterShellIfRequested()
let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.regular)
application.run()
