import AppKit
import WebKit

/// A single, local-only terminal view moves between windows without cloning the PTY.
final class TerminalPanel: NSView, WKScriptMessageHandler, WKNavigationDelegate {
    static weak var existing: TerminalPanel?
    static let shared = TerminalPanel(frame: .zero)
    weak var owner: Browser?
    let session = TerminalSession()
    let web: WKWebView
    private let path = label("", .systemFont(ofSize: 13, weight: .medium))
    private let state = label("zsh", .monospacedSystemFont(ofSize: 11, weight: .medium), .secondaryLabelColor)
    private let restart = NSButton(title: "다시 시작", target: nil, action: nil)
    private var folder = home
    private var ready = false
    private var columns = 80, rows = 24
    private var queued = 0
    private var copied: DispatchWorkItem?
    private(set) var currentPath: String?
    #if TESTING
    let pasteboard = NSPasteboard.withUniqueName()
    #else
    private let pasteboard = NSPasteboard.general
    #endif

    private override init(frame frameRect: NSRect) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = WKWebView(frame: .zero, configuration: config)
        super.init(frame: frameRect)
        let icon = NSImageView(image: symbol("terminal", 14))
        icon.contentTintColor = .secondaryLabelColor
        let hide = button("xmark", "터미널 숨기기", self, #selector(hidePanel))
        let clear = button("eraser", "화면 지우기 (⌘K)", self, #selector(clearScreen))
        restart.target = self
        restart.action = #selector(start)
        restart.controlSize = .small
        restart.bezelStyle = .rounded
        restart.isHidden = true
        path.lineBreakMode = .byTruncatingMiddle
        let header = NSStackView(views: [icon, state, path, NSView(), restart, clear, hide])
        header.spacing = 8
        header.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 8)
        for view in [header, web] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 34),
            web.topAnchor.constraint(equalTo: header.bottomAnchor),
            web.bottomAnchor.constraint(equalTo: bottomAnchor),
            web.leadingAnchor.constraint(equalTo: leadingAnchor),
            web.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        web.underPageBackgroundColor = NSColor(calibratedRed: 0.086, green: 0.094, blue: 0.11, alpha: 1)
        web.navigationDelegate = self
        web.configuration.userContentController.add(self, name: "shell")
        session.output = { [weak self] bytes in self?.render(bytes) }
        session.directoryChanged = { [weak self] value in
            guard let self else { return }
            self.currentPath = value
            self.path.stringValue = value.precomposedStringWithCanonicalMapping
            self.path.toolTip = value
        }
        session.ended = { [weak self] in
            guard let self else { return }
            self.restart.isHidden = false
            self.state.stringValue = "종료됨"
            self.render(Data("\r\n[셸이 종료되었습니다]\r\n".utf8))
        }
        Self.existing = self
        loadPage()
    }
    required init?(coder: NSCoder) { fatalError() }
    private var page: URL { TerminalResources.root.appendingPathComponent("Terminal/index.html") }
    private func loadPage() {
        ready = false
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let allow = action.targetFrame?.isMainFrame == true && action.request.url?.standardizedFileURL == page.standardizedFileURL
        decisionHandler(allow ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        queued = 0
        session.pauseOutput(true)
        loadPage()
    }
    func show(in folder: URL) {
        self.folder = folder.isFileURL ? folder : home
        if ready {
            if session.pid == 0 { start() }
            else { follow(self.folder) }
        }
        focus()
    }
    func follow(_ directory: URL) {
        guard directory.isFileURL else { return }
        folder = directory
        if ready && session.pid > 0 {
            session.changeDirectory(directory)
        }
    }
    func focus() {
        guard let window else { return }
        window.makeFirstResponder(web)
        if ready { web.evaluateJavaScript("inputFocus()") }
    }
    @objc private func hidePanel() { owner?.toggleTerminal() }
    @objc func clearScreen() {
        web.evaluateJavaScript("term.clear()")
        focus()
    }
    @objc private func start() {
        guard ready, session.pid == 0 else { return }
        do {
            try session.start(in: folder, columns: columns, rows: rows)
            state.stringValue = "zsh"
            path.stringValue = folder.path
            restart.isHidden = true
            focus()
        } catch {
            state.stringValue = "시작 실패"
            restart.isHidden = false
            render(Data(("셸을 열 수 없습니다. " + error.localizedDescription + "\r\n").utf8))
        }
    }
    private func render(_ bytes: Data) {
        guard ready else { return }
        queued += bytes.count
        if queued > 256 * 1024 { session.pauseOutput(true) }
        // Base64 carries arbitrary PTY bytes without treating output as HTML or script.
        web.callAsyncJavaScript("renderBytes(chunk)", arguments: ["chunk": bytes.base64EncodedString()], in: nil, in: .page) { [weak self] result in
            if case .failure = result { self?.acknowledge(bytes.count) }
        }
    }
    private func acknowledge(_ count: Int) {
        queued = max(0, queued - count)
        if queued < 65536 { session.pauseOutput(false) }
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === web, message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        let data = body["data"]
        switch kind {
        case "ready", "size":
            guard let size = data as? [Int], size.count == 2 else { return }
            columns = size[0]
            rows = size[1]
            if kind == "ready" {
                ready = true
                if session.pid == 0 && owner != nil { start() }
                session.pauseOutput(false)
                focus()
            }
            session.resize(columns: columns, rows: rows)
        case "input":
            if let text = data as? String { session.send(Data(text.utf8)) }
        case "binary":
            if let text = data as? String, let bytes = Data(base64Encoded: text) { session.send(bytes) }
        case "written":
            if let n = data as? Int { acknowledge(n) }
        case "copy":
            guard owner != nil, let selection = data as? String, !selection.isEmpty else { return }
            pasteboard.clearContents()
            pasteboard.setString(selection, forType: .string)
            copied?.cancel()
            state.stringValue = "복사됨"
            let reset = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.state.stringValue = self.session.pid == 0 ? "종료됨" : "zsh"
            }
            copied = reset
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: reset)
        default: break
        }
    }
}
