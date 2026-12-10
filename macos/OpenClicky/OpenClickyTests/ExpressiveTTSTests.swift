import Foundation
import Testing
@testable import OpenClicky

struct ExpressiveTTSTests {
    private func settings(_ edit: (inout OpenClickyShellSettings) -> Void = { _ in }) -> OpenClickyShellSettings {
        var value = OpenClickyShellSettings()
        edit(&value)
        return value
    }

    @Test func doubaoRequestUsesV3HeadersAndBody() throws {
        let config = settings {
            $0.doubaoTtsApiKey = "key"
            $0.doubaoTtsSpeaker = "multi_female_wenrouxiaoya_v3_uranus_bigtts"
            $0.doubaoTtsSpeed = 1.5
        }
        let request = try DoubaoTTSClient.makeURLRequest(text: "你好", config: config)
        #expect(request.url?.absoluteString == "https://voice.cn-beijing.volces.com/api/v3/text-to-speech/multi_female_wenrouxiaoya_v3_uranus_bigtts/streaming")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "X-Api-Key") == "key")
        #expect(UUID(uuidString: request.value(forHTTPHeaderField: "X-Request-Id") ?? "") != nil)
        let bodyData = try #require(request.httpBody)
        let bodyObject = try JSONSerialization.jsonObject(with: bodyData)
        let body = try #require(bodyObject as? [String: Any])
        #expect(body["text"] as? String == "你好")
        #expect(body["model_id"] as? String == "doubao-seed-tts-3.0")
        #expect(body["language_code"] as? String == "zh")
        #expect(body["text_normalization"] as? Bool == true)
        #expect(body["enable_inline_tag"] as? Bool == false)
        #expect(body["enable_markdown_filter"] as? Bool == false)
        let voiceSettings = try #require(body["voice_settings"] as? [String: Any])
        #expect(voiceSettings["speed"] as? Double == 1.5)
        let outputFormat = try #require(body["output_format"] as? [String: Any])
        #expect(outputFormat["format"] as? String == "mp3")
        #expect(outputFormat["sample_rate"] as? Int == 24_000)
    }

    @Test func doubaoRequestSupportsDialectAndLegacyModelUpgrade() throws {
        let config = settings {
            $0.doubaoTtsApiKey = "secret"
            $0.doubaoTtsResourceId = "seed-tts-2.0"
            $0.doubaoTtsSpeaker = "speaker_v3"
            $0.doubaoTtsLanguageCode = "zh-CN-x-sichuan"
            $0.doubaoTtsSpeed = 0.5
        }
        let request = try DoubaoTTSClient.makeURLRequest(text: "你好", languageCode: "en", config: config)
        #expect(request.url?.absoluteString == "https://voice.cn-beijing.volces.com/api/v3/text-to-speech/speaker_v3/streaming")
        #expect(request.value(forHTTPHeaderField: "X-Api-Key") == "secret")
        let bodyData = try #require(request.httpBody)
        let bodyObject = try JSONSerialization.jsonObject(with: bodyData)
        let body = try #require(bodyObject as? [String: Any])
        #expect(body["model_id"] as? String == "doubao-seed-tts-3.0")
        #expect(body["language_code"] as? String == "zh-CN-x-sichuan")
        let voiceSettings = try #require(body["voice_settings"] as? [String: Any])
        #expect(voiceSettings["speed"] as? Double == 0.5)
    }

    @Test func doubaoDecodesTTS3JSONLEventsAndRefusesErrors() throws {
        let encoded = Data([7, 8, 9]).base64EncodedString()
        let stream = """
        {"event":"ready","session_id":"s1"}
        {"event":"audio","audio":"\(encoded)"}
        {"event":"final","is_final":true,"reason":"TTS_STREAM_FINAL_REASON_CLOSED"}
        """
        #expect(try DoubaoTTSClient.decodeChunkedAudio(from: Data(stream.utf8)) == Data([7, 8, 9]))

        let errorPayload = #"{"event":"error","error":{"type":"authentication_error","code":"unauthorized","message":"Invalid X-Api-Key"}}"#
        do {
            _ = try DoubaoTTSClient.decodeChunkedAudio(from: Data(errorPayload.utf8))
            Issue.record("Expected Doubao 3.0 error")
        } catch let error as CloudVoiceError {
            guard case .refused(_, status: 400, message: "Invalid X-Api-Key") = error else {
                Issue.record("Unexpected error: \(error)"); return
            }
        }
    }

    @Test func doubaoDecodesChunkLinesAndRefusesErrors() throws {
        let encoded = Data([1, 2, 3]).base64EncodedString()
        let data = Data("{\"code\":0,\"data\":\"\(encoded)\"}\n{\"code\":20000000,\"data\":\"\(encoded)\"}\n".utf8)
        #expect(try DoubaoTTSClient.decodeChunkedAudio(from: data) == Data([1, 2, 3, 1, 2, 3]))
        do {
            _ = try DoubaoTTSClient.decodeChunkedAudio(from: Data("{\"code\":123,\"message\":\"bad\"}\n".utf8))
            Issue.record("Expected Doubao refusal")
        } catch let error as CloudVoiceError {
            guard case .refused(_, status: 123, message: "bad") = error else { Issue.record("Unexpected error: \(error)"); return }
        }
        do {
            _ = try DoubaoTTSClient.decodeChunkedAudio(from: Data("{\"code\":0}\n".utf8))
            Issue.record("Expected empty audio refusal")
        } catch let error as CloudVoiceError {
            guard case .unreadable("Doubao TTS") = error else { Issue.record("Unexpected error: \(error)"); return }
        }
    }

    @Test func doubaoDecodesSSEAndConcatenatedJSONObjects() throws {
        let first = Data([1, 2]).base64EncodedString()
        let second = Data([3, 4]).base64EncodedString()
        let framed = "data: {\"code\":0,\"data\":\"\(first)\"}\r\ndata: {\"code\":20000000,\"data\":\"\(second)\"}\r\ndata: [DONE]\r\n"
        #expect(try DoubaoTTSClient.decodeChunkedAudio(from: Data(framed.utf8)) == Data([1, 2, 3, 4]))

        let concatenated = "{\"code\":0,\"data\":\"\(first)\"}{\"code\":0,\"data\":\"\(second)\"}"
        #expect(try DoubaoTTSClient.decodeChunkedAudio(from: Data(concatenated.utf8)) == Data([1, 2, 3, 4]))
    }

    @Test func customOpenAITTSNormalizesURLAndAllowsKeylessRequests() throws {
        let config = settings {
            $0.customTtsBaseUrl = "http://localhost:5000/v1/"
            $0.customTtsModel = "tts-1"
            $0.customTtsVoice = "alloy"
            $0.customTtsSpeed = 1.25
        }
        let request = try CustomOpenAITTSClient.makeURLRequest(text: "hello", config: config)
        #expect(request.url?.absoluteString == "http://localhost:5000/v1/audio/speech")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let bodyData = try #require(request.httpBody)
        let bodyObject = try JSONSerialization.jsonObject(with: bodyData)
        let body = try #require(bodyObject as? [String: Any])
        #expect(body["model"] as? String == "tts-1")
        #expect(body["voice"] as? String == "alloy")
        #expect(body["speed"] as? Double == 1.25)
        #expect(body["response_format"] as? String == "mp3")
        #expect(body["input"] as? String == "hello")
        let exact = try CustomOpenAITTSClient.normalizedURL(from: "https://tts.example/v1/audio/speech")
        #expect(exact.absoluteString == "https://tts.example/v1/audio/speech")
        var authenticated = config
        authenticated.customTtsApiKey = "secret"
        let keyed = try CustomOpenAITTSClient.makeURLRequest(text: "hello", config: authenticated)
        #expect(keyed.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
    }

    @Test func expressiveVoicesAreOfferedAndPrioritizedWhenConfigured() {
        let config = settings {
            $0.doubaoTtsApiKey = "key"
            $0.doubaoTtsSpeaker = "speaker"
            $0.customTtsBaseUrl = "http://localhost:5000/v1"
            $0.customTtsModel = "tts-1"
            $0.customTtsVoice = "alloy"
        }
        #expect(SpeechVoiceChoice.canSpeak(.doubao, settings: config, hasAccount: false, kokoroInstalled: false, languageCode: "zh"))
        #expect(SpeechVoiceChoice.canSpeak(.customOpenAI, settings: config, hasAccount: false, kokoroInstalled: false, languageCode: "zh"))
        #expect(SpeechVoiceChoice.automaticOrder.firstIndex(of: .doubao)! < SpeechVoiceChoice.automaticOrder.firstIndex(of: .account)!)
        #expect(SpeechVoiceChoice.automaticOrder.firstIndex(of: .customOpenAI)! < SpeechVoiceChoice.automaticOrder.firstIndex(of: .account)!)
        #expect(SpeechVoiceChoice.offered(settings: config, hasAccount: true, languageCode: "zh").contains(.doubao))
        #expect(SpeechVoiceChoice.offered(settings: config, hasAccount: true, languageCode: "zh").contains(.customOpenAI))
        #expect(SpeechVoiceChoice.resolve(settings: config, hasAccount: true, kokoroInstalled: false, languageCode: "zh") == .doubao)
    }

    @Test func doubaoCanSpeakRequiresNonEmptyKeyAndFallsBackToDefaultVoice() throws {
        let withKeyOnly = settings {
            $0.doubaoTtsApiKey = "key"
            $0.doubaoTtsSpeaker = "   "
        }
        let missingKey = settings {
            $0.doubaoTtsApiKey = " "
            $0.doubaoTtsSpeaker = "speaker"
        }
        #expect(SpeechVoiceChoice.canSpeak(.doubao, settings: withKeyOnly, hasAccount: false, kokoroInstalled: false, languageCode: "zh"))
        #expect(!SpeechVoiceChoice.canSpeak(.doubao, settings: missingKey, hasAccount: false, kokoroInstalled: false, languageCode: "zh"))
        let request = try DoubaoTTSClient.makeURLRequest(text: "你好", config: withKeyOnly)
        #expect(request.url?.absoluteString == "https://voice.cn-beijing.volces.com/api/v3/text-to-speech/multi_female_wenrouxiaoya_v3_uranus_bigtts/streaming")
    }

    @Test func doubaoDecodesCRLFWithTrailingBlankLinesAndMidStreamError() throws {
        let encoded = Data([4, 5, 6]).base64EncodedString()
        let crlf = "{\"code\":0,\"data\":\"\(encoded)\"}\r\n\r\n{\"code\":20000000,\"data\":\"\(encoded)\"}\r\n   \r\n"
        #expect(try DoubaoTTSClient.decodeChunkedAudio(from: Data(crlf.utf8)) == Data([4, 5, 6, 4, 5, 6]))

        let midStreamError = "{\"code\":0,\"data\":\"\(encoded)\"}\n{\"code\":45000000,\"message\":\"quota exceeded\"}\n"
        do {
            _ = try DoubaoTTSClient.decodeChunkedAudio(from: Data(midStreamError.utf8))
            Issue.record("Expected mid-stream Doubao refusal")
        } catch let error as CloudVoiceError {
            guard case .refused(_, status: 45_000_000, message: "quota exceeded") = error else {
                Issue.record("Unexpected error: \(error)"); return
            }
        }
    }

    @Test func customOpenAITTSHandlesTrailingSlashesAndRejectsInvalidURL() throws {
        #expect(try CustomOpenAITTSClient.normalizedURL(from: "https://tts.example/v1///").absoluteString == "https://tts.example/v1/audio/speech")
        #expect(try CustomOpenAITTSClient.normalizedURL(from: "https://tts.example/v1/audio/speech/").absoluteString == "https://tts.example/v1/audio/speech")
        #expect(throws: CloudVoiceError.self) {
            _ = try CustomOpenAITTSClient.normalizedURL(from: "not-a-valid-url")
        }
    }

    @Test func allCloudVoicesUseCloudDeadlineAndLocalVoicesDoNot() {
        let cloud: [SpeechVoiceChoice] = [.account, .openAI, .elevenLabs, .google, .gemini, .polly, .sarvam, .doubao, .customOpenAI]
        let local: [SpeechVoiceChoice] = [.automatic, .kokoro, .mac]
        for voice in cloud { #expect(voice.usesCloudDeadline, "\(voice) should use cloud deadline") }
        for voice in local { #expect(!voice.usesCloudDeadline, "\(voice) should not use cloud deadline") }
    }

    @Test func wholeFileCloudDeadlineIsLongerThanAccountDeadline() {
        #expect(CloudVoiceDeadline.seconds(forPieceNumber: 0) == 12)
        #expect(CloudVoiceDeadline.seconds(forPieceNumber: 1) == 15)
        #expect(AccountVoiceDeadline.seconds(forPieceNumber: 0) == 4)
        #expect(AccountVoiceDeadline.seconds(forPieceNumber: 1) == 6)
    }

    @Test @MainActor func ttsTestProbeReturnsAudioDataOnSuccessAndErrorOnFailure() async {
        let config = settings {
            $0.customTtsBaseUrl = "https://tts.example/v1"
            $0.customTtsModel = "tts-1"
            $0.customTtsVoice = "alloy"
        }
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockTTSURLProtocol.self]
        let session = URLSession(configuration: sessionConfig)

        MockTTSURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data([0x49, 0x44, 0x33]))
        }
        let ok = await TTSTestProbe.run(voice: .customOpenAI, settings: config, session: session)
        #expect(ok.data == Data([0x49, 0x44, 0x33]))
        #expect(ok.latency != nil)
        #expect(ok.error == nil)

        MockTTSURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
            return (response, Data("boom".utf8))
        }
        let fail = await TTSTestProbe.run(voice: .customOpenAI, settings: config, session: session)
        #expect(fail.data == nil)
        #expect(fail.latency == nil)
        #expect(fail.error?.contains("500") == true)
    }
}

private final class MockTTSURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@MainActor
struct ExpressiveAnswerVoiceFallbackTests {
    @Test func cloudDeadlineFailureFallsBackWithoutAccountRestCallbacks() async throws {
        var accountTroubles = 0
        var cloudTroubles = 0
        var troubledAnswers = 0
        let session = AnswerVoiceSession(
            speaksWithAccountVoice: false,
            usesCloudDeadline: true,
            fetchAccountAudio: { _ in throw CancellationError() },
            fetchFallbackAudio: { text in .whole(Data("local:\(text)".utf8)) },
            deadlineSeconds: { _ in 0.05 },
            onAccountTrouble: { _ in accountTroubles += 1 },
            onCloudTrouble: { _ in cloudTroubles += 1 },
            onTroubledAnswer: { troubledAnswers += 1 }
        )
        let audio = try await session.audio(for: "hello")
        guard case .whole(let data) = audio else { Issue.record("Expected local whole audio"); return }
        #expect(String(decoding: data, as: UTF8.self) == "local:hello")
        #expect(session.hasFallenBack)
        #expect(accountTroubles == 0)
        #expect(troubledAnswers == 0)
        #expect(cloudTroubles == 1)
    }
    @Test func cloudDeadlineTimeoutFallsBackWithoutAccountRestCallbacks() async throws {
        var accountTroubles = 0
        var cloudTroubles = 0
        var troubledAnswers = 0
        let session = AnswerVoiceSession(
            speaksWithAccountVoice: false,
            usesCloudDeadline: true,
            fetchAccountAudio: { _ in
                try await Task.sleep(nanoseconds: 5_000_000_000)
                return .whole(Data("cloud".utf8))
            },
            fetchFallbackAudio: { text in .whole(Data("local:\(text)".utf8)) },
            deadlineSeconds: { _ in 0.05 },
            onAccountTrouble: { _ in accountTroubles += 1 },
            onCloudTrouble: { _ in cloudTroubles += 1 },
            onTroubledAnswer: { troubledAnswers += 1 }
        )
        let audio = try await session.audio(for: "hello")
        guard case .whole(let data) = audio else { Issue.record("Expected local whole audio"); return }
        #expect(String(decoding: data, as: UTF8.self) == "local:hello")
        #expect(session.hasFallenBack)
        #expect(accountTroubles == 0)
        #expect(troubledAnswers == 0)
        #expect(cloudTroubles == 1)
    }
}
