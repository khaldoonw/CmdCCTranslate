import AppKit
import AVFoundation

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class PopupController: NSObject {
    /// Called after the Copy button wrote to the clipboard (so the app doesn't treat it as a user copy).
    var onCopied: (() -> Void)?

    private var panel: NSPanel?
    private var globalMonitor: Any?
    private var currentText = ""
    private var speechLang: String?
    private let synth = AVSpeechSynthesizer()
    private weak var copyButton: NSButton?
    private weak var speakButton: NSButton?

    func showLoading(near point: NSPoint) {
        show(header: nil, text: "…", speech: nil, near: point, buttons: false)
    }

    func show(header: String?, text: String, speech: String?, near point: NSPoint, buttons: Bool = true) {
        close()
        currentText = text
        speechLang = speech

        let pad: CGFloat = 12
        let maxW: CGFloat = 380
        let isRTL = text.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) }

        let para = NSMutableParagraphStyle()
        para.alignment = isRTL ? .right : .left
        para.baseWritingDirection = isRTL ? .rightToLeft : .leftToRight
        let attr = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: para
        ])
        let bounds = attr.boundingRect(with: NSSize(width: maxW, height: 10000),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading])
        let textW = max(min(maxW, ceil(bounds.width) + 8), 160)
        let textH = ceil(bounds.height) + 4

        var headerLabel: NSTextField?
        if let header = header, !header.isEmpty {
            let l = NSTextField(labelWithString: header)
            l.font = NSFont.systemFont(ofSize: 11)
            l.textColor = NSColor.secondaryLabelColor
            l.sizeToFit()
            headerLabel = l
        }

        var copy: NSButton?
        var speak: NSButton?
        if buttons {
            let c = NSButton(title: "Copy", target: self, action: #selector(copyTapped))
            c.bezelStyle = .rounded
            c.controlSize = .small
            c.font = NSFont.systemFont(ofSize: 11)
            c.sizeToFit()
            copy = c
            copyButton = c

            let s = NSButton(title: "Speak", target: self, action: #selector(speakTapped))
            s.bezelStyle = .rounded
            s.controlSize = .small
            s.font = NSFont.systemFont(ofSize: 11)
            s.sizeToFit()
            if let lang = speech, AVSpeechSynthesisVoice(language: lang) != nil {
                s.isEnabled = true
            } else {
                s.isEnabled = false
            }
            speak = s
            speakButton = s
        }

        let buttonsW = (copy?.frame.width ?? 0) + (speak?.frame.width ?? 0) + 6
        let innerW = max(textW, max(headerLabel?.frame.width ?? 0, buttonsW))

        // Layout from the bottom up (AppKit origin is bottom-left).
        let content = NSVisualEffectView(frame: .zero)
        content.material = .popover
        content.state = .active
        content.wantsLayer = true
        content.layer?.cornerRadius = 10
        content.layer?.masksToBounds = true

        var cursor = pad
        if let c = copy, let s = speak {
            c.frame.origin = NSPoint(x: pad, y: cursor)
            s.frame.origin = NSPoint(x: pad + c.frame.width + 6, y: cursor)
            content.addSubview(c)
            content.addSubview(s)
            cursor += max(c.frame.height, 22) + 8
        }

        let textLabel = NSTextField(wrappingLabelWithString: text)
        textLabel.attributedStringValue = attr
        textLabel.isSelectable = true
        textLabel.maximumNumberOfLines = 0
        textLabel.lineBreakMode = .byWordWrapping
        textLabel.frame = NSRect(x: pad, y: cursor, width: innerW, height: textH)
        content.addSubview(textLabel)
        cursor += textH

        if let h = headerLabel {
            h.frame.origin = NSPoint(x: pad, y: cursor + 6)
            content.addSubview(h)
            cursor += 6 + h.frame.height
        }

        let size = NSSize(width: innerW + pad * 2, height: cursor + pad)
        content.frame = NSRect(origin: .zero, size: size)

        let p = FloatingPanel(contentRect: content.frame,
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        p.contentView = content
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        var origin = NSPoint(x: point.x + 8, y: point.y - size.height - 16)
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? NSScreen.main {
            let v = screen.visibleFrame
            origin.x = min(max(origin.x, v.minX + 4), v.maxX - size.width - 4)
            origin.y = min(max(origin.y, v.minY + 4), v.maxY - size.height - 4)
        }
        p.setFrameOrigin(origin)
        p.orderFrontRegardless()
        panel = p

        // Dismiss when the user clicks anywhere outside the popup.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.close()
        }
    }

    func close() {
        synth.stopSpeaking(at: .immediate)
        panel?.orderOut(nil)
        panel = nil
        if let g = globalMonitor {
            NSEvent.removeMonitor(g)
            globalMonitor = nil
        }
    }

    @objc private func copyTapped() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(currentText, forType: .string)
        onCopied?()
        copyButton?.title = "Copied ✓"
    }

    @objc private func speakTapped() {
        if synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
            speakButton?.title = "Speak"
            return
        }
        let u = AVSpeechUtterance(string: currentText)
        if let lang = speechLang { u.voice = AVSpeechSynthesisVoice(language: lang) }
        synth.speak(u)
        speakButton?.title = "Stop"
    }
}
