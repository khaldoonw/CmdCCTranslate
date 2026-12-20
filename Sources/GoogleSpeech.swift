import Foundation

/// Free text-to-speech through Google Translate's public endpoint (no API key, unofficial).
enum GoogleSpeech {
    static func synthesize(_ text: String, languageCode: String) async throws -> Data {
        let chunks = split(String(text.prefix(1200)), maxLen: 180)
        guard !chunks.isEmpty else { throw EngineError(message: "Nothing to read.") }
        // All chunks are requested at the same time and joined in the right order.
        let parts = try await withThrowingTaskGroup(of: (Int, Data).self) { group -> [Data] in
            for (i, chunk) in chunks.enumerated() {
                group.addTask { (i, try await GoogleSpeech.fetch(chunk, languageCode: languageCode)) }
            }
            var done: [(Int, Data)] = []
            for try await item in group { done.append(item) }
            return done.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
        return parts.reduce(Data(), +)
    }

    private static func fetch(_ text: String, languageCode: String) async throws -> Data {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let q = text.addingPercentEncoding(withAllowedCharacters: safe) ?? ""
        let urlString = "https://translate.google.com/translate_tts?ie=UTF-8&client=tw-ob&tl=\(languageCode)&q=\(q)"
        guard let url = URL(string: urlString) else { throw EngineError(message: "Could not build the request.") }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw EngineError(message: "Google voice HTTP \(http.statusCode). Google may be limiting this free service.")
        }
        if data.isEmpty { throw EngineError(message: "Google returned no audio for this language.") }
        return data
    }

    /// The free endpoint accepts short texts only, so long texts are split at punctuation.
    private static func split(_ text: String, maxLen: Int) -> [String] {
        var chunks: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            let isBreak = ".!?؟،,;\n".contains(ch)
            if current.count >= maxLen || (isBreak && current.count >= maxLen / 2) {
                chunks.append(current)
                current = ""
            }
        }
        if !current.trimmed.isEmpty { chunks.append(current) }
        return chunks.map { $0.trimmed }.filter { !$0.isEmpty }
    }
}
