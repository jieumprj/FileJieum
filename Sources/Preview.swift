import AppKit
import AVKit
import PDFKit
import Quartz
import UniformTypeIdentifiers
import ImageIO

enum Markdown {
    // Keep markdown local. AppKit draws the document without loading remote images or HTML.
    static func render(_ source: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var fence: String?
        for raw in source.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if let delimiter = fence, trimmed.hasPrefix(delimiter) { fence = nil; continue }
            if fence == nil && (trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")) { fence = String(trimmed.prefix(3)); continue }
            var line = raw
            var size: CGFloat = 14
            var bold = false
            var color = NSColor.labelColor
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 5
            style.lineSpacing = 3
            var code = fence != nil
            if !code {
                let h = trimmed.prefix(while: { $0 == "#" }).count
                if h > 0, h <= 6, trimmed.dropFirst(h).first == " " {
                    size = CGFloat([27, 22, 19, 17, 16, 15][h - 1])
                    line = String(trimmed.dropFirst(h + 1))
                    bold = true
                    style.paragraphSpacingBefore = 9
                } else if trimmed.hasPrefix(">") {
                    line = "▎ " + trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                    color = .secondaryLabelColor
                    style.headIndent = 16
                } else if ["- ", "* ", "+ "].contains(String(trimmed.prefix(2))) {
                    let indent = CGFloat(raw.prefix(while: { $0 == " " }).count) * 6
                    style.firstLineHeadIndent = indent
                    style.headIndent = indent + 18
                    line = "•  " + trimmed.dropFirst(2)
                    for (prefix, mark) in [("[ ] ", "☐ "), ("[x] ", "☑ "), ("[X] ", "☑ ")] where trimmed.dropFirst(2).hasPrefix(prefix) {
                        line = mark + trimmed.dropFirst(6)
                    }
                } else if ["---", "***", "___"].contains(trimmed) {
                    line = "────────────────"
                    color = .separatorColor
                } else if trimmed.hasPrefix("|") {
                    code = true
                }
            }
            let font = code ? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular) : NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
            let piece = NSMutableAttributedString(string: line)
            if !code, let parsed = try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)) {
                piece.setAttributedString(NSAttributedString(parsed))
            }
            let range = NSRange(location: 0, length: piece.length)
            piece.addAttributes([.font: font, .foregroundColor: color, .paragraphStyle: style], range: range)
            if code { piece.addAttribute(.backgroundColor, value: NSColor.quaternaryLabelColor, range: range) }
            piece.enumerateAttribute(.inlinePresentationIntent, in: range) { value, r, _ in
                guard let number = value as? NSNumber else { return }
                let intent = InlinePresentationIntent(rawValue: number.uintValue)
                var face = font
                if intent.contains(.stronglyEmphasized) { face = .boldSystemFont(ofSize: size) }
                if intent.contains(.emphasized) { face = NSFontManager.shared.convert(face, toHaveTrait: .italicFontMask) }
                if intent.contains(.code) {
                    face = .monospacedSystemFont(ofSize: size - 1, weight: .regular)
                    piece.addAttribute(.backgroundColor, value: NSColor.quaternaryLabelColor, range: r)
                }
                if intent.contains(.strikethrough) { piece.addAttribute(.strikethroughStyle, value: 1, range: r) }
                piece.addAttribute(.font, value: face, range: r)
            }
            piece.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: style]))
            result.append(piece)
        }
        return result
    }
}

final class Preview: NSObject, NSTextViewDelegate {
    let view = NSView()
    private let host = NSView()
    private let title = label("미리보기", .systemFont(ofSize: 13, weight: .semibold))
    private let subtitle = label("", .systemFont(ofSize: 11), .secondaryLabelColor)
    private var player: AVPlayer?
    private var quick: QLPreviewView?
    private var generation = 0
    private var current: URL?
    private var date: Date?
    private var size: Int64?
    private var work: DispatchWorkItem?
    override init() {
        super.init()
        let head = NSStackView(views: [title, subtitle])
        head.orientation = .vertical
        head.alignment = .leading
        head.spacing = 4
        title.lineBreakMode = .byTruncatingMiddle
        for v in [head, host] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: view.topAnchor, constant: 13), head.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            head.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            host.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 12), host.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.leadingAnchor.constraint(equalTo: view.leadingAnchor), host.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        empty("파일을 선택하면 여기에 표시됩니다")
    }
    func stop() {
        generation += 1
        work?.cancel()
        player?.pause()
        player = nil
        quick?.close()
        quick = nil
        host.subviews.forEach { $0.removeFromSuperview() }
        current = nil
    }
    private func empty(_ text: String) {
        let icon = NSImageView(image: symbol("doc.text.magnifyingglass", 36, .light))
        icon.contentTintColor = .tertiaryLabelColor
        let caption = label(text, .systemFont(ofSize: 12), .secondaryLabelColor)
        let stack = NSStackView(views: [icon, caption])
        stack.orientation = .vertical
        stack.spacing = 13
        stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: host.centerXAnchor), stack.centerYAnchor.constraint(equalTo: host.centerYAnchor, constant: -25), stack.widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor, constant: -10)])
    }
    func show(_ files: [URL]) {
        let entry = files.count == 1 ? files.first.map(Entry.init) : nil
        if let entry, entry.url == current, entry.date == date, entry.size == size { return }
        stop()
        guard let file = entry else {
            title.stringValue = "미리보기"
            subtitle.stringValue = ""
            empty(files.isEmpty ? "파일을 선택하면 여기에 표시됩니다" : "\(files.count)개 항목 선택")
            return
        }
        current = file.url
        date = file.date
        size = file.size
        title.stringValue = file.name
        title.toolTip = file.url.path
        subtitle.stringValue = ([file.kind] + [file.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }].compactMap { $0 }).joined(separator: "  ·  ")
        let token = generation
        let item = DispatchWorkItem { [weak self] in
            guard let self, token == self.generation else { return }
            self.display(file, token: token)
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: item)
    }
    private func display(_ entry: Entry, token: Int) {
        let url = entry.url
        let ext = url.pathExtension.lowercased()
        let type = UTType(filenameExtension: ext) ?? .data
        if entry.folder {
            let image = NSImageView(image: NSWorkspace.shared.icon(forFile: url.path))
            image.imageScaling = .scaleProportionallyUpOrDown
            host.fill(image, inset: 40)
        } else if type.conforms(to: .movie) || type.conforms(to: .audio) {
            let v = AVPlayerView()
            let av = AVPlayer(url: url)
            player = av
            v.player = av
            v.controlsStyle = .floating
            v.showsFullScreenToggleButton = true
            host.fill(v)
        } else if type.conforms(to: .pdf) {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let pdf = PDFDocument(url: url)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    guard let pdf else { self.empty("PDF를 열 수 없습니다"); return }
                    let v = PDFView()
                    self.host.fill(v)
                    v.document = pdf
                    v.autoScales = true
                    v.displayMode = .singlePageContinuous
                    v.displaysPageBreaks = true
                }
            }
        } else if type.conforms(to: .image) {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 4096]
                let cg = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    guard let cg else { self.systemPreview(url); return }
                    let image = NSImageView(image: NSImage(cgImage: cg, size: .zero))
                    image.imageScaling = .scaleProportionallyUpOrDown
                    self.host.fill(image, inset: 12)
                }
            }
        } else if ["md", "markdown", "mdown", "txt", "log", "json", "csv"].contains(ext) || type.conforms(to: .text) {
            let markdown = ["md", "markdown", "mdown"].contains(ext)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let handle = try? FileHandle(forReadingFrom: url) else {
                    DispatchQueue.main.async { [weak self] in if self?.generation == token { self?.empty("파일을 읽을 수 없습니다") } }
                    return
                }
                defer { try? handle.close() }
                let bytes = (try? handle.read(upToCount: 1024 * 1024)) ?? Data()
                var text = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
                if (entry.size ?? 0) > bytes.count { text += "\n\n… 앞부분 1 MB만 표시합니다." }
                let rich = markdown ? Markdown.render(text) : NSAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.labelColor])
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    let scroll = NSTextView.scrollableTextView()
                    guard let editor = scroll.documentView as? NSTextView else { return }
                    editor.delegate = self
                    editor.isEditable = false
                    editor.isSelectable = true
                    editor.textContainerInset = NSSize(width: 13, height: 12)
                    editor.textStorage?.setAttributedString(rich)
                    self.host.fill(scroll)
                }
            }
        } else { systemPreview(url) }
    }
    private func systemPreview(_ url: URL) {
        guard let ql = QLPreviewView(frame: host.bounds, style: .normal) else { empty("미리보기를 지원하지 않는 파일입니다"); return }
        quick = ql
        host.fill(ql)
        ql.previewItem = url as NSURL
    }
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let url = link as? URL, ["https", "http"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
        return true
    }
}

final class PreviewWindow: NSWindow {
    let preview = Preview()
    override func keyDown(with event: NSEvent) {
        if [49, 53].contains(event.keyCode) { close() } else { super.keyDown(with: event) }
    }
    override func close() { preview.stop(); super.close() }
}
