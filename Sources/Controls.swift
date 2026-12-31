import AppKit

func symbol(_ name: String, _ size: CGFloat = 15, _ weight: NSFont.Weight = .regular) -> NSImage {
    let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)!
    return image.withSymbolConfiguration(.init(pointSize: size, weight: weight)) ?? image
}
func label(_ text: String, _ font: NSFont = .systemFont(ofSize: 13), _ color: NSColor = .labelColor) -> NSTextField {
    let view = NSTextField(labelWithString: text)
    view.font = font
    view.textColor = color
    view.lineBreakMode = .byTruncatingTail
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return view
}
func button(_ icon: String, _ tip: String, _ target: AnyObject, _ action: Selector) -> NSButton {
    let b = NSButton(image: symbol(icon), target: target, action: action)
    b.isBordered = false
    b.toolTip = tip
    b.setAccessibilityLabel(tip)
    b.contentTintColor = .secondaryLabelColor
    b.bezelStyle = .inline
    b.widthAnchor.constraint(equalToConstant: 26).isActive = true
    return b
}
@discardableResult
func menuItem(_ menu: NSMenu, _ title: String, _ target: AnyObject?, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, icon: String? = nil) -> NSMenuItem {
    let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
    item.keyEquivalentModifierMask = mods
    item.target = target
    if let icon { item.image = symbol(icon, 14) }
    return item
}
extension NSView {
    func fill(_ child: NSView, inset: CGFloat = 0) {
        addSubview(child)
        child.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: topAnchor, constant: inset), child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset), child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset)
        ])
    }
}
func readFiles(_ board: NSPasteboard) -> [URL] {
    board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
}
func dragMode(_ info: NSDraggingInfo, into dir: URL) -> NSDragOperation {
    let mask = info.draggingSourceOperationMask
    let preferCopy = NSEvent.modifierFlags.contains(.option) || !mask.contains(.move)
    if preferCopy { return mask.contains(.copy) ? .copy : [] }
    if mask.contains(.copy), let src = readFiles(info.draggingPasteboard).first,
       let destVolume = try? dir.resourceValues(forKeys: [.volumeURLKey]).volume,
       let srcVolume = try? src.resourceValues(forKeys: [.volumeURLKey]).volume, destVolume != srcVolume { return .copy }
    return .move
}
func reportIssue(_ text: String, _ detail: String = "") {
    let alert = NSAlert()
    alert.messageText = text
    alert.informativeText = detail
    alert.addButton(withTitle: "확인")
    alert.runModal()
}
func askText(_ title: String, _ initial: String, _ ok: String, detail: String = "", omitExtension: Bool = false) -> String? {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    let field = NSTextField(string: initial)
    field.frame = NSRect(x: 0, y: 0, width: 340, height: 26)
    alert.accessoryView = field
    alert.addButton(withTitle: ok)
    alert.addButton(withTitle: "취소")
    alert.window.initialFirstResponder = field
    DispatchQueue.main.async {
        let part = omitExtension ? (initial as NSString).deletingPathExtension : initial
        field.currentEditor()?.selectedRange = NSRange(location: 0, length: part.utf16.count)
    }
    return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
}

final class FileCell: NSTableCellView {
    let title = label("")
    let icon = NSImageView()
    let badge = NSImageView()
    init(withIcon: Bool, indent: CGFloat = 0, iconSize: CGFloat = 19) {
        super.init(frame: .zero)
        let stack = NSStackView(views: withIcon ? [icon, title, badge] : [title])
        stack.spacing = 7
        stack.edgeInsets.left = indent
        if withIcon {
            icon.widthAnchor.constraint(equalToConstant: iconSize).isActive = true
            icon.heightAnchor.constraint(equalToConstant: iconSize).isActive = true
            icon.imageScaling = .scaleProportionallyUpOrDown
            badge.widthAnchor.constraint(equalToConstant: 15).isActive = true
        }
        fill(stack)
        textField = title
        if withIcon { imageView = icon }
    }
    required init?(coder: NSCoder) { fatalError() }
}
