// Generates the app icon PNGs into the folder given as the first argument.
// Design: a simple "A ⇄ 文" mark on a violet-to-cyan gradient.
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
    let violet = NSColor(calibratedRed: 0.063, green: 0.725, blue: 0.506, alpha: 1)
    let blue = NSColor(calibratedRed: 0.045, green: 0.51, blue: 0.54, alpha: 1)
    let cyan = NSColor(calibratedRed: 0.02, green: 0.47, blue: 0.55, alpha: 1)
    NSGradient(colors: [violet, blue, cyan], atLocations: [0, 0.5, 1], colorSpace: .deviceRGB)!
        .draw(in: bg, angle: -50)

    // One big white speech bubble with "A" and a Japanese/Chinese-style letter next to it.
    let bubbleRect = NSRect(x: s * 0.21, y: s * 0.38, width: s * 0.58, height: s * 0.38)
    let bub = bubble(bubbleRect, tailX: s * 0.31, tailDown: s * 0.12, tailW: s * 0.12, left: true, radius: s * 0.12)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.015)
    shadow.shadowBlurRadius = s * 0.035
    shadow.set()
    NSColor.white.setFill()
    bub.fill()
    NSGraphicsContext.restoreGraphicsState()
    drawGlyph("A\u{3042}", in: bubbleRect, size: s * 0.25, color: NSColor(calibratedRed: 0.03, green: 0.51, blue: 0.47, alpha: 1))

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
