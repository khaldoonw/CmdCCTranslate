// Generates the app icon PNGs into the folder given as the first argument.
// Design: two overlapping speech bubbles ("A" and "文") on a modern violet-to-cyan gradient.
import AppKit

let outDir = CommandLine.arguments[1]

func bubble(_ rect: NSRect, tailX: CGFloat, tailDown: CGFloat, tailW: CGFloat, left: Bool, radius: CGFloat) -> NSBezierPath {
    let p = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    // Tail below the bubble, pointing down and to the left or right.
    let t = NSBezierPath()
    let baseY = rect.minY + radius * 0.5
    t.move(to: NSPoint(x: tailX, y: baseY))
    t.line(to: NSPoint(x: tailX + (left ? -tailW * 0.55 : tailW * 0.55), y: rect.minY - tailDown))
    t.line(to: NSPoint(x: tailX + tailW, y: baseY))
    t.close()
    p.append(t)
    return p
}

func drawGlyph(_ text: String, in rect: NSRect, size: CGFloat, color: NSColor) {
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    let str = NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: .heavy),
        .foregroundColor: color,
        .paragraphStyle: para
    ])
    let h = str.size().height
    str.draw(in: NSRect(x: rect.minX, y: rect.midY - h / 2, width: rect.width, height: h))
}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(size)

    // Background: rounded square with a diagonal gradient.
    let rect = NSRect(x: s * 0.06, y: s * 0.06, width: s * 0.88, height: s * 0.88)
    let bg = NSBezierPath(roundedRect: rect, xRadius: s * 0.2, yRadius: s * 0.2)
    let violet = NSColor(calibratedRed: 0.42, green: 0.20, blue: 0.90, alpha: 1)
    let blue = NSColor(calibratedRed: 0.17, green: 0.40, blue: 0.97, alpha: 1)
    let cyan = NSColor(calibratedRed: 0.10, green: 0.78, blue: 0.92, alpha: 1)
    NSGradient(colors: [violet, blue, cyan], atLocations: [0, 0.5, 1], colorSpace: .deviceRGB)!
        .draw(in: bg, angle: -50)

    // Back bubble (upper left, see-through white) with "A".
    let backRect = NSRect(x: s * 0.17, y: s * 0.50, width: s * 0.43, height: s * 0.30)
    let back = bubble(backRect, tailX: s * 0.24, tailDown: s * 0.10, tailW: s * 0.10, left: true, radius: s * 0.09)
    NSColor.white.withAlphaComponent(0.55).setFill()
    back.fill()
    drawGlyph("A", in: backRect, size: s * 0.20, color: NSColor(calibratedRed: 0.22, green: 0.18, blue: 0.62, alpha: 0.95))

    // Front bubble (lower right, solid white) with "文".
    let frontRect = NSRect(x: s * 0.36, y: s * 0.26, width: s * 0.47, height: s * 0.32)
    let front = bubble(frontRect, tailX: s * 0.62, tailDown: s * 0.10, tailW: s * 0.10, left: false, radius: s * 0.10)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.015)
    shadow.shadowBlurRadius = s * 0.035
    shadow.set()
    NSColor.white.setFill()
    front.fill()
    NSGraphicsContext.restoreGraphicsState()
    drawGlyph("文", in: frontRect, size: s * 0.21, color: NSColor(calibratedRed: 0.14, green: 0.36, blue: 0.92, alpha: 1))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let files: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]
for (name, size) in files {
    try! png(size: size).write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
}
