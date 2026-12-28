import Foundation
import AVFoundation
import AppKit

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - Languages

struct Language {
    let name: String
    let code: String
    let speech: String   // BCP-47 code for text-to-speech, empty if unsupported
}

enum Languages {
    static let all: [Language] = [
        Language(name: "Arabic", code: "ar", speech: "ar-SA"),
        Language(name: "English", code: "en", speech: "en-US"),
        Language(name: "German", code: "de", speech: "de-DE"),
        Language(name: "French", code: "fr", speech: "fr-FR"),
        Language(name: "Spanish", code: "es", speech: "es-ES"),
        Language(name: "Turkish", code: "tr", speech: "tr-TR"),
        Language(name: "Persian", code: "fa", speech: "fa-IR"),
        Language(name: "Kurdish (Kurmanji)", code: "ku", speech: "")
    ]

    static func baseCode(_ code: String) -> String {
        let lower = code.lowercased()
        if let first = lower.split(separator: "-").first { return String(first) }
        return lower
    }

    static func name(for code: String) -> String {
        let base = baseCode(code)
        if let l = all.first(where: { $0.code == base }) { return l.name }
        return Locale(identifier: "en").localizedString(forLanguageCode: base) ?? code
    }

    static func code(forName name: String) -> String? {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return nil }
        if let l = all.first(where: { $0.name.lowercased() == n }) { return l.code }
        // Models sometimes answer "Persian (Farsi)" or just "Kurdish": match on the first word.
        return all.first(where: { l in
            let first = l.name.lowercased().split(separator: " ").first.map(String.init) ?? ""
            return !first.isEmpty && n.hasPrefix(first)
        })?.code
    }

    static func speech(for code: String) -> String? {
        let base = baseCode(code)
        guard let l = all.first(where: { $0.code == base }), !l.speech.isEmpty else { return nil }
        return l.speech
    }
}

// MARK: - Engines

enum Engine: String, CaseIterable {
    case google, deepl, openai, claude

    var title: String {
        switch self {
        case .google: return "Google (free)"
        case .deepl: return "DeepL (API key)"
        case .openai: return "OpenAI (API key)"
        case .claude: return "Claude (API key)"
        }
    }
}

// MARK: - Settings

enum TTSEngine: String {
    case system, google, openai
}

enum Settings {
    static let defaultInstructions =
        "Translate accurately. Use precise medical terminology where relevant. When translating into Arabic, use Modern Standard Arabic (فصحى)."

    private static let d = UserDefaults.standard

    static var targetLang: String {
        get { d.string(forKey: "targetLang") ?? "ar" }
        set { d.set(newValue, forKey: "targetLang") }
    }
    static var fallbackLang: String {
        get { d.string(forKey: "fallbackLang") ?? "en" }
        set { d.set(newValue, forKey: "fallbackLang") }
    }
    static var ttsEngine: TTSEngine {
        get { TTSEngine(rawValue: d.string(forKey: "ttsEngine") ?? "") ?? .system }
        set { d.set(newValue.rawValue, forKey: "ttsEngine") }
    }
    static var openAIVoice: String {
        get { d.string(forKey: "openAIVoice") ?? "marin" }
        set { d.set(newValue, forKey: "openAIVoice") }
    }
    static var openAISpeechModel: String {
        get { d.string(forKey: "openAISpeechModel") ?? "gpt-4o-mini-tts" }
        set { d.set(newValue, forKey: "openAISpeechModel") }
    }
    /// Chosen voice per language (key = base language code like "ar"). nil = system default for that language.
    static func voiceID(for code: String) -> String? {
        d.string(forKey: "voice.\(code)")
    }
    static func setVoiceID(_ id: String?, for code: String) {
        if let id = id {
            d.set(id, forKey: "voice.\(code)")
        } else {
            d.removeObject(forKey: "voice.\(code)")
        }
    }
    /// Speech rate, 0...1 (0.5 is the system default).
    static var speechRate: Float {
        get { let v = d.float(forKey: "speechRate"); return v == 0 ? AVSpeechUtteranceDefaultSpeechRate : v }
        set { d.set(newValue, forKey: "speechRate") }
    }
    /// Show alternative translations for single words / short phrases (looked up via Google).
    static var showAlternatives: Bool {
        get { (d.object(forKey: "showAlternatives") as? Bool) ?? true }
        set { d.set(newValue, forKey: "showAlternatives") }
    }
    /// Text size of the popup in points (the popup grows with it).
    static var fontSize: CGFloat {
        get { let v = d.double(forKey: "fontSize"); return v == 0 ? 18 : CGFloat(v) }
        set { d.set(Double(newValue), forKey: "fontSize") }
    }
    /// How much bigger/smaller than normal the user resized the popup (1 = normal). Kept for the next popups.
    static var popupScale: Double {
        get { let v = d.double(forKey: "popupScale"); return v == 0 ? 1 : min(max(v, 0.6), 3) }
        set { d.set(min(max(newValue, 0.6), 3), forKey: "popupScale") }
    }
    /// true = the popup opens where the user last put it; false = it opens next to the mouse.
    /// Your fixed translations ("term = translation", one per line).
    static var glossary: String {
        get { d.string(forKey: "glossary") ?? "" }
        set { d.set(newValue, forKey: "glossary") }
    }

    /// With DeepL / OpenAI / Claude: show a quick Google translation first, then replace it. (Sends the text to Google.)
    static var quickPreview: Bool {
        get { d.bool(forKey: "quickPreview") }
        set { d.set(newValue, forKey: "quickPreview") }
    }

    /// Gender, plural and genitive of German nouns (single words), from the German Wiktionary.
    static var germanNounInfo: Bool {
        get { (d.object(forKey: "germanNounInfo") as? Bool) ?? true }
        set { d.set(newValue, forKey: "germanNounInfo") }
    }

    static var autoUpdateCheck: Bool {
        get { (d.object(forKey: "autoUpdateCheck") as? Bool) ?? true }
        set { d.set(newValue, forKey: "autoUpdateCheck") }
    }

    static var lastUpdateCheck: Double {
        get { d.double(forKey: "lastUpdateCheck") }
        set { d.set(newValue, forKey: "lastUpdateCheck") }
    }

    /// Playback speed for the saved/cloud voices (1 = normal), taken from the same speed setting as the system voice.
    static var playbackRate: Float {
        max(0.5, min(2.0, speechRate / AVSpeechUtteranceDefaultSpeechRate))
    }

    /// Save translations and played audio on this Mac, so they work again without internet.
    static var persistCache: Bool {
        get { d.bool(forKey: "persistCache") }
        set { d.set(newValue, forKey: "persistCache") }
    }

    /// Show the app icon in the Dock (the menu bar icon always stays).
    static var showInDock: Bool {
        get { d.bool(forKey: "showInDock") }
        set { d.set(newValue, forKey: "showInDock") }
    }

    /// Keep the popup above all other windows (otherwise it behaves like a normal window).
    static var popupOnTop: Bool {
        get { d.bool(forKey: "popupOnTop") }
        set { d.set(newValue, forKey: "popupOnTop") }
    }

    /// The app takes focus while the mouse is over the popup (fixes the wrong cursor over other apps).
    static var popupFocusOnHover: Bool {
        get { d.bool(forKey: "popupFocusOnHover") }
        set { d.set(newValue, forKey: "popupFocusOnHover") }
    }

    static var pinPopup: Bool {
        get { d.bool(forKey: "pinPopup") }
        set { d.set(newValue, forKey: "pinPopup") }
    }
    /// Top-left corner of the popup where the user last left it (screen coordinates).
    static var pinnedTopLeft: NSPoint? {
        get {
            guard d.object(forKey: "pinX") != nil, d.object(forKey: "pinY") != nil else { return nil }
            return NSPoint(x: d.double(forKey: "pinX"), y: d.double(forKey: "pinY"))
        }
        set {
            if let p = newValue {
                d.set(Double(p.x), forKey: "pinX")
                d.set(Double(p.y), forKey: "pinY")
            } else {
                d.removeObject(forKey: "pinX")
                d.removeObject(forKey: "pinY")
            }
        }
    }
    /// Second language shown together with the first one. Empty string = off.
    static var secondLang: String {
        get { d.string(forKey: "secondLang") ?? "en" }
        set { d.set(newValue, forKey: "secondLang") }
    }
    /// Source language picked inside the popup for the current text only (not saved).
    static var sourceOverride: String?
    static var sourceLang: String {
        get { sourceOverride ?? d.string(forKey: "sourceLang") ?? "auto" }
        set { sourceOverride = nil; d.set(newValue, forKey: "sourceLang") }
    }

    /// Width / height limit the user gave the popup with its edges (0 = automatic), in layout units.
    static var popupWidth: Double {
        get { d.double(forKey: "popupWidth") }
        set { d.set(max(newValue, 0), forKey: "popupWidth") }
    }
    static var popupMaxHeight: Double {
        get { d.double(forKey: "popupMaxHeight") }
        set { d.set(max(newValue, 0), forKey: "popupMaxHeight") }
    }

    // Optional popup extras (all off by default).
    static var popupInput: Bool {
        get { d.bool(forKey: "popupInput") }
        set { d.set(newValue, forKey: "popupInput") }
    }
    static var popupSourceSwitch: Bool {
        get { d.bool(forKey: "popupSourceSwitch") }
        set { d.set(newValue, forKey: "popupSourceSwitch") }
    }
    static var popupSecondEngine: Bool {
        get { d.bool(forKey: "popupSecondEngine") }
        set { d.set(newValue, forKey: "popupSecondEngine") }
    }
    static var secondEngine: Engine {
        get { Engine(rawValue: d.string(forKey: "secondEngine") ?? "") ?? .deepl }
        set { d.set(newValue.rawValue, forKey: "secondEngine") }
    }
    /// Language of the second translation ("" = same as the main translation).
    static var secondTargetLang: String {
        get { d.string(forKey: "secondTargetLang") ?? "" }
        set { d.set(newValue, forKey: "secondTargetLang") }
    }
    static var popupSecondVoice: Bool {
        get { d.bool(forKey: "popupSecondVoice") }
        set { d.set(newValue, forKey: "popupSecondVoice") }
    }
    static var secondTTSEngine: TTSEngine {
        get { TTSEngine(rawValue: d.string(forKey: "secondTTSEngine") ?? "") ?? .google }
        set { d.set(newValue.rawValue, forKey: "secondTTSEngine") }
    }
    static var engine: Engine {
        get { Engine(rawValue: d.string(forKey: "engine") ?? "") ?? .google }
        set { d.set(newValue.rawValue, forKey: "engine") }
    }
    static var openAIModel: String {
        get { d.string(forKey: "openAIModel") ?? "gpt-6-luna" }
        set { d.set(newValue, forKey: "openAIModel") }
    }
    static var claudeModel: String {
        get { d.string(forKey: "claudeModel") ?? "claude-haiku-5-5" }
        set { d.set(newValue, forKey: "claudeModel") }
    }
    static var instructions: String {
        get { d.string(forKey: "instructions") ?? defaultInstructions }
        set { d.set(newValue, forKey: "instructions") }
    }
    static var saveHistory: Bool {
        get { (d.object(forKey: "saveHistory") as? Bool) ?? false }
        set { d.set(newValue, forKey: "saveHistory") }
    }
    /// The user agreed that "Explain" may send text to Claude / OpenAI while another engine translates.
    static var explainConsent: Bool {
        get { d.bool(forKey: "explainConsent") }
        set { d.set(newValue, forKey: "explainConsent") }
    }
    /// Translate when Cmd+C is pressed twice.
    static var doubleCopyEnabled: Bool {
        get { (d.object(forKey: "doubleCopyEnabled") as? Bool) ?? true }
        set { d.set(newValue, forKey: "doubleCopyEnabled") }
    }
    /// A custom system-wide shortcut that translates the selected text.
    static var hotkeyEnabled: Bool {
        get { d.bool(forKey: "hotkeyEnabled") }
        set { d.set(newValue, forKey: "hotkeyEnabled") }
    }
    static var hotkeyKeyCode: Int {
        get { (d.object(forKey: "hotkeyKeyCode") as? Int) ?? 17 }      // 17 = T
        set { d.set(newValue, forKey: "hotkeyKeyCode") }
    }
    /// NSEvent.ModifierFlags raw value (default: Option).
    static var hotkeyModifiers: UInt {
        get { (d.object(forKey: "hotkeyModifiers") as? UInt) ?? NSEvent.ModifierFlags.option.rawValue }
        set { d.set(newValue, forKey: "hotkeyModifiers") }
    }
    static var hotkeyLabel: String {
        get { d.string(forKey: "hotkeyLabel") ?? "T" }
        set { d.set(newValue, forKey: "hotkeyLabel") }
    }
    /// Maximum time between the two Cmd+C presses, in seconds.
    static var copyWindow: Double {
        get { let v = d.double(forKey: "copyWindow"); return v == 0 ? 0.6 : v }
        set { d.set(newValue, forKey: "copyWindow") }
    }
}

// MARK: - Keychain (API keys)

enum Keychain {
    // API keys are kept in a private file inside your user folder instead of the macOS Keychain.
    // This avoids the Keychain password prompt that appears after every update of an unsigned app.
    // File: ~/Library/Application Support/CmdCCTranslate/keys.json (readable only by your user).

    private static let lock = NSLock()
    private static var cache: [String: String]?

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("CmdCCTranslate", isDirectory: true)
            .appendingPathComponent("keys.json")
    }

    private static func loadAll() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        if let c = cache { return c }
        var dict: [String: String] = [:]
        if let data = try? Data(contentsOf: fileURL),
           let d = try? JSONDecoder().decode([String: String].self, from: data) {
            dict = d
        }
        cache = dict
        return dict
    }

    /// The file is created with owner-only permissions from the start (no moment where others could read it).
    private static func saveAll(_ dict: [String: String]) -> Bool {
        let url = fileURL
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(),
                                   withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            let data = try JSONEncoder().encode(dict)
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            guard fm.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                return false
            }
            lock.lock(); cache = dict; lock.unlock()
            return true
        } catch {
            return false
        }
    }

    static func get(_ account: String) -> String? {
        let v = loadAll()[account]
        return (v?.isEmpty ?? true) ? nil : v
    }

    /// Returns false if the key could not be written to disk.
    @discardableResult
    static func set(_ value: String, for account: String) -> Bool {
        var dict = loadAll()
        if value.isEmpty {
            dict.removeValue(forKey: account)
        } else {
            dict[account] = value
        }
        return saveAll(dict)
    }
}

// MARK: - History

struct HistoryItem: Codable {
    let source: String
    let translation: String
    let from: String
    let to: String
    let date: Date
}

enum History {
    private static let key = "history"
    private static let limit = 30

    static func load() -> [HistoryItem] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let items = try? JSONDecoder().decode([HistoryItem].self, from: data) else { return [] }
        return items
    }

    private static func save(_ items: [HistoryItem]) {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func add(_ item: HistoryItem) {
        var items = load()
        items.insert(item, at: 0)
        if items.count > limit { items = Array(items.prefix(limit)) }
        save(items)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
