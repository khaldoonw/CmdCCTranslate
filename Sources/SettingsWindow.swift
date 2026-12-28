import AppKit
import ApplicationServices
import AVFoundation
import ServiceManagement

/// Settings window with three tabs: General, Voice, AI & keys.
/// Pop-ups and check boxes apply immediately; text fields are saved with the Save button.
final class SettingsWindowController: NSWindowController {
    var onChange: (() -> Void)?

    private let bag = ClosureBag()
    private let savedWindow = SavedWindowController()
    private var refreshers: [() -> Void] = []

    private let deeplKey = NSSecureTextField()
    private let openaiKey = NSSecureTextField()
    private let claudeKey = NSSecureTextField()
    private let openaiModel = NSTextField()
    private let openaiVoice = NSTextField()
    private let openaiSpeechModel = NSTextField()
    private let claudeModel = NSTextField()
    private let instructionsView = NSTextView()
    private let glossaryView = NSTextView()

    private var tabs = NSTabView()
    private var recorder: Any?          // key monitor while a new shortcut is being recorded
    private let shortcutButton = NSButton(title: "", target: nil, action: nil)
    private let previewSynth = AVSpeechSynthesizer()
    private var voiceLang = "ar"
    private var voiceChoices: [AVSpeechSynthesisVoice] = []
    private let voicePopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private let top: CGFloat = 420

    init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 580),
                           styleMask: [.titled, .closable],
                           backing: .buffered, defer: false)
        win.title = "InsTran – Settings"
        win.isReleasedWhenClosed = false
        super.init(window: win)
        if let content = win.contentView { buildUI(in: content) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Building blocks

    private func row(_ title: String, _ control: NSView, y: CGFloat, in page: NSView, width: CGFloat = 270) {
        page.addSubview(UI.label(title, frame: NSRect(x: 16, y: y + 2, width: 170, height: 20)))
        control.frame = NSRect(x: 190, y: y, width: width, height: control is NSPopUpButton ? 26 : 22)
        page.addSubview(control)
    }

    private func languagePopup(extra: (title: String, code: String)?,
                               get: @escaping () -> String,
                               set: @escaping (String) -> Void) -> NSPopUpButton {
        let offset = extra == nil ? 0 : 1
        let titles = (extra.map { [$0.title] } ?? []) + Languages.all.map { $0.name }
        let p = UI.popup(titles, selected: 0, frame: .zero)
        refreshers.append { [weak p] in
            let cur = get()
            if let e = extra, cur == e.code {
                p?.selectItem(at: 0)
            } else if let i = Languages.all.firstIndex(where: { $0.code == cur }) {
                p?.selectItem(at: i + offset)
            }
        }
        bag.bind(p) { [weak self, weak p] in
            guard let p = p else { return }
            let i = p.indexOfSelectedItem
            if let e = extra, i == 0 {
                set(e.code)
            } else if i - offset >= 0 && i - offset < Languages.all.count {
                set(Languages.all[i - offset].code)
            }
            self?.onChange?()
        }
        return p
    }

    private func optionPopup(_ titles: [String], current: @escaping () -> Int,
                             set: @escaping (Int) -> Void) -> NSPopUpButton {
        let p = UI.popup(titles, selected: 0, frame: .zero)
        refreshers.append { [weak p] in
            let i = current()
            if i >= 0 && i < titles.count { p?.selectItem(at: i) }
        }
        bag.bind(p) { [weak self, weak p] in
            guard let p = p else { return }
            set(p.indexOfSelectedItem)
            self?.onChange?()
        }
        return p
    }

    private func checkbox(_ title: String, get: @escaping () -> Bool, set: @escaping (Bool) -> Void) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        refreshers.append { [weak b] in b?.state = get() ? .on : .off }
        bag.bind(b) { [weak self, weak b] in
            set(b?.state == .on)
            self?.onChange?()
            self?.refreshAll()
        }
        return b
    }

    private func refreshAll() { refreshers.forEach { $0() } }

    // MARK: Tabs

    private func buildUI(in view: NSView) {
        tabs.frame = NSRect(x: 10, y: 52, width: 500, height: 518)

        let general = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 470))
        buildGeneral(general)
        let shortcut = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 470))
        buildShortcut(shortcut)
        let voice = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 470))
        buildVoice(voice)
        let ai = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 470))
        buildAI(ai)
        let more = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 470))
        buildMore(more)
        let popupPage = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 470))
        buildPopupExtras(popupPage)
        let glossary = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 470))
        buildGlossary(glossary)

        for (title, page) in [("General", general), ("Shortcut", shortcut), ("Voice", voice), ("AI & keys", ai), ("More", more), ("Popup", popupPage), ("Glossary", glossary)] {
            let item = NSTabViewItem(identifier: title)
            item.label = title
            item.view = page
            tabs.addTabViewItem(item)
        }
        view.addSubview(tabs)

        let note = NSTextField(wrappingLabelWithString: "API keys are stored only on this Mac, in a private file in your user folder.")
        note.font = NSFont.systemFont(ofSize: 11)
        note.textColor = NSColor.secondaryLabelColor
        note.frame = NSRect(x: 20, y: 14, width: 370, height: 30)
        view.addSubview(note)

        let save = NSButton(title: "Save", target: self, action: #selector(saveTapped))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        save.frame = NSRect(x: 410, y: 14, width: 90, height: 32)
        view.addSubview(save)
    }

    private func buildGeneral(_ page: NSView) {
        row("Translate to", languagePopup(extra: nil,
            get: { Settings.targetLang }, set: { Settings.targetLang = $0 }), y: top, in: page)

        row("Also show in", languagePopup(extra: (title: "None", code: ""),
            get: { Settings.secondLang }, set: { Settings.secondLang = $0 }), y: top - 35, in: page)

        row("Translate from", languagePopup(extra: (title: "Auto-detect", code: "auto"),
            get: { Settings.sourceLang }, set: { Settings.sourceLang = $0 }), y: top - 70, in: page)

        row("If already in target, use", languagePopup(extra: nil,
            get: { Settings.fallbackLang }, set: { Settings.fallbackLang = $0 }), y: top - 105, in: page)

        let engines = Engine.allCases
        row("Translation engine", optionPopup(engines.map { $0.title },
            current: { engines.firstIndex(of: Settings.engine) ?? 0 },
            set: { if $0 >= 0 && $0 < engines.count { Settings.engine = engines[$0] } }), y: top - 140, in: page)

        let sizes: [(String, CGFloat)] = [("Small", 14), ("Medium", 16), ("Large", 18), ("Extra large", 22), ("Huge", 26)]
        row("Text size", optionPopup(sizes.map { $0.0 },
            current: { sizes.firstIndex(where: { abs(Settings.fontSize - $0.1) < 0.5 }) ?? 2 },
            set: { if $0 >= 0 && $0 < sizes.count { Settings.fontSize = sizes[$0].1 } }), y: top - 175, in: page)

        let speeds: [(String, Double)] = [("Fast (0.4 s)", 0.4), ("Normal (0.6 s)", 0.6), ("Slow (0.9 s)", 0.9)]
        row("Double-copy speed", optionPopup(speeds.map { $0.0 },
            current: { speeds.firstIndex(where: { abs(Settings.copyWindow - $0.1) < 0.01 }) ?? 1 },
            set: { if $0 >= 0 && $0 < speeds.count { Settings.copyWindow = speeds[$0].1 } }), y: top - 210, in: page)

        let positions = ["Follow the mouse", "Stay where I put it"]
        row("Popup position", optionPopup(positions,
            current: { Settings.pinPopup ? 1 : 0 },
            set: { Settings.pinPopup = ($0 == 1) }), y: top - 245, in: page)

        let alt = checkbox("Show alternative translations for words",
                           get: { Settings.showAlternatives }, set: { Settings.showAlternatives = $0 })
        alt.frame = NSRect(x: 190, y: top - 290, width: 280, height: 20)
        page.addSubview(alt)

        let hist = checkbox("Save translation history",
                            get: { Settings.saveHistory }, set: { Settings.saveHistory = $0 })
        hist.frame = NSRect(x: 190, y: top - 318, width: 280, height: 20)
        page.addSubview(hist)

        let login = checkbox("Launch at login",
                             get: { LoginItem.isOn },
                             set: { LoginItem.set($0) })
        login.frame = NSRect(x: 190, y: top - 346, width: 280, height: 20)
        page.addSubview(login)

        let clear = NSButton(title: "Clear history", target: nil, action: nil)
        clear.bezelStyle = .rounded
        clear.frame = NSRect(x: 190, y: top - 392, width: 130, height: 28)
        bag.bind(clear) { [weak self] in
            History.clear()
            self?.onChange?()
        }
        page.addSubview(clear)

        let resetSize = NSButton(title: "Reset popup size", target: nil, action: nil)
        resetSize.bezelStyle = .rounded
        resetSize.frame = NSRect(x: 326, y: top - 392, width: 138, height: 28)
        bag.bind(resetSize) { Settings.popupScale = 1; Settings.popupWidth = 0; Settings.popupMaxHeight = 0 }
        page.addSubview(resetSize)
    }

    private func buildGlossary(_ page: NSView) {
        let title = NSTextField(labelWithString: "Your own fixed translations")
        title.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        title.frame = NSRect(x: 16, y: top, width: 440, height: 20)
        page.addSubview(title)

        let tip = NSTextField(wrappingLabelWithString:
            "One per line, like:  Cholecystektomie = استئصال المرارة\nA text that is exactly one of these terms is answered from this list, even without internet. With the OpenAI and Claude engines the whole list is also given to the AI, so it is used inside sentences. With Google and DeepL it works only for exact terms. The list applies to every target language, so it suits one language pair best. Lines starting with # are ignored. Press Save when you finish.")
        tip.font = NSFont.systemFont(ofSize: 11)
        tip.textColor = NSColor.secondaryLabelColor
        tip.frame = NSRect(x: 16, y: top - 118, width: 448, height: 112)
        page.addSubview(tip)

        let scroll = UI.textArea(glossaryView, frame: NSRect(x: 16, y: 20, width: 448, height: 280), editable: true)
        glossaryView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        page.addSubview(scroll)
    }

    private func buildPopupExtras(_ page: NSView) {
        let head = NSTextField(wrappingLabelWithString:
            "Optional extras inside the translation popup. Each one can be switched on or off here.")
        head.font = NSFont.systemFont(ofSize: 11)
        head.textColor = NSColor.secondaryLabelColor
        head.frame = NSRect(x: 16, y: top - 22, width: 448, height: 32)
        page.addSubview(head)

        let input = checkbox("Typing box: type a word or sentence in the popup",
                             get: { Settings.popupInput }, set: { Settings.popupInput = $0 })
        input.frame = NSRect(x: 16, y: top - 60, width: 448, height: 20)
        page.addSubview(input)

        let src = checkbox("Source language menu in the popup",
                           get: { Settings.popupSourceSwitch }, set: { Settings.popupSourceSwitch = $0 })
        src.frame = NSRect(x: 16, y: top - 100, width: 448, height: 20)
        page.addSubview(src)
        let srcTip = NSTextField(wrappingLabelWithString: "The language you pick there is saved as your source language.")
        srcTip.font = NSFont.systemFont(ofSize: 11)
        srcTip.textColor = NSColor.secondaryLabelColor
        srcTip.frame = NSRect(x: 36, y: top - 136, width: 428, height: 30)
        page.addSubview(srcTip)

        let second = checkbox("Second translation from another engine",
                              get: { Settings.popupSecondEngine }, set: { Settings.popupSecondEngine = $0 })
        second.frame = NSRect(x: 16, y: top - 180, width: 448, height: 20)
        page.addSubview(second)
        let engines = Engine.allCases
        row("Second engine", optionPopup(engines.map { $0.title },
            current: { engines.firstIndex(of: Settings.secondEngine) ?? 1 },
            set: { if $0 >= 0 && $0 < engines.count { Settings.secondEngine = engines[$0] } }), y: top - 212, in: page)
        row("Second language", optionPopup(["Same as the main translation"] + Languages.all.map { $0.name },
            current: { Languages.all.firstIndex(where: { $0.code == Settings.secondTargetLang }).map { $0 + 1 } ?? 0 },
            set: { Settings.secondTargetLang = ($0 >= 1 && $0 <= Languages.all.count) ? Languages.all[$0 - 1].code : "" }),
            y: top - 244, in: page)
        let secTip = NSTextField(wrappingLabelWithString: "The text is sent to this engine too (DeepL, OpenAI and Claude need their key). Not used when it is the same as the main engine.")
        secTip.font = NSFont.systemFont(ofSize: 11)
        secTip.textColor = NSColor.secondaryLabelColor
        secTip.frame = NSRect(x: 36, y: top - 290, width: 428, height: 30)
        page.addSubview(secTip)

        let voice = checkbox("Second voice button for the original text",
                             get: { Settings.popupSecondVoice }, set: { Settings.popupSecondVoice = $0 })
        voice.frame = NSRect(x: 16, y: top - 334, width: 448, height: 20)
        page.addSubview(voice)
        let voices: [(String, TTSEngine)] = [("macOS voice", .system), ("Google voice", .google), ("OpenAI voice", .openai)]
        row("Second voice", optionPopup(voices.map { $0.0 },
            current: { voices.firstIndex(where: { $0.1 == Settings.secondTTSEngine }) ?? 1 },
            set: { if $0 >= 0 && $0 < voices.count { Settings.secondTTSEngine = voices[$0].1 } }), y: top - 366, in: page)
    }

    private func buildMore(_ page: NSView) {
        let dock = checkbox("Show the app icon in the Dock",
                            get: { Settings.showInDock },
                            set: { Settings.showInDock = $0; DockIcon.apply() })
        dock.frame = NSRect(x: 16, y: top, width: 440, height: 20)
        page.addSubview(dock)

        let dockTip = NSTextField(wrappingLabelWithString:
            "The menu bar icon always stays. When the Dock icon is shown, clicking it opens the translator window.")
        dockTip.font = NSFont.systemFont(ofSize: 11)
        dockTip.textColor = NSColor.secondaryLabelColor
        dockTip.frame = NSRect(x: 36, y: top - 42, width: 428, height: 32)
        page.addSubview(dockTip)

        let head = NSTextField(labelWithString: "Offline storage")
        head.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        head.frame = NSRect(x: 16, y: top - 90, width: 440, height: 20)
        page.addSubview(head)

        let keep = checkbox("Save translations and audio on this Mac",
                            get: { Settings.persistCache }, set: { Settings.persistCache = $0 })
        keep.frame = NSRect(x: 16, y: top - 120, width: 440, height: 20)
        page.addSubview(keep)

        let tip = NSTextField(wrappingLabelWithString:
            "A text or a sound you already translated or played comes back at once and works without internet. Up to 20,000 translations and 300 MB of audio are kept; the oldest are deleted first. Audio is saved only when you press Hear. The files are not encrypted, so keep this off if your texts may contain patient information.")
        tip.font = NSFont.systemFont(ofSize: 11)
        tip.textColor = NSColor.secondaryLabelColor
        tip.frame = NSRect(x: 36, y: top - 215, width: 428, height: 88)
        page.addSubview(tip)

        let status = NSTextField(labelWithString: "")
        status.font = NSFont.systemFont(ofSize: 12)
        status.frame = NSRect(x: 36, y: top - 245, width: 428, height: 18)
        page.addSubview(status)
        refreshers.append { [weak status] in
            let mb = Double(AudioDiskCache.totalBytes()) / 1_048_576
            status?.stringValue = "Saved now: \(TranslationCache.savedCount()) translations, "
                + String(format: "%.1f MB audio", mb)
        }

        let view = NSButton(title: "View saved items…", target: nil, action: nil)
        view.bezelStyle = .rounded
        view.frame = NSRect(x: 36, y: top - 285, width: 170, height: 28)
        bag.bind(view) { [weak self] in
            guard let self = self else { return }
            self.savedWindow.onChange = { [weak self] in self?.refreshAll() }
            self.savedWindow.show()
        }
        page.addSubview(view)

        let clear = NSButton(title: "Delete everything…", target: nil, action: nil)
        clear.bezelStyle = .rounded
        clear.frame = NSRect(x: 214, y: top - 285, width: 170, height: 28)
        bag.bind(clear) { [weak self] in
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Delete all saved translations and audio?"
            alert.informativeText = "Use \"View saved items…\" first if you want to check or delete only some of them. This cannot be undone."
            alert.addButton(withTitle: "Delete")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                TranslationCache.clearSaved()
                self?.refreshAll()
            }
        }
        page.addSubview(clear)

        let extras = NSTextField(labelWithString: "Extras")
        extras.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        extras.frame = NSRect(x: 16, y: top - 330, width: 440, height: 20)
        page.addSubview(extras)

        let noun = checkbox("German nouns: show der/die/das, plural and genitive",
                            get: { Settings.germanNounInfo }, set: { Settings.germanNounInfo = $0 })
        noun.frame = NSRect(x: 16, y: top - 358, width: 448, height: 20)
        page.addSubview(noun)

        let quick = checkbox("Quick preview first with DeepL/OpenAI/Claude (sends text to Google)",
                             get: { Settings.quickPreview }, set: { Settings.quickPreview = $0 })
        quick.frame = NSRect(x: 16, y: top - 386, width: 448, height: 20)
        page.addSubview(quick)

        let upd = checkbox("Check for updates automatically (once a day)",
                           get: { Settings.autoUpdateCheck }, set: { Settings.autoUpdateCheck = $0 })
        upd.frame = NSRect(x: 16, y: top - 414, width: 448, height: 20)
        page.addSubview(upd)
    }

    private func buildShortcut(_ page: NSView) {
        let dbl = checkbox("Translate when I press ⌘C twice",
                           get: { Settings.doubleCopyEnabled }, set: { Settings.doubleCopyEnabled = $0 })
        dbl.frame = NSRect(x: 16, y: top, width: 440, height: 20)
        page.addSubview(dbl)

        let custom = checkbox("Use my own shortcut (works in every app)",
                              get: { Settings.hotkeyEnabled }, set: { Settings.hotkeyEnabled = $0 })
        custom.frame = NSRect(x: 16, y: top - 40, width: 440, height: 20)
        page.addSubview(custom)

        shortcutButton.bezelStyle = .rounded
        bag.bind(shortcutButton) { [weak self] in self?.startRecording() }
        refreshers.append { [weak self] in
            guard let self = self, self.recorder == nil else { return }
            let mods = NSEvent.ModifierFlags(rawValue: Settings.hotkeyModifiers)
            let text = ShortcutText.describe(modifiers: mods, label: Settings.hotkeyLabel)
            self.shortcutButton.title = "\(text)   (click to change)"
        }
        row("Shortcut", shortcutButton, y: top - 85, in: page, width: 270)

        let status = NSTextField(wrappingLabelWithString: "")
        status.font = NSFont.systemFont(ofSize: 11)
        status.textColor = NSColor.secondaryLabelColor
        status.frame = NSRect(x: 16, y: top - 150, width: 448, height: 50)
        page.addSubview(status)
        refreshers.append { [weak status] in
            var lines: [String] = []
            if Settings.hotkeyEnabled {
                lines.append(HotKeyManager.shared.isRegistered
                    ? "Shortcut is ready."
                    : "This shortcut could not be registered. macOS or another app may already use it: choose a different one.")
            }
            lines.append(AXIsProcessTrusted()
                ? "Accessibility: allowed. The shortcut translates the text you selected."
                : "Accessibility: not allowed yet. Until you allow it, the shortcut translates the text you copied last.")
            status?.stringValue = lines.joined(separator: "\n")
        }

        let openBtn = NSButton(title: "Open Accessibility settings", target: nil, action: nil)
        openBtn.bezelStyle = .rounded
        openBtn.frame = NSRect(x: 16, y: top - 195, width: 220, height: 28)
        bag.bind(openBtn) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
        page.addSubview(openBtn)

        let reset = NSButton(title: "Reset to ⌥T", target: nil, action: nil)
        reset.bezelStyle = .rounded
        reset.frame = NSRect(x: 246, y: top - 195, width: 130, height: 28)
        bag.bind(reset) { [weak self] in
            Settings.hotkeyKeyCode = 17
            Settings.hotkeyModifiers = NSEvent.ModifierFlags.option.rawValue
            Settings.hotkeyLabel = "T"
            self?.onChange?()
            self?.refreshAll()
        }
        page.addSubview(reset)

        let tip = NSTextField(wrappingLabelWithString:
            "How it works: you select text in any app and press your shortcut. The app copies the selection for you (⌘C), translates it and shows the popup. Use at least one of ⌘, ⌥ or ⌃. After each app update macOS may ask for the Accessibility permission again.")
        tip.font = NSFont.systemFont(ofSize: 11)
        tip.textColor = NSColor.secondaryLabelColor
        tip.frame = NSRect(x: 16, y: top - 290, width: 448, height: 75)
        page.addSubview(tip)
    }

    // MARK: Recording a shortcut

    private func startRecording() {
        stopRecording()
        shortcutButton.title = "Press the new shortcut…   (Esc to cancel)"
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            if event.keyCode == 53 {                      // Esc
                self.stopRecording()
                self.refreshAll()
                return nil
            }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if mods.isEmpty || mods == [.shift] {
                self.shortcutButton.title = "Hold ⌘, ⌥ or ⌃ too — try again…"
                return nil
            }
            Settings.hotkeyKeyCode = Int(event.keyCode)
            Settings.hotkeyModifiers = mods.rawValue
            Settings.hotkeyLabel = ShortcutText.label(for: event)
            Settings.hotkeyEnabled = true
            self.stopRecording()
            self.onChange?()
            self.refreshAll()
            return nil
        }
    }

    private func stopRecording() {
        if let m = recorder {
            NSEvent.removeMonitor(m)
            recorder = nil
        }
    }

    private func buildVoice(_ page: NSView) {
        let engines: [(String, TTSEngine)] = [
            ("System voices (free)", .system),
            ("Google (free, no key)", .google),
            ("OpenAI (needs key)", .openai)
        ]
        row("Voice engine", optionPopup(engines.map { $0.0 },
            current: { engines.firstIndex(where: { $0.1 == Settings.ttsEngine }) ?? 0 },
            set: { if $0 >= 0 && $0 < engines.count { Settings.ttsEngine = engines[$0].1 } }), y: top, in: page)

        let rates: [(String, Float)] = [("Slow", 0.4), ("Normal", 0.5), ("Fast", 0.6)]
        row("Speech speed", optionPopup(rates.map { $0.0 },
            current: { rates.firstIndex(where: { abs(Settings.speechRate - $0.1) < 0.01 }) ?? 1 },
            set: { if $0 >= 0 && $0 < rates.count { Settings.speechRate = rates[$0].1 } }), y: top - 35, in: page)

        openaiVoice.placeholderString = "marin"
        row("OpenAI voice", openaiVoice, y: top - 70, in: page)
        openaiSpeechModel.placeholderString = "gpt-4o-mini-tts"
        row("OpenAI speech model", openaiSpeechModel, y: top - 105, in: page)

        let heading = UI.label("System voice for each language", frame: NSRect(x: 16, y: top - 150, width: 440, height: 20))
        heading.font = NSFont.boldSystemFont(ofSize: 13)
        page.addSubview(heading)

        let speechLangs = Languages.all.filter { !$0.speech.isEmpty }
        voiceLang = speechLangs.first?.code ?? "ar"
        let langPopup = UI.popup(speechLangs.map { $0.name }, selected: 0, frame: .zero)
        bag.bind(langPopup) { [weak self, weak langPopup] in
            guard let self = self, let p = langPopup else { return }
            let i = p.indexOfSelectedItem
            if i >= 0 && i < speechLangs.count { self.voiceLang = speechLangs[i].code }
            self.rebuildVoices()
        }
        row("Language", langPopup, y: top - 180, in: page)

        row("Voice", voicePopup, y: top - 215, in: page, width: 280)
        bag.bind(voicePopup) { [weak self] in
            guard let self = self else { return }
            let i = self.voicePopup.indexOfSelectedItem
            if i <= 0 {
                Settings.setVoiceID(nil, for: self.voiceLang)
            } else if i - 1 < self.voiceChoices.count {
                let v = self.voiceChoices[i - 1]
                Settings.setVoiceID(v.identifier, for: self.voiceLang)
                self.preview(v)
            }
            self.onChange?()
        }
        rebuildVoices()

        let tip = NSTextField(wrappingLabelWithString:
            "Enhanced and Premium voices sound much more natural. Download them in System Settings > Accessibility > Spoken Content > System Voice > Manage Voices, then pick them here.")
        tip.font = NSFont.systemFont(ofSize: 11)
        tip.textColor = NSColor.secondaryLabelColor
        tip.frame = NSRect(x: 16, y: top - 290, width: 448, height: 60)
        page.addSubview(tip)
    }

    private func buildAI(_ page: NSView) {
        deeplKey.placeholderString = "Free keys end with :fx"
        row("DeepL API key", deeplKey, y: top, in: page, width: 280)
        openaiKey.placeholderString = "sk-..."
        row("OpenAI API key", openaiKey, y: top - 35, in: page, width: 280)
        openaiModel.placeholderString = "gpt-6-luna"
        row("OpenAI model", openaiModel, y: top - 70, in: page, width: 280)
        claudeKey.placeholderString = "sk-ant-..."
        row("Claude API key", claudeKey, y: top - 105, in: page, width: 280)
        claudeModel.placeholderString = "claude-haiku-5-5"
        row("Claude model", claudeModel, y: top - 140, in: page, width: 280)

        let instLabel = UI.label("Instructions for OpenAI / Claude (tone, terminology, Arabic style):",
                                 frame: NSRect(x: 16, y: top - 180, width: 448, height: 18))
        page.addSubview(instLabel)

        let scroll = UI.textArea(instructionsView, frame: NSRect(x: 16, y: 20, width: 448, height: 215), editable: true)
        instructionsView.font = NSFont.systemFont(ofSize: 13)
        page.addSubview(scroll)
    }

    // MARK: Voices

    private func rebuildVoices() {
        voiceChoices = AVSpeechSynthesisVoice.speechVoices()
            .filter { Languages.baseCode($0.language) == voiceLang }
            .sorted { $0.name < $1.name }

        voicePopup.removeAllItems()
        // Menu items are added directly because pop-ups drop items whose titles repeat.
        voicePopup.menu?.addItem(NSMenuItem(title: "Default", action: nil, keyEquivalent: ""))
        for v in voiceChoices {
            var quality = ""
            switch v.quality {
            case .premium: quality = " (Premium)"
            case .enhanced: quality = " (Enhanced)"
            default: break
            }
            voicePopup.menu?.addItem(NSMenuItem(title: "\(v.name) – \(v.language)\(quality)",
                                                action: nil, keyEquivalent: ""))
        }
        if let cur = Settings.voiceID(for: voiceLang),
           let i = voiceChoices.firstIndex(where: { $0.identifier == cur }) {
            voicePopup.selectItem(at: i + 1)
        } else {
            voicePopup.selectItem(at: 0)
        }
    }

    private func preview(_ v: AVSpeechSynthesisVoice) {
        previewSynth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: v.name)
        u.voice = v
        u.rate = Settings.speechRate
        previewSynth.speak(u)
    }

    // MARK: Show / save

    func present(tab: Int? = nil) {
        stopRecording()
        if let t = tab, t >= 0, t < tabs.numberOfTabViewItems { tabs.selectTabViewItem(at: t) }
        refreshAll()
        rebuildVoices()
        deeplKey.stringValue = Keychain.get("deepl") ?? ""
        openaiKey.stringValue = Keychain.get("openai") ?? ""
        claudeKey.stringValue = Keychain.get("claude") ?? ""
        openaiModel.stringValue = Settings.openAIModel
        openaiVoice.stringValue = Settings.openAIVoice
        openaiSpeechModel.stringValue = Settings.openAISpeechModel
        claudeModel.stringValue = Settings.claudeModel
        instructionsView.string = Settings.instructions
        glossaryView.string = Settings.glossary
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func saveTapped() {
        let saved = [
            Keychain.set(deeplKey.stringValue.trimmed, for: "deepl"),
            Keychain.set(openaiKey.stringValue.trimmed, for: "openai"),
            Keychain.set(claudeKey.stringValue.trimmed, for: "claude")
        ]
        if saved.contains(false) {
            let alert = NSAlert()
            alert.messageText = "Could not save the API keys"
            alert.informativeText = "The keys file in ~/Library/Application Support/CmdCCTranslate could not be written. Check that your user folder is writable."
            alert.runModal()
        }
        let om = openaiModel.stringValue.trimmed
        let ov = openaiVoice.stringValue.trimmed
        let os = openaiSpeechModel.stringValue.trimmed
        let cm = claudeModel.stringValue.trimmed
        if !om.isEmpty { Settings.openAIModel = om }
        if !ov.isEmpty { Settings.openAIVoice = ov }
        if !os.isEmpty { Settings.openAISpeechModel = os }
        if !cm.isEmpty { Settings.claudeModel = cm }
        Settings.instructions = instructionsView.string
        Settings.glossary = glossaryView.string
        TranslationCache.clear()
        onChange?()
        window?.close()
    }
}
