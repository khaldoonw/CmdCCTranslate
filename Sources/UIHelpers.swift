import AppKit
import ServiceManagement

/// Lets a control run a closure when it is used (AppKit normally wants a target + selector).
final class ClosureTarget: NSObject {
    private let fn: () -> Void
    init(_ fn: @escaping () -> Void) { self.fn = fn }
    @objc func fire(_ sender: Any?) { fn() }
}

/// Keeps the closure targets alive for as long as the window exists.
final class ClosureBag {
    private var items: [ClosureTarget] = []

    func bind(_ control: NSControl, _ fn: @escaping () -> Void) {
        let t = ClosureTarget(fn)
        items.append(t)
        control.target = t
        control.action = #selector(ClosureTarget.fire(_:))
    }
}

enum UI {
    /// True if the text contains Arabic / Hebrew / Persian letters.
    static func isRTL(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) }
    }

    static func popup(_ titles: [String], selected: Int, frame: NSRect) -> NSPopUpButton {
        let p = NSPopUpButton(frame: frame, pullsDown: false)
        p.addItems(withTitles: titles)
        if selected >= 0 && selected < titles.count { p.selectItem(at: selected) }
        return p
    }

    static func label(_ text: String, frame: NSRect, secondary: Bool = false) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.frame = frame
        if secondary { l.textColor = NSColor.secondaryLabelColor }
        return l
    }

    /// A scrolling text area (used for the input and output of the main window and for the instructions).
    static func textArea(_ tv: NSTextView, frame: NSRect, editable: Bool) -> NSScrollView {
        let scroll = NSScrollView(frame: frame)
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        tv.frame = NSRect(origin: .zero, size: frame.size)
        tv.minSize = NSSize(width: 0, height: frame.height)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainerInset = NSSize(width: 6, height: 8)
        tv.textContainer?.containerSize = NSSize(width: frame.width, height: CGFloat.greatestFiniteMagnitude)
        tv.isEditable = editable
        tv.isSelectable = true
        tv.isRichText = false
        tv.allowsUndo = editable
        // Smart quotes and dashes would silently change the text that gets translated.
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.font = NSFont.systemFont(ofSize: 14)
        scroll.documentView = tv
        return scroll
    }
}

/// An invisible strip on an edge or corner of the popup. Hovering shows a resize cursor, dragging resizes.
/// h / v tell which side it is on: h = -1 left, +1 right; v = -1 bottom, +1 top (0 = middle).
final class ResizeHandle: NSView {
    let h: Int
    let v: Int
    var onDrag: ((_ startFrame: NSRect, _ h: Int, _ v: Int, _ dx: CGFloat, _ dy: CGFloat) -> Void)?
    var onBegin: ((_ h: Int, _ v: Int) -> Void)?
    var onEnd: (() -> Void)?
    private var startFrame = NSRect.zero
    private var startMouse = NSPoint.zero

    init(h: Int, v: Int, frame: NSRect) {
        self.h = h
        self.v = v
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var resizeCursor: NSCursor {
        if v == 0 { return NSCursor.resizeLeftRight }
        if h == 0 { return NSCursor.resizeUpDown }
        if #available(macOS 15.0, *) {
            let pos: NSCursor.FrameResizePosition
            switch (h, v) {
            case (1, 1): pos = .topRight
            case (1, -1): pos = .bottomRight
            case (-1, 1): pos = .topLeft
            default: pos = .bottomLeft
            }
            return NSCursor.frameResize(position: pos, directions: .all)
        }
        return NSCursor.crosshair
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Without this the window would be dragged (it is movable by its background) instead of resized.
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        // .activeAlways: the popup never activates the app, so the cursor must change anyway.
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.cursorUpdate, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    /// The border lights up while the pointer is on the part that can be dragged.
    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func cursorUpdate(with event: NSEvent) { resizeCursor.set() }

    override func mouseDown(with event: NSEvent) {
        startFrame = window?.frame ?? .zero
        startMouse = NSEvent.mouseLocation
        onBegin?(h, v)
    }

    override func mouseUp(with event: NSEvent) { onEnd?() }

    override func mouseDragged(with event: NSEvent) {
        let m = NSEvent.mouseLocation
        onDrag?(startFrame, h, v, m.x - startMouse.x, m.y - startMouse.y)
    }

    /// Corner radius of the popup (it grows and shrinks with the popup); the grip stays inside the curve.
    var cornerRadius: CGFloat = 16 { didSet { needsDisplay = true } }

    private func drawHighlight() {
        let color = NSColor.controlAccentColor.withAlphaComponent(0.85)
        color.setStroke()
        color.setFill()
        let w: CGFloat = 3
        if v == 0 {
            // Left or right edge: a line along the border.
            let x = h == -1 ? 1.5 : bounds.maxX - 1.5 - w
            NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: w, height: bounds.height), xRadius: 1.5, yRadius: 1.5).fill()
        } else if h == 0 {
            let y = v == -1 ? 1.5 : bounds.maxY - 1.5 - w
            NSBezierPath(roundedRect: NSRect(x: 0, y: y, width: bounds.width, height: w), xRadius: 1.5, yRadius: 1.5).fill()
        } else {
            // Corner: the rounded corner of the popup.
            let r = max(cornerRadius, 6)
            let cx = h == -1 ? r : bounds.maxX - r
            let cy = v == -1 ? r : bounds.maxY - r
            let start: CGFloat = (h == -1 ? (v == -1 ? 180 : 90) : (v == -1 ? 270 : 0))
            let arc = NSBezierPath()
            arc.lineWidth = w
            arc.lineCapStyle = .round
            arc.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r - 1.5 - w / 2,
                          startAngle: start, endAngle: start + 90)
            arc.stroke()
        }
    }

    /// A small grip in the bottom-right corner shows that the popup can be resized.
    override func draw(_ dirtyRect: NSRect) {
        if hovering { drawHighlight() }
        guard h == 1 && v == -1 else { return }
        NSColor.tertiaryLabelColor.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1.2
        path.lineCapStyle = .round
        let r = cornerRadius
        let k = CGFloat(2).squareRoot()
        let corner = NSPoint(x: bounds.maxX, y: 0)
        for i in 0..<3 {
            // Distance from the corner along the diagonal; the lines stay inside the rounded corner.
            let t = r * (k - 1) + 7 + CGFloat(i) * 4
            let s = r * k - t
            let half = min(8, max(0, ((r - 4) * (r - 4) - s * s).squareRoot()))
            let cx = corner.x - t / k
            let cy = corner.y + t / k
            path.move(to: NSPoint(x: cx - half / k, y: cy - half / k))
            path.line(to: NSPoint(x: cx + half / k, y: cy + half / k))
        }
        path.stroke()
    }
}

/// Start the app when the user logs in.
/// First tries the system way (SMAppService). That is often refused for apps that are not notarized,
/// so a small LaunchAgent file in ~/Library/LaunchAgents is used as a fallback; it works from any folder.
enum LoginItem {
    private static let label = "com.local.cmdcctranslate.login"

    private static var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isOn: Bool {
        SMAppService.mainApp.status == .enabled || FileManager.default.fileExists(atPath: agentURL.path)
    }

    static func set(_ on: Bool) {
        if on {
            enable()
        } else {
            try? SMAppService.mainApp.unregister()
            try? FileManager.default.removeItem(at: agentURL)
        }
    }

    private static func enable() {
        let path = Bundle.main.bundlePath
        if path.contains("AppTranslocation") || path.hasPrefix("/Volumes/") {
            tell("Move the app first",
                 "CmdCC Translate is running from a temporary location. Drag it into the Applications folder, close it, open it from there, and try again.")
            return
        }
        let service = SMAppService.mainApp
        do {
            try service.register()
            if service.status == .requiresApproval {
                tell("One more step",
                     "macOS needs your approval. Turn on \"CmdCC Translate\" in System Settings > General > Login Items & Extensions.")
                SMAppService.openSystemSettingsLoginItems()
            }
            return
        } catch {
            // Fall through to the LaunchAgent method.
        }
        do {
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": ["/usr/bin/open", "-a", path],
                "RunAtLoad": true
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            let dir = agentURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: agentURL, options: .atomic)
        } catch {
            tell("Could not turn on \"Launch at login\"", error.localizedDescription)
        }
    }

    private static func tell(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}


/// Menu bar symbol that matches the app icon: a speech bubble with two letters cut out of it.
enum MenuBarIcon {
    static func make() -> NSImage {
        let size = NSSize(width: 26, height: 19)
        let img = NSImage(size: size, flipped: false) { _ in
            let body = NSRect(x: 1, y: 5, width: 24, height: 13)
            let path = NSBezierPath(roundedRect: body, xRadius: 4.5, yRadius: 4.5)
            let tail = NSBezierPath()
            tail.move(to: NSPoint(x: 5, y: 6))
            tail.line(to: NSPoint(x: 4, y: 1))
            tail.line(to: NSPoint(x: 10, y: 5.5))
            tail.close()
            path.append(tail)
            NSColor.black.setFill()
            path.fill()
            // Letters are punched out so the menu bar color shows through.
            let ctx = NSGraphicsContext.current
            ctx?.saveGraphicsState()
            ctx?.compositingOperation = .destinationOut
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            let text = NSAttributedString(string: "A\u{3042}", attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .heavy),
                .foregroundColor: NSColor.black,
                .paragraphStyle: para
            ])
            let th = text.size().height
            text.draw(in: NSRect(x: body.minX, y: body.midY - th / 2, width: body.width, height: th))
            ctx?.restoreGraphicsState()
            return true
        }
        img.isTemplate = true
        return img
    }
}
