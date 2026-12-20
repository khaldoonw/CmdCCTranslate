import AppKit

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
        tv.isEditable = editable
        tv.isSelectable = true
        tv.isRichText = false
        tv.font = NSFont.systemFont(ofSize: 14)
        scroll.documentView = tv
        return scroll
    }
}
