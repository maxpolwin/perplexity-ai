import CryptoKit
import Foundation

/// Minimal ElevenLabs text-to-speech client.
/// API: POST https://api.elevenlabs.io/v1/text-to-speech/{voice_id}, header `xi-api-key`.
/// The API key is stored in the Keychain (this device only) and never logged.
enum ElevenLabs {
    struct Voice: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let detail: String
    }

    enum Failure: LocalizedError {
        case missingKey, missingVoice, unauthorized, quota, http(Int, String), badResponse

        var errorDescription: String? {
            switch self {
            case .missingKey: "Add your ElevenLabs API key in Account › Listening."
            case .missingVoice: "Choose an ElevenLabs voice in Account › Listening."
            case .unauthorized: "ElevenLabs rejected the API key."
            case .quota: "ElevenLabs quota or rate limit reached. Try again later or switch to the on-device voice."
            case .http(let code, let message): "ElevenLabs error \(code): \(message)"
            case .badResponse: "ElevenLabs returned an unexpected response."
            }
        }
    }

    private static let keyAccount = "tts.elevenlabs.apikey"
    private static let base = URL(string: "https://api.elevenlabs.io/v1/")!

    // MARK: Key

    static var hasKey: Bool { apiKey != nil }

    static var apiKey: String? {
        guard let data = Keychain.data(for: keyAccount),
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    static func saveKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try Keychain.set(Data(trimmed.utf8), for: keyAccount)
    }

    static func removeKey() { Keychain.delete(keyAccount) }

    // MARK: Requests

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 60
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    static func voices() async throws -> [Voice] {
        guard let key = apiKey else { throw Failure.missingKey }
        var req = URLRequest(url: base.appendingPathComponent("voices"))
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: req)
        try check(response, data)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["voices"] as? [[String: Any]] else { throw Failure.badResponse }
        return list.compactMap { v in
            guard let id = v["voice_id"] as? String, let name = v["name"] as? String else { return nil }
            let labels = (v["labels"] as? [String: Any]) ?? [:]
            let detail = ["accent", "gender", "age", "descriptive", "use_case"]
                .compactMap { labels[$0] as? String }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            return Voice(id: id, name: name, detail: detail)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Returns MP3 audio for `text`, from the on-device cache when available.
    /// `previous`/`next` give the model context so prosody flows across paragraphs.
    static func audio(for text: String, previous: String?, next: String?,
                      voiceID: String, model: String) async throws -> URL {
        let file = cacheFile(text: text, voiceID: voiceID, model: model)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let key = apiKey else { throw Failure.missingKey }

        var comps = URLComponents(url: base.appendingPathComponent("text-to-speech/\(voiceID)"),
                                  resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "output_format", value: "mp3_44100_128")]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
        var body: [String: Any] = ["text": text, "model_id": model]
        if let previous { body["previous_text"] = String(previous.suffix(1000)) }
        if let next { body["next_text"] = String(next.prefix(1000)) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let started = Date()
        let (data, response) = try await session.data(for: req)
        try check(response, data)
        guard data.count > 512 else { throw Failure.badResponse }
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        Log.speech.debug("Cloud TTS \(text.count, privacy: .public) chars in \(Date().timeIntervalSince(started), format: .fixed(precision: 2), privacy: .public)s")
        return file
    }

    private static func check(_ response: URLResponse, _ data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw Failure.badResponse }
        switch http.statusCode {
        case 200..<300: return
        case 401, 403: throw Failure.unauthorized
        case 429: throw Failure.quota
        default:
            var message = HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let d = root["detail"] as? [String: Any], let m = d["message"] as? String { message = m }
                else if let m = root["detail"] as? String { message = m }
            }
            Log.speech.error("ElevenLabs HTTP \(http.statusCode, privacy: .public)")
            throw Failure.http(http.statusCode, String(message.prefix(200)))
        }
    }

    // MARK: Cache

    static var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("tts", isDirectory: true)
    }

    private static func cacheFile(text: String, voiceID: String, model: String) -> URL {
        let digest = SHA256.hash(data: Data("\(voiceID)|\(model)|\(text)".utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent(name + ".mp3")
    }

    static func cacheSize() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func clearCache() {
        try? FileManager.default.removeItem(at: cacheDirectory)
    }
}
