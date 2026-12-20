import AppKit
import AVFoundation

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class PopupController: NSObject, AVSpeechSynthesizerDelegate {
    /// Called after the Copy button wrote to the clipboard (so the app doesn't treat it as a user copy).
    var onCopied: (() -> Void)?
    /// Called with a language code when the user picks another target language inside the popup.
    var onLanguageChange: ((String) -> Void)?

    private var panel: NSPanel?
    private var globalMonitor: Any?
    private var currentText = ""
    private var speechLang: String?
    private var originalText = ""
    private var originalSpeechLang: String?
    private let synth = AVSpeechSynthesizer()
    private weak var copyButton: NSButton?
    private weak var speakButton: NSButton?
    private weak var originalButton: NSButton?

    private let speakIdle = "Hear translation"
    private let originalIdle = "Hear original"

    override init() {
        super.init()
        synth.delegate = self
    }

    func showLoading(near point: NSPoint) {
        show(header: nil, text: "…", speech: nil, near: point, buttons: false)
    }

    func show(header: String?, text: String, speech: String?, near point: NSPoint, buttons: Bool = true,
              original: String? = nil, originalSpeech: String? = nil, targetCode: String? = nil) {
        close()
        currentText = text
        speechLang = speech
        originalText = original ?? ""
        originalSpeechLang = originalSpeech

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

        // Header label (e.g. "English → Arabic")
        var headerLabel: NSTextField?
        if let header = header, !header.isEmpty {
            let l = NSTextField(labelWithString: header)
            l.font = NSFont.systemFont(ofSize: 11)
            l.textColor = NSColor.secondaryLabelColor
            l.sizeToFit()
            headerLabel = l
        }

        // Language switcher
        var langPopup: NSPopUpButton?
        if buttons, let code = targetCode {
            let pb = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 130, height: 22), pullsDown: false)
            pb.addItems(withTitles: Languages.all.map { $0.name })
            pb.controlSize = .small
            pb.font = NSFont.systemFont(ofSize: 11)
            let base = Languages.baseCode(code)
            if let idx = Languages.all.firstIndex(where: { $0.code == base }) {
                pb.selectItem(at: idx)
            }
            pb.target = self
            pb.action = #selector(languageChanged(_:))
            langPopup = pb
        }

        // Buttons
        func makeButton(_ title: String, _ action: Selector) -> NSButton {
            let b = NSButton(title: title, target: self, action: action)
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.font = NSFont.systemFont(ofSize: 11)
            b.sizeToFit()
            return b
        }
        var rowButtons: [NSButton] = []
        if buttons {
            let c = makeButton("Copy", #selector(copyTapped))
            copyButton = c
            rowButtons.append(c)

            let s = makeButton(speakIdle, #selector(speakTranslationTapped))
            s.isEnabled = speech.map { AVSpeechSynthesisVoice(language: $0) != nil } ?? false
            speakButton = s
            rowButtons.append(s)

            if !originalText.isEmpty {
                let o = makeButton(originalIdle, #selector(speakOriginalTapped))
                o.isEnabled = originalSpeech.map { AVSpeechSynthesisVoice(language: $0) != nil } ?? false
                originalButton = o
                rowButtons.append(o)
            }
        }

        let buttonsW = rowButtons.reduce(CGFloat(0)) { $0 + $1.frame.width } + CGFloat(max(rowButtons.count - 1, 0)) * 6
        let topRowW = (headerLabel?.frame.width ?? 0) + (langPopup != nil ? 138 : 0)
        let innerW = max(textW, max(buttonsW, topRowW))

        // Layout from the bottom up (AppKit origin is bottom-left).
        let content = NSVisualEffectView(frame: .zero)
        content.material = .popover
        content.state = .active
        content.wantsLayer = true
        content.layer?.cornerRadius = 10
        content.layer?.masksToBounds = true

        var cursor = pad
        if !rowButtons.isEmpty {
            var x = pad
            for b in rowButtons {
                b.frame.origin = NSPoint(x: x, y: cursor)
                content.addSubview(b)
                x += b.frame.width + 6
            }
            cursor += 22 + 8
        }

        let textLabel = NSTextField(wrappingLabelWithString: text)
        textLabel.attributedStringValue = attr
        textLabel.isSelectable = true
        textLabel.maximumNumberOfLines = 0
        textLabel.lineBreakMode = .byWordWrapping
        textLabel.frame = NSRect(x: pad, y: cursor, width: innerW, height: textH)
        content.addSubview(textLabel)
        cursor += textH

        if headerLabel != nil || langPopup != nil {
            let rowH = max(headerLabel?.frame.height ?? 0, langPopup != nil ? 22 : 0)
            let base = cursor + 6
            if let h = headerLabel {
                h.frame.origin = NSPoint(x: pad, y: base + (rowH - h.frame.height) / 2)
                content.addSubview(h)
            }
            if let p = langPopup {
                p.frame.origin = NSPoint(x: pad + innerW - p.frame.width, y: base + (rowH - p.frame.height) / 2)
                content.addSubview(p)
            }
            cursor += 6 + rowH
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

    // MARK: Actions

    @objc private func copyTapped() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(currentText, forType: .string)
        onCopied?()
        copyButton?.title = "Copied ✓"
    }

    @objc private func languageChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0, idx < Languages.all.count else { return }
        let code = Languages.all[idx].code
        // Run on the next turn: the callback replaces this popup, which must not happen inside its own action.
        DispatchQueue.main.async { [weak self] in
            self?.onLanguageChange?(code)
        }
    }

    @objc private func speakTranslationTapped() {
        toggleSpeech(text: currentText, lang: speechLang, button: speakButton)
    }

    @objc private func speakOriginalTapped() {
        toggleSpeech(text: originalText, lang: originalSpeechLang, button: originalButton)
    }

    private func toggleSpeech(text: String, lang: String?, button: NSButton?) {
        if synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
            resetSpeechTitles()
            return
        }
        guard !text.isEmpty else { return }
        let u = AVSpeechUtterance(string: text)
        if let lang = lang { u.voice = AVSpeechSynthesisVoice(language: lang) }
        synth.speak(u)
        button?.title = "Stop"
    }

    private func resetSpeechTitles() {
        speakButton?.title = speakIdle
        originalButton?.title = originalIdle
    }

    // MARK: AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        resetSpeechTitles()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        resetSpeechTitles()
    }
}
