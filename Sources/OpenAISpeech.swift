import Foundation

/// Text-to-speech through OpenAI's speech endpoint (uses the same API key as OpenAI translation).
enum OpenAISpeech {
    static func synthesize(_ text: String) async throws -> Data {
        guard let key = Keychain.get("openai"), !key.isEmpty else {
            throw EngineError(message: "Add your OpenAI API key in Settings.")
        }
        guard let url = URL(string: "https://api.openai.com/v1/audio/speech") else {
            throw EngineError(message: "Could not build the request.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": Settings.openAISpeechModel,
            "input": String(text.prefix(4000)),
            "voice": Settings.openAIVoice
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw EngineError(message: "OpenAI HTTP \(http.statusCode): \(String(msg.prefix(200)))")
        }
        return data
    }
}


/// Uses the OpenAI voice and, if OpenAI cannot be used (its speech models are shut down on 6 Jan 2027),
/// the free Google voice instead, when the language has one.
enum CloudVoice {
    static func openAIOrGoogle(_ text: String, languageCode: String) async throws -> Data {
        do {
            return try await OpenAISpeech.synthesize(text)
        } catch {
            if Task.isCancelled { throw error }
            guard !languageCode.isEmpty else { throw error }
            return try await GoogleSpeech.synthesize(text, languageCode: languageCode)
        }
    }
}
