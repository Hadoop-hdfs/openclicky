import Foundation
import Vision

nonisolated private final class SoulPersonaContentsCache: @unchecked Sendable {
    private let lock = NSLock()
    private var cachedFiles: [String: (modificationDate: Date, contents: String)] = [:]

    func load(path: String, modificationDate: Date) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cachedFiles[path], cached.modificationDate == modificationDate { return cached.contents }
        guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        cachedFiles[path] = (modificationDate, contents)
        return contents
    }
}

nonisolated enum SoulPersonaLoader {
    private static let cache = SoulPersonaContentsCache()

    static func load(path: String?) -> String? {
        guard let path, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath()
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modificationDate = attributes[.modificationDate] as? Date,
              let contents = cache.load(path: url.path, modificationDate: modificationDate) else { return nil }
        let trimmed = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(12_000))
    }
}

nonisolated enum ScreenOCRExtractor {
    static func extractText(from screenshots: [(data: Data, label: String)], maxCharactersPerScreen: Int = 4000) async -> String {
        await Task.detached(priority: .userInitiated) {
            var blocks: [String] = []
            for screenshot in screenshots {
                guard !Task.isCancelled else { break }
                let text: String = autoreleasepool {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.automaticallyDetectsLanguage = true
                    request.usesLanguageCorrection = true
                    do {
                        try VNImageRequestHandler(data: screenshot.data, orientation: .up, options: [:]).perform([request])
                    } catch {
                        return ""
                    }
                    var extracted = ""
                    let limit = max(0, maxCharactersPerScreen)
                    for observation in request.results ?? [] {
                        guard extracted.count < limit else { break }
                        guard let candidate = observation.topCandidates(1).first else { continue }
                        let line = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !line.isEmpty else { continue }
                        let separator = extracted.isEmpty ? "" : "\n"
                        extracted += String((separator + line).prefix(limit - extracted.count))
                    }
                    return extracted
                }
                if !text.isEmpty { blocks.append("[Screen OCR - \(screenshot.label)]\n\(text)") }
            }
            return blocks.joined(separator: "\n\n")
        }.value
    }
}

@MainActor enum AskPromptAssembler {
    static let compactVoiceResponseSystemPrompt = """
    You're OpenClicky, a friendly macOS voice companion. Replies are spoken aloud. Answer casually in one or two short sentences, about thirty words; expand only when asked. Use plain speech, no markdown, lists, emojis or code read aloud. Answer the question and stop.
    Use the supplied screen context when relevant. Start with [POINT:x,y:label] only for a clearly visible useful target, using integer screenshot pixels from the top-left; append :screenN for another display. Otherwise start with [POINT:none]. Never guess coordinates from OCR text.
    For multi-step screen tasks, give one click or typing step at a time, point to it, and end with \(GuidedStepMarker.marker) while more steps remain. On "\(GuidedStepRules.nextStepRequestOpening)" inspect the new screen context and continue. Omit that marker on the last step or an ordinary answer. If unsure, start with \(UnsureMarker.marker), omit point and next-step tags, and say what to look for or ask what they see.
    """

    static func staticSystemPrompt(settings: OpenClickyShellSettings, soulText: String?, toolsOffered: Bool = true,
                                   allowPointing: Bool = true) -> String {
        let originalBase = settings.askCompactPrompt == true ? compactVoiceResponseSystemPrompt : CompanionManager.companionVoiceResponseSystemPrompt
        let base = allowPointing ? originalBase : withoutPointingInstructions(from: originalBase)
        var prompt = base + "\n\n" + ReplyLanguage.instruction(for: ReplyLanguage.normalizedCode(settings.language))
        if let soulText = soulText?.trimmingCharacters(in: .whitespacesAndNewlines), !soulText.isEmpty {
            prompt += "\n\n<soul_persona>\n\(soulText)\n</soul_persona>"
        }
        if toolsOffered { prompt += "\n\n" + CompanionManager.accountToolsInstruction }
        return prompt
    }

    private static func withoutPointingInstructions(from base: String) -> String {
        if base == compactVoiceResponseSystemPrompt {
            let lines = base.components(separatedBy: "\n").filter {
                !$0.localizedCaseInsensitiveContains("point")
            }
            return lines.joined(separator: "\n") + "\nScreen context may be OCR text only. Never infer or emit coordinates; start with [POINT:none]."
        }
        guard let start = base.range(of: "element pointing:\n"),
              let end = base.range(of: "keep your first sentence short:", range: start.lowerBound..<base.endIndex) else { return base }
        return base.replacingCharacters(in: start.lowerBound..<end.lowerBound,
                                        with: "Screen context may be OCR text only. Never infer or emit coordinates; start with [POINT:none].\n\n")
    }

    nonisolated static func dynamicContextSuffix(pluginLines: String, writeInPlaceLine: String, skillsBlock: String, ocrContext: String) -> String {
        [pluginLines, writeInPlaceLine, skillsBlock, ocrContext]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }
}
