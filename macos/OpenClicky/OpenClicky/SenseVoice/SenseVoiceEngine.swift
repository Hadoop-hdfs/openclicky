//
//  SenseVoiceEngine.swift
//  OpenClicky
//
//  Alibaba's SenseVoice (int8) through sherpa-onnx's offline recogniser. Only ever used inside
//  SenseVoice's helper process (SenseVoiceHelper below): the loaded model takes several hundred
//  MB, which only ending the process gives back.
//

import Foundation

nonisolated final class SenseVoiceEngine {
    struct Request: Codable, Sendable {
        /// 16 kHz mono 16-bit little-endian PCM, base64.
        let pcm16Base64: String
        let libraryFolder: URL
        let modelFolder: URL
        /// A hint the model may use ("zh", "en", "ja", "ko", "yue"); nil or empty means auto-detect.
        let language: String?
    }

    struct Reply: Codable, Sendable {
        let text: String
    }

    static let sampleRate: Int32 = 16_000

    private typealias CreateRecognizer = @convention(c) (UnsafePointer<SherpaOnnxOfflineRecognizerConfig>?) -> OpaquePointer?
    private typealias DestroyRecognizer = @convention(c) (OpaquePointer?) -> Void
    private typealias CreateStream = @convention(c) (OpaquePointer?) -> OpaquePointer?
    private typealias AcceptWaveform = @convention(c) (OpaquePointer?, Int32, UnsafePointer<Float>?, Int32) -> Void
    private typealias Decode = @convention(c) (OpaquePointer?, OpaquePointer?) -> Void
    private typealias GetResult = @convention(c) (OpaquePointer?) -> UnsafePointer<SherpaOnnxOfflineRecognizerResult>?
    private typealias DestroyResult = @convention(c) (UnsafePointer<SherpaOnnxOfflineRecognizerResult>?) -> Void
    private typealias DestroyStream = @convention(c) (OpaquePointer?) -> Void

    private struct Library {
        let createRecognizer: CreateRecognizer
        let destroyRecognizer: DestroyRecognizer
        let createStream: CreateStream
        let acceptWaveform: AcceptWaveform
        let decode: Decode
        let getResult: GetResult
        let destroyResult: DestroyResult
        let destroyStream: DestroyStream
    }

    private var library: Library?
    private var recognizer: OpaquePointer?
    private var loadedLanguage: String?

    /// The words in `request`'s audio; loads the model first if it isn't. An empty request only
    /// loads it (the warm-up when the dictation key goes down).
    func transcribe(_ request: Request) throws -> Reply {
        let library = try loadLibrary(from: request.libraryFolder)
        let normalizedLanguage = Self.normalizedLanguage(request.language)
        if recognizer != nil && loadedLanguage != normalizedLanguage {
            library.destroyRecognizer(recognizer)
            recognizer = nil
            loadedLanguage = nil
        }
        if recognizer == nil {
            let startedAt = Date()
            recognizer = createRecognizer(library: library, modelFolder: request.modelFolder, language: normalizedLanguage)
            guard recognizer != nil else { throw SenseVoiceError.modelNotLoaded }
            loadedLanguage = normalizedLanguage
            AppLog.append(String(format: "sensevoice: model loaded in %.1f s", Date().timeIntervalSince(startedAt)))
        }
        guard let pcm16 = Data(base64Encoded: request.pcm16Base64) else { throw SenseVoiceError.unreadableAudio }
        let samples = Self.floatSamples(fromPCM16: pcm16)
        guard !samples.isEmpty else { return Reply(text: "") }

        guard let stream = library.createStream(recognizer) else { throw SenseVoiceError.modelNotLoaded }
        defer { library.destroyStream(stream) }
        samples.withUnsafeBufferPointer { buffer in
            library.acceptWaveform(stream, Self.sampleRate, buffer.baseAddress, Int32(buffer.count))
        }
        library.decode(recognizer, stream)
        guard let result = library.getResult(stream) else { return Reply(text: "") }
        defer { library.destroyResult(result) }
        let text = result.pointee.text.map { String(cString: $0) } ?? ""
        return Reply(text: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func floatSamples(fromPCM16 pcm16: Data) -> [Float] {
        pcm16.withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32768 }
        }
    }

    private func loadLibrary(from folder: URL) throws -> Library {
        if let library { return library }
        let sherpa = try SherpaLibrary.open(in: folder)
        let loaded = Library(
            createRecognizer: try sherpa.symbol("SherpaOnnxCreateOfflineRecognizer", as: CreateRecognizer.self),
            destroyRecognizer: try sherpa.symbol("SherpaOnnxDestroyOfflineRecognizer", as: DestroyRecognizer.self),
            createStream: try sherpa.symbol("SherpaOnnxCreateOfflineStream", as: CreateStream.self),
            acceptWaveform: try sherpa.symbol("SherpaOnnxAcceptWaveformOffline", as: AcceptWaveform.self),
            decode: try sherpa.symbol("SherpaOnnxDecodeOfflineStream", as: Decode.self),
            getResult: try sherpa.symbol("SherpaOnnxGetOfflineStreamResult", as: GetResult.self),
            destroyResult: try sherpa.symbol("SherpaOnnxDestroyOfflineRecognizerResult", as: DestroyResult.self),
            destroyStream: try sherpa.symbol("SherpaOnnxDestroyOfflineStream", as: DestroyStream.self))
        library = loaded
        return loaded
    }

    private static func normalizedLanguage(_ language: String?) -> String {
        let hint = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return hint.isEmpty ? "auto" : hint
    }

    private func createRecognizer(library: Library, modelFolder: URL, language: String) -> OpaquePointer? {
        // The config holds C strings: kept alive until the recogniser is created, then freed.
        var cStrings: [UnsafeMutablePointer<CChar>] = []
        defer { cStrings.forEach { free($0) } }
        func cString(_ value: String) -> UnsafePointer<CChar> {
            let pointer = strdup(value)!
            cStrings.append(pointer)
            return UnsafePointer(pointer)
        }
        var config = SherpaOnnxOfflineRecognizerConfig()
        config.feat_config.sample_rate = Self.sampleRate
        config.feat_config.feature_dim = 80
        config.model_config.sense_voice.model = cString(modelFolder.appendingPathComponent("model.int8.onnx").path)
        config.model_config.sense_voice.language = cString(language)
        config.model_config.sense_voice.use_itn = 1
        config.model_config.tokens = cString(modelFolder.appendingPathComponent("tokens.txt").path)
        config.model_config.num_threads = Int32(min(4, max(1, ProcessInfo.processInfo.activeProcessorCount - 1)))
        config.model_config.provider = cString("cpu")
        config.decoding_method = cString("greedy_search")
        return withUnsafePointer(to: &config) { library.createRecognizer($0) }
    }
}

/// SenseVoice's helper process (SherpaHelperProcess.swift).
nonisolated enum SenseVoiceHelper {
    static let flag = "--openclicky-sensevoice-helper"

    static func run() -> Never {
        let engine = SenseVoiceEngine()
        SherpaHelperProcess.run { (request: SenseVoiceEngine.Request) in try engine.transcribe(request) }
    }
}

nonisolated enum SenseVoiceError: Error, LocalizedError, Equatable {
    case notInstalled
    case modelNotLoaded
    case unreadableAudio

    var errorDescription: String? {
        switch self {
        case .notInstalled: return "the SenseVoice model isn't downloaded yet."
        case .modelNotLoaded: return "the SenseVoice model didn't load."
        case .unreadableAudio: return "the audio couldn't be read."
        }
    }
}
