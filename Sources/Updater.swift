import AppKit

@MainActor
final class Updater: NSObject {
    private var task: Task<Void, Never>?
    private var manual = false
    private var pending: PreparedUpdate?
    private var restart = false
    private var enabled: Bool { !defaults.bool(forKey: "disableAutomaticUpdates") }
    private weak var checkItem: NSMenuItem?

    func addMenu(to menu: NSMenu) {
        let item = NSMenuItem(title: "업데이트 확인…", action: #selector(checkNow), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        checkItem = item
        let toggle = NSMenuItem(title: "시작 시 자동 업데이트", action: #selector(toggleAutomatic(_:)), keyEquivalent: "")
        toggle.target = self
        toggle.state = enabled ? .on : .off
        menu.addItem(toggle)
    }

    @objc private func toggleAutomatic(_ item: NSMenuItem) {
        defaults.set(enabled, forKey: "disableAutomaticUpdates")
        item.state = enabled ? .on : .off
        if enabled { onLaunch() }
        else {
            task?.cancel()
            pending = nil
            checkItem?.title = "업데이트 확인…"
        }
    }

    func onLaunch() {
        if enabled { start() }
    }

    @objc private func checkNow() {
        if pending != nil { offerRestart(); return }
        manual = true
        start()
    }

    private func start() {
        guard task == nil, pending == nil else { return }
        checkItem?.title = "업데이트 확인 중…"
        task = Task {
            defer {
                task = nil
                manual = false
                checkItem?.title = pending == nil ? "업데이트 확인…" : "업데이트 설치 및 재시작…"
            }
            var found = false
            do {
                guard let info = Bundle.main.infoDictionary,
                      let version = info["CFBundleShortVersionString"] as? String,
                      let build = info["CFBundleVersion"] as? String,
                      let key = info["FileJieumUpdateKey"] as? String, let publicKey = Data(base64Encoded: key)
                else { throw UpdateFailure.invalid }
                let feed = try await Self.latest(publicKey)
                try Task.checkCancellation()
                guard try feed.isNewer(than: version, build: build) else {
                    if manual { notify("최신 버전입니다.", "현재 FileJieum \(version)을 사용 중입니다.") }
                    return
                }
                found = true
                checkItem?.title = "FileJieum \(feed.version) 다운로드 중…"
                let prepared = try await Self.prepare(feed, publicKey: publicKey, target: Bundle.main.bundleURL)
                try Task.checkCancellation()
                pending = prepared
                offerRestart()
            } catch {
                if !Task.isCancelled && (manual || found) {
                    notify("업데이트를 완료하지 못했습니다.", error.localizedDescription, fallback: true)
                }
            }
        }
    }

    nonisolated static func latest(_ key: Data) async throws -> UpdateManifest {
        let request = URLRequest(url: UpdateManifest.latest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https",
              data.count <= 8192 else { throw UpdateFailure.connection }
        let feed = try JSONDecoder().decode(UpdateManifest.self, from: data)
        try feed.verify(publicKey: key)
        return feed
    }

    nonisolated static func prepare(_ feed: UpdateManifest, publicKey: Data, target: URL) async throws -> PreparedUpdate {
        try feed.verify(publicKey: publicKey)
        let (dmg, response) = try await URLSession.shared.download(for: URLRequest(url: feed.download, timeoutInterval: 60))
        defer { try? FileManager.default.removeItem(at: dmg) }
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https"
        else { throw UpdateFailure.connection }
        return try PreparedUpdate(manifest: feed, publicKey: publicKey, dmg: dmg, target: target)
    }

    private func notify(_ title: String, _ text: String, fallback: Bool = false) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "확인")
        if fallback { alert.addButton(withTitle: "GitHub에서 보기") }
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(UpdateManifest.releases) }
    }

    private func offerRestart() {
        guard let version = pending?.manifest.version else { return }
        let alert = NSAlert()
        alert.messageText = "FileJieum \(version) 설치 준비가 끝났습니다."
        alert.informativeText = "앱을 종료할 때 자동으로 설치합니다. 지금 재시작하면 열린 창과 터미널 세션이 닫힙니다."
        alert.addButton(withTitle: "종료할 때 설치")
        alert.addButton(withTitle: "지금 재시작")
        if alert.runModal() == .alertSecondButtonReturn {
            restart = true
            NSApp.terminate(nil)
            restart = false // termination was cancelled
        }
    }

    func finishOnQuit() {
        task?.cancel()
        guard let update = pending else { return }
        pending = nil
        do { try update.install(restart: restart) }
        catch { notify("업데이트를 설치하지 못했습니다.", error.localizedDescription, fallback: true) }
    }
}
