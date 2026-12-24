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
    let violet = NSColor(calibratedRed: 0.42, green: 0.20, blue: 0.90, alpha: 1)
    let blue = NSColor(calibratedRed: 0.17, green: 0.40, blue: 0.97, alpha: 1)
    let cyan = NSColor(calibratedRed: 0.10, green: 0.78, blue: 0.92, alpha: 1)
    NSGradient(colors: [violet, blue, cyan], atLocations: [0, 0.5, 1], colorSpace: .deviceRGB)!
        .draw(in: bg, angle: -50)

    // Simple mark: big "A" and "文" with a double arrow between them.
    let white = NSColor.white
    let rowY = s * 0.30
    drawGlyph("A", in: NSRect(x: s * 0.13, y: rowY, width: s * 0.30, height: s * 0.40), size: s * 0.34, color: white)
    drawGlyph("\u{6587}", in: NSRect(x: s * 0.57, y: rowY, width: s * 0.30, height: s * 0.40), size: s * 0.32, color: white)
    // Arrows between the letters.
    let midY = s * 0.50
    let x0 = s * 0.42, x1 = s * 0.58, hd = s * 0.035
    let arrows = NSBezierPath()
    arrows.lineWidth = s * 0.028
    arrows.lineCapStyle = .round
    arrows.lineJoinStyle = .round
    // upper arrow pointing right
    arrows.move(to: NSPoint(x: x0, y: midY + s * 0.03)); arrows.line(to: NSPoint(x: x1, y: midY + s * 0.03))
    arrows.move(to: NSPoint(x: x1 - hd, y: midY + s * 0.03 + hd)); arrows.line(to: NSPoint(x: x1, y: midY + s * 0.03)); arrows.line(to: NSPoint(x: x1 - hd, y: midY + s * 0.03 - hd))
    // lower arrow pointing left
    arrows.move(to: NSPoint(x: x0, y: midY - s * 0.03)); arrows.line(to: NSPoint(x: x1, y: midY - s * 0.03))
    arrows.move(to: NSPoint(x: x0 + hd, y: midY - s * 0.03 + hd)); arrows.line(to: NSPoint(x: x0, y: midY - s * 0.03)); arrows.line(to: NSPoint(x: x0 + hd, y: midY - s * 0.03 - hd))
    white.withAlphaComponent(0.9).setStroke()
    arrows.stroke()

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
