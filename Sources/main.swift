import AppKit
import ApplicationServices
import AVFoundation
import ServiceManagement

/// Wraps an action so it can be attached to a menu item.
final class Choice: NSObject {
    let apply: () -> Void
    init(_ apply: @escaping () -> Void) { self.apply = apply }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popup = PopupController()
    private let pasteboard = NSPasteboard.general
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var lastCopyTime: Date?
    private var lastChangeTime: Date?
    private var timer: Timer?
    private var settingsController: SettingsWindowController?
    private var mainController: MainWindowController?
    private var lastOriginal = ""
    private var lastPoint = NSPoint.zero
    private var lastResults: [TranslationResult] = []
    private var lastExtra: PopupSection?
    private var lastSecond: PopupSection?    // optional second translation from another engine
    private var secondToken = 0
    /// Increases whenever a new translation / explanation starts, so late answers of older requests are ignored.
    private var generation = 0
    private var askedAccessibility = false
    private let previewSynth = AVSpeechSynthesizer()

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Only one copy may run: the newest one closes any older copies.
        let myPID = ProcessInfo.processInfo.processIdentifier
        let bundleID = Bundle.main.bundleIdentifier ?? "com.local.cmdcctranslate"
        for other in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        where other.processIdentifier != myPID {
            other.terminate()
            // If the old copy does not quit within a moment, force it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if !other.isTerminated { other.forceTerminate() }
            }
        }

        DockIcon.apply()
        Task { @MainActor in await UpdateChecker.check(manual: false) }
        installMainMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = MenuBarIcon.make()
        rebuildMenu()

        popup.onCopied = { [weak self] in self?.resetDetection() }
        popup.onLanguageChange = { [weak self] index, code in self?.retranslate(index: index, to: code) }
        popup.onExplain = { [weak self] kind in self?.explain(kind) }
        popup.onSourceChange = { [weak self] code in self?.changeSource(code) }
        popup.onSecondEngineChange = { [weak self] engine in
            guard let self = self, !self.lastResults.isEmpty else { return }
            Settings.secondEngine = engine
            self.loadSecond(text: self.lastOriginal, results: self.lastResults, force: true)
        }
        popup.onSubmitText = { [weak self] text in
            guard let self = self else { return }
            self.startTranslation(text, near: self.lastPoint, fresh: false)
        }
        lastChangeCount = pasteboard.changeCount
        applyShortcutSettings()

        // Cmd+C twice = the clipboard changes twice within a short time.
        // Watching the clipboard needs no Accessibility / Input Monitoring permission.
        // Common run-loop modes: the check keeps running while a menu is open.
        let t = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Accessory apps have no menu bar of their own; without an Edit menu, Cmd+V/Cmd+C don't work in text fields.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit InsTran", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowItem.submenu = windowMenu

        NSApp.mainMenu = main
    }

    // MARK: Double-copy detection

    private func resetDetection() {
        lastChangeCount = pasteboard.changeCount
        lastCopyTime = nil
        lastChangeTime = nil
    }

    private func tick() {
        let c = pasteboard.changeCount
        guard c != lastChangeCount else { return }
        lastChangeCount = c
        guard Settings.doubleCopyEnabled else { lastCopyTime = nil; lastChangeTime = nil; return }
        let now = Date()
        // Some apps (Acrobat, browsers, Office) write the clipboard several times for ONE Cmd+C.
        // Changes less than 0.12 s after the previous change belong to the same copy.
        let sameCopy = lastChangeTime.map { now.timeIntervalSince($0) < 0.12 } ?? false
        lastChangeTime = now
        if sameCopy { return }
        if let t = lastCopyTime, now.timeIntervalSince(t) < Settings.copyWindow {
            lastCopyTime = nil
            translateClipboard()
        } else {
            lastCopyTime = now
        }
    }

    // MARK: Custom shortcut

    /// Registers (or removes) the user's own shortcut according to the settings.
    private func applyShortcutSettings() {
        HotKeyManager.shared.onPress = { [weak self] in self?.hotkeyPressed() }
        if Settings.hotkeyEnabled {
            let ok = HotKeyManager.shared.register(keyCode: Settings.hotkeyKeyCode,
                                                   modifiers: NSEvent.ModifierFlags(rawValue: Settings.hotkeyModifiers))
            if !ok {
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.messageText = "The shortcut could not be registered"
                    alert.informativeText = "macOS or another app already uses this key combination (or it has no ⌘ ⌥ ⌃ key). Open Settings > Shortcut and choose another one."
                    alert.runModal()
                }
            }
        } else {
            HotKeyManager.shared.unregister()
        }
    }

    private func hotkeyPressed() {
        Task { @MainActor in await self.translateSelection() }
    }

    /// Copies the selected text (needs the Accessibility permission) and translates it.
    /// Without the permission, the text that was copied last is translated instead.
    @MainActor
    private func translateSelection() async {
        let point = NSEvent.mouseLocation
        if AXIsProcessTrusted() {
            // Wait until the shortcut keys are released, or they would mix with the simulated Cmd+C.
            for _ in 0..<40 {
                if NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty { break }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            let before = pasteboard.changeCount
            postCopyKeystroke()
            var changed = false
            for _ in 0..<40 {      // up to 1 second: some apps (Acrobat) copy slowly
                try? await Task.sleep(nanoseconds: 25_000_000)
                if pasteboard.changeCount != before { changed = true; break }
            }
            resetDetection()
            if changed {
                translateClipboard()
            } else {
                popup.show(header: "Nothing was copied",
                           text: "Select some text first, then press the shortcut. If text IS selected: open System Settings > Privacy & Security > Accessibility, remove InsTran with the − button, add it again with +, and restart the app.",
                           speech: nil, near: point)
            }
        } else {
            if !askedAccessibility {
                askedAccessibility = true
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            }
            if let text = pasteboard.string(forType: .string)?.trimmed, !text.isEmpty {
                translateClipboard()
            } else {
                popup.show(header: "Accessibility permission needed",
                           text: "To translate selected text, allow InsTran in System Settings > Privacy & Security > Accessibility. Until then, copy the text first (⌘C) and then press the shortcut.",
                           speech: nil, near: point)
            }
        }
    }

    private func postCopyKeystroke() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 8, keyDown: true)    // 8 = the C key
        let up = CGEvent(keyboardEventSource: src, virtualKey: 8, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    // MARK: Translation

    private func translateClipboard() {
        guard let text = pasteboard.string(forType: .string)?.trimmed, !text.isEmpty else { return }
        Settings.sourceOverride = nil     // a source language chosen in the popup lasts only for that text
        startTranslation(text, near: NSEvent.mouseLocation, fresh: true)
    }

    /// Starts a translation of `text`. `fresh` = a new copy (the popup opens next to the mouse again);
    /// otherwise the popup stays where it is (text typed in the popup, or another source language).
    private func startTranslation(_ text: String, near point: NSPoint, fresh: Bool) {
        generation += 1
        let gen = generation
        lastOriginal = text
        lastPoint = point
        lastResults = []
        lastExtra = nil
        lastSecond = nil
        secondToken += 1
        if fresh { popup.resetPosition() }
        popup.showLoading(near: point)
        if Settings.quickPreview && Settings.engine != .google {
            // Fast Google translation first; the real result replaces it when it arrives.
            Task { @MainActor in
                guard let quick = try? await Translator.quickGoogle(text) else { return }
                guard gen == self.generation, self.popup.isShowing, self.lastResults.isEmpty else { return }
                self.present([quick], original: text, near: point)
            }
        }
        Task { @MainActor in
            do {
                let results = try await Translator.translateAll(text)
                // A newer copy started meanwhile, or the popup was dismissed: drop this answer.
                guard gen == self.generation, self.popup.isShowing else { return }
                self.lastResults = results
                self.present(results, original: text, near: point)
                self.loadSecond(text: text, results: results)
                if Settings.saveHistory {
                    for r in results {
                        History.add(HistoryItem(source: text, translation: r.text,
                                                from: r.sourceName, to: r.targetName, date: Date()))
                    }
                    self.rebuildMenu()
                }
            } catch {
                guard gen == self.generation, self.popup.isShowing else { return }
                self.popup.show(header: "Error", text: error.localizedDescription, speech: nil, near: point)
            }
        }
    }

    private func present(_ results: [TranslationResult], original: String, near point: NSPoint) {
        var sections = results.map { r -> PopupSection in
            let header = r.sourceName.isEmpty ? "→ \(r.targetName)" : "\(r.sourceName) → \(r.targetName)"
            return PopupSection(header: header, text: r.text,
                                speech: Languages.speech(for: r.targetCode), targetCode: r.targetCode,
                                note: r.alternatives)
        }
        if let second = lastSecond { sections.append(second) }
        popup.show(sections: sections, original: original,
                   originalSpeech: Languages.speech(for: results.first?.sourceCode ?? ""), near: point,
                   extra: lastExtra, wordMode: isSingleWord(original))
    }

    /// Optional: the same text translated by a second engine, added below the main translation.
    private func loadSecond(text: String, results: [TranslationResult], force: Bool = false) {
        guard force || (Settings.popupSecondEngine && Settings.secondEngine != Settings.engine),
              let first = results.first else { return }
        secondToken += 1
        let token = secondToken
        let eng = Settings.secondEngine
        let name = eng.title.components(separatedBy: " (").first ?? eng.title
        lastSecond = PopupSection(header: "2nd translation", text: "…", speech: nil, targetCode: "",
                                  controls: false, compact: true, isSecond: true)
        present(lastResults, original: text, near: lastPoint)
        Task { @MainActor in
            let section: PopupSection
            do {
                let r = try await Translator.translateWith(eng, text, target: Settings.secondTargetLang.isEmpty ? first.targetCode : Settings.secondTargetLang)
                section = PopupSection(header: "2nd translation", text: r.text,
                                       speech: Languages.speech(for: r.targetCode), targetCode: r.targetCode,
                                       isSecond: true)
            } catch {
                section = PopupSection(header: "2nd translation", text: "\(name): " + error.localizedDescription,
                                       speech: nil, targetCode: "", controls: false, compact: true, isSecond: true)
            }
            guard token == self.secondToken, self.lastOriginal == text, self.popup.isShowing,
                  !self.lastResults.isEmpty else { return }
            self.lastSecond = section
            self.present(self.lastResults, original: text, near: self.lastPoint)
        }
    }

    /// The user picked another source language in the popup: translate the same text again.
    private func changeSource(_ code: String) {
        let text = lastOriginal
        guard !text.isEmpty else { return }
        Settings.sourceLang = code        // saved: it stays your source language
        startTranslation(text, near: lastPoint, fresh: false)
    }

    private func isSingleWord(_ s: String) -> Bool {
        let t = s.trimmed
        return !t.isEmpty
            && t.count <= 40
            && t.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
            && t.rangeOfCharacter(from: .letters) != nil
    }

    /// Grammar explanation or word details, shown inside the popup below the translations.
    private func explain(_ kind: ExplainKind) {
        let text = lastOriginal
        guard !text.isEmpty, !lastResults.isEmpty else { return }
        generation += 1
        let gen = generation
        let title = kind == .grammar ? "Grammar explanation" : "Word details"
        lastExtra = PopupSection(header: title, text: "…", speech: nil, targetCode: "",
                                 controls: false, compact: true)
        present(lastResults, original: text, near: lastPoint)
        Task { @MainActor in
            let answer: String
            do {
                answer = try await Explainer.explain(text, kind: kind)
            } catch {
                answer = error.localizedDescription
            }
            // Ignore the answer if the popup was dismissed or something newer happened meanwhile.
            guard gen == self.generation, self.popup.isShowing else { return }
            self.lastExtra = PopupSection(header: title, text: answer, speech: nil, targetCode: "",
                                          controls: false, compact: true)
            self.present(self.lastResults, original: text, near: self.lastPoint)
        }
    }

    /// Called when the user picks another language for one of the translations inside the popup.
    private func retranslate(index: Int, to code: String) {
        let text = lastOriginal
        let point = lastPoint
        let current = lastResults
        // The language menu of the second-engine translation: only that block is translated again.
        if index == current.count, lastSecond != nil, !text.isEmpty, !current.isEmpty {
            Settings.secondTargetLang = code     // saved: the second translation keeps this language
            loadSecond(text: text, results: current)
            return
        }
        guard !text.isEmpty, index >= 0, index < current.count else { return }
        if index == 0 { lastSecond = nil; secondToken += 1 }
        generation += 1
        let gen = generation
        popup.showLoading(near: point)
        Task { @MainActor in
            do {
                let r = try await Translator.translate(text, targetOverride: code)
                guard gen == self.generation, self.popup.isShowing else { return }
                var updated = current
                updated[index] = r
                self.lastResults = updated
                self.present(updated, original: text, near: point)
                if index == 0 { self.loadSecond(text: text, results: updated) }
            } catch {
                guard gen == self.generation, self.popup.isShowing else { return }
                self.popup.show(header: "Error", text: error.localizedDescription, speech: nil, near: point)
            }
        }
    }

    /// Plays a short sample (the voice says its own name) when a voice is picked from the menu.
    private func previewVoice(_ v: AVSpeechSynthesisVoice) {
        previewSynth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: v.name)
        u.voice = v
        u.rate = Settings.speechRate
        previewSynth.speak(u)
    }

    /// Clicking the Dock icon (when it is shown) opens the translator window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if Settings.showInDock && !flag { openMainWindow() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        TranslationCache.flush()
    }

    // MARK: Windows

    private func openSettings(tab: Int? = nil) {
        if settingsController == nil {
            let c = SettingsWindowController()
            c.onChange = { [weak self] in
                self?.applyShortcutSettings()
                self?.rebuildMenu()
                self?.mainController?.syncControls()
            }
            settingsController = c
        }
        settingsController?.present(tab: tab)
    }

    private func openMainWindow(translating text: String? = nil) {
        if mainController == nil {
            let c = MainWindowController()
            c.onSettingsChanged = { [weak self] in self?.rebuildMenu() }
            c.onHistoryChanged = { [weak self] in self?.rebuildMenu() }
            c.onCopied = { [weak self] in self?.resetDetection() }
            c.onOpenSettings = { [weak self] in self?.openSettings() }
            mainController = c
        }
        if let text = text {
            mainController?.translate(text: text)
        } else {
            mainController?.present()
        }
    }

    // MARK: Menu

    private func item(_ title: String, checked: Bool = false, apply: @escaping () -> Void) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: #selector(runChoice(_:)), keyEquivalent: "")
        it.target = self
        it.representedObject = Choice(apply)
        it.state = checked ? .on : .off
        return it
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let m = NSMenu(title: title)
        for i in items { m.addItem(i) }
        parent.submenu = m
        return parent
    }

    @objc private func runChoice(_ sender: NSMenuItem) {
        (sender.representedObject as? Choice)?.apply()
        rebuildMenu()
        mainController?.syncControls()
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let openItem = item("Open translator window…") { [weak self] in self?.openMainWindow() }
        openItem.keyEquivalent = "t"
        menu.addItem(openItem)
        menu.addItem(item("Translate clipboard in window") { [weak self] in
            if let text = NSPasteboard.general.string(forType: .string)?.trimmed, !text.isEmpty {
                self?.openMainWindow(translating: text)
            } else {
                self?.openMainWindow()
            }
        })
        menu.addItem(.separator())

        // Target language
        menu.addItem(submenu("Translate to", Languages.all.map { l in
            item(l.name, checked: l.code == Settings.targetLang) { Settings.targetLang = l.code }
        }))

        // Second translation (shown together with the first)
        var secondItems = [item("None", checked: Settings.secondLang.isEmpty) { Settings.secondLang = "" }]
        secondItems += Languages.all.map { l in
            item(l.name, checked: l.code == Settings.secondLang) { Settings.secondLang = l.code }
        }
        menu.addItem(submenu("Also show in (second translation)", secondItems))
        menu.addItem(item("Show alternative translations for words", checked: Settings.showAlternatives) {
            Settings.showAlternatives.toggle()
        })

        // Source language
        var fromItems = [item("Auto-detect", checked: Settings.sourceLang == "auto") { Settings.sourceLang = "auto" }]
        fromItems += Languages.all.map { l in
            item(l.name, checked: l.code == Settings.sourceLang) { Settings.sourceLang = l.code }
        }
        menu.addItem(submenu("Translate from", fromItems))

        // Fallback language
        menu.addItem(submenu("If text is already in target, translate to", Languages.all.map { l in
            item(l.name, checked: l.code == Settings.fallbackLang) { Settings.fallbackLang = l.code }
        }))

        // Engine
        menu.addItem(submenu("Engine", Engine.allCases.map { e in
            item(e.title, checked: e == Settings.engine) { Settings.engine = e }
        }))

        // Where the popup appears
        menu.addItem(submenu("Popup position", [
            item("Follow the mouse", checked: !Settings.pinPopup) { Settings.pinPopup = false },
            item("Stay where I put it (drag the popup)", checked: Settings.pinPopup) { Settings.pinPopup = true },
            .separator(),
            item("Keep above other windows", checked: Settings.popupOnTop) { Settings.popupOnTop.toggle() },
            item("Focus when the mouse is over it", checked: Settings.popupFocusOnHover) { Settings.popupFocusOnHover.toggle() },
            .separator(),
            item("Reset popup size") { Settings.popupScale = 1; Settings.popupWidth = 0; Settings.popupMaxHeight = 0 }
        ]))

        // Text size of the popup
        let sizes: [(String, CGFloat)] = [("Small", 14), ("Medium", 16), ("Large", 18), ("Extra large", 22), ("Huge", 26)]
        menu.addItem(submenu("Text size", sizes.map { s in
            item(s.0, checked: abs(Settings.fontSize - s.1) < 0.5) { Settings.fontSize = s.1 }
        }))

        // Voice engine (system voices, Google or OpenAI)
        menu.addItem(submenu("Voice engine", [
            item("System voices (free)", checked: Settings.ttsEngine == .system) { Settings.ttsEngine = .system },
            item("Google (free, no API key)", checked: Settings.ttsEngine == .google) { Settings.ttsEngine = .google },
            item("OpenAI (natural, needs API key)", checked: Settings.ttsEngine == .openai) { Settings.ttsEngine = .openai }
        ]))

        // Voice per language (system voices)
        var voiceMenus: [NSMenuItem] = []
        for l in Languages.all where !l.speech.isEmpty {
            let voices = AVSpeechSynthesisVoice.speechVoices()
                .filter { Languages.baseCode($0.language) == l.code }
                .sorted { $0.name < $1.name }
            var voiceItems = [item("Default", checked: Settings.voiceID(for: l.code) == nil) {
                Settings.setVoiceID(nil, for: l.code)
            }]
            for v in voices {
                var quality = ""
                switch v.quality {
                case .premium: quality = " (Premium)"
                case .enhanced: quality = " (Enhanced)"
                default: break
                }
                let title = "\(v.name) – \(v.language)\(quality)"
                let chosen = Settings.voiceID(for: l.code) == v.identifier
                voiceItems.append(item(title, checked: chosen) { [weak self] in
                    Settings.setVoiceID(v.identifier, for: l.code)
                    self?.previewVoice(v)
                })
            }
            voiceMenus.append(submenu(l.name, voiceItems))
        }
        menu.addItem(submenu("Voice", voiceMenus))

        // Speech speed
        let rates: [(String, Float)] = [("Slow", 0.4), ("Normal", 0.5), ("Fast", 0.6)]
        menu.addItem(submenu("Speech speed", rates.map { r in
            item(r.0, checked: abs(Settings.speechRate - r.1) < 0.01) { Settings.speechRate = r.1 }
        }))

        // Double-copy speed
        let speeds: [(String, Double)] = [("Fast (0.4 s)", 0.4), ("Normal (0.6 s)", 0.6), ("Slow (0.9 s)", 0.9)]
        menu.addItem(submenu("Double-copy speed", speeds.map { s in
            item(s.0, checked: abs(Settings.copyWindow - s.1) < 0.01) { Settings.copyWindow = s.1 }
        }))

        menu.addItem(.separator())

        // History
        var historyItems: [NSMenuItem] = []
        let history = History.load()
        if history.isEmpty {
            let empty = NSMenuItem(title: "No history yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            historyItems.append(empty)
        } else {
            for h in history {
                let oneLine = h.translation.replacingOccurrences(of: "\n", with: " ")
                let title = String(oneLine.prefix(45))
                let it = item(title) { [weak self] in
                    guard let self = self else { return }
                    let code = Languages.code(forName: h.to) ?? Settings.targetLang
                    let r = TranslationResult(text: h.translation, sourceName: h.from,
                                              sourceCode: Languages.code(forName: h.from) ?? "",
                                              targetName: h.to, targetCode: code)
                    let point = NSEvent.mouseLocation
                    self.generation += 1
                    self.popup.resetPosition()
                    self.lastOriginal = h.source
                    self.lastPoint = point
                    self.lastResults = [r]
                    self.lastExtra = nil
                    self.lastSecond = nil
                    self.secondToken += 1
                    self.present([r], original: h.source, near: point)
                }
                it.toolTip = h.source
                historyItems.append(it)
            }
        }
        historyItems.append(.separator())
        historyItems.append(item("Save history", checked: Settings.saveHistory) {
            Settings.saveHistory.toggle()
        })
        historyItems.append(item("Clear history") { History.clear() })
        menu.addItem(submenu("History", historyItems))

        menu.addItem(.separator())

        menu.addItem(item("Launch at login", checked: LoginItem.isOn) {
            LoginItem.set(!LoginItem.isOn)
        })

        menu.addItem(item("Show icon in the Dock", checked: Settings.showInDock) {
            Settings.showInDock.toggle()
            DockIcon.apply()
        })

        menu.addItem(item("Save translations and audio (offline)", checked: Settings.persistCache) {
            Settings.persistCache.toggle()
        })

        menu.addItem(item("German nouns: der/die/das and plural", checked: Settings.germanNounInfo) {
            Settings.germanNounInfo.toggle()
        })

        menu.addItem(item("Quick preview first (sends text to Google)", checked: Settings.quickPreview) {
            Settings.quickPreview.toggle()
        })

        menu.addItem(item("Check for updates…") {
            Task { @MainActor in await UpdateChecker.check(manual: true) }
        })

        menu.addItem(item("Change shortcut…") { [weak self] in self?.openSettings(tab: 1) })
        let settingsItem = item("Settings…") { [weak self] in self?.openSettings() }
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
let delegate = AppDelegate()
app.delegate = delegate
app.run()
