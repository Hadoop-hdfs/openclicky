import AppKit
import Foundation
import Testing
@testable import OpenClicky

@Suite @MainActor struct PersonalPromptTests {
    @Test func soulLoadsUTF8AndTrimsWhitespace() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("soul-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        try " \n你好，be concise.\n ".write(to: file, atomically: true, encoding: .utf8)
        #expect(SoulPersonaLoader.load(path: file.path) == "你好，be concise.")
    }
    @Test func soulCacheUsesPathAndModificationDate() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("soul-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        let originalDate = Date(timeIntervalSince1970: 1_700_000_000)
        try "first voice".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: file.path)
        #expect(SoulPersonaLoader.load(path: file.path) == "first voice")
        try "second voice".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: file.path)
        #expect(SoulPersonaLoader.load(path: file.path) == "first voice")
        try "updated voice".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: originalDate.addingTimeInterval(2)], ofItemAtPath: file.path)
        #expect(SoulPersonaLoader.load(path: file.path) == "updated voice")
    }

    @Test func soulExpandsTilde() throws {
        let name = ".openclicky-soul-test-\(UUID().uuidString).md"
        let file = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: file) }
        try "personal voice".write(to: file, atomically: true, encoding: .utf8)
        #expect(SoulPersonaLoader.load(path: "~/" + name) == "personal voice")
    }

    @Test func soulIgnoresMissingEmptyAndInvalidUTF8Files() throws {
        #expect(SoulPersonaLoader.load(path: nil) == nil)
        #expect(SoulPersonaLoader.load(path: "") == nil)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("soul-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(SoulPersonaLoader.load(path: file.path) == nil)
        try " \n\t ".write(to: file, atomically: true, encoding: .utf8)
        #expect(SoulPersonaLoader.load(path: file.path) == nil)
        try Data([0xff, 0xfe]).write(to: file)
        #expect(SoulPersonaLoader.load(path: file.path) == nil)
    }

    @Test func soulCapsWholeUnicodeCharacters() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("soul-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        let character = "👨‍👩‍👧‍👦"
        try String(repeating: character, count: 12_001).write(to: file, atomically: true, encoding: .utf8)
        let text = try #require(SoulPersonaLoader.load(path: file.path))
        #expect(text.count == 12_000)
        #expect(text.last.map(String.init) == character)
    }

    @Test @MainActor func dynamicContextNeverChangesStaticSystemPrefix() {
        var settings = OpenClickyShellSettings()
        settings.language = "zh-CN"
        let firstSystem = AskPromptAssembler.staticSystemPrompt(settings: settings, soulText: "Kind and concise.")
        let firstSuffix = AskPromptAssembler.dynamicContextSuffix(
            pluginLines: "plugin one", writeInPlaceLine: "no target", skillsBlock: "skill one", ocrContext: "screen one")
        let secondSuffix = AskPromptAssembler.dynamicContextSuffix(
            pluginLines: "plugin two", writeInPlaceLine: "active target", skillsBlock: "skill two", ocrContext: "screen two")
        let secondSystem = AskPromptAssembler.staticSystemPrompt(settings: settings, soulText: "Kind and concise.")
        #expect(Array(firstSystem.utf8) == Array(secondSystem.utf8))
        #expect(firstSystem.contains("<soul_persona>\nKind and concise.\n</soul_persona>"))
        #expect(firstSystem.contains("Every reply is in Chinese"))
        #expect(firstSystem.contains(CompanionManager.accountToolsInstruction))
        #expect(!firstSystem.contains("plugin one"))
        #expect(!firstSystem.contains("active target"))
        #expect(!firstSystem.contains("skill two"))
        #expect(!firstSystem.contains("screen two"))
        #expect(firstSuffix == "plugin one\n\nno target\n\nskill one\n\nscreen one")
        #expect(secondSuffix == "plugin two\n\nactive target\n\nskill two\n\nscreen two")
        #expect(AskPromptAssembler.dynamicContextSuffix(pluginLines: " \n", writeInPlaceLine: "target", skillsBlock: "", ocrContext: "") == "target")
    }

    @Test @MainActor func compactPromptAndToolInstructionsFollowSettings() {
        var settings = OpenClickyShellSettings()
        let regular = AskPromptAssembler.staticSystemPrompt(settings: settings, soulText: nil, toolsOffered: false)
        #expect(regular.hasPrefix(CompanionManager.companionVoiceResponseSystemPrompt))
        #expect(!regular.contains("<soul_persona>"))
        #expect(!regular.contains(CompanionManager.accountToolsInstruction))
        settings.askCompactPrompt = true
        let compact = AskPromptAssembler.staticSystemPrompt(settings: settings, soulText: " \n", toolsOffered: false)
        #expect(compact.hasPrefix(AskPromptAssembler.compactVoiceResponseSystemPrompt))
        #expect(compact.count < regular.count)
        #expect(compact.contains("[POINT:none]"))
        #expect(compact.contains(GuidedStepMarker.marker))
        #expect(compact.contains(UnsureMarker.marker))
        #expect(!compact.contains("<soul_persona>"))
    }

    @Test @MainActor func dynamicSuffixIsLastInUserMessageAndPreservedWhenInputTruncated() {
        var settings = OpenClickyShellSettings()
        settings.askMaxInputChars = 3
        let limits = AskLimits(settings: settings)
        let prompt = CompanionManager.askUserPrompt(
            transcript: "question",
            writingTarget: nil,
            dynamicContext: "plugin\n\nskills\n\nOCR",
            limits: limits
        )
        #expect(prompt == "que... [truncated]\n\nplugin\n\nskills\n\nOCR")
        let suffix = AskPromptAssembler.dynamicContextSuffix(pluginLines: "", writeInPlaceLine: "", skillsBlock: "", ocrContext: "👨‍👩‍👧‍👦你好世界")
        #expect(limits.truncate(suffix) == "👨‍👩‍👧‍👦你好... [truncated]")
    }
    @Test @MainActor func OCROnlyPromptsNeverAskForPointCoordinates() {
        var settings = OpenClickyShellSettings()
        let system = AskPromptAssembler.staticSystemPrompt(settings: settings, soulText: nil, toolsOffered: false, allowPointing: false)
        #expect(!system.contains("[POINT:x,y:label]"))
        #expect(system.contains("[POINT:none]"))
        let prompt = CompanionManager.askUserPrompt(transcript: "what is this?", writingTarget: nil,
            pointer: PointerInCapture(x: 20, y: 30, screenLabel: "screen1"), allowPointing: false)
        #expect(!prompt.contains("[POINT:"))
        settings.askCompactPrompt = true
        let compact = AskPromptAssembler.staticSystemPrompt(settings: settings, soulText: nil, toolsOffered: false, allowPointing: false)
        #expect(!compact.contains("[POINT:x,y:label]"))
        #expect(compact.contains("[POINT:none]"))
    }

    @Test func invalidScreenshotsYieldNoOCRAndDoNotThrow() async {
        let text = await ScreenOCRExtractor.extractText(from: [(data: Data([0, 1, 2]), label: "broken")])
        #expect(text.isEmpty)
        #expect(await ScreenOCRExtractor.extractText(from: []).isEmpty)
    }

    @Test @MainActor func ocrReadsLabeledScreensAndCapsText() async throws {
        let image = NSImage(size: NSSize(width: 900, height: 140))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 900, height: 140).fill()
        ("OpenClicky screen text" as NSString).draw(at: NSPoint(x: 30, y: 50), withAttributes: [
            .font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black
        ])
        image.unlockFocus()
        let data = try #require(image.tiffRepresentation)
        let images = [(data: data, label: "primary"), (data: data, label: "screen2")]
        let text = await ScreenOCRExtractor.extractText(from: images)
        #expect(text.contains("[Screen OCR - primary]\nOpenClicky screen text"))
        #expect(text.contains("[Screen OCR - screen2]\nOpenClicky screen text"))
        let capped = await ScreenOCRExtractor.extractText(from: [(data: data, label: "primary")], maxCharactersPerScreen: 5)
        #expect(capped == "[Screen OCR - primary]\nOpenC")
    }

    @Test func anthropicCachingPreservesToolOrderAndOnlyMarksLastTool() throws {
        let tools: [[String: Any]] = [["name": "open_app"], ["name": "write_in_place"]]
        let body = ClaudeAPI.anthropicRequestBody(model: "claude-local", systemPrompt: "stable", messages: [], tools: tools, options: .init())
        let blocks = try #require(body["system"] as? [[String: Any]])
        #expect(blocks.count == 1)
        #expect(blocks[0]["type"] as? String == "text")
        #expect(blocks[0]["text"] as? String == "stable")
        #expect(blocks[0]["cache_control"] as? [String: String] == ["type": "ephemeral"])
        let cachedTools = try #require(body["tools"] as? [[String: Any]])
        #expect(cachedTools.compactMap { $0["name"] as? String } == ["open_app", "write_in_place"])
        #expect(cachedTools[0]["cache_control"] == nil)
        #expect(cachedTools[1]["cache_control"] as? [String: String] == ["type": "ephemeral"])
        #expect(tools[1]["cache_control"] == nil)
    }

    @Test func anthropicBodyOmitsEmptySystemPrompt() {
        let emptyBody = ClaudeAPI.anthropicRequestBody(model: "claude-local", systemPrompt: "", messages: [], tools: [], options: .init())
        #expect(emptyBody["system"] == nil)
        let whitespaceBody = ClaudeAPI.anthropicRequestBody(model: "claude-local", systemPrompt: " \n\t ", messages: [], tools: [], options: .init())
        #expect(whitespaceBody["system"] == nil)
    }
    @Test func anthropicCachingMarksLastHistoryMessageBeforeCurrentTurn() throws {
        let messages: [[String: Any]] = [
            ["role": "user", "content": "earlier question"],
            ["role": "assistant", "content": "earlier answer"],
            ["role": "user", "content": [["type": "text", "text": "current question"]]],
        ]
        let body = ClaudeAPI.anthropicRequestBody(model: "claude-local", systemPrompt: "stable", messages: messages,
                                                   tools: [["name": "open_app"]], options: .init())
        let cachedMessages = try #require(body["messages"] as? [[String: Any]])
        let historyContent = try #require(cachedMessages[1]["content"] as? [[String: Any]])
        #expect(historyContent.last?["text"] as? String == "earlier answer")
        #expect(historyContent.last?["cache_control"] as? [String: String] == ["type": "ephemeral"])
        let currentContent = try #require(cachedMessages[2]["content"] as? [[String: Any]])
        #expect(currentContent.last?["cache_control"] == nil)
        let noHistory = ClaudeAPI.anthropicRequestBody(model: "claude-local", systemPrompt: "stable",
            messages: [["role": "user", "content": "current only"]], tools: [], options: .init())
        let currentOnly = try #require((noHistory["messages"] as? [[String: Any]])?.first)
        #expect(currentOnly["content"] as? String == "current only")
    }

    @Test func customAnthropicProviderSendsCachedBlocksAndTools() async throws {
        var settings = OpenClickyShellSettings()
        settings.customEndpointProtocol = "anthropic"
        settings.customEndpointBaseUrl = "https://example.test"
        settings.customEndpointModel = "local"
        let endpoint = try #require(CustomEndpointConfiguration(settings: settings))
        let provider = CustomAnthropicAnswerProvider(endpoint: endpoint, transport: { request in
            let data = try #require(request.httpBody)
            let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let blocks = try #require(body["system"] as? [[String: Any]])
            #expect(blocks.first?["text"] as? String == "stable")
            #expect(blocks.first?["cache_control"] as? [String: String] == ["type": "ephemeral"])
            let tools = try #require(body["tools"] as? [[String: Any]])
            #expect(tools.last?["cache_control"] as? [String: String] == ["type": "ephemeral"])
            let lines = AsyncThrowingStream<String, Error> { continuation in
                continuation.yield("data: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"hello\"}}")
                continuation.yield("data: {\"type\":\"message_stop\"}")
                continuation.finish()
            }
            return AnswerHTTPResponseLines(statusCode: 200, bodyLines: lines)
        })
        let request = AnswerRequest(images: [], systemPrompt: "stable", history: [], userPrompt: "question", tools: [
            .init(name: "write_in_place", description: "Write", inputSchemaJSON: Data(#"{"type":"object"}"#.utf8))
        ])
        let result = try await provider.answer(request, onTextChunk: { _ in })
        #expect(result.text == "hello")
    }

    @Test func personalSettingsPersistPreserveAndClear() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"token":"keep","future":1}"#.utf8).write(to: file)
        let original = OpenClickyConfiguration.load(fileURL: file, environment: [:])
        #expect(original.soulMarkdownPath == nil)
        #expect(original.askSendScreenshots ?? true)
        #expect(!(original.askCompactPrompt ?? false))
        #expect(OpenClickyConfiguration.update(fileAt: file) {
            $0.soulMarkdownPath = "~/SOUL.md"
            $0.askSendScreenshots = false
            $0.askCompactPrompt = true
        })
        #expect(OpenClickyConfiguration.update(fileAt: file) { $0.askHistoryTurns = 2 })
        let loaded = OpenClickyConfiguration.load(fileURL: file, environment: [:])
        #expect(loaded.soulMarkdownPath == "~/SOUL.md")
        #expect(loaded.askSendScreenshots == false)
        #expect(loaded.askCompactPrompt == true)
        #expect(loaded.token == "keep")
        #expect(OpenClickyConfiguration.update(fileAt: file) {
            $0.soulMarkdownPath = nil
            $0.askSendScreenshots = nil
            $0.askCompactPrompt = nil
        })
        let cleared = OpenClickyConfiguration.load(fileURL: file, environment: [:])
        #expect(cleared.soulMarkdownPath == nil)
        #expect(cleared.askSendScreenshots == nil)
        #expect(cleared.askCompactPrompt == nil)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(object["soulMarkdownPath"] == nil)
        #expect(object["askSendScreenshots"] == nil)
        #expect(object["askCompactPrompt"] == nil)
        #expect(object["future"] as? Int == 1)
    }
}
