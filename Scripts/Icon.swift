import AppKit

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255)/255, green: CGFloat((hex >> 8) & 255)/255, blue: CGFloat(hex & 255)/255, alpha: 1)
}
func shape(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}
func paint(_ path: NSBezierPath, _ top: Int, _ bottom: Int) {
    NSGradient(starting: color(bottom), ending: color(top))!.draw(in: path, angle: 90)
}
func drawIcon() {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
    shadow.shadowOffset = NSSize(width: 0, height: -14)
    shadow.shadowBlurRadius = 26
    shadow.set()
    let plate = shape(100, 100, 824, 824, 190)
    color(0x1641BC).setFill()
    plate.fill()
    NSGraphicsContext.restoreGraphicsState()
    paint(plate, 0x44C7FC, 0x1451DB)
    NSColor.white.withAlphaComponent(0.42).setStroke()
    plate.lineWidth = 5
    plate.stroke()
    let folder = NSBezierPath()
    folder.move(to: NSPoint(x: 197, y: 456))
    folder.line(to: NSPoint(x: 197, y: 679))
    folder.curve(to: NSPoint(x: 260, y: 742), controlPoint1: NSPoint(x: 197,y: 719), controlPoint2: NSPoint(x: 223,y: 742))
    folder.line(to: NSPoint(x: 391, y: 742))
    folder.curve(to: NSPoint(x: 542, y: 671), controlPoint1: NSPoint(x: 454,y: 742), controlPoint2: NSPoint(x: 469,y: 671))
    folder.line(to: NSPoint(x: 764, y: 671))
    folder.curve(to: NSPoint(x: 827, y: 608), controlPoint1: NSPoint(x: 802,y: 671), controlPoint2: NSPoint(x: 827,y: 646))
    folder.line(to: NSPoint(x: 827, y: 456))
    folder.close()
    paint(folder, 0xBAF5FF, 0x1E67D9)
    paint(shape(226, 453, 572, 182, 45), 0xFFFFFF, 0x85E6FF)
    NSGraphicsContext.saveGraphicsState()
    shadow.shadowColor = color(0x052BA1).withAlphaComponent(0.38)
    shadow.shadowBlurRadius = 28
    shadow.set()
    let front = shape(185, 267, 654, 332, 67)
    NSColor.white.setFill()
    front.fill()
    NSGraphicsContext.restoreGraphicsState()
    paint(front, 0xFFFFFF, 0xD9F0FF)
    let tree = NSBezierPath()
    tree.move(to: NSPoint(x: 314, y: 508))
    tree.line(to: NSPoint(x: 314, y: 368))
    tree.line(to: NSPoint(x: 422, y: 368))
    tree.move(to: NSPoint(x: 314, y: 488))
    tree.line(to: NSPoint(x: 422, y: 488))
    tree.lineWidth = 33
    tree.lineJoinStyle = .round
    tree.lineCapStyle = .round
    color(0x2777E4).setStroke()
    tree.stroke()
    paint(shape(407, 452, 317, 72, 34), 0x3B9BFF, 0x2367E5)
    paint(shape(407, 332, 237, 72, 34), 0x3B9BFF, 0x2367E5)
}
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let n = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
        let factor = CGFloat(n)/1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
        drawIcon()
        NSGraphicsContext.restoreGraphicsState()
        let dest = ".build/AppIcon.iconset/icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dest))
    }
}
