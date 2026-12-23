import Foundation

/// Gender, plural and genitive of a German noun, read from the German Wiktionary (free, no key).
/// Only the single word is sent. Example result: "der Tisch · Plural: die Tische · Genitiv: des Tisches".
enum GermanNoun {
    private static let lock = NSLock()
    private static var cache: [String: String?] = [:]

    static func info(for word: String) async -> String? {
        let clean = word.trimmed.trimmingCharacters(in: .punctuationCharacters)
        guard !clean.isEmpty, clean.count <= 40 else { return nil }
        let page = clean.prefix(1).uppercased() + clean.dropFirst()

        if let hit = cached(page) { return hit.value }
        let result = await fetch(page)
        store(page, result)
        return result
    }

    // Plain (non-async) helpers, so the lock is never held across an await.
    private struct Hit { let value: String? }

    private static func cached(_ page: String) -> Hit? {
        lock.lock(); defer { lock.unlock() }
        if let entry = cache[page] { return Hit(value: entry) }
        return nil
    }

    private static func store(_ page: String, _ value: String?) {
        lock.lock(); defer { lock.unlock() }
        cache[page] = .some(value)
    }

    private static func fetch(_ page: String) async -> String? {
        var c = URLComponents(string: "https://de.wiktionary.org/w/api.php")!
        c.queryItems = [
            URLQueryItem(name: "action", value: "parse"),
            URLQueryItem(name: "page", value: page),
            URLQueryItem(name: "prop", value: "wikitext"),
            URLQueryItem(name: "redirects", value: "1"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.setValue("CmdCCTranslate/2 (personal translator app)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let parse = json["parse"] as? [String: Any],
              let wt = parse["wikitext"] as? [String: Any],
              let text = wt["*"] as? String,
              text.contains("Deutsch Substantiv Übersicht") else { return nil }

        func field(_ name: String) -> String? {
            guard let r = text.range(of: "|\(name)=") else { return nil }
            let rest = text[r.upperBound...]
            let end = rest.firstIndex(where: { $0 == "\n" || $0 == "|" || $0 == "}" }) ?? rest.endIndex
            let v = String(rest[rest.startIndex..<end]).trimmed
            return v.isEmpty ? nil : v
        }

        guard let genus = field("Genus"), let g = genus.lowercased().first,
              let sing = field("Nominativ Singular") else { return nil }
        let article: String
        switch g {
        case "m": article = "der"
        case "f": article = "die"
        case "n": article = "das"
        default: return nil
        }

        var parts = ["\(article) \(sing)"]
        if let plural = field("Nominativ Plural"), plural != "—", plural != "-" {
            parts.append("Plural: die \(plural)")
        } else {
            parts.append("Plural: —")
        }
        if g != "f", let gen = field("Genitiv Singular"), gen != "—" {
            parts.append("Genitiv: des \(gen)")
        }
        return parts.joined(separator: " · ")
    }
}
