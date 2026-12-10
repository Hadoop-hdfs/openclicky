import Foundation

nonisolated enum CustomEndpointProtocol: String, CaseIterable, Identifiable, Sendable {
    case openai, anthropic, gemini
    // Reserve openaiResponses for a future Responses API implementation.

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openai: return L.t("OpenAI Chat Completions")
        case .anthropic: return L.t("Anthropic Messages")
        case .gemini: return L.t("Gemini API")
        }
    }

    func endpointURL(baseURL: String, model: String) -> URL? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty else { return nil }
        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        switch self {
        case .openai:
            if !path.lowercased().hasSuffix("/chat/completions") {
                path += path.isEmpty ? "/v1/chat/completions" : "/chat/completions"
            }
        case .anthropic:
            if !path.lowercased().hasSuffix("/messages") {
                path += path.isEmpty ? "/v1/messages" : "/messages"
            }
        case .gemini:
            if !path.lowercased().hasSuffix("/v1beta") { path += "/v1beta" }
            let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))
            guard let encodedModel = model.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            path += "/models/" + encodedModel + ":streamGenerateContent"
            var queryItems = (components.queryItems ?? []).filter { $0.name != "alt" }
            queryItems.append(URLQueryItem(name: "alt", value: "sse"))
            components.queryItems = queryItems
        }
        components.percentEncodedPath = path
        components.fragment = nil
        return components.url
    }
}

nonisolated struct CustomEndpointConfiguration: Equatable, Sendable {
    let protocolKind: CustomEndpointProtocol
    let baseURL: URL
    let apiKey: String
    let model: String

    init(protocolKind: CustomEndpointProtocol, baseURL: URL, apiKey: String, model: String) {
        self.protocolKind = protocolKind
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
    }

    init?(settings: OpenClickyShellSettings) {
        guard let protocolKind = CustomEndpointProtocol(rawValue: settings.customEndpointProtocol ?? "openai") else { return nil }
        let base = (settings.customEndpointBaseUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let model = (settings.customEndpointModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty, protocolKind.endpointURL(baseURL: base, model: model) != nil,
              let baseURL = URL(string: base) else { return nil }
        self.protocolKind = protocolKind
        self.baseURL = baseURL
        self.apiKey = (settings.customEndpointApiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model
    }

    func makeURLRequest(_ request: AnswerRequest) throws -> URLRequest {
        switch protocolKind {
        case .openai:
            return try OpenAIChatAnswerProvider.makeURLRequest(source: .custom, apiKey: apiKey, model: model,
                                                              answerRequest: request, baseURLOverride: baseURL)
        case .gemini:
            return try GeminiAnswerProvider.makeURLRequest(apiKey: apiKey, model: model, answerRequest: request, baseURLOverride: baseURL)
        case .anthropic:
            return try ClaudeAPI.makeCustomAnthropicRequest(endpoint: self, answerRequest: request)
        }
    }
}

nonisolated struct AskLimits {
    let historyTurns: Int
    let maxOutputTokens: Int
    let maxInputChars: Int?

    init(settings: OpenClickyShellSettings) {
        historyTurns = min(30, max(0, settings.askHistoryTurns ?? 10))
        maxOutputTokens = min(32768, max(64, settings.askMaxOutputTokens ?? 1024))
        maxInputChars = settings.askMaxInputChars.flatMap { $0 > 0 ? $0 : nil }
    }

    func history<Element>(_ exchanges: [Element]) -> ArraySlice<Element> {
        exchanges.suffix(historyTurns)
    }

    func truncate(_ text: String) -> String {
        guard let maxInputChars,
              let end = text.index(text.startIndex, offsetBy: maxInputChars, limitedBy: text.endIndex),
              end != text.endIndex else { return text }
        return String(text[..<end]) + "... [truncated]"
    }
}

extension ClaudeAPI {
    nonisolated static func makeCustomAnthropicRequest(endpoint: CustomEndpointConfiguration, answerRequest: AnswerRequest) throws -> URLRequest {
        guard let url = CustomEndpointProtocol.anthropic.endpointURL(baseURL: endpoint.baseURL.absoluteString, model: endpoint.model) else {
            throw AnswerProviderError(source: .custom, status: 0, message: L.t("Enter a valid HTTP or HTTPS base URL and a model."))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = answerRequest.timeoutSeconds ?? 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(DirectProviderRequests.anthropicVersion, forHTTPHeaderField: "anthropic-version")
        if !endpoint.apiKey.isEmpty { request.setValue(endpoint.apiKey, forHTTPHeaderField: "x-api-key") }
        var messages: [[String: Any]] = []
        for turn in answerRequest.history {
            messages.append(["role": "user", "content": turn.user])
            messages.append(["role": "assistant", "content": turn.assistant])
        }
        var content: [[String: Any]] = []
        for image in answerRequest.images {
            content.append(["type": "image", "source": ["type": "base64", "media_type": image.mediaType, "data": image.data.base64EncodedString()]])
            content.append(["type": "text", "text": image.label])
        }
        content.append(["type": "text", "text": answerRequest.userPrompt])
        messages.append(["role": "user", "content": content])
        let tools: [[String: Any]] = answerRequest.tools.map {
            ["name": $0.name, "description": $0.description, "input_schema": AnswerProviderHTTPSupport.inputSchemaObject(from: $0.inputSchemaJSON)]
        }
        let options = AnswerRequestOptions(maxTokens: answerRequest.maxTokens, purpose: answerRequest.purpose,
                                           thinkingOff: answerRequest.purpose == .drawing)
        request.httpBody = try JSONSerialization.data(withJSONObject: anthropicRequestBody(
            model: endpoint.model, systemPrompt: answerRequest.systemPrompt, messages: messages, tools: tools, options: options))
        return request
    }
}

nonisolated struct CustomAnthropicAnswerProvider: AnswerProvider {
    let endpoint: CustomEndpointConfiguration
    var transport: AnswerHTTPTransport = AnswerHTTPTransports.urlSession

    func answer(_ request: AnswerRequest, onTextChunk: @escaping @Sendable (String) -> Void) async throws -> AnswerResult {
        let response = try await transport(endpoint.makeURLRequest(request))
        guard (200...299).contains(response.statusCode) else {
            let body = await AnswerProviderHTTPSupport.readWholeBody(response.bodyLines)
            throw AnswerProviderError(source: .custom, status: response.statusCode,
                                      message: AnswerProviderHTTPSupport.vendorErrorMessage(fromErrorBody: body))
        }
        var accumulator = CustomAnthropicStreamAccumulator()
        for try await line in response.bodyLines {
            if let text = try accumulator.consume(line: line) { onTextChunk(text) }
            if accumulator.isFinished { break }
        }
        return accumulator.result()
    }
}

nonisolated struct CustomAnthropicStreamAccumulator {
    private var text = ""
    private var toolLines: [String] = []
    private(set) var isFinished = false

    mutating func consume(line: String) throws -> String? {
        guard let payload = AnswerProviderHTTPSupport.sseDataPayload(fromLine: line),
              let event = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else { return nil }
        if let error = ClaudeAPI.streamFailure(fromEvent: event) { throw error }
        if ClaudeAPI.stopReason(fromEvent: event) == SafetyBlock.anthropicStopReason {
            throw SafetyBlockError(reason: SafetyBlock.anthropicStopReason)
        }
        let type = event["type"] as? String
        if type == "message_stop" { isFinished = true }
        if type == "content_block_delta", let delta = event["delta"] as? [String: Any],
           delta["type"] as? String == "text_delta", let chunk = delta["text"] as? String, !chunk.isEmpty {
            text += chunk
            return chunk
        }
        // Reuse ClaudeAPI's tool parser, retaining only events that can contain tool input.
        if type == "content_block_start" || type == "content_block_stop"
            || (type == "content_block_delta" && (event["delta"] as? [String: Any])?["type"] as? String == "input_json_delta") {
            toolLines.append("data: " + payload)
        }
        return nil
    }

    func result() -> AnswerResult {
        AnswerResult(text: text, toolCalls: ClaudeAPI.parseToolCalls(fromSSELines: toolLines))
    }
}

nonisolated enum CustomEndpointProbe {
    struct Result: Sendable, Equatable {
        /// Time to the first visible text token. Nil when the 16-token budget yields no text.
        let ttftSeconds: TimeInterval?
        /// Time from sending the request until the minimal response finishes.
        let rttSeconds: TimeInterval
    }

    static func run(endpoint: CustomEndpointConfiguration,
                    transport: @escaping AnswerHTTPTransport = AnswerHTTPTransports.urlSession,
                    timeoutSeconds: TimeInterval = 20) async throws -> Result {
        let question = AnswerRequest(images: [], systemPrompt: "", history: [], userPrompt: "hi", tools: [], maxTokens: 16)
        var request = try endpoint.makeURLRequest(question)
        request.timeoutInterval = timeoutSeconds
        let started = ProcessInfo.processInfo.systemUptime
        return try await withThrowingTaskGroup(of: Result.self) { group in
            group.addTask {
                let response = try await transport(request)
                guard (200...299).contains(response.statusCode) else {
                    var body = ""
                    for try await line in response.bodyLines {
                        body += String(line.prefix(max(0, 512 - body.count)))
                        if body.count >= 512 { break }
                        body += "\n"
                    }
                    throw AnswerProviderError(source: .custom, status: response.statusCode,
                                              message: L.f("HTTP {0} · {1}", response.statusCode, String(body.prefix(512))))
                }
                var firstToken: TimeInterval?
                var openAI = OpenAIChatStreamAccumulator()
                var gemini = GeminiStreamAccumulator()
                var anthropic = CustomAnthropicStreamAccumulator()
                var didFinish = false
                for try await line in response.bodyLines {
                    try Task.checkCancellation()
                    var hasText = false
                    var finished = false
                    switch endpoint.protocolKind {
                    case .openai:
                        switch try openAI.consume(line: line) {
                        case .textChunk(let text): hasText = !text.isEmpty
                        case .streamFinished: finished = true
                        case .nothingToShow: break
                        }
                    case .gemini:
                        hasText = try gemini.consume(line: line).contains { !$0.isEmpty }
                        finished = gemini.finishReason != nil
                    case .anthropic:
                        hasText = try anthropic.consume(line: line) != nil
                        finished = anthropic.isFinished
                    }
                    if firstToken == nil, hasText { firstToken = ProcessInfo.processInfo.systemUptime - started }
                    if finished {
                        didFinish = true
                        break
                    }
                }
                guard firstToken != nil || didFinish else {
                    throw AnswerProviderError(source: .custom, status: response.statusCode,
                                              message: L.t("The endpoint returned no streaming answer."))
                }
                return Result(ttftSeconds: firstToken, rttSeconds: ProcessInfo.processInfo.systemUptime - started)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeoutSeconds))
                throw AnswerProviderError(source: .custom, status: 0, message: L.t("The endpoint probe timed out."))
            }
            guard let result = try await group.next() else { throw CancellationError() }
            group.cancelAll()
            return result
        }
    }
}
