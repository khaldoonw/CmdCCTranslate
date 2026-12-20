import Foundation

/// Alternative translations (synonyms) for single words and short phrases.
/// Google's translation response already contains this dictionary data, so no extra request is made.
enum Alternatives {
    private static let lock = NSLock()
    private static var stash: [String: [(pos: String, terms: [String])]] = [:]

    /// One to three words, up to 40 characters.
    static func isShort(_ s: String) -> Bool {
        let t = s.trimmed
        guard !t.isEmpty, t.count <= 40 else { return false }
        return t.split(whereSeparator: { $0.isWhitespace }).count <= 3
    }

    private static func key(_ input: String, _ target: String) -> String {
        input.trimmed.lowercased() + "\u{1F}" + Languages.baseCode(target)
    }

    /// Called by the Google translation call: keeps the dictionary entries (json[1]) of short inputs.
    static func remember(input: String, target: String, json: [Any]) {
        guard isShort(input), json.count > 1, let entries = json[1] as? [Any] else { return }
        var parsed: [(pos: String, terms: [String])] = []
        for entry in entries {
            guard let e = entry as? [Any], e.count > 1,
                  let pos = e[0] as? String,
                  let terms = e[1] as? [Any] else { continue }
            let words = terms.compactMap { $0 as? String }
            if !words.isEmpty { parsed.append((pos, words)) }
        }
        lock.lock(); defer { lock.unlock() }
        if stash.count > 100 { stash.removeAll() }
        stash[key(input, target)] = parsed
    }

    /// Lines like "noun: browse, skim" (without the main translation), or "" if there is nothing to show.
    static func text(for input: String, target: String, excluding main: String) -> String {
        lock.lock()
        let entries = stash[key(input, target)] ?? []
        lock.unlock()

        let separator = Languages.baseCode(target) == "ar" ? "، " : ", "
        let mainLower = main.trimmed.lowercased()
        var lines: [String] = []
        for e in entries {
            let words = e.terms.filter { $0.lowercased() != mainLower }.prefix(6)
            if !words.isEmpty {
                lines.append("\(e.pos): " + words.joined(separator: separator))
            }
        }
        if lines.isEmpty { return "" }
        return "Alternatives\n" + lines.joined(separator: "\n")
    }
}
