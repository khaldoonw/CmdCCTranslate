import AppKit
import ApplicationServices
import AVFoundation

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Called when Esc is pressed while the popup has the keyboard focus (after a click on it).
    var onEscape: (() -> Void)?

    override func cancelOperation(_ sender: Any?) { onEscape?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }
    }
}

/// One translation block inside the popup.
struct PopupSection {
    let header: String
    let text: String
    let speech: String?      // BCP-47 code for text-to-speech, nil if no voice
    let targetCode: String
    var controls: Bool = true    // Copy / Hear buttons
    var compact: Bool = false    // slightly smaller text (used for explanations)
    var note: String = ""        // secondary text under the translation (alternatives)
    var isSecond: Bool = false   // the translation from the second engine (gets an engine menu)
}

// Lets this app choose the mouse cursor even while another app (e.g. Acrobat) is in front.
// Uses a private macOS call that many menu-bar apps use; if it is missing nothing happens.
@_silgen_name("CGSMainConnectionID") private func CGSMainConnectionID() -> Int32
@_silgen_name("CGSSetConnectionProperty")
private func CGSSetConnectionProperty(_ cid: Int32, _ target: Int32, _ key: CFString, _ value: CFTypeRef) -> Int32

private func allowCursorInBackground() {
    let cid = CGSMainConnectionID()
    _ = CGSSetConnectionProperty(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
}

// The popup never activates this app, so normal cursor rects are ignored (the app in front, e.g. Acrobat,
// decides the cursor). Tracking areas with .activeAlways still work, so the cursor is set explicitly.
private func makeCursorArea(_ owner: NSView, replacing old: NSTrackingArea?) -> NSTrackingArea {
    if let old = old { owner.removeTrackingArea(old) }
    let area = NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeAlways, .inVisibleRect],
                              owner: owner, userInfo: nil)
    owner.addTrackingArea(area)
    return area
}

/// Thin outline around the popup; it never takes mouse clicks.
final class PopupBorderView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let r = PopupController.cornerRadius
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: r - 0.5, yRadius: r - 0.5)
        path.lineWidth = 1
        NSColor.labelColor.withAlphaComponent(0.14).setStroke()
        path.stroke()
    }
}

/// Buttons always show the normal arrow.
final class ArrowButton: NSButton {
    private var cursorArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        cursorArea = makeCursorArea(self, replacing: cursorArea)
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

final class ArrowPopUpButton: NSPopUpButton {
    private var cursorArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        cursorArea = makeCursorArea(self, replacing: cursorArea)
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

/// Background of the popup: arrow cursor everywhere except over the text.
/// macOS lets only the app in front choose the cursor, so when the mouse enters the popup this app
/// becomes the active one (the popup itself never takes focus when it appears).
final class ArrowHostView: NSView {
    private var cursorArea: NSTrackingArea?
    private var enterArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        cursorArea = makeCursorArea(self, replacing: cursorArea)
        if let old = enterArea { removeTrackingArea(old) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        enterArea = area
    }
    override func mouseEntered(with event: NSEvent) {
        if Settings.popupFocusOnHover && !NSApp.isActive {
            // No .activateAllWindows: only the popup comes forward, not the app's other windows.
            NSRunningApplication.current.activate(options: [])
            window?.makeKey()
        }
        NSCursor.arrow.set()
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
}

/// Selectable text: text cursor only over the text itself.
final class PopupTextView: NSTextView {
    private var cursorArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        cursorArea = makeCursorArea(self, replacing: cursorArea)
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.iBeam.set() }
}

/// The typing box in the popup (text cursor over it, arrow elsewhere).
final class PopupField: NSTextField {
    private var cursorArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        cursorArea = makeCursorArea(self, replacing: cursorArea)
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.iBeam.set() }
}

final class PopupController: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate, NSWindowDelegate {
    /// Called after a Copy button wrote to the clipboard (so the app doesn't treat it as a user copy).
    var onCopied: (() -> Void)?
    /// Called with (section index, language code) when the user picks another language for a section.
    var onLanguageChange: ((Int, String) -> Void)?
    /// Called when the user asks for a grammar explanation or word details.
    var onExplain: ((ExplainKind) -> Void)?
    /// Called when the user picks another source language in the popup ("auto" or a language code).
    var onSourceChange: ((String) -> Void)?
    /// Called when the user picks another engine for the second translation in the popup.
    var onSecondEngineChange: ((Engine) -> Void)?
    /// Called when the user types a text in the popup and presses Return.
    var onSubmitText: ((String) -> Void)?
    var isShowing: Bool { panel != nil }

    private var panel: NSPanel?
    private var scaledContent: NSView?     // the popup content; it is scaled when the user resizes the popup
    private var baseSize = NSSize.zero     // size the content was laid out at
    private var userMoved = false         // the user dragged this popup: rebuilds keep its place
    private var isConfiguring = false      // true while the popup is being built / positioned by the app
    private var globalMonitor: Any?
    private var sections: [PopupSection] = []
    private var originalText = ""
    private var originalSpeechLang: String?
    private let synth = AVSpeechSynthesizer()
    private var speakButtons: [NSButton] = []
    private var originalButton: NSButton?
    private var originalButton2: NSButton?
    private var inputField: NSTextField?
    private var lastLayout: (controls: Bool, wordMode: Bool, point: NSPoint) = (false, false, .zero)
    private var sideDragScale: CGFloat?    // set while an edge (not a corner) is being dragged
    private var sideAxisH = false
    private var sideAxisV = false
    private var sideMoved = false
    private var pendingFocus = false       // after typing a text: put the cursor back in the box
    private var player: AVAudioPlayer?
    private var speechTask: Task<Void, Never>?
    private var audioCache: [String: Data] = [:]

    private let speakIdle = "Hear"
    private let originalIdle = "Hear original"
    private let original2Idle = "Hear · voice 2"

    override init() {
        super.init()
        allowCursorInBackground()
        synth.delegate = self
    }

    // MARK: Public API

    /// Call before a brand-new translation: the popup then opens next to the mouse again.
    func resetPosition() { userMoved = false }

    func showLoading(near point: NSPoint) {
        display(sections: [PopupSection(header: "", text: "…", speech: nil, targetCode: "")],
                controls: false, original: "", originalSpeech: nil, near: point)
    }

    /// Simple message (errors etc.), without buttons.
    func show(header: String?, text: String, speech: String?, near point: NSPoint) {
        pendingFocus = false
        display(sections: [PopupSection(header: header ?? "", text: text, speech: speech, targetCode: "")],
                controls: false, original: "", originalSpeech: nil, near: point)
    }

    /// One or more translations, each with its own buttons and language switcher.
    func show(sections: [PopupSection], original: String, originalSpeech: String?, near point: NSPoint,
              extra: PopupSection? = nil, wordMode: Bool = false) {
        let all = extra.map { sections + [$0] } ?? sections
        display(sections: all, controls: true, original: original, originalSpeech: originalSpeech,
                near: point, wordMode: wordMode)
    }

    func close() {
        stopAllSpeech()
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
        scaledContent = nil
        speakButtons = []
        originalButton = nil
        originalButton2 = nil
        inputField = nil
        if let g = globalMonitor {
            NSEvent.removeMonitor(g)
            globalMonitor = nil
        }
    }

    // MARK: Layout

    private func makeButton(_ title: String, _ action: Selector, symbol: String? = nil) -> NSButton {
        let b = ArrowButton(title: title, target: self, action: action)
        if let symbol = symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            b.image = img
            b.imagePosition = .imageLeading
            b.imageHugsTitle = true
        }
        b.bezelStyle = .recessed
        b.showsBorderOnlyWhileMouseInside = false
        let size = Settings.fontSize
        b.controlSize = size / 14 > 1.25 ? .regular : .small
        b.font = NSFont.systemFont(ofSize: max(11, size * 0.75))
        b.sizeToFit()
        return b
    }

    /// Selectable, read-only text. (A selectable label loses its font and size when it is clicked.)
    private func makeTextView(_ attr: NSAttributedString) -> NSTextView {
        let tv = PopupTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = []
        tv.textStorage?.setAttributedString(attr)
        return tv
    }

    private struct Parts {
        var attr: NSAttributedString
        var textW: CGFloat
        var textH: CGFloat
        var header: NSView?
        var popup: NSPopUpButton?
        var enginePopup: NSPopUpButton?
        var copy: NSButton?
        var speak: NSButton?
        var note: NSView? = nil
        var noteH: CGFloat = 0
    }

    private func display(sections newSections: [PopupSection], controls: Bool, original: String,
                         originalSpeech: String?, near point: NSPoint, wordMode: Bool = false,
                         capOverride: CGFloat? = nil, keepFrame: NSRect? = nil,
                         forcedInner: CGFloat? = nil, forceKeep: Bool = false, inPlace: Bool = false) {
        // Rebuilding the popup (language change, explanation) keeps the place where the user dragged it.
        let M = PopupController.grab
        let previousFrame = panel.map { cardRect($0.frame) } ?? keepFrame      // the card (visible part)
        let reuseFrame = (userMoved || forceKeep) && previousFrame != nil
        lastLayout = (controls, wordMode, point)
        // In place: the same window gets new content (used while an edge is dragged, so the drag goes on).
        let livePanel: NSPanel? = inPlace ? panel : nil
        if livePanel == nil {
            close()
        } else {
            stopAllSpeech()
            speakButtons = []
            originalButton = nil
            originalButton2 = nil
            inputField = nil
        }
        sections = newSections
        originalText = original
        originalSpeechLang = originalSpeech

        let fontSize = Settings.fontSize
        let scale = fontSize / 14
        let smallFont = NSFont.systemFont(ofSize: max(11, fontSize * 0.75))
        let controlSize: NSControl.ControlSize = scale > 1.25 ? .regular : .small
        let pad: CGFloat = 20
        // Width and height the user gave the popup with its edges (0 = automatic), in layout units.
        let userInner: CGFloat? = Settings.popupWidth > 0 ? max(Settings.popupWidth - 2 * pad, 120) : nil
        let wantedInner: CGFloat? = forcedInner ?? userInner
        let maxW: CGFloat = wantedInner ?? 380 * scale
        let defaultCap: CGFloat = Settings.popupMaxHeight > 0
            ? max(340 * scale, Settings.popupMaxHeight) : 340 * scale
        let maxTextH: CGFloat = capOverride ?? defaultCap     // longer texts scroll

        // 1) Build the views of every section.
        var parts: [Parts] = []
        for (i, sec) in newSections.enumerated() {
            let isRTL = sec.text.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) }
            let para = NSMutableParagraphStyle()
            para.alignment = isRTL ? .right : .left
            para.baseWritingDirection = isRTL ? .rightToLeft : .leftToRight
            para.lineSpacing = max(2, fontSize * 0.16)
            let attr = NSAttributedString(string: sec.text, attributes: [
                .font: NSFont.systemFont(ofSize: sec.compact ? fontSize * 0.85 : fontSize * 1.08,
                                         weight: sec.compact ? .regular : .medium),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: para
            ])
            let bounds = attr.boundingRect(with: NSSize(width: maxW, height: 10000),
                                           options: [.usesLineFragmentOrigin, .usesFontLeading])
            var part = Parts(attr: attr,
                             textW: max(min(maxW, ceil(bounds.width) + 8), 160),
                             textH: ceil(bounds.height) + 4,
                             header: nil, popup: nil, copy: nil, speak: nil)

            if !sec.note.isEmpty {
                let noteAttr = NSMutableAttributedString(string: sec.note, attributes: [
                    .font: smallFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: para
                ])
                // First line ("Alternatives") as a small bold heading.
                if let lineEnd = sec.note.firstIndex(of: "\n") {
                    noteAttr.addAttributes([
                        .font: NSFont.systemFont(ofSize: max(10, fontSize * 0.62), weight: .bold),
                        .foregroundColor: NSColor.tertiaryLabelColor
                    ], range: NSRange(sec.note.startIndex..<lineEnd, in: sec.note))
                }
                let nb = noteAttr.boundingRect(with: NSSize(width: maxW, height: 10000),
                                               options: [.usesLineFragmentOrigin, .usesFontLeading])
                let nl = makeTextView(noteAttr)
                part.note = nl
                part.noteH = ceil(nb.height) + 4
                part.textW = max(part.textW, min(maxW, ceil(nb.width) + 8))
            }

            if !sec.header.isEmpty {
                // A small coloured "chip" with the language pair, e.g. GERMAN → ENGLISH.
                let l = NSTextField(labelWithString: "")
                l.attributedStringValue = NSAttributedString(string: sec.header.uppercased(), attributes: [
                    .font: NSFont.systemFont(ofSize: max(11, fontSize * 0.66), weight: .bold),
                    .foregroundColor: NSColor.controlAccentColor,
                    .kern: 0.9
                ])
                l.sizeToFit()
                let chip = NSView(frame: NSRect(x: 0, y: 0, width: l.frame.width + 18, height: l.frame.height + 8))
                chip.wantsLayer = true
                chip.layer?.cornerRadius = chip.frame.height / 2
                chip.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
                l.frame.origin = NSPoint(x: 9, y: 4)
                chip.addSubview(l)
                part.header = chip
            }

            if controls && !sec.targetCode.isEmpty {
                let pb = ArrowPopUpButton(frame: NSRect(x: 0, y: 0, width: 150 * scale, height: round(22 * scale)), pullsDown: false)
                pb.addItems(withTitles: Languages.all.map { $0.name })
                pb.controlSize = controlSize
                pb.font = smallFont
                let base = Languages.baseCode(sec.targetCode)
                if let idx = Languages.all.firstIndex(where: { $0.code == base }) { pb.selectItem(at: idx) }
                pb.tag = i
                pb.target = self
                pb.action = #selector(languageChanged(_:))
                part.popup = pb
            }

            if controls && sec.isSecond {
                let ep = ArrowPopUpButton(frame: NSRect(x: 0, y: 0, width: 86 * scale, height: round(22 * scale)), pullsDown: false)
                ep.addItems(withTitles: Engine.allCases.map { $0.title.components(separatedBy: " (").first ?? $0.title })
                ep.selectItem(at: Engine.allCases.firstIndex(of: Settings.secondEngine) ?? 1)
                ep.controlSize = controlSize
                ep.font = smallFont
                ep.toolTip = "Engine of the second translation"
                ep.target = self
                ep.action = #selector(secondEngineChanged(_:))
                part.enginePopup = ep
            }

            if controls && sec.controls {
                let c = makeButton("Copy", #selector(copyTapped(_:)), symbol: "doc.on.doc")
                c.tag = i
                part.copy = c
                let s = makeButton(speakIdle, #selector(speakTapped(_:)), symbol: "speaker.wave.2")
                s.tag = i
                s.isEnabled = Settings.ttsEngine != .system
                || (sec.speech.map { AVSpeechSynthesisVoice(language: $0) != nil } ?? false)
                part.speak = s
                speakButtons.append(s)
            }
            parts.append(part)
        }

        // Bottom row: source language menu, hear the original, optional second voice.
        var bottomButtons: [NSButton] = []
        if controls && !original.isEmpty {
            let o = makeButton(originalIdle, #selector(speakOriginalTapped), symbol: "speaker.wave.2")
            o.isEnabled = Settings.ttsEngine != .system
                || (originalSpeech.map { AVSpeechSynthesisVoice(language: $0) != nil } ?? false)
            originalButton = o

            if Settings.popupSourceSwitch {
                let sp = ArrowPopUpButton(frame: NSRect(x: 0, y: 0, width: 170 * scale, height: round(22 * scale)), pullsDown: false)
                sp.addItem(withTitle: "From: Auto-detect")
                sp.addItems(withTitles: Languages.all.map { "From: " + $0.name })
                sp.controlSize = controlSize
                sp.font = smallFont
                let cur = Settings.sourceLang
                if cur == "auto" {
                    sp.selectItem(at: 0)
                } else if let idx = Languages.all.firstIndex(where: { $0.code == Languages.baseCode(cur) || $0.code == cur }) {
                    sp.selectItem(at: idx + 1)
                }
                sp.target = self
                sp.action = #selector(sourceChanged(_:))
                bottomButtons.append(sp)
            }

            bottomButtons.append(o)
            if Settings.popupSecondVoice {
                let o2 = makeButton(original2Idle, #selector(speakOriginal2Tapped), symbol: "speaker.wave.3")
                o2.isEnabled = Settings.secondTTSEngine != .system
                    || (originalSpeech.map { AVSpeechSynthesisVoice(language: $0) != nil } ?? false)
                originalButton2 = o2
                bottomButtons.append(o2)
                let vp = ArrowPopUpButton(frame: NSRect(x: 0, y: 0, width: 84 * scale, height: round(22 * scale)), pullsDown: false)
                vp.addItems(withTitles: PopupController.voiceChoices.map { $0.0 })
                vp.selectItem(at: PopupController.voiceChoices.firstIndex(where: { $0.1 == Settings.secondTTSEngine }) ?? 1)
                vp.controlSize = controlSize
                vp.font = smallFont
                vp.toolTip = "Voice used by the second button"
                vp.target = self
                vp.action = #selector(secondVoiceChanged(_:))
                bottomButtons.append(vp)
            }

        }

        let btnH = max(22, parts.first?.copy?.frame.height ?? 0,
                       bottomButtons.map { $0.frame.height }.max() ?? 0)

        // Optional typing box at the top of the popup.
        var field: NSTextField? = nil
        if controls && Settings.popupInput {
            let f = PopupField(frame: NSRect(x: 0, y: 0, width: 240 * scale, height: round(24 * scale)))
            f.placeholderString = "Type a word or text, then press Return"
            f.font = NSFont.systemFont(ofSize: max(12, fontSize * 0.8))
            f.bezelStyle = .roundedBezel
            f.controlSize = controlSize
            f.focusRingType = .none
            f.usesSingleLineMode = true
            f.cell?.isScrollable = true
            f.target = self
            f.action = #selector(inputSubmitted(_:))
            field = f
        }

        // Close button (top-right). The popup stays until it is closed or replaced by a new translation.
        let closeBtn = ArrowButton(frame: NSRect(x: 0, y: 0, width: round(20 * scale), height: round(20 * scale)))
        if let img = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close") {
            closeBtn.image = img
            closeBtn.imagePosition = .imageOnly
        } else {
            closeBtn.title = "✕"
        }
        closeBtn.isBordered = false
        closeBtn.contentTintColor = NSColor.tertiaryLabelColor
        closeBtn.toolTip = "Close (Esc)"
        closeBtn.target = self
        closeBtn.action = #selector(closeTapped)
        let closeW: CGFloat = 0     // the close button sits in the top-left corner, above the header

        // 2) Width of the content.
        var innerW: CGFloat = 160 * scale
        var minInner: CGFloat = 160 * scale      // narrowest width where every row of buttons still fits
        for (idx, p) in parts.enumerated() {
            let buttonsW = (p.copy?.frame.width ?? 0) + (p.speak != nil ? 6 + (p.speak?.frame.width ?? 0) : 0)
            let topW = (p.header?.frame.width ?? 0) + (p.popup.map { $0.frame.width + 8 } ?? 0)
                + (p.enginePopup.map { $0.frame.width + 8 } ?? 0) + (idx == 0 ? closeW : 0)
            innerW = max(innerW, p.textW, buttonsW, topW)
            minInner = max(minInner, buttonsW, topW)
        }
        let bottomW = bottomButtons.reduce(CGFloat(0)) { $0 + $1.frame.width }
            + CGFloat(max(bottomButtons.count - 1, 0)) * 6
        let widestBottom = bottomButtons.map { $0.frame.width }.max() ?? 0
        minInner = max(minInner, widestBottom)
        if let w = wantedInner {
            if w < minInner - 0.5 {
                // Too narrow for the buttons: lay out again at the narrowest width that works.
                display(sections: newSections, controls: controls, original: original,
                        originalSpeech: originalSpeech, near: point, wordMode: wordMode,
                        capOverride: capOverride, keepFrame: previousFrame,
                        forcedInner: minInner, forceKeep: forceKeep, inPlace: livePanel != nil)
                return
            }
            innerW = w
        } else {
            // Automatic width: the bottom buttons make one row up to a limit, then wrap.
            innerW = max(innerW, min(bottomW, max(innerW, 380 * scale)), widestBottom)
            if field != nil { innerW = max(innerW, 240 * scale) }
        }

        // 3) Place everything, bottom-up (AppKit origin is bottom-left).
        let content = NSVisualEffectView(frame: .zero)
        content.material = .popover
        content.state = .active
        // A mask image gives the blurred background real rounded corners (no white corners).
        content.maskImage = PopupController.roundedMask(radius: PopupController.cornerRadius)

        var cursor = pad
        if !bottomButtons.isEmpty {
            // Buttons flow into as many rows as the width needs.
            var rows: [[NSButton]] = [[]]
            var rowW: CGFloat = 0
            for b in bottomButtons {
                if rowW > 0 && rowW + b.frame.width > innerW + 0.5 {
                    rows.append([])
                    rowW = 0
                }
                rows[rows.count - 1].append(b)
                rowW += b.frame.width + 6
            }
            for row in rows.reversed() {
                var x = pad
                for b in row {
                    b.frame.origin = NSPoint(x: x, y: cursor)
                    content.addSubview(b)
                    x += b.frame.width + 6
                }
                cursor += btnH + 6
            }
            cursor += 2
            let rule = NSBox(frame: NSRect(x: pad, y: cursor, width: innerW, height: 1))
            rule.boxType = .separator
            content.addSubview(rule)
            cursor += 12
        }

        for (i, p) in parts.enumerated().reversed() {
            if let c = p.copy, let s = p.speak {
                c.frame.origin = NSPoint(x: pad, y: cursor)
                s.frame.origin = NSPoint(x: pad + c.frame.width + 6, y: cursor)
                content.addSubview(c)
                content.addSubview(s)
                cursor += btnH + 8
            }

            if let n = p.note {
                n.frame = NSRect(x: pad, y: cursor, width: innerW, height: p.noteH)
                content.addSubview(n)
                cursor += p.noteH + 2
            }

            if p.textH > maxTextH {
                // Very long text: a scrolling area, so the buttons always stay on the screen.
                let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: innerW, height: p.textH))
                tv.isEditable = false
                tv.isSelectable = true
                tv.drawsBackground = false
                tv.textContainerInset = .zero
                tv.textContainer?.lineFragmentPadding = 0
                tv.textContainer?.widthTracksTextView = true
                tv.isVerticallyResizable = true
                tv.isHorizontallyResizable = false
                tv.autoresizingMask = [.width]
                tv.textStorage?.setAttributedString(p.attr)
                let sv = NSScrollView(frame: NSRect(x: pad, y: cursor, width: innerW, height: maxTextH))
                sv.drawsBackground = false
                sv.borderType = .noBorder
                sv.hasVerticalScroller = true
                sv.scrollerStyle = .overlay
                sv.documentView = tv
                content.addSubview(sv)
                cursor += maxTextH
            } else {
                let textLabel = makeTextView(p.attr)
                textLabel.frame = NSRect(x: pad, y: cursor, width: innerW, height: p.textH)
                content.addSubview(textLabel)
                cursor += p.textH
            }

            if p.header != nil || p.popup != nil || p.enginePopup != nil || i == 0 {
                let rowH = max(p.header?.frame.height ?? 0, p.popup?.frame.height ?? 0, p.enginePopup?.frame.height ?? 0)
                let base = cursor + 6
                if let h = p.header {
                    h.frame.origin = NSPoint(x: pad + (i == 0 ? closeW : 0), y: base + (rowH - h.frame.height) / 2)
                    content.addSubview(h)
                }
                var rightEdge = pad + innerW
                if let pb = p.popup {
                    pb.frame.origin = NSPoint(x: rightEdge - pb.frame.width, y: base + (rowH - pb.frame.height) / 2)
                    content.addSubview(pb)
                    rightEdge -= pb.frame.width + 8
                }
                if let ep = p.enginePopup {
                    ep.frame.origin = NSPoint(x: rightEdge - ep.frame.width, y: base + (rowH - ep.frame.height) / 2)
                    content.addSubview(ep)
                }
                cursor += 6 + rowH
            }

            if i > 0 {
                let line = NSBox(frame: NSRect(x: pad, y: cursor + 7, width: innerW, height: 1))
                line.boxType = .separator
                content.addSubview(line)
                cursor += 15
            }
        }

        if let f = field {
            f.frame = NSRect(x: pad, y: cursor + 4, width: innerW, height: f.frame.height)
            content.addSubview(f)
            cursor += f.frame.height + 12
            inputField = f
        }

        // Close button: in the top-left corner, above the language label.
        closeBtn.frame.origin = NSPoint(x: 9, y: cursor + 1)
        content.addSubview(closeBtn)
        cursor += closeBtn.frame.height + 1

        let size = NSSize(width: innerW + pad * 2, height: cursor + pad - 8)
        content.frame = NSRect(origin: .zero, size: size)

        // Glass card: a hairline border follows the rounded corners (it scales with the popup).
        let border = PopupBorderView(frame: NSRect(origin: .zero, size: size))
        content.addSubview(border)

        isConfiguring = true

        // Where should it go? Pinned place, where the user dragged it, or next to the mouse.
        var anchor = point
        if Settings.pinPopup, let tl = Settings.pinnedTopLeft {
            anchor = NSPoint(x: tl.x, y: tl.y - 1)
        } else if reuseFrame, let f = previousFrame {
            anchor = NSPoint(x: f.minX, y: f.maxY - 1)
        }
        let screen = NSScreen.screens.first(where: { NSMouseInRect(anchor, $0.frame, false) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        // Too tall for the screen? Make the long texts scroll instead of shrinking everything.
        let screenLimitH = (visible.height - 8 - 2 * M) / CGFloat(max(Settings.popupScale, 0.6))
        let limitH = Settings.popupMaxHeight > 0 ? min(screenLimitH, Settings.popupMaxHeight) : screenLimitH
        let excess = size.height - limitH
        if excess > 1 {
            let current = maxTextH
            let newCap = max(80, current - excess)
            if newCap < current - 1 && parts.contains(where: { $0.textH > newCap }) {
                display(sections: newSections, controls: controls, original: original,
                        originalSpeech: originalSpeech, near: point, wordMode: wordMode,
                        capOverride: newCap, keepFrame: previousFrame,
                        forcedInner: forcedInner, forceKeep: forceKeep, inPlace: livePanel != nil)
                return
            }
        }

        // The popup opens at the size the user last gave it, but never bigger than the screen.
        let fit = min(1, (visible.height - 8 - 2 * M) / size.height, (visible.width - 8 - 2 * M) / size.width)
        let userScale = min(CGFloat(Settings.popupScale), fit)
        let shown = NSSize(width: size.width * userScale, height: size.height * userScale)
        content.frame = NSRect(origin: NSPoint(x: M, y: M), size: shown)
        content.setBoundsSize(size)

        if let live = livePanel, let host = live.contentView {
            scaledContent?.removeFromSuperview()
            host.addSubview(content, positioned: .below, relativeTo: host.subviews.first)
            baseSize = size
            scaledContent = content
            isConfiguring = true
            var o = NSPoint(x: live.frame.minX + M, y: live.frame.maxY - M - shown.height)
            o.x = min(max(o.x, visible.minX + 4), visible.maxX - shown.width - 4)
            o.y = min(max(o.y, visible.minY + 4), visible.maxY - shown.height - 4)
            live.setFrame(panelRect(NSRect(origin: o, size: shown)), display: true)
            content.frame = NSRect(origin: NSPoint(x: M, y: M), size: shown)
            content.setBoundsSize(size)
            updateHandleCorners(host)
            live.invalidateShadow()
            isConfiguring = false
            return
        }

        let panelSize = NSSize(width: shown.width + 2 * M, height: shown.height + 2 * M)
        let panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: panelSize),
                                  styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        // The popup can be resized from its edges and corners; the content is scaled in proportion.
        let host = ArrowHostView(frame: NSRect(origin: .zero, size: panelSize))
        host.addSubview(content)
        panel.contentView = host
        panel.delegate = self
        panel.isMovableByWindowBackground = true   // drag it anywhere
        panel.onEscape = { [weak self] in DispatchQueue.main.async { self?.close() } }
        addResizeHandles(to: host)
        baseSize = size
        scaledContent = content
        updateHandleCorners(host)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = Settings.popupOnTop ? .floating : .normal
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        var origin = NSPoint(x: point.x + 8, y: point.y - shown.height - 16)
        if Settings.pinPopup, let tl = Settings.pinnedTopLeft {
            origin = NSPoint(x: tl.x, y: tl.y - shown.height)
        } else if reuseFrame, let f = previousFrame {
            origin = NSPoint(x: f.minX, y: f.maxY - shown.height)
        }
        origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - shown.width - 4)
        origin.y = min(max(origin.y, visible.minY + 4), visible.maxY - shown.height - 4)
        panel.setFrameOrigin(NSPoint(x: origin.x - M, y: origin.y - M))
        let fresh = previousFrame == nil
        if fresh { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        if fresh {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                panel.animator().alphaValue = 1
            }
        }
        self.panel = panel
        isConfiguring = false
        if pendingFocus, let f = inputField {
            pendingFocus = false
            panel.makeKey()
            panel.makeFirstResponder(f)
        }

        // The popup stays open when you click elsewhere. It closes with its x button, with Esc after a click on it,
        // and with Esc in any app if the Accessibility permission is allowed (macOS only lets apps see keys then).
        if AXIsProcessTrusted() {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 { DispatchQueue.main.async { self?.close() } }
            }
        }
    }

    @objc private func closeTapped() {
        DispatchQueue.main.async { [weak self] in self?.close() }
    }

    private func updateHandleCorners(_ host: NSView) {
        guard baseSize.width > 0 else { return }
        let r = PopupController.cornerRadius * (host.bounds.width - 2 * PopupController.grab) / baseSize.width
        for case let h as ResizeHandle in host.subviews { h.cornerRadius = r; h.inset = PopupController.grab }
    }

    /// Invisible grab areas on all edges and corners (resize cursor + proportional resizing).
    private func addResizeHandles(to host: NSView) {
        let w = host.bounds.width
        let hgt = host.bounds.height
        let t: CGFloat = PopupController.grab + 5     // edge strips: the margin outside plus 5 points inside
        let c: CGFloat = PopupController.grab + 22    // corner squares
        let specs: [(Int, Int, NSRect, NSView.AutoresizingMask)] = [
            (-1, 0, NSRect(x: 0, y: c, width: t, height: hgt - 2 * c), [.height, .maxXMargin]),
            (1, 0, NSRect(x: w - t, y: c, width: t, height: hgt - 2 * c), [.height, .minXMargin]),
            (0, -1, NSRect(x: c, y: 0, width: w - 2 * c, height: t), [.width, .maxYMargin]),
            (0, 1, NSRect(x: c, y: hgt - t, width: w - 2 * c, height: t), [.width, .minYMargin]),
            (-1, -1, NSRect(x: 0, y: 0, width: c, height: c), [.maxXMargin, .maxYMargin]),
            (1, -1, NSRect(x: w - c, y: 0, width: c, height: c), [.minXMargin, .maxYMargin]),
            (-1, 1, NSRect(x: 0, y: hgt - c, width: c, height: c), [.maxXMargin, .minYMargin]),
            (1, 1, NSRect(x: w - c, y: hgt - c, width: c, height: c), [.minXMargin, .minYMargin])
        ]
        for (h, v, frame, mask) in specs {
            let handle = ResizeHandle(h: h, v: v, frame: frame)
            handle.autoresizingMask = mask
            handle.onBegin = { [weak self] h, v in self?.beginResize(h: h, v: v) }
            handle.onDrag = { [weak self] start, h, v, dx, dy in
                self?.resizePanel(from: start, h: h, v: v, dx: dx, dy: dy)
            }
            handle.onEnd = { [weak self] in self?.endResize() }
            host.addSubview(handle)
        }
    }

    /// Edges change only one size (the content is laid out again when you let go); corners zoom everything.
    private func beginResize(h: Int, v: Int) {
        guard let panel = panel, baseSize.width > 0, h == 0 || v == 0 else { return }
        sideDragScale = (panel.frame.width - 2 * PopupController.grab) / baseSize.width
        sideAxisH = h != 0
        sideAxisV = v != 0
        sideMoved = false
    }

    private func endResize() {
        sideDragScale = nil
        sideMoved = false
    }

    /// Dragging an edge: the content is laid out again at once for the new width / height limit.
    private func resizeSide(from startPanel: NSRect, h: Int, v: Int, dx: CGFloat, dy: CGFloat) {
        guard let panel = panel, let s = sideDragScale, s > 0 else { return }
        let M = PopupController.grab
        let start = cardRect(startPanel)
        let vis = (panel.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if h != 0 {
            let w = min(max(start.width + CGFloat(h) * dx, 200 * s), vis.width - 8 - 2 * M)
            Settings.popupWidth = Double(w / s)
        }
        if v != 0 {
            let hh = min(max(start.height + CGFloat(v) * dy, 120 * s), vis.height - 8 - 2 * M)
            Settings.popupMaxHeight = Double(hh / s)
        }
        sideMoved = true
        display(sections: sections, controls: lastLayout.controls, original: originalText,
                originalSpeech: originalSpeechLang, near: lastLayout.point, wordMode: lastLayout.wordMode,
                keepFrame: cardRect(panel.frame), forceKeep: true, inPlace: true)
        // The side opposite to the dragged one stays where it was.
        let f = cardRect(panel.frame)
        var o = f.origin
        if h == -1 { o.x = start.maxX - f.width } else { o.x = start.minX }
        if v == 1 { o.y = start.minY } else { o.y = start.maxY - f.height }
        isConfiguring = true
        panel.setFrameOrigin(NSPoint(x: o.x - M, y: o.y - M))
        isConfiguring = false
    }

    /// Resizes the popup while keeping its proportions; the opposite side stays where it is.
    private func resizePanel(from startPanel: NSRect, h: Int, v: Int, dx: CGFloat, dy: CGFloat) {
        if h == 0 || v == 0 {
            resizeSide(from: startPanel, h: h, v: v, dx: dx, dy: dy)
            return
        }
        let M = PopupController.grab
        let start = cardRect(startPanel)
        guard let panel = panel, baseSize.width > 0, start.width > 0, start.height > 0 else { return }
        let dw = CGFloat(h) * dx
        let dh = CGFloat(v) * dy
        var factor: CGFloat
        if h != 0 && v != 0 {
            factor = max((start.width + dw) / start.width, (start.height + dh) / start.height)
        } else if h != 0 {
            factor = (start.width + dw) / start.width
        } else {
            factor = (start.height + dh) / start.height
        }
        var newW = min(max(start.width * factor, baseSize.width * 0.6), baseSize.width * 3)
        if let vis = (panel.screen ?? NSScreen.main)?.visibleFrame {
            // Keep the whole popup on the screen.
            newW = min(newW, vis.width - 8 - 2 * M, (vis.height - 8 - 2 * M) * start.width / start.height)
        }
        factor = newW / start.width
        let newH = start.height * factor
        let x = (h == -1) ? start.maxX - newW : start.minX
        let y = (v == 1) ? start.minY : start.maxY - newH
        panel.setFrame(panelRect(NSRect(x: x, y: y, width: newW, height: newH)), display: true)
    }

    /// Invisible margin around the card: the resize handles reach outside the visible border,
    /// so the border is easy to grab from either side.
    static let grab: CGFloat = 8
    private func cardRect(_ panelFrame: NSRect) -> NSRect {
        panelFrame.insetBy(dx: PopupController.grab, dy: PopupController.grab)
    }
    private func panelRect(_ card: NSRect) -> NSRect {
        card.insetBy(dx: -PopupController.grab, dy: -PopupController.grab)
    }

    /// Resizable rounded-rectangle mask for the blurred background.
    static let cornerRadius: CGFloat = 18

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let d = radius * 2 + 1
        let img = NSImage(size: NSSize(width: d, height: d), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        img.resizingMode = .stretch
        return img
    }

    // MARK: Resizing (the content is scaled, not re-laid out)

    func windowDidResize(_ notification: Notification) {
        guard let host = panel?.contentView, let content = scaledContent, baseSize.width > 0 else { return }
        let M = PopupController.grab
        content.frame = host.bounds.insetBy(dx: M, dy: M)
        content.setBoundsSize(baseSize)
        updateHandleCorners(host)
        panel?.invalidateCursorRects(for: content)
        panel?.invalidateShadow()
        // Remember the size the user chose, so the next popups open at the same size.
        if !isConfiguring { Settings.popupScale = Double((host.bounds.width - 2 * M) / baseSize.width) }
    }

    /// Remember where the user dropped the popup (used when "stay where I put it" is on).
    func windowDidMove(_ notification: Notification) {
        guard !isConfiguring, let p = panel else { return }
        userMoved = true
        let M = PopupController.grab
        Settings.pinnedTopLeft = NSPoint(x: p.frame.minX + M, y: p.frame.maxY - M)
    }

    // MARK: Actions

    @objc private func copyTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < sections.count else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(sections[sender.tag].text, forType: .string)
        onCopied?()
        sender.title = "Copied ✓"
    }

    @objc private func languageChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        let section = sender.tag
        guard idx >= 0, idx < Languages.all.count else { return }
        let code = Languages.all[idx].code
        // Run on the next turn: the callback replaces this popup, which must not happen inside its own action.
        DispatchQueue.main.async { [weak self] in
            self?.onLanguageChange?(section, code)
        }
    }

    @objc private func speakTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < sections.count else { return }
        let sec = sections[sender.tag]
        toggleSpeech(text: sec.text, lang: sec.speech, button: sender)
    }

    @objc private func explainGrammarTapped() { requestExplain(.grammar) }

    @objc private func wordDetailsTapped() { requestExplain(.word) }

    private func requestExplain(_ kind: ExplainKind) {
        // Next turn: the callback replaces this popup, which must not happen inside its own button action.
        DispatchQueue.main.async { [weak self] in
            self?.onExplain?(kind)
        }
    }

    @objc private func speakOriginalTapped() {
        toggleSpeech(text: originalText, lang: originalSpeechLang, button: originalButton)
    }

    @objc private func speakOriginal2Tapped() {
        toggleSpeech(text: originalText, lang: originalSpeechLang, button: originalButton2,
                     engine: Settings.secondTTSEngine)
    }

    static let voiceChoices: [(String, TTSEngine)] = [("macOS", .system), ("Google", .google), ("OpenAI", .openai)]

    @objc private func secondVoiceChanged(_ sender: NSPopUpButton) {
        let i = sender.indexOfSelectedItem
        guard i >= 0, i < PopupController.voiceChoices.count else { return }
        stopAllSpeech()
        Settings.secondTTSEngine = PopupController.voiceChoices[i].1
        originalButton2?.isEnabled = Settings.secondTTSEngine != .system
            || (originalSpeechLang.map { AVSpeechSynthesisVoice(language: $0) != nil } ?? false)
    }

    @objc private func secondEngineChanged(_ sender: NSPopUpButton) {
        let i = sender.indexOfSelectedItem
        let all = Engine.allCases
        guard i >= 0, i < all.count else { return }
        let e = all[i]
        DispatchQueue.main.async { [weak self] in self?.onSecondEngineChange?(e) }
    }

    @objc private func sourceChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        let code = idx <= 0 || idx - 1 >= Languages.all.count ? "auto" : Languages.all[idx - 1].code
        DispatchQueue.main.async { [weak self] in self?.onSourceChange?(code) }
    }

    @objc private func inputSubmitted(_ sender: NSTextField) {
        let t = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        pendingFocus = true
        DispatchQueue.main.async { [weak self] in self?.onSubmitText?(t) }
    }

    private var isSpeechActive: Bool {
        synth.isSpeaking || (player?.isPlaying ?? false) || speechTask != nil
    }

    private func stopAllSpeech() {
        synth.stopSpeaking(at: .immediate)
        player?.stop()
        player = nil
        speechTask?.cancel()
        speechTask = nil
    }

    private func speakWithCloud(text: String, lang: String?, button: NSButton?, engine: TTSEngine) {
        button?.title = "Loading…"
        speechTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let code = lang.map { Languages.baseCode($0) } ?? ""
                let cacheKey: String
                switch engine {
                case .openai:
                    cacheKey = "openai|\(Settings.openAIVoice)|\(Settings.openAISpeechModel)|\(text)"
                case .google:
                    cacheKey = "google|\(code)|\(text)"
                default:
                    cacheKey = "system|\(text)"
                }
                let data: Data
                if let cached = self.audioCache[cacheKey] {
                    data = cached
                } else if let saved = AudioDiskCache.get(cacheKey) {
                    data = saved
                    self.audioCache[cacheKey] = saved
                } else {
                    switch engine {
                    case .openai:
                        data = try await CloudVoice.openAIOrGoogle(text, languageCode: code)
                    case .google:
                        if code.isEmpty { throw EngineError(message: "No Google voice for this language.") }
                        data = try await GoogleSpeech.synthesize(text, languageCode: code)
                    default:
                        throw EngineError(message: "Choose a cloud voice engine in the menu.")
                    }
                    if self.audioCache.count > 20 { self.audioCache.removeAll() }
                    self.audioCache[cacheKey] = data
                    AudioDiskCache.set(cacheKey, data, text: text, lang: code, engine: engine.rawValue)
                }
                if Task.isCancelled { return }
                let p = try AVAudioPlayer(data: data)
                p.enableRate = true
                p.rate = Settings.playbackRate
                p.delegate = self
                self.player = p
                self.speechTask = nil
                p.play()
                button?.title = "Stop"
            } catch {
                if Task.isCancelled { return }
                self.speechTask = nil
                self.resetSpeechTitles()
                button?.title = "Voice error"
                button?.toolTip = error.localizedDescription
            }
        }
    }

    private func toggleSpeech(text: String, lang: String?, button: NSButton?, engine: TTSEngine = Settings.ttsEngine) {
        if isSpeechActive {
            stopAllSpeech()
            resetSpeechTitles()
            return
        }
        guard !text.isEmpty else { return }
        if engine != .system {
            speakWithCloud(text: text, lang: lang, button: button, engine: engine)
            return
        }
        let u = AVSpeechUtterance(string: text)
        u.rate = Settings.speechRate
        if let lang = lang {
            let base = Languages.baseCode(lang)
            if let id = Settings.voiceID(for: base), let chosen = AVSpeechSynthesisVoice(identifier: id) {
                u.voice = chosen
            } else {
                u.voice = AVSpeechSynthesisVoice(language: lang)
            }
        }
        synth.speak(u)
        button?.title = "Stop"
    }

    private func resetSpeechTitles() {
        for b in speakButtons { b.title = speakIdle }
        originalButton?.title = originalIdle
        originalButton2?.title = original2Idle
    }

    // MARK: AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        resetSpeechTitles()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        resetSpeechTitles()
    }

    // MARK: AVAudioPlayerDelegate

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        self.player = nil
        resetSpeechTitles()
    }
}
