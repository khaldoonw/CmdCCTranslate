import AppKit
import CryptoKit

/// Folders and helpers for the optional saved translations and audio (Settings > More).
enum CachePaths {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("CmdCCTranslate/Cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return dir
    }

    static var translationsFile: URL { root.appendingPathComponent("translations.json") }

    static var audioDir: URL {
        let dir = root.appendingPathComponent("Audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return dir
    }

    /// Keys are stored as a hash, so file names and keys never show the text.
    static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct AudioMeta: Codable {
    var text: String
    var lang: String
    var engine: String
    var date: Date
}

/// Saved sounds (the "Hear" buttons with Google or OpenAI voices). Only sounds you actually played are saved.
/// A small index file remembers which text each sound belongs to, so the list can show it and replay it.
enum AudioDiskCache {
    /// Limit: the oldest files are deleted first.
    static let limitBytes = 300 * 1024 * 1024

    private static var index: [String: AudioMeta] = [:]
    private static var indexLoaded = false
    private static var indexURL: URL { CachePaths.root.appendingPathComponent("audio-index.json") }

    private static func loadIndex() {
        if indexLoaded { return }
        indexLoaded = true
        if let data = try? Data(contentsOf: indexURL),
           let m = try? JSONDecoder().decode([String: AudioMeta].self, from: data) {
            index = m
        }
    }

    private static func saveIndex() {
        guard let data = try? JSONEncoder().encode(index) else { return }
        try? data.write(to: indexURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
    }

    private static func file(_ key: String) -> URL {
        CachePaths.audioDir.appendingPathComponent(CachePaths.hash(key) + ".mp3")
    }

    static func get(_ key: String) -> Data? {
        guard Settings.persistCache else { return nil }
        let url = file(key)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        // Mark as recently used.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    static func set(_ key: String, _ data: Data, text: String, lang: String, engine: String) {
        guard Settings.persistCache, !data.isEmpty else { return }
        let url = file(key)
        do {
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            return
        }
        loadIndex()
        index[CachePaths.hash(key)] = AudioMeta(text: text, lang: lang, engine: engine, date: Date())
        saveIndex()
        trim()
    }

    private static func entries() -> [(url: URL, date: Date, size: Int)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: CachePaths.audioDir,
                                                                      includingPropertiesForKeys: keys) else { return [] }
        return urls.compactMap { url in
            guard url.pathExtension == "mp3",
                  let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, v.contentModificationDate ?? .distantPast, v.fileSize ?? 0)
        }
    }

    private static func trim() {
        var all = entries()
        var total = all.reduce(0) { $0 + $1.size }
        guard total > limitBytes else { return }
        loadIndex()
        all.sort { $0.date < $1.date }
        for e in all where total > limitBytes {
            try? FileManager.default.removeItem(at: e.url)
            index.removeValue(forKey: e.url.deletingPathExtension().lastPathComponent)
            total -= e.size
        }
        saveIndex()
    }

    static func totalBytes() -> Int { entries().reduce(0) { $0 + $1.size } }

    /// All saved sounds, newest first (for the "Saved translations" window).
    static func savedEntries() -> [(hash: String, meta: AudioMeta?, size: Int)] {
        loadIndex()
        return entries().sorted { $0.date > $1.date }.map { e in
            let h = e.url.deletingPathExtension().lastPathComponent
            return (hash: h, meta: index[h], size: e.size)
        }
    }

    static func data(forHash hash: String) -> Data? {
        try? Data(contentsOf: CachePaths.audioDir.appendingPathComponent(hash + ".mp3"))
    }

    static func remove(hashes: [String]) {
        loadIndex()
        for h in hashes {
            try? FileManager.default.removeItem(at: CachePaths.audioDir.appendingPathComponent(h + ".mp3"))
            index.removeValue(forKey: h)
        }
        saveIndex()
    }

    static func clear() {
        for e in entries() { try? FileManager.default.removeItem(at: e.url) }
        index.removeAll()
        indexLoaded = true
        try? FileManager.default.removeItem(at: indexURL)
    }
}

// MARK: Saved translations

struct StoredResult: Codable {
    var text: String
    var sourceName: String
    var sourceCode: String
    var targetName: String
    var targetCode: String
    var alternatives: String
    var source: String?          // the original text (shown in the list of saved items)

    init(_ r: TranslationResult, source: String) {
        text = r.text
        sourceName = r.sourceName
        sourceCode = r.sourceCode
        targetName = r.targetName
        targetCode = r.targetCode
        alternatives = r.alternatives
        self.source = source
    }

    var result: TranslationResult {
        TranslationResult(text: text, sourceName: sourceName, sourceCode: sourceCode,
                          targetName: targetName, targetCode: targetCode, alternatives: alternatives)
    }
}

struct StoredTranslations: Codable {
    var order: [String] = []
    var items: [String: StoredResult] = [:]
}

/// Translations kept in memory (always) and, if the user allows it, also in a file on this Mac.
enum TranslationCache {
    private static let lock = NSLock()
    private static var store: [String: TranslationResult] = [:]
    private static var order: [String] = []
    private static let limit = 300
    private static let diskLimit = 20000

    private static var disk = StoredTranslations()
    private static var diskLoaded = false
    private static var dirty = false
    private static var saveScheduled = false

    // The lock must be held by the caller.
    private static func loadDiskIfNeeded() {
        if diskLoaded { return }
        diskLoaded = true
        if let data = try? Data(contentsOf: CachePaths.translationsFile),
           let s = try? JSONDecoder().decode(StoredTranslations.self, from: data) {
            disk = s
        }
    }

    private static func putMemory(_ k: String, _ r: TranslationResult) {
        if store[k] == nil { order.append(k) }
        store[k] = r
        while order.count > limit {
            store.removeValue(forKey: order.removeFirst())
        }
    }

    static func get(_ key: String) -> TranslationResult? {
        let k = CachePaths.hash(key)
        lock.lock(); defer { lock.unlock() }
        if let r = store[k] { return r }
        if Settings.persistCache {
            loadDiskIfNeeded()
            if let s = disk.items[k] {
                let r = s.result
                putMemory(k, r)
                return r
            }
        }
        return nil
    }

    static func set(_ key: String, _ value: TranslationResult, source: String = "") {
        let k = CachePaths.hash(key)
        lock.lock()
        putMemory(k, value)
        var needSave = false
        if Settings.persistCache {
            loadDiskIfNeeded()
            if disk.items[k] == nil { disk.order.append(k) }
            disk.items[k] = StoredResult(value, source: source)
            while disk.order.count > diskLimit {
                disk.items.removeValue(forKey: disk.order.removeFirst())
            }
            dirty = true
            if !saveScheduled {
                saveScheduled = true
                needSave = true
            }
        }
        lock.unlock()
        if needSave {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { flush() }
        }
    }

    /// Writes the saved translations to the file (also called when the app quits).
    static func flush() {
        lock.lock()
        saveScheduled = false
        guard dirty else { lock.unlock(); return }
        dirty = false
        let snapshot = disk
        lock.unlock()
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        let url = CachePaths.translationsFile
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Memory only (used when settings change); saved files stay.
    static func clear() {
        lock.lock(); defer { lock.unlock() }
        store.removeAll()
        order.removeAll()
    }

    /// All saved translations, newest first (for the "Saved translations" window).
    static func savedEntries() -> [(key: String, source: String, result: StoredResult)] {
        lock.lock(); defer { lock.unlock() }
        loadDiskIfNeeded()
        return disk.order.reversed().compactMap { k in
            disk.items[k].map { (key: k, source: $0.source ?? "", result: $0) }
        }
    }

    static func removeSaved(keys: [String]) {
        lock.lock()
        let gone = Set(keys)
        for k in keys {
            disk.items.removeValue(forKey: k)
            store.removeValue(forKey: k)
        }
        disk.order.removeAll { gone.contains($0) }
        order.removeAll { gone.contains($0) }
        dirty = true
        lock.unlock()
        flush()
    }

    static func savedCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        loadDiskIfNeeded()
        return disk.items.count
    }

    /// Deletes everything that was saved on disk (translations and audio) and the memory cache.
    static func clearSaved() {
        lock.lock()
        store.removeAll()
        order.removeAll()
        disk = StoredTranslations()
        diskLoaded = true
        dirty = false
        lock.unlock()
        try? FileManager.default.removeItem(at: CachePaths.translationsFile)
        AudioDiskCache.clear()
    }
}

/// Shows or hides the app icon in the Dock (the menu bar icon always stays).
enum DockIcon {
    static func apply() {
        NSApp.setActivationPolicy(Settings.showInDock ? .regular : .accessory)
    }
}
