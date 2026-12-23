import Foundation

/// Your own fixed translations, one per line: `term = translation`.
/// - A text that is exactly a glossary term is answered from the glossary (no internet needed).
/// - For the OpenAI and Claude engines the whole glossary is also added to the instructions.
enum Glossary {
    static func entries() -> [(term: String, translation: String)] {
        Settings.glossary.components(separatedBy: .newlines).compactMap { raw in
            let line = raw.trimmed
            if line.isEmpty || line.hasPrefix("#") { return nil }
            guard let r = line.range(of: "=") ?? line.range(of: "→") ?? line.range(of: "->") else { return nil }
            let term = String(line[line.startIndex..<r.lowerBound]).trimmed
            let value = String(line[r.upperBound...]).trimmed
            return term.isEmpty || value.isEmpty ? nil : (term, value)
        }
    }

    static func exact(_ input: String) -> String? {
        let key = input.trimmed.lowercased()
        guard !key.isEmpty, key.count <= 120 else { return nil }
        return entries().first { $0.term.lowercased() == key }?.translation
    }

    static func promptSuffix() -> String {
        let list = entries().prefix(100)
        if list.isEmpty { return "" }
        let pairs = list.map { "\($0.term) = \($0.translation)" }.joined(separator: "; ")
        return " Always use these fixed translations for these terms: \(pairs). "
    }
}
