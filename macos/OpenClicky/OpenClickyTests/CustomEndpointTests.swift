import Foundation
import Testing
@testable import OpenClicky

struct CustomEndpointTests {
    @Test func normalizesOpenAIPaths() {
        for base in ["https://example.test/v1", "https://example.test/v1/", "https://example.test/v1/chat/completions/", "https://example.test/V1/CHAT/COMPLETIONS"] {
            #expect(CustomEndpointProtocol.openai.endpointURL(baseURL: base, model: "m")?.absoluteString.lowercased() == "https://example.test/v1/chat/completions")
        }
        for base in ["https://example.test", "https://example.test/"] {
            #expect(CustomEndpointProtocol.openai.endpointURL(baseURL: base, model: "m")?.path == "/v1/chat/completions")
        }
        #expect(CustomEndpointProtocol.openai.endpointURL(baseURL: "https://example.test/proxy%20path", model: "m")?.absoluteString == "https://example.test/proxy%20path/chat/completions")
    }

    @Test func normalizesAnthropicPaths() {
        for (base, path) in [("https://example.test", "/v1/messages"), ("https://example.test/", "/v1/messages"),
                             ("https://example.test/v1", "/v1/messages"), ("https://example.test/v1/", "/v1/messages"),
                             ("https://example.test/v1beta", "/v1beta/messages"), ("https://example.test/api", "/api/messages"),
                             ("https://example.test/v1/messages/", "/v1/messages"), ("https://example.test/API/MESSAGES/", "/API/MESSAGES")] {
            #expect(CustomEndpointProtocol.anthropic.endpointURL(baseURL: base, model: "m")?.path == path)
        }
    }


    @Test func normalizesGeminiPathsAndEscapesModel() {
        for base in ["https://example.test", "https://example.test/", "https://example.test/v1beta", "https://example.test/v1beta/"] {
            #expect(CustomEndpointProtocol.gemini.endpointURL(baseURL: base, model: "gemini-test")?.absoluteString == "https://example.test/v1beta/models/gemini-test:streamGenerateContent?alt=sse")
        }
        #expect(CustomEndpointProtocol.gemini.endpointURL(baseURL: "https://example.test/proxy/", model: "a?b#c")?.absoluteString == "https://example.test/proxy/v1beta/models/a%3Fb%23c:streamGenerateContent?alt=sse")
    }

    @Test func rejectsInvalidEndpointsAndRequiresAModelButNoKey() {
        for base in ["", "relative/path", "file:///tmp/model", "https://", "ftp://example.test"] {
            #expect(CustomEndpointProtocol.openai.endpointURL(baseURL: base, model: "m") == nil)
        }
        var settings = OpenClickyShellSettings()
        settings.customEndpointBaseUrl = " http://localhost:8080/v1/ "
        settings.customEndpointModel = " local-model "
        settings.answerSource = "custom"
        let credentials = ProviderCredentials(settings: settings)
        #expect(credentials.canAnswer(with: .custom))
        settings.answerSource = nil
        settings.useClaudeCodePlan = true
        #expect(ProviderRouter.route(for: .claude, credentials: ProviderCredentials(settings: settings)) == .answerProvider(.claudeCodePlan))
        settings.useClaudeCodePlan = false
        settings.useCodexPlan = true
        #expect(ProviderRouter.route(for: .claude, credentials: ProviderCredentials(settings: settings)) == .answerProvider(.codexPlan))
        settings.useCodexPlan = false
        #expect(ProviderRouter.route(for: .claude, credentials: credentials) == .answerProvider(.custom))
        #expect(OpenClickyConfiguration.isConfigured(settings))
        settings.customEndpointModel = " "
        #expect(!ProviderCredentials(settings: settings).canAnswer(with: .custom))
        settings.customEndpointModel = "m"
        settings.customEndpointProtocol = "unsupported"
        #expect(!ProviderCredentials(settings: settings).canAnswer(with: .custom))
    }

    @Test func customModelOverrideTakesPrecedenceOverEndpointModel() async throws {
        var settings = OpenClickyShellSettings()
        settings.customEndpointBaseUrl = "http://localhost:8080"
        settings.customEndpointModel = "endpoint-model"
        let credentials = ProviderCredentials(settings: settings)
        let provider = try await AnswerProviderFactory.make(for: .custom, credentials: credentials, modelOverrides: ["custom": "override-model"])
        #expect((provider as? OpenAIChatAnswerProvider)?.model == "override-model")
    }

    @Test func customEndpointAppearsInPolisherFallbackOrder() {
        var settings = OpenClickyShellSettings()
        settings.customEndpointBaseUrl = "http://localhost:8080"
        settings.customEndpointModel = "local"
        let credentials = ProviderCredentials(settings: settings)
        #expect(AnswerKeyTakePolisher.sourcesInOrder.contains(.custom))
        #expect(AnswerKeyTakePolisher.firstAvailable(credentials: credentials)?.source == .custom)
    }

    private var question: AnswerRequest {
        AnswerRequest(images: [.init(data: Data([1, 2]), label: "screen", mediaType: "image/png")], systemPrompt: "system",
                      history: [.init(user: "before", assistant: "answer")], userPrompt: "hi", tools: [
                        .init(name: "open_app", description: "Open", inputSchemaJSON: Data(#"{"type":"object"}"#.utf8))
                      ], maxTokens: 77)
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        let data = try #require(request.httpBody)
        let object = try JSONSerialization.jsonObject(with: data)
        return try #require(object as? [String: Any])
    }

    @Test func openAIOverrideUsesCustomHostAndOptionalAuthentication() throws {
        let request = try OpenAIChatAnswerProvider.makeURLRequest(source: .custom, apiKey: "", model: "local", answerRequest: question,
                                                                 baseURLOverride: URL(string: "http://localhost:8080/v1/"))
        #expect(request.url?.absoluteString == "http://localhost:8080/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(try body(request)["max_tokens"] as? Int == 77)
        let authenticated = try OpenAIChatAnswerProvider.makeURLRequest(source: .custom, apiKey: "secret", model: "local", answerRequest: question,
                                                                       baseURLOverride: URL(string: "https://example.test/v1/chat/completions"))
        #expect(authenticated.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
    }

    @Test func geminiOverrideUsesCustomHostAndModel() throws {
        let request = try GeminiAnswerProvider.makeURLRequest(apiKey: "", model: "local", answerRequest: question,
                                                             baseURLOverride: URL(string: "http://localhost:8080/v1beta/"))
        #expect(request.url?.absoluteString == "http://localhost:8080/v1beta/models/local:streamGenerateContent?alt=sse")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == nil)
        #expect((try body(request)["generationConfig"] as? [String: Any])?["maxOutputTokens"] as? Int == 77)
    }
    @Test func invalidCustomGeminiBaseURLUsesEndpointError() {
        do {
            _ = try GeminiAnswerProvider.makeURLRequest(apiKey: "", model: "local", answerRequest: question,
                                                        baseURLOverride: URL(string: "file:///tmp"))
            Issue.record("Expected an invalid custom endpoint error")
        } catch let error as AnswerProviderError {
            #expect(error.message == "Enter a valid HTTP or HTTPS base URL and a model.")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func customAnthropicRequestPreservesImagesHistoryAndTools() throws {
        var settings = OpenClickyShellSettings()
        settings.customEndpointProtocol = "anthropic"
        settings.customEndpointBaseUrl = "https://example.test/proxy/v1/"
        settings.customEndpointModel = "claude-local"
        let endpoint = try #require(CustomEndpointConfiguration(settings: settings))
        let request = try ClaudeAPI.makeCustomAnthropicRequest(endpoint: endpoint, answerRequest: question)
        #expect(request.url?.absoluteString == "https://example.test/proxy/v1/messages")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        let object = try body(request)
        #expect(object["model"] as? String == "claude-local")
        #expect(object["max_tokens"] as? Int == 77)
        #expect(object["stream"] as? Bool == true)
        let messages = try #require(object["messages"] as? [[String: Any]])
        #expect(messages.count == 3)
        #expect((messages[2]["content"] as? [[String: Any]])?.first?["type"] as? String == "image")
        #expect((object["tools"] as? [[String: Any]])?.first?["name"] as? String == "open_app")
        let system = try #require((object["system"] as? [[String: Any]])?.first)
        #expect(system["type"] as? String == "text")
        #expect(system["text"] as? String == "system")
        #expect(system["cache_control"] as? [String: String] == ["type": "ephemeral"])
        #expect((object["tools"] as? [[String: Any]])?.last?["cache_control"] as? [String: String] == ["type": "ephemeral"])
    }

    @Test func customConfigurationMergesAndTightensPermissions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("shell.json")
        try Data(#"{"token":"keep","future":{"value":1},"askHistoryTurns":4}"#.utf8).write(to: file)
        #expect(OpenClickyConfiguration.update(fileAt: file) {
            $0.customEndpointProtocol = "gemini"
            $0.customEndpointBaseUrl = "https://example.test"
            $0.customEndpointApiKey = "secret"
            $0.customEndpointModel = "local"
            $0.askMaxOutputTokens = 2048
            $0.askMaxInputChars = 300
        })
        let loaded = OpenClickyConfiguration.load(fileURL: file, environment: [:])
        #expect(loaded.customEndpointProtocol == "gemini")
        #expect(loaded.customEndpointBaseUrl == "https://example.test")
        #expect(loaded.customEndpointApiKey == "secret")
        #expect(loaded.customEndpointModel == "local")
        #expect(loaded.askHistoryTurns == 4)
        #expect(loaded.askMaxOutputTokens == 2048)
        #expect(loaded.askMaxInputChars == 300)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(object["token"] as? String == "keep")
        #expect((object["future"] as? [String: Int])?["value"] == 1)
        #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(OpenClickyConfiguration.update(fileAt: file) { $0.customEndpointApiKey = nil })
        #expect(OpenClickyConfiguration.load(fileURL: file, environment: [:]).customEndpointApiKey == nil)
    }

    @Test func customEndpointChangesDoNotInvalidateRealtimeFingerprint() {
        let original = OpenClickyShellSettings()
        let fingerprint = OpenClickyConfiguration.credentialFingerprint(of: original)
        for keyPath in [\OpenClickyShellSettings.customEndpointProtocol, \.customEndpointBaseUrl, \.customEndpointApiKey, \.customEndpointModel] {
            var changed = original
            changed[keyPath: keyPath] = "changed"
            #expect(OpenClickyConfiguration.credentialFingerprint(of: changed) == fingerprint)
        }
    }

    @Test func limitsDefaultClampAndDisableHistory() {
        var settings = OpenClickyShellSettings()
        #expect(AskLimits(settings: settings).historyTurns == 10)
        #expect(AskLimits(settings: settings).maxOutputTokens == 1024)
        settings.askHistoryTurns = -1
        settings.askMaxOutputTokens = 0
        #expect(AskLimits(settings: settings).history([1, 2, 3]).isEmpty)
        #expect(AskLimits(settings: settings).maxOutputTokens == 64)
        settings.askHistoryTurns = 100
        settings.askMaxOutputTokens = Int.max
        #expect(Array(AskLimits(settings: settings).history(Array(0..<40))) == Array(10..<40))
        #expect(AskLimits(settings: settings).maxOutputTokens == 32768)
        settings.askHistoryTurns = 2
        #expect(Array(AskLimits(settings: settings).history([1, 2, 3])) == [2, 3])
    }

    @Test func truncationKeepsUnicodeCharactersAndUnlimitedInputs() {
        var settings = OpenClickyShellSettings()
        let text = "👨‍👩‍👧‍👦你好世界"
        #expect(AskLimits(settings: settings).truncate(text) == text)
        for value in [0, -1] {
            settings.askMaxInputChars = value
            #expect(AskLimits(settings: settings).truncate(text) == text)
        }
        settings.askMaxInputChars = 3
        #expect(AskLimits(settings: settings).truncate(text) == "👨‍👩‍👧‍👦你好... [truncated]")
        #expect(AskLimits(settings: settings).truncate("你好啊") == "你好啊")
    }

    private func endpoint(_ kind: CustomEndpointProtocol) throws -> CustomEndpointConfiguration {
        var settings = OpenClickyShellSettings()
        settings.customEndpointProtocol = kind.rawValue
        settings.customEndpointBaseUrl = "http://localhost:8080"
        settings.customEndpointModel = "local"
        return try #require(CustomEndpointConfiguration(settings: settings))
    }

    private func response(_ lines: [String], status: Int = 200) -> AnswerHTTPResponseLines {
        AnswerHTTPResponseLines(statusCode: status, bodyLines: AsyncThrowingStream { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        })
    }

    @Test func probesAllProtocolsWithOneTokenAndOptionalAuthentication() async throws {
        for kind in CustomEndpointProtocol.allCases {
            let endpoint = try endpoint(kind)
            let lines: [String]
            switch kind {
            case .openai:
                lines = [#"data: {"choices":[{"delta":{"content":"h"}}]}"#, "data: [DONE]"]
            case .anthropic:
                lines = [#"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"h"}}"#,
                         #"data: {"type":"message_stop"}"#]
            case .gemini:
                lines = [#"data: {"candidates":[{"content":{"parts":[{"text":"h"}]},"finishReason":"MAX_TOKENS"}]}"#]
            }
            let response = response(lines)
            let result = try await CustomEndpointProbe.run(endpoint: endpoint) { request in
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
                #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == nil)
                let body = try self.body(request)
                if kind == .gemini {
                    #expect((body["generationConfig"] as? [String: Any])?["maxOutputTokens"] as? Int == 16)
                } else {
                    #expect(body["max_tokens"] as? Int == 16)
                    #expect(body["stream"] as? Bool == true)
                }
                return response
            }
            let firstToken = try #require(result.ttftSeconds)
            #expect(firstToken >= 0)
            #expect(result.rttSeconds >= firstToken)
        }
    }

    @Test func probeReportsHTTPStatusAndTruncatedErrorBody() async throws {
        let response = response([String(repeating: "x", count: 1000)], status: 401)
        do {
            _ = try await CustomEndpointProbe.run(endpoint: endpoint(.openai)) { _ in response }
            Issue.record("Expected an HTTP error")
        } catch let error as AnswerProviderError {
            #expect(error.status == 401)
            #expect(error.message.contains(String(repeating: "x", count: 512)))
            #expect(!error.message.contains(String(repeating: "x", count: 513)))
        }
    }

    @Test func probeRejectsAnEmptyNonStreamingResponse() async throws {
        let response = response(["<html>proxy page</html>"])
        do {
            _ = try await CustomEndpointProbe.run(endpoint: endpoint(.openai)) { _ in response }
            Issue.record("Expected an invalid streaming response error")
        } catch let error as AnswerProviderError {
            #expect(error.source == .custom)
            #expect(error.status == 200)
        }
    }

    @Test func probeSupportsACompletedStreamWithoutTextTokens() async throws {
        let response = response(["data: [DONE]"])
        let result = try await CustomEndpointProbe.run(endpoint: endpoint(.openai)) { _ in response }
        #expect(result.ttftSeconds == nil)
        #expect(result.rttSeconds >= 0)
    }
    @Test func probeTimesOutEvenWhenAnEventStreamKeepsAlive() async throws {
        let response = AnswerHTTPResponseLines(statusCode: 200, bodyLines: AsyncThrowingStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    continuation.yield(": keep-alive")
                    try? await Task.sleep(for: .milliseconds(5))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        })
        do {
            _ = try await CustomEndpointProbe.run(endpoint: endpoint(.openai), timeoutSeconds: 0.05) { _ in response }
            Issue.record("Expected the probe stream to time out")
        } catch let error as AnswerProviderError {
            #expect(error.source == .custom)
            #expect(error.message.localizedCaseInsensitiveContains("timed out"))
        }
    }

    @Test func customAnthropicStreamPreservesPointsAndToolArguments() throws {
        var stream = CustomAnthropicStreamAccumulator()
        #expect(try stream.consume(line: #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Look [POINT:10,20]"}}"#) == "Look [POINT:10,20]")
        _ = try stream.consume(line: #"data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"call-1","name":"open_app"}}"#)
        _ = try stream.consume(line: #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"app\":\"Finder\"}"}}"#)
        _ = try stream.consume(line: #"data: {"type":"content_block_stop","index":1}"#)
        _ = try stream.consume(line: #"data: {"type":"message_stop"}"#)
        #expect(stream.isFinished)
        #expect(stream.result().text == "Look [POINT:10,20]")
        #expect(stream.result().toolCalls.first?.arguments["app"] == "Finder")
    }

    @Test func customGeminiProviderReportsCustomErrorSource() async throws {
        let provider = GeminiAnswerProvider(
            apiKey: "",
            model: "local",
            baseURLOverride: URL(string: "http://localhost:8080")
        ) { _ in
            self.response([#"{"error":{"message":"bad request"}}"#], status: 400)
        }
        do {
            _ = try await provider.answer(question) { _ in }
            Issue.record("Expected AnswerProviderError")
        } catch let error as AnswerProviderError {
            #expect(error.source == .custom)
            #expect(error.status == 400)
            #expect(error.message == "bad request")
        }
    }
}
