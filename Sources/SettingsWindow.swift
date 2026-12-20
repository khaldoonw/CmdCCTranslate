import AppKit

final class SettingsWindowController: NSWindowController {
    private let deeplKey = NSSecureTextField()
    private let openaiKey = NSSecureTextField()
    private let claudeKey = NSSecureTextField()
    private let elevenKey = NSSecureTextField()
    private let openaiModel = NSTextField()
    private let openaiVoice = NSTextField()
    private let openaiSpeechModel = NSTextField()
    private let claudeModel = NSTextField()
    private let elevenVoice = NSTextField()
    private let elevenModel = NSTextField()
    private let instructionsView = NSTextView()

    init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 620),
                           styleMask: [.titled, .closable],
                           backing: .buffered, defer: false)
        win.title = "CmdCC Translate – Settings"
        win.isReleasedWhenClosed = false
        super.init(window: win)
        if let content = win.contentView { buildUI(in: content) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func buildUI(in view: NSView) {
        let note = NSTextField(labelWithString: "API keys are stored only on this Mac, in a private file in your user folder.")
        note.textColor = NSColor.secondaryLabelColor
        note.frame = NSRect(x: 20, y: 582, width: 440, height: 18)
        view.addSubview(note)

        addRow("DeepL API key", deeplKey, y: 545, placeholder: "Free keys end with :fx", in: view)
        addRow("OpenAI API key", openaiKey, y: 510, placeholder: "sk-...", in: view)
        addRow("OpenAI model", openaiModel, y: 475, placeholder: "gpt-6-luna", in: view)
        addRow("OpenAI voice", openaiVoice, y: 440, placeholder: "marin", in: view)
        addRow("OpenAI speech model", openaiSpeechModel, y: 405, placeholder: "gpt-4o-mini-tts", in: view)
        addRow("Claude API key", claudeKey, y: 370, placeholder: "sk-ant-...", in: view)
        addRow("Claude model", claudeModel, y: 335, placeholder: "claude-haiku-5-5", in: view)
        addRow("ElevenLabs API key", elevenKey, y: 300, placeholder: "for natural voices", in: view)
        addRow("ElevenLabs Voice ID", elevenVoice, y: 265, placeholder: "copy it from your ElevenLabs voices", in: view)
        addRow("ElevenLabs model", elevenModel, y: 230, placeholder: "eleven_multilingual_v2", in: view)

        let instLabel = NSTextField(labelWithString: "Instructions for OpenAI / Claude (tone, terminology, Arabic style):")
        instLabel.frame = NSRect(x: 20, y: 197, width: 440, height: 18)
        view.addSubview(instLabel)

        let scroll = NSScrollView(frame: NSRect(x: 20, y: 70, width: 440, height: 120))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        instructionsView.frame = NSRect(x: 0, y: 0, width: 440, height: 120)
        instructionsView.minSize = NSSize(width: 0, height: 120)
        instructionsView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        instructionsView.isVerticallyResizable = true
        instructionsView.isHorizontallyResizable = false
        instructionsView.autoresizingMask = [.width]
        instructionsView.textContainer?.widthTracksTextView = true
        instructionsView.font = NSFont.systemFont(ofSize: 13)
        instructionsView.isRichText = false
        scroll.documentView = instructionsView
        view.addSubview(scroll)

        let save = NSButton(title: "Save", target: self, action: #selector(saveTapped))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        save.frame = NSRect(x: 370, y: 24, width: 90, height: 32)
        view.addSubview(save)
    }

    private func addRow(_ title: String, _ field: NSTextField, y: CGFloat, placeholder: String, in view: NSView) {
        let label = NSTextField(labelWithString: title)
        label.frame = NSRect(x: 20, y: y, width: 140, height: 22)
        view.addSubview(label)
        field.placeholderString = placeholder
        field.frame = NSRect(x: 165, y: y, width: 295, height: 22)
        view.addSubview(field)
    }

    func present() {
        deeplKey.stringValue = Keychain.get("deepl") ?? ""
        openaiKey.stringValue = Keychain.get("openai") ?? ""
        claudeKey.stringValue = Keychain.get("claude") ?? ""
        elevenKey.stringValue = Keychain.get("elevenlabs") ?? ""
        openaiModel.stringValue = Settings.openAIModel
        openaiVoice.stringValue = Settings.openAIVoice
        openaiSpeechModel.stringValue = Settings.openAISpeechModel
        claudeModel.stringValue = Settings.claudeModel
        elevenVoice.stringValue = Settings.elevenVoiceID
        elevenModel.stringValue = Settings.elevenModel
        instructionsView.string = Settings.instructions
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func saveTapped() {
        Keychain.set(deeplKey.stringValue.trimmed, for: "deepl")
        Keychain.set(openaiKey.stringValue.trimmed, for: "openai")
        Keychain.set(claudeKey.stringValue.trimmed, for: "claude")
        Keychain.set(elevenKey.stringValue.trimmed, for: "elevenlabs")
        let om = openaiModel.stringValue.trimmed
        let ov = openaiVoice.stringValue.trimmed
        let os = openaiSpeechModel.stringValue.trimmed
        let cm = claudeModel.stringValue.trimmed
        let em = elevenModel.stringValue.trimmed
        if !om.isEmpty { Settings.openAIModel = om }
        if !ov.isEmpty { Settings.openAIVoice = ov }
        if !os.isEmpty { Settings.openAISpeechModel = os }
        if !cm.isEmpty { Settings.claudeModel = cm }
        if !em.isEmpty { Settings.elevenModel = em }
        Settings.elevenVoiceID = elevenVoice.stringValue.trimmed
        Settings.instructions = instructionsView.string
        window?.close()
    }
}
