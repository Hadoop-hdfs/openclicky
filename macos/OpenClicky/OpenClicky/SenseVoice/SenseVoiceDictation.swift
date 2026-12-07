//
//  SenseVoiceDictation.swift
//  OpenClicky
//
//  SenseVoice: an offline dictation engine for Chinese, English, Japanese, Korean and Cantonese.
//  Alibaba's SenseVoice small runs on any Mac's CPU, Intel included, and writes its own
//  punctuation and capitals; it hears the four East Asian languages Apple's recogniser and
//  Parakeet do not, and does it on this Mac.
//
//  The engine is the sherpa-onnx library that already ships for Kokoro; only the model (155 MB)
//  is downloaded, and only when the person chooses SenseVoice in Settings or asks for the
//  download — never in the background.
//
//  The loaded model lives in a helper process that starts the moment the dictation key goes down
//  (it loads while the person speaks) and ends after three minutes without a take, or at once
//  under memory pressure.
//

import Combine
import Foundation

@MainActor
final class SenseVoiceDictation: ObservableObject {
    static let shared = SenseVoiceDictation()

    @Published private(set) var state: ModelInstallState

    nonisolated static let modelDownload = ModelDownload(
        url: URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17.tar.bz2")!,
        sha256: "7d1efa2138a65b0b488df37f8b89e3d91a60676e416f515b952358d83dfd347e", bytes: 163_002_883)
    /// What Settings says before the download, rounded.
    nonisolated static let downloadSizeText = "155 MB"

    /// The languages SenseVoice hears (ISO 639-1; `yue` is Cantonese).
    nonisolated static let languageCodes: Set<String> = ["zh", "en", "ja", "ko", "yue"]

    /// Whether it hears `bareLanguageCode` (nil: the dictation language is on auto-detect, which
    /// SenseVoice does itself).
    nonisolated static func hears(bareLanguageCode: String?) -> Bool {
        guard let bareLanguageCode else { return true }
        return languageCodes.contains(bareLanguageCode)
    }

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenClicky/SenseVoice", isDirectory: true)
    }
    nonisolated static var modelFolder: URL {
        folder.appendingPathComponent("sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17", isDirectory: true)
    }

    nonisolated static var isInstalled: Bool {
        SherpaLibrary.isEmbedded() && ["model.int8.onnx", "tokens.txt"].allSatisfy {
            FileManager.default.fileExists(atPath: modelFolder.appendingPathComponent($0).path)
        }
    }

    private let engine = SherpaHelperClient(flag: SenseVoiceHelper.flag, logName: "sensevoice")
    private var downloadTask: Task<Void, Never>?
    nonisolated static let idleUnloadSeconds: UInt64 = 180
    private var idleUnloadTask: Task<Void, Never>?
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    private init() {
        state = Self.isInstalled ? .installed : .notInstalled
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in self?.unload(reason: "memory pressure") }
        }
        source.resume()
        memoryPressureSource = source
    }

    // MARK: Hearing

    /// The dictation key went down: start the helper and load the model while the take is spoken.
    func prepareForTake() {
        guard Self.isInstalled else { return }
        Task {
            let startedAt = Date()
            _ = try? await transcribe(pcm16: Data(), language: Self.languageHint(forBareLanguageCode: DictationSettings.storedLanguage().bareCode))
            AppLog.append(String(format: "sensevoice: ready in %.1f s", Date().timeIntervalSince(startedAt)))
        }
    }

    /// The words in 16 kHz mono PCM16 audio.
    func transcribe(pcm16: Data, language: String? = nil) async throws -> String {
        guard Self.isInstalled else { throw SenseVoiceError.notInstalled }
        let request = SenseVoiceEngine.Request(
            pcm16Base64: pcm16.base64EncodedString(), libraryFolder: SherpaLibrary.folder,
            modelFolder: Self.modelFolder, language: language)
        defer { scheduleIdleUnload() }
        return try await engine.send(request, as: SenseVoiceEngine.Reply.self).text
    }

    /// The hint for the take: the bare language code when SenseVoice hears it, else nil (auto).
    nonisolated static func languageHint(forBareLanguageCode bareLanguageCode: String?) -> String? {
        guard let bareLanguageCode, hears(bareLanguageCode: bareLanguageCode) else { return nil }
        return bareLanguageCode
    }

    private func scheduleIdleUnload() {
        idleUnloadTask?.cancel()
        idleUnloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.idleUnloadSeconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.unload(reason: "idle")
        }
    }

    private func unload(reason: String) {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        engine.unload { wasRunning in
            if wasRunning { AppLog.append("sensevoice: unloaded (\(reason))") }
        }
    }

    // MARK: Download

    /// Fetching is only ever asked for: choosing SenseVoice in Settings, or its Download button.
    func download() {
        guard downloadTask == nil, !Self.isInstalled else {
            if Self.isInstalled { state = .installed }
            return
        }
        state = .downloading(fraction: 0)
        downloadTask = Task { [weak self] in
            do {
                try await Self.modelDownload.install(into: Self.folder) { fraction in
                    Task { @MainActor in
                        // A late progress report must not undo the installed state.
                        guard let self, self.state.isBusy else { return }
                        self.state = fraction >= 1 ? .unpacking : .downloading(fraction: fraction)
                    }
                }
                guard Self.isInstalled else { throw ModelDownloadError.unpackFailed("the files weren't where they should be") }
                AppLog.append("sensevoice: installed")
                self?.state = .installed
            } catch where error is CancellationError || (error as? URLError)?.code == .cancelled {
                self?.state = .notInstalled
            } catch {
                AppLog.append("sensevoice: download failed: \(error.localizedDescription)")
                self?.state = .failed(error.localizedDescription)
            }
            self?.downloadTask = nil
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    /// Deletes the model and ends the helper; dictation goes back to Apple's recogniser.
    func remove() {
        downloadTask?.cancel()
        engine.unload()
        try? FileManager.default.removeItem(at: Self.folder)
        state = .notInstalled
        if DictationSettings.shared.engine == .senseVoice { DictationSettings.shared.engine = .offline }
    }
}
