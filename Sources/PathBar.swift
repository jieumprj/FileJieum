import AppKit

/// Text-only path. A narrow pane scrolls to the current directory without losing any ancestors.
final class PathBar: NSScrollView {
    private let row = NSView()
    private var urls = [URL]()
    private let fade = CAGradientLayer()
    private var lastWidth: CGFloat = 0
    var navigate: ((URL) -> Void)?
    var edit: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        borderType = .noBorder
        horizontalScrollElasticity = .none
        verticalScrollElasticity = .none
        wantsLayer = true
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        documentView = row
        setAccessibilityLabel("전체 경로")
    }
    required init?(coder: NSCoder) { fatalError() }

    private static let diskName = FileManager.default.displayName(atPath: "/")

    func show(_ url: URL) {
        let parts = url.standardizedFileURL.pathComponents
        let mounted = parts.count >= 3 && parts[1] == "Volumes"
        var component = URL(fileURLWithPath: "/", isDirectory: true)
        urls = []
        for (index, part) in parts.enumerated() {
            if index > 0 { component.appendPathComponent(part, isDirectory: true) }
            if !mounted || index >= 2 { urls.append(component) }
        }

        toolTip = url.path
        row.subviews.forEach { $0.removeFromSuperview() }
        var x: CGFloat = 9
        for (index, destination) in urls.enumerated() {
            if index != 0 {
                let separator = label("›", .systemFont(ofSize: 19, weight: .light), .secondaryLabelColor)
                separator.alignment = .center
                separator.frame = NSRect(x: x, y: 3, width: 11, height: 25)
                separator.setAccessibilityElement(false)
                row.addSubview(separator)
                x += 11
            }
            let title = destination.path == "/" ? Self.diskName : destination.lastPathComponent
            let button = NSButton(title: title, target: self, action: #selector(choose(_:)))
            button.isBordered = false
            button.font = .systemFont(ofSize: 14, weight: .medium)
            button.tag = index
            button.toolTip = destination.path
            button.setAccessibilityLabel(title)
            button.sizeToFit()
            button.frame = NSRect(x: x, y: 0, width: ceil(button.frame.width) + 8, height: 32)
            row.addSubview(button)
            x = button.frame.maxX
        }
        row.setFrameSize(NSSize(width: x + 10, height: 32))
        lastWidth = 0
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = contentView.bounds.width
        guard width > 0, lastWidth != width else { return }
        lastWidth = width
        contentView.scroll(to: NSPoint(x: max(0, row.frame.width - width), y: 0))
        updateFade()
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        updateFade()
    }

    private func updateFade() {
        guard let layer, bounds.width > 0 else { return }
        let visible = contentView.bounds
        guard row.frame.width > visible.width else { layer.mask = nil; return }
        let clear = NSColor.clear.cgColor, solid = NSColor.black.cgColor
        let edge = NSNumber(value: min(0.2, 25 / Double(bounds.width)))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.locations = [0, edge, NSNumber(value: 1 - edge.doubleValue), 1]
        fade.colors = [visible.minX > 0 ? clear : solid, solid, solid, visible.maxX < row.frame.width ? clear : solid]
        layer.mask = fade
        CATransaction.commit()
    }

    override func scrollWheel(with event: NSEvent) {
        let limit = row.frame.width - contentView.bounds.width
        guard limit > 0 else { super.scrollWheel(with: event); return }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let amount = (abs(dx) > abs(dy) ? dx : dy) * (event.hasPreciseScrollingDeltas ? 1 : 24)
        let x = min(limit, max(0, contentView.bounds.minX - amount))
        contentView.scroll(to: NSPoint(x: x, y: 0))
    }

    @objc private func choose(_ sender: NSButton) {
        if sender.tag == urls.count - 1 { edit?() }
        else { navigate?(urls[sender.tag]) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menuItem(menu, "경로 복사", self, #selector(copyDirectory))
        menuItem(menu, "폴더로 이동…", self, #selector(editDirectory))
        return menu
    }

    @objc private func editDirectory() { edit?() }
    @objc private func copyDirectory() {
        guard let url = urls.last else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }
}
