import Foundation

/// Natural-sounding text-to-speech through the ElevenLabs API.
enum ElevenLabs {
    static func synthesize(_ text: String) async throws -> Data {
        guard let key = Keychain.get("elevenlabs"), !key.isEmpty else {
            throw EngineError(message: "Add your ElevenLabs API key in Settings.")
        }
        let voice = Settings.elevenVoiceID.trimmed
        guard !voice.isEmpty else {
            throw EngineError(message: "Add an ElevenLabs Voice ID in Settings.")
        }
        guard let url = URL(string: "https://api.elevenlabs.io/v1/text-to-speech/\(voice)") else {
            throw EngineError(message: "The Voice ID is not valid.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
        let body: [String: Any] = [
            "text": String(text.prefix(5000)),
            "model_id": Settings.elevenModel
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw EngineError(message: "ElevenLabs HTTP \(http.statusCode): \(String(msg.prefix(200)))")
        }
        return data
    }
}
