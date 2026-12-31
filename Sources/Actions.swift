import AppKit
import NetFS

private let fileWorker = DispatchQueue(label: "kr.filejieum.file-operations", qos: .userInitiated)

extension Browser {
    func fileMenu() -> NSMenu {
        let m = NSMenu()
        if active.isNetwork {
            menuItem(m, "열기", self, #selector(openFiles), "o", icon: "arrow.up.forward.app")
            menuItem(m, "새로 고침", self, #selector(refreshNetwork), "r", icon: "arrow.clockwise")
            menuItem(m, "서버에 연결…", self, #selector(connectServer), "k", icon: "network")
            return m
        }
        let urls = active.selected
        if !urls.isEmpty {
            menuItem(m, "열기", self, #selector(openFiles), "o", icon: "arrow.up.forward.app")
            if urls.count == 1, let url = urls.first, !Entry(url).folder {
                let apps = NSWorkspace.shared.urlsForApplications(toOpen: url)
                let sub = NSMenu()
                for app in apps {
                    let name = app.deletingPathExtension().lastPathComponent
                    let item = menuItem(sub, name, self, #selector(openWith(_:)))
                    item.representedObject = app
                    let icon = NSWorkspace.shared.icon(forFile: app.path)
                    icon.size = NSSize(width: 16, height: 16)
                    item.image = icon
                }
                if !apps.isEmpty {
                    let item = NSMenuItem(title: "다음으로 열기", action: nil, keyEquivalent: "")
                    m.addItem(item)
                    item.submenu = sub
                }
            }
            menuItem(m, "미리보기", self, #selector(showQuickLook), " ", [], icon: "eye")
            if urls.count == 1 { menuItem(m, "이름 변경…", self, #selector(rename), icon: "pencil") }
            if urls.allSatisfy({ Entry($0).folder }) {
                menuItem(m, "즐겨찾기에 추가", self, #selector(favorite), icon: "star")
                if urls.count == 1 { menuItem(m, "새 탭에서 열기", self, #selector(folderTab), icon: "plus.square.on.square") }
            }
            m.addItem(.separator())
            menuItem(m, "복사", self, #selector(copyFiles), "c", icon: "doc.on.doc")
            menuItem(m, "경로 복사", self, #selector(copyPath), "c", [.command, .option])
            menuItem(m, "복제", self, #selector(duplicate), "d")
            if canCompare {
                menuItem(m, "반대쪽 창으로 복사", self, #selector(copyAcross), "c", [.command, .shift], icon: "doc.on.doc")
                menuItem(m, "반대쪽 창으로 이동", self, #selector(moveAcross), "m", [.command, .shift], icon: "arrow.left.arrow.right")
            }
            m.addItem(.separator())
            menuItem(m, "휴지통으로 이동", self, #selector(moveToTrash), "\u{8}", icon: "trash")
            m.addItem(.separator())
        }
        menuItem(m, "새로운 폴더…", self, #selector(createFolder), "n", [.command, .shift], icon: "folder.badge.plus")
        menuItem(m, "붙여넣기", self, #selector(pasteFiles), "v", icon: "doc.on.clipboard")
        menuItem(m, "여기로 이동", self, #selector(moveHere), "v", [.command, .option])
        menuItem(m, "Finder에서 보기", self, #selector(reveal), "r", [.command, .shift], icon: "folder")
        if canCompare { menuItem(m, comparing ? "비교 끄기" : "폴더 비교", self, #selector(compareFolders), icon: "arrow.left.arrow.right") }
        menuItem(m, "서버에 연결…", self, #selector(connectServer), "k", icon: "network")
        return m
    }
    @objc func folderTab() { if let url = active.selected.first { appDelegate.openWindow(url, tabOf: window) } }
    @objc func openFiles() {
        if let list = active.network { list.open(list.outline.selectedRow); return }
        for url in active.selected {
            if Entry(url).folder { active.go(url) } else { NSWorkspace.shared.open(url) }
        }
    }
    @objc func openWith(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(active.selected, withApplicationAt: app, configuration: .init()) { _, error in
            if let error { DispatchQueue.main.async { reportIssue("열 수 없습니다", error.localizedDescription) } }
        }
    }
    @objc func favorite() { Favorites.add(active.selected) }
    @objc func reveal() {
        guard !active.isNetwork else { return }
        let urls = active.selected
        if urls.isEmpty { NSWorkspace.shared.open(active.dir) }
        else { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }
    @objc func copyFiles() {
        let urls = active.selected
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
    }
    @objc func copyPath() {
        guard !active.isNetwork else { return }
        let files = active.selected
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString((files.isEmpty ? [active.dir] : files).map(\.path).joined(separator: "\n"), forType: .string)
    }
    @objc func pasteFiles() { transfer(readFiles(.general), into: active.dir, move: false) }
    @objc func moveHere() { transfer(readFiles(.general), into: active.dir, move: true) }
    @objc func copyAcross() { if let other { transfer(active.selected, into: other.dir, move: false) } }
    @objc func moveAcross() { if let other { transfer(active.selected, into: other.dir, move: true) } }
    @objc func duplicate() { transfer(active.selected, into: active.dir, move: false, duplicate: true) }
    @objc func moveToTrash() {
        let urls = active.selected
        guard !urls.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = urls.count == 1 ? "‘\(urls[0].lastPathComponent)’을(를) 휴지통으로 이동하시겠습니까?" : "\(urls.count)개 항목을 휴지통으로 이동하시겠습니까?"
        alert.addButton(withTitle: "휴지통으로 이동")
        alert.addButton(withTitle: "취소")
        if alert.runModal() == .alertFirstButtonReturn { performChanges(urls.map(Change.trashItem)) }
    }
    @objc func rename() {
        let files = active.selected
        guard files.count == 1, let file = files.first, let name = askText("이름 변경", file.lastPathComponent, "변경", omitExtension: !Entry(file).folder), name != file.lastPathComponent else { return }
        guard validName(name) else { reportIssue("사용할 수 없는 이름입니다"); return }
        performChanges([.move(file, file.deletingLastPathComponent().appendingPathComponent(name))])
    }
    @objc func createFolder() {
        guard !active.isNetwork else { return }
        let url = availableName(active.dir.appendingPathComponent("새로운 폴더", isDirectory: true))
        guard let name = askText("새로운 폴더", url.lastPathComponent, "생성") else { return }
        guard validName(name) else { reportIssue("사용할 수 없는 이름입니다"); return }
        performChanges([.create(active.dir.appendingPathComponent(name, isDirectory: true))])
    }
    @objc func undoFiles() {
        guard running == 0, let changes = undoStack.popLast() else { return }
        if changes.contains(where: { if case .trashItem = $0 { return true }; return false }) {
            let alert = NSAlert()
            alert.messageText = "생성한 항목을 휴지통으로 이동하여 실행을 취소하시겠습니까?"
            alert.informativeText = changes.prefix(5).map { $0.source.path }.joined(separator: "\n")
            alert.addButton(withTitle: "실행 취소")
            alert.addButton(withTitle: "취소")
            guard alert.runModal() == .alertFirstButtonReturn else { undoStack.append(changes); return }
        }
        performChanges(changes, record: false)
    }
    func transfer(_ urls: [URL], into dir: URL, move: Bool, duplicate: Bool = false) {
        guard dir.isFileURL, !urls.isEmpty else { return }
        var changes = [Change]()
        var reserved = Set<String>()
        var collision = false
        for src in urls {
            let dst = dir.appendingPathComponent(src.lastPathComponent)
            if move && src.path == dst.path { continue }
            let target = availableName(dst, reserved: reserved)
            if target.path != dst.path && !duplicate { collision = true }
            reserved.insert(target.path.lowercased())
            changes.append(move ? .move(src, target) : .copy(src, target))
        }
        if collision {
            let alert = NSAlert()
            alert.messageText = "같은 이름의 항목이 있습니다"
            alert.informativeText = "기존 항목을 유지하고 새로 가져오는 항목의 이름 뒤에 번호를 붙입니다."
            alert.addButton(withTitle: "둘 다 유지")
            alert.addButton(withTitle: "취소")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        performChanges(changes)
    }
    func performChanges(_ changes: [Change], record: Bool = true) {
        guard !changes.isEmpty else { return }
        running += 1
        fileWorker.async { [self] in
            var undo = [Change]()
            var results = [URL]()
            var failures = [String]()
            for change in changes {
                do {
                    if let reverse = try change.run() { undo.append(reverse) }
                    if let url = change.output { results.append(url) }
                } catch { failures.append(change.source.lastPathComponent + " – " + error.localizedDescription) }
            }
            let reverse = Array(undo.reversed()), created = results, errors = failures
            DispatchQueue.main.async { [self] in
                running -= 1
                if record && !reverse.isEmpty {
                    undoStack.append(reverse)
                    if undoStack.count > 30 { undoStack.removeFirst() }
                }
                NotificationCenter.default.post(name: .filesChanged, object: nil)
                for pane in [left, right].compactMap({ $0 }) {
                    let selected = created.filter { $0.deletingLastPathComponent().path == pane.dir.path }
                    if !selected.isEmpty { pane.load(select: selected) }
                }
                if !errors.isEmpty { reportIssue("\(errors.count)개 항목을 처리하지 못했습니다", errors.prefix(6).joined(separator: "\n")) }
            }
        }
    }
    @objc func goTo() {
        let base = active.isNetwork ? home : active.dir
        guard let text = askText("폴더로 이동", base.path, "이동", detail: "경로 또는 서버 주소를 입력하세요."), !text.isEmpty else { return }
        if text.contains("://") { mount(text); return }
        let path = NSString(string: text).expandingTildeInPath
        let url = URL(fileURLWithPath: path, relativeTo: base).standardizedFileURL
        if Entry(url).folder { active.go(url) }
        else if FileManager.default.fileExists(atPath: url.path) { active.go(url.deletingLastPathComponent(), select: [url]) }
        else { reportIssue("폴더를 찾을 수 없습니다", path) }
    }
    @objc func refreshNetwork() { active.network?.restart() }
    @objc func connectServer() {
        if terminalFocused, let terminal, NSApp.currentEvent?.type == .keyDown { terminal.clearScreen(); return }
        guard let addr = askText("서버에 연결", "smb://", "연결", detail: "예시  smb://nas.local/share\n암호는 macOS 인증 창에서 입력하세요.") else { return }
        if let url = URL(string: addr.trimmingCharacters(in: .whitespacesAndNewlines)),
           url.scheme?.lowercased() == "smb", url.user == nil, url.password == nil,
           let host = url.host, !host.isEmpty, url.path.isEmpty || url.path == "/" {
            let server = NetworkHost(name: host, host: host, port: url.port)
            if server.address != nil { active.go(Pane.networkURL, server: server); return }
        }
        mount(addr)
    }
    func mount(_ address: String, fromTree: Bool = false, completion: ((URL?) -> Void)? = nil) {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["smb","afp","nfs","https","http"].contains(scheme),
              let host = url.host, !host.isEmpty, url.password == nil else { reportIssue("서버 주소를 확인하세요", "smb://서버/공유폴더 형식으로 입력하세요. 주소에 암호를 포함하지 마세요."); completion?(nil); return }
        var request: AsyncRequestID?
        running += 1
        let status = NetFSMountURLAsync(url as CFURL, nil, nil, nil, nil, nil, &request, .main) { [weak self, weak pane = active] status, _, mounts in
            guard let self else { return }
            self.running -= 1
            self.sidebar.volumes()
            let volume = (mounts as? [String])?.first.map { URL(fileURLWithPath: $0, isDirectory: true) }
            if let volume {
                pane?.go(volume, from: fromTree ? SidebarRoot(section: .volumes, path: volume.path) : nil)
            }
            completion?(volume)
            if volume == nil && status != 0 && status != ECANCELED && status != -128 && status != EEXIST { reportIssue("서버에 연결할 수 없습니다", "\(host) · \(String(cString: strerror(status))) (\(status))") }
        }
        if status != 0 { running -= 1; completion?(nil); reportIssue("연결을 시작할 수 없습니다", String(cString: strerror(status))) }
    }
}
