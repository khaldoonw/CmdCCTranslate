import Foundation

/// Alternative translations (synonyms) for single words and short phrases,
/// taken from Google's free dictionary data. They are optional: any failure just shows nothing.
enum Alternatives {
    /// One to three words, up to 40 characters.
    static func isShort(_ s: String) -> Bool {
        let t = s.trimmed
        guard !t.isEmpty, t.count <= 40 else { return false }
        return t.split(whereSeparator: { $0.isWhitespace }).count <= 3
    }

    /// Returns lines like "noun: browse, skim" (without the main translation), or "" if there are none.
    static func fetch(_ input: String, to target: String, excluding main: String) async throws -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let q = input.trimmed.addingPercentEncoding(withAllowedCharacters: safe) ?? ""
        let urlString = "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=\(target)&dt=t&dt=bd&q=\(q)"
        guard let url = URL(string: urlString) else { return "" }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return "" }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [Any],
              json.count > 1,
              let entries = json[1] as? [Any] else { return "" }

        let separator = Languages.baseCode(target) == "ar" ? "، " : ", "
        let mainLower = main.trimmed.lowercased()
        var lines: [String] = []
        for entry in entries {
            guard let e = entry as? [Any], e.count > 1,
                  let pos = e[0] as? String,
                  let terms = e[1] as? [Any] else { continue }
            let words = terms.compactMap { $0 as? String }
                .filter { $0.lowercased() != mainLower }
                .prefix(6)
            if !words.isEmpty {
                lines.append("\(pos): " + words.joined(separator: separator))
            }
        }
        if lines.isEmpty { return "" }
        return "Alternatives\n" + lines.joined(separator: "\n")
    }
}
