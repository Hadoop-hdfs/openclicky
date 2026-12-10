import Foundation

/// Request construction and parsing for the Doubao Seed TTS 3.0 HTTP streaming contract.
enum DoubaoTTSClient {
    static let defaultBaseURL = "https://voice.cn-beijing.volces.com/api/v3/text-to-speech"
    static let defaultModelID = "doubao-seed-tts-3.0"
    static let defaultVoiceID = "multi_female_wenrouxiaoya_v3_uranus_bigtts"
    static let defaultLanguageCode = "zh"
    static let requestTimeout: TimeInterval = 30

    static func requestURL(endpoint: String?, voiceID: String) throws -> URL {
        let trimmedVoice = voiceID.trimmingCharacters(in: .whitespacesAndNewlines)
        var segmentAllowed = CharacterSet.urlPathAllowed
        segmentAllowed.remove("/")
        guard !trimmedVoice.isEmpty,
              let encodedVoice = trimmedVoice.addingPercentEncoding(withAllowedCharacters: segmentAllowed) else {
            throw CloudVoiceError.noKey("Doubao TTS API key and voice ID")
        }
        var raw = trimmed(endpoint)
        if raw.isEmpty { raw = defaultBaseURL }
        if raw.contains("{voice_id}") {
            raw = raw.replacingOccurrences(of: "{voice_id}", with: encodedVoice)
        } else {
            while raw.hasSuffix("/") { raw.removeLast() }
            if !raw.hasSuffix("/streaming") {
                raw += "/\(encodedVoice)/streaming"
            }
        }
        guard let url = URL(string: raw), url.scheme != nil, url.host != nil else {
            throw CloudVoiceError.unreadable("Doubao TTS endpoint")
        }
        return url
    }

    static func resolvedVoiceID(from configured: String?) -> String {
        let value = trimmed(configured)
        return value.isEmpty ? defaultVoiceID : value
    }

    static func resolvedModelID(from configured: String?) -> String {
        let value = trimmed(configured)
        if value.isEmpty || value == "seed-tts-2.0" { return defaultModelID }
        return value
    }

    static func resolvedLanguageCode(configured: String?, replyLanguage: String?) -> String {
        let explicit = trimmed(configured)
        if !explicit.isEmpty { return explicit }
        let reply = trimmed(replyLanguage).lowercased()
        if reply.isEmpty || reply.hasPrefix("zh") { return defaultLanguageCode }
        if reply.hasPrefix("yue") { return "yue" }
        if reply.hasPrefix("en") { return "en" }
        if reply.hasPrefix("ja") { return "ja" }
        return "auto"
    }

    static func makeURLRequest(text: String, languageCode: String? = nil, config: OpenClickyShellSettings) throws -> URLRequest {
        let key = trimmed(config.doubaoTtsApiKey)
        guard !key.isEmpty else { throw CloudVoiceError.noKey("Doubao TTS") }
        let speaker = resolvedVoiceID(from: config.doubaoTtsSpeaker)
        let url = try requestURL(endpoint: config.doubaoTtsBaseUrl, voiceID: speaker)
        let speed = min(2.0, max(0.5, config.doubaoTtsSpeed ?? 1.0))
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Request-Id")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "text": text,
            "model_id": resolvedModelID(from: config.doubaoTtsResourceId),
            "language_code": resolvedLanguageCode(configured: config.doubaoTtsLanguageCode, replyLanguage: languageCode),
            "output_format": [
                "format": "mp3",
                "sample_rate": 24_000,
                "bit_rate": 64_000,
            ],
            "voice_settings": [
                "speed": speed,
                "fidelity_boost": true,
            ],
            "text_normalization": true,
            "enable_markdown_filter": false,
            "enable_inline_tag": false,
            "enable_subtitle": false,
        ])
        return request
    }

    static func decodeChunkedAudio(from data: Data) throws -> Data {
        var audio = Data()
        let response = String(decoding: data, as: UTF8.self)
        for line in response.split(whereSeparator: \.isNewline) {
            var payload = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if payload.hasPrefix("data:") { payload = String(payload.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard !payload.isEmpty, payload != "[DONE]" else { continue }
            for json in jsonObjects(in: payload) {
                guard let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { continue }
                if let event = object["event"] as? String {
                    if event == "error" {
                        let errorInfo = object["error"] as? [String: Any]
                        let message = (errorInfo?["message"] as? String)
                            ?? (errorInfo?["code"] as? String)
                            ?? "Doubao TTS error"
                        throw CloudVoiceError.refused("Doubao TTS", status: 400, message: message)
                    }
                    if event == "audio", let encoded = object["audio"] as? String,
                       let chunk = Data(base64Encoded: encoded) {
                        audio.append(chunk)
                    }
                    continue
                }
                if let code = object["code"] as? Int, code != 0, code != 20_000_000 {
                    throw CloudVoiceError.refused("Doubao TTS", status: code, message: object["message"] as? String ?? "Doubao TTS error")
                }
                if let encoded = object["data"] as? String, let chunk = Data(base64Encoded: encoded) { audio.append(chunk) }
            }
        }
        guard !audio.isEmpty else { throw CloudVoiceError.unreadable("Doubao TTS") }
        return audio
    }

    private static func jsonObjects(in text: String) -> [String] {
        var objects: [String] = []
        var start: String.Index?
        var depth = 0
        var insideString = false
        var escaped = false
        for index in text.indices {
            let character = text[index]
            if depth == 0 {
                guard character == "{" else { continue }
                start = index
                depth = 1
                continue
            }
            if insideString {
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { insideString = false }
            } else if character == "\"" { insideString = true }
            else if character == "{" { depth += 1 }
            else if character == "}" {
                depth -= 1
                if depth == 0, let start { objects.append(String(text[start...index])) }
            }
        }
        return objects
    }


    static func fetchAudio(text: String, languageCode: String? = nil, config: OpenClickyShellSettings, session: URLSession = .shared) async throws -> Data {
        let request = try makeURLRequest(text: text, languageCode: languageCode, config: config)
        let (data, response) = try await session.data(for: request)
        try validateHTTP(response, data: data, vendor: "Doubao TTS")
        return try await Task.detached(priority: .userInitiated) {
            try decodeChunkedAudio(from: data)
        }.value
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
    static let sampleText = L.t("你好，语音测试已就绪。")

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
