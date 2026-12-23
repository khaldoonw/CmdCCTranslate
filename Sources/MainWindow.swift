import AppKit
import AVFoundation

/// The main translator window: type or paste text, pick languages and engine, read the result.
final class MainWindowController: NSWindowController {
    var onSettingsChanged: (() -> Void)?
    var onCopied: (() -> Void)?
    var onHistoryChanged: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    private let bag = ClosureBag()
    private let input = NSTextView()
    private let output = NSTextView()
    private var fromPopup: NSPopUpButton!
    private var toPopup: NSPopUpButton!
    private var alsoPopup: NSPopUpButton!
    private var enginePopup: NSPopUpButton!
    private let historyButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let statusLabel = NSTextField(labelWithString: "")

    private var results: [TranslationResult] = []
    private var originalText = ""
    private var extraText = ""
    private var translateTask: Task<Void, Never>?

    private let synth = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var speechTask: Task<Void, Never>?

    init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 600),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "CmdCC Translate"
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 640, height: 480)
        super.init(window: win)
        if let content = win.contentView { buildUI(in: content) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Layout

    private func button(_ title: String, x: CGFloat, y: CGFloat, w: CGFloat,
                        mask: NSView.AutoresizingMask, _ action: @escaping () -> Void) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.bezelStyle = .rounded
        b.frame = NSRect(x: x, y: y, width: w, height: 28)
        b.autoresizingMask = mask
        bag.bind(b, action)
        return b
    }

    private func buildUI(in view: NSView) {
        let top: NSView.AutoresizingMask = [.minYMargin]
        let langNames = Languages.all.map { $0.name }

        // Row 1: languages
        view.addSubview(UI.label("From", frame: NSRect(x: 20, y: 562, width: 40, height: 18)).with(top))
        fromPopup = UI.popup(["Auto-detect"] + langNames, selected: 0, frame: NSRect(x: 60, y: 558, width: 140, height: 26))
        fromPopup.autoresizingMask = top
        view.addSubview(fromPopup)
        bag.bind(fromPopup) { [weak self] in
            guard let self = self else { return }
            let i = self.fromPopup.indexOfSelectedItem
            Settings.sourceLang = i <= 0 ? "auto" : Languages.all[i - 1].code
            self.onSettingsChanged?()
        }

        view.addSubview(button("⇄", x: 206, y: 557, w: 40, mask: top) { [weak self] in self?.swapLanguages() })

        view.addSubview(UI.label("To", frame: NSRect(x: 256, y: 562, width: 24, height: 18)).with(top))
        toPopup = UI.popup(langNames, selected: 0, frame: NSRect(x: 282, y: 558, width: 140, height: 26))
        toPopup.autoresizingMask = top
        view.addSubview(toPopup)
        bag.bind(toPopup) { [weak self] in
            guard let self = self else { return }
            let i = self.toPopup.indexOfSelectedItem
            if i >= 0 && i < Languages.all.count { Settings.targetLang = Languages.all[i].code }
            self.onSettingsChanged?()
        }

        view.addSubview(UI.label("Also in", frame: NSRect(x: 436, y: 562, width: 50, height: 18)).with(top))
        alsoPopup = UI.popup(["None"] + langNames, selected: 0, frame: NSRect(x: 490, y: 558, width: 150, height: 26))
        alsoPopup.autoresizingMask = top
        view.addSubview(alsoPopup)
        bag.bind(alsoPopup) { [weak self] in
            guard let self = self else { return }
            let i = self.alsoPopup.indexOfSelectedItem
            Settings.secondLang = i <= 0 ? "" : Languages.all[i - 1].code
            self.onSettingsChanged?()
        }

        // Row 2: engine, history, settings
        view.addSubview(UI.label("Engine", frame: NSRect(x: 20, y: 526, width: 50, height: 18)).with(top))
        enginePopup = UI.popup(Engine.allCases.map { $0.title }, selected: 0, frame: NSRect(x: 74, y: 522, width: 170, height: 26))
        enginePopup.autoresizingMask = top
        view.addSubview(enginePopup)
        bag.bind(enginePopup) { [weak self] in
            guard let self = self else { return }
            let i = self.enginePopup.indexOfSelectedItem
            let all = Engine.allCases
            if i >= 0 && i < all.count { Settings.engine = all[i] }
            self.onSettingsChanged?()
        }

        historyButton.frame = NSRect(x: 256, y: 522, width: 150, height: 26)
        historyButton.autoresizingMask = top
        view.addSubview(historyButton)

        view.addSubview(button("Settings…", x: 640, y: 521, w: 100, mask: [.minYMargin, .minXMargin]) { [weak self] in
            self?.onOpenSettings?()
        })

        // Input
        let inputScroll = UI.textArea(input, frame: NSRect(x: 20, y: 370, width: 720, height: 140), editable: true)
        inputScroll.autoresizingMask = [.width, .minYMargin]
        view.addSubview(inputScroll)

        // Action row
        let translate = button("Translate", x: 20, y: 332, w: 120, mask: top) { [weak self] in self?.translateTapped() }
        translate.keyEquivalent = "\r"
        translate.keyEquivalentModifierMask = [.command]
        translate.toolTip = "Cmd + Return"
        view.addSubview(translate)

        view.addSubview(button("Clear", x: 146, y: 332, w: 70, mask: top) { [weak self] in self?.clearTapped() })
        view.addSubview(button("Hear original", x: 222, y: 332, w: 120, mask: top) { [weak self] in
            guard let self = self else { return }
            let text = self.input.string.trimmed
            var lang = self.results.first.flatMap { Languages.speech(for: $0.sourceCode) }
            if Settings.sourceLang != "auto" { lang = Languages.speech(for: Settings.sourceLang) }
            self.speak(text, lang: lang)
        })

        statusLabel.frame = NSRect(x: 352, y: 337, width: 388, height: 18)
        statusLabel.textColor = NSColor.secondaryLabelColor
        statusLabel.autoresizingMask = [.minYMargin, .width]
        statusLabel.lineBreakMode = .byTruncatingTail
        view.addSubview(statusLabel)

        // Output
        let outputScroll = UI.textArea(output, frame: NSRect(x: 20, y: 60, width: 720, height: 262), editable: false)
        output.isRichText = true
        outputScroll.autoresizingMask = [.width, .height]
        view.addSubview(outputScroll)

        // Bottom row
        let bottom: NSView.AutoresizingMask = []
        view.addSubview(button("Copy", x: 20, y: 18, w: 80, mask: bottom) { [weak self] in
            guard let self = self, let first = self.results.first else { return }
            self.copyToClipboard(first.text)
        })
        view.addSubview(button("Copy all", x: 106, y: 18, w: 90, mask: bottom) { [weak self] in
            guard let self = self, !self.results.isEmpty else { return }
            self.copyToClipboard(self.results.map { $0.text }.joined(separator: "\n\n"))
        })
        view.addSubview(button("Hear", x: 202, y: 18, w: 80, mask: bottom) { [weak self] in
            guard let self = self, let first = self.results.first else { return }
            self.speak(first.text, lang: Languages.speech(for: first.targetCode))
        })
        view.addSubview(button("Explain grammar", x: 288, y: 18, w: 140, mask: bottom) { [weak self] in
            self?.explainTapped()
        })
    }

    // MARK: Showing the window

    func present() {
        syncControls()
        rebuildHistory()
        NSApp.activate(ignoringOtherApps: true)
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(input)
    }

    /// Fills the window with a text and translates it (used for the "translate clipboard" shortcut in the menu).
    func translate(text: String) {
        present()
        input.string = text
        translateTapped()
    }

    /// Reads the current settings into the pop-up buttons.
    func syncControls() {
        let langs = Languages.all
        let src = Settings.sourceLang
        if src == "auto" {
            fromPopup.selectItem(at: 0)
        } else if let i = langs.firstIndex(where: { $0.code == src }) {
            fromPopup.selectItem(at: i + 1)
        }
        if let i = langs.firstIndex(where: { $0.code == Settings.targetLang }) { toPopup.selectItem(at: i) }
        if Settings.secondLang.isEmpty {
            alsoPopup.selectItem(at: 0)
        } else if let i = langs.firstIndex(where: { $0.code == Settings.secondLang }) {
            alsoPopup.selectItem(at: i + 1)
        }
        if let i = Engine.allCases.firstIndex(of: Settings.engine) { enginePopup.selectItem(at: i) }
        input.font = NSFont.systemFont(ofSize: Settings.fontSize)
        if !results.isEmpty { render() }
    }

    private func rebuildHistory() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "History", action: nil, keyEquivalent: ""))
        let items = History.load()
        if items.isEmpty {
            let empty = NSMenuItem(title: "No history yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        for h in items {
            let oneLine = h.translation.replacingOccurrences(of: "\n", with: " ")
            let it = NSMenuItem(title: String(oneLine.prefix(50)), action: nil, keyEquivalent: "")
            let t = ClosureTarget { [weak self] in self?.loadHistory(h) }
            it.target = t
            it.action = #selector(ClosureTarget.fire(_:))
            it.representedObject = t   // keeps the target alive as long as the item exists
            it.toolTip = h.source
            menu.addItem(it)
        }
        historyButton.menu = menu
    }

    private func loadHistory(_ h: HistoryItem) {
        let code = Languages.code(forName: h.to) ?? Settings.targetLang
        let r = TranslationResult(text: h.translation, sourceName: h.from,
                                  sourceCode: Languages.code(forName: h.from) ?? "",
                                  targetName: h.to, targetCode: code)
        input.string = h.source
        originalText = h.source
        results = [r]
        extraText = ""
        render()
    }

    // MARK: Actions

    private func swapLanguages() {
        let target = Settings.targetLang
        var source = Settings.sourceLang
        if source == "auto" {
            // Use the language that was detected in the last translation.
            guard let detected = results.first?.sourceCode, !detected.isEmpty else {
                statusLabel.stringValue = "Pick a source language first, or translate once."
                return
            }
            source = Languages.baseCode(detected)
        }
        guard Languages.all.contains(where: { $0.code == source }) else {
            statusLabel.stringValue = "Can't swap: that source language is not in the list."
            return
        }
        guard source != target else { return }
        Settings.sourceLang = target
        Settings.targetLang = source
        syncControls()
        onSettingsChanged?()
    }

    private func clearTapped() {
        translateTask?.cancel()
        stopSpeech()
        input.string = ""
        results = []
        originalText = ""
        extraText = ""
        output.string = ""
        statusLabel.stringValue = ""
        window?.makeFirstResponder(input)
    }

    private func translateTapped() {
        let text = input.string.trimmed
        guard !text.isEmpty else { return }
        translateTask?.cancel()
        statusLabel.stringValue = "Translating…"
        extraText = ""
        translateTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let r = try await Translator.translateAll(text)
                if Task.isCancelled { return }
                self.results = r
                self.originalText = text
                self.statusLabel.stringValue = ""
                self.render()
                if Settings.saveHistory {
                    for item in r {
                        History.add(HistoryItem(source: text, translation: item.text,
                                                from: item.sourceName, to: item.targetName, date: Date()))
                    }
                    self.rebuildHistory()
                    self.onHistoryChanged?()
                }
            } catch {
                if Task.isCancelled { return }
                self.statusLabel.stringValue = ""
                self.showError(error.localizedDescription)
            }
        }
    }

    private func explainTapped() {
        let text = originalText
        guard !text.isEmpty, !results.isEmpty else { return }
        extraText = "…"
        render()
        Task { @MainActor [weak self] in
            let answer: String
            do {
                answer = try await Explainer.explain(text, kind: .grammar)
            } catch {
                answer = error.localizedDescription
            }
            guard let self = self, text == self.originalText else { return }
            self.extraText = answer
            self.render()
        }
    }

    private func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        onCopied?()
        statusLabel.stringValue = "Copied ✓"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.statusLabel.stringValue == "Copied ✓" { self?.statusLabel.stringValue = "" }
        }
    }

    // MARK: Output

    private func showError(_ message: String) {
        output.textStorage?.setAttributedString(NSAttributedString(string: message, attributes: [
            .font: NSFont.systemFont(ofSize: Settings.fontSize),
            .foregroundColor: NSColor.systemRed
        ]))
    }

    private func render() {
        let size = Settings.fontSize
        let out = NSMutableAttributedString()

        func add(_ s: String, font: NSFont, color: NSColor, space: CGFloat) {
            let rtl = UI.isRTL(s)
            let para = NSMutableParagraphStyle()
            para.alignment = rtl ? .right : .left
            para.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            para.paragraphSpacing = space
            out.append(NSAttributedString(string: s + "\n", attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: para
            ]))
        }

        for r in results {
            let header = r.sourceName.isEmpty ? "→ \(r.targetName)" : "\(r.sourceName) → \(r.targetName)"
            add(header, font: NSFont.systemFont(ofSize: max(11, size * 0.7), weight: .semibold),
                color: NSColor.controlAccentColor, space: 2)
            add(r.text, font: NSFont.systemFont(ofSize: size), color: NSColor.labelColor,
                space: r.alternatives.isEmpty ? 18 : 6)
            if !r.alternatives.isEmpty {
                add(r.alternatives, font: NSFont.systemFont(ofSize: max(11, size * 0.75)),
                    color: NSColor.secondaryLabelColor, space: 18)
            }
        }
        if !extraText.isEmpty {
            add("Grammar explanation", font: NSFont.systemFont(ofSize: max(11, size * 0.7), weight: .semibold),
                color: NSColor.controlAccentColor, space: 2)
            add(extraText, font: NSFont.systemFont(ofSize: size * 0.85), color: NSColor.labelColor, space: 6)
        }
        output.textStorage?.setAttributedString(out)
    }

    // MARK: Speech

    private func stopSpeech() {
        synth.stopSpeaking(at: .immediate)
        player?.stop()
        player = nil
        speechTask?.cancel()
        speechTask = nil
    }

    private func speak(_ text: String, lang: String?) {
        if synth.isSpeaking || (player?.isPlaying ?? false) || speechTask != nil {
            stopSpeech()
            statusLabel.stringValue = ""
            return
        }
        guard !text.isEmpty else { return }

        if Settings.ttsEngine == .system {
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
            return
        }

        statusLabel.stringValue = "Loading voice…"
        speechTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let code = lang.map { Languages.baseCode($0) } ?? ""
                let data: Data
                switch Settings.ttsEngine {
                case .openai:
                    data = try await CloudVoice.openAIOrGoogle(text, languageCode: code)
                case .google:
                    if code.isEmpty { throw EngineError(message: "No Google voice for this language.") }
                    data = try await GoogleSpeech.synthesize(text, languageCode: code)
                case .system:
                    return
                }
                if Task.isCancelled { return }
                let p = try AVAudioPlayer(data: data)
                p.enableRate = true
                p.rate = Settings.playbackRate
                self.player = p
                self.speechTask = nil
                self.statusLabel.stringValue = ""
                p.play()
            } catch {
                if Task.isCancelled { return }
                self.speechTask = nil
                self.statusLabel.stringValue = "Voice error: \(error.localizedDescription)"
            }
        }
    }
}

private extension NSView {
    /// Sets the autoresizing mask and returns the view (handy when adding labels).
    func with(_ mask: NSView.AutoresizingMask) -> Self {
        autoresizingMask = mask
        return self
    }
}
