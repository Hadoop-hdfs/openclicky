import Foundation

/// Request construction and parsing for the verified Doubao TTS 2.0 V3 HTTP contract.
enum DoubaoTTSClient {
    static let defaultBaseURL = "https://openspeech.bytedance.com/api/v3/tts/unidirectional"
    static let defaultResourceID = "seed-tts-2.0"
    static let requestTimeout: TimeInterval = 30

    static func makeURLRequest(text: String, config: OpenClickyShellSettings) throws -> URLRequest {
        let key = trimmed(config.doubaoTtsApiKey)
        let speaker = trimmed(config.doubaoTtsSpeaker)
        guard !key.isEmpty, !speaker.isEmpty else { throw CloudVoiceError.noKey("Doubao TTS API key and speaker") }
        let endpoint = trimmed(config.doubaoTtsBaseUrl).isEmpty ? defaultBaseURL : trimmed(config.doubaoTtsBaseUrl)
        guard let url = URL(string: endpoint), url.scheme != nil, url.host != nil else {
            throw CloudVoiceError.unreadable("Doubao TTS endpoint")
        }
        let speed = min(2.0, max(0.5, config.doubaoTtsSpeed ?? 1.0))
        let speechRate = min(100, max(-50, Int(((speed - 1.0) * 100.0).rounded())))
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(trimmed(config.doubaoTtsResourceId).isEmpty ? defaultResourceID : trimmed(config.doubaoTtsResourceId),
                         forHTTPHeaderField: "X-Api-Resource-Id")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Request-Id")
        let appID = trimmed(config.doubaoTtsAppId)
        if appID.isEmpty {
            request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        } else {
            request.setValue(appID, forHTTPHeaderField: "X-Api-App-Id")
            request.setValue(key, forHTTPHeaderField: "X-Api-Access-Key")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "user": ["uid": "openclicky"],
            "req_params": [
                "text": text,
                "speaker": speaker,
                "audio_params": ["format": "mp3", "sample_rate": 24_000, "speech_rate": speechRate],
                "additions": "{\"disable_markdown_filter\":true}",
            ],
        ])
        return request
    }

    static func decodeChunkedAudio(from data: Data) throws -> Data {
        var audio = Data()
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: { $0.isNewline }) {
            guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let bytes = Data(line.utf8)
            guard let object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { continue }
            if let code = object["code"] as? Int, code != 0, code != 20_000_000 {
                throw CloudVoiceError.refused("Doubao TTS", status: code, message: object["message"] as? String ?? "Doubao TTS error")
            }
            if let encoded = object["data"] as? String, let chunk = Data(base64Encoded: encoded) { audio.append(chunk) }
        }
        guard !audio.isEmpty else { throw CloudVoiceError.unreadable("Doubao TTS") }
        return audio
    }

    static func fetchAudio(text: String, config: OpenClickyShellSettings, session: URLSession = .shared) async throws -> Data {
        let request = try makeURLRequest(text: text, config: config)
        let (data, response) = try await session.data(for: request)
        try validateHTTP(response, data: data, vendor: "Doubao TTS")
        return try decodeChunkedAudio(from: data)
    }

    private static func trimmed(_ value: String?) -> String { value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
}

/// Request construction for an OpenAI-compatible `/v1/audio/speech` endpoint.
enum CustomOpenAITTSClient {
    static let requestTimeout: TimeInterval = 30

    static func normalizedURL(from baseURL: String) throws -> URL {
        var endpoint = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while endpoint.hasSuffix("/") { endpoint.removeLast() }
        if !endpoint.hasSuffix("/audio/speech") { endpoint += "/audio/speech" }
        guard let url = URL(string: endpoint), url.scheme != nil, url.host != nil else {
            throw CloudVoiceError.unreadable("Custom OpenAI TTS endpoint")
        }
        return url
    }

    static func makeURLRequest(text: String, config: OpenClickyShellSettings) throws -> URLRequest {
        let model = config.customTtsModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let voice = config.customTtsVoice?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !model.isEmpty, !voice.isEmpty, let baseURL = config.customTtsBaseUrl, !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CloudVoiceError.unreadable("Custom OpenAI TTS settings")
        }
        var request = URLRequest(url: try normalizedURL(from: baseURL), timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key = config.customTtsApiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let speed = min(4.0, max(0.25, config.customTtsSpeed ?? 1.0))
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "input": text, "voice": voice, "speed": speed, "response_format": "mp3",
        ])
        return request
    }

    static func fetchAudio(text: String, config: OpenClickyShellSettings, session: URLSession = .shared) async throws -> Data {
        let request = try makeURLRequest(text: text, config: config)
        let (data, response) = try await session.data(for: request)
        try validateHTTP(response, data: data, vendor: "Custom OpenAI TTS")
        return data
    }
}

struct TTSTestProbeResult {
    let data: Data?
    let latency: TimeInterval?
    let error: String?

    init(data: Data? = nil, latency: TimeInterval?, error: String?) {
        self.data = data
        self.latency = latency
        self.error = error
    }
}

enum TTSTestProbe {
    static let sampleText = "你好，语音测试已就绪。"

    @MainActor
    static func run(voice: SpeechVoiceChoice, settings: OpenClickyShellSettings? = nil,
                    session: URLSession = .shared) async -> TTSTestProbeResult {
        let config = settings ?? OpenClickyConfiguration.settings
        let startedAt = Date()
        do {
            let data: Data
            switch voice {
            case .doubao: data = try await DoubaoTTSClient.fetchAudio(text: sampleText, config: config, session: session)
            case .customOpenAI: data = try await CustomOpenAITTSClient.fetchAudio(text: sampleText, config: config, session: session)
            default: throw CloudVoiceError.unreadable("Test voice")
            }
            guard !data.isEmpty else { throw CloudVoiceError.unreadable(voice.title) }
            return TTSTestProbeResult(data: data, latency: Date().timeIntervalSince(startedAt), error: nil)
        } catch {
            return TTSTestProbeResult(data: nil, latency: nil, error: error.localizedDescription)
        }
    }
}

private func validateHTTP(_ response: URLResponse, data: Data, vendor: String) throws {
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else {
        throw CloudVoiceError.refused(vendor, status: status, message: String(decoding: data.prefix(300), as: UTF8.self))
    }
    guard !data.isEmpty else { throw CloudVoiceError.unreadable(vendor) }
}
