import AVFoundation
import SwiftUI

struct ExpressiveTTSSettingsRows: View {
    enum Kind: Equatable { case doubao, customOpenAI }
    enum Field: Hashable { case apiKey, resourceID, speaker, languageCode, speed, endpointURL, baseURL, model, voice, testVoice }

    private static let doubaoLanguages: [(code: String, label: String)] = [
        ("zh", L.t("Chinese (Mandarin)")),
        ("auto", L.t("Automatic")),
        ("yue", L.t("Cantonese")),
        ("zh-CN-x-sichuan", L.t("Chinese (Sichuan)")),
        ("zh-CN-x-dongbei", L.t("Chinese (Northeastern)")),
        ("zh-CN-x-beijing", L.t("Chinese (Beijing)")),
        ("zh-CN-x-shanghai", L.t("Chinese (Shanghai)")),
        ("zh-CN-x-shaanxi", L.t("Chinese (Shaanxi)")),
        ("zh-CN-x-henan", L.t("Chinese (Henan)")),
        ("zh-CN-x-changsha", L.t("Chinese (Changsha)")),
        ("zh-CN-x-tianjin", L.t("Chinese (Tianjin)")),
        ("en", L.t("English")),
        ("ja", L.t("Japanese")),
    ]

    let kind: Kind
    let field: Field
    @State private var doubaoBaseURL = OpenClickyConfiguration.settings.doubaoTtsBaseUrl ?? ""
    @State private var doubaoAPIKey = OpenClickyConfiguration.settings.doubaoTtsApiKey ?? ""
    @State private var doubaoResourceID = DoubaoTTSClient.resolvedModelID(from: OpenClickyConfiguration.settings.doubaoTtsResourceId)
    @State private var doubaoSpeaker = Self.initialDoubaoSpeaker(OpenClickyConfiguration.settings.doubaoTtsSpeaker)
    @State private var doubaoLanguageCode = Self.initialDoubaoLanguage(OpenClickyConfiguration.settings.doubaoTtsLanguageCode)
    @State private var doubaoSpeed = min(2, max(0.5, OpenClickyConfiguration.settings.doubaoTtsSpeed ?? 1))
    @State private var customBaseURL = OpenClickyConfiguration.settings.customTtsBaseUrl ?? ""
    @State private var customAPIKey = OpenClickyConfiguration.settings.customTtsApiKey ?? ""
    @State private var customModel = OpenClickyConfiguration.settings.customTtsModel ?? ""
    @State private var customVoice = OpenClickyConfiguration.settings.customTtsVoice ?? ""
    @State private var customSpeed = min(4, max(0.25, OpenClickyConfiguration.settings.customTtsSpeed ?? 1))
    @State private var status: String?
    @State private var isTesting = false
    @State private var testTask: Task<Void, Never>?
    @State private var testPlayer: AVAudioPlayer?
    @FocusState private var isFieldFocused: Bool
    @ObservedObject private var shellSettingsRevision = ShellSettingsRevision.shared

    private var rowTitle: String {
        switch (kind, field) {
        case (.doubao, .apiKey): return L.t("Doubao API Key")
        case (.doubao, .resourceID): return L.t("Model ID (optional)")
        case (.doubao, .speaker): return L.t("Voice ID")
        case (.doubao, .languageCode): return L.t("Speech language")
        case (.doubao, .speed): return L.t("Doubao speed")
        case (.doubao, .endpointURL): return L.t("Endpoint URL (optional)")
        case (.doubao, .testVoice): return L.t("Test Doubao voice")
        case (.customOpenAI, .apiKey): return L.t("Speech API Key (optional)")
        case (.customOpenAI, .baseURL): return L.t("Speech base URL")
        case (.customOpenAI, .model): return L.t("Speech model")
        case (.customOpenAI, .voice): return L.t("Speech voice")
        case (.customOpenAI, .speed): return L.t("Custom TTS speed")
        case (.customOpenAI, .testVoice): return L.t("Test custom voice")
        default: return ""
        }
    }

    private var rowDetail: String {
        switch (kind, field) {
        case (.doubao, .apiKey): return L.t("The API key used to authenticate Doubao speech requests.")
        case (.doubao, .resourceID): return L.t("The Doubao speech model, usually doubao-seed-tts-3.0.")
        case (.doubao, .speaker): return L.t("The Doubao TTS 3.0 voice_type identifier.")
        case (.doubao, .languageCode): return L.t("Explicitly select Chinese or a dialect for more natural pronunciation.")
        case (.doubao, .speed): return L.t("Adjust Doubao speech speed from 0.5× to 2×.")
        case (.doubao, .endpointURL): return L.t("Override the default Doubao 3.0 speech endpoint.")
        case (.customOpenAI, .apiKey): return L.t("Leave blank when the custom speech endpoint needs no key.")
        case (.customOpenAI, .baseURL): return L.t("The OpenAI-compatible speech API base address.")
        case (.customOpenAI, .model): return L.t("The model name expected by the speech endpoint.")
        case (.customOpenAI, .voice): return L.t("The voice name expected by the speech model.")
        case (.customOpenAI, .speed): return L.t("Adjust custom speech speed from 0.25× to 4×.")
        case (_, .testVoice): return L.t("Generate and play a short sample with these settings.")
        default: return ""
        }
    }

    var body: some View {
        let _ = shellSettingsRevision.revision
        SettingsRow(title: rowTitle, detail: status ?? rowDetail) {
            switch field {
            case .apiKey:
                textField(rowTitle, prompt: L.t("API Key"), text: kind == .doubao ? $doubaoAPIKey : $customAPIKey, secret: true)
            case .resourceID:
                textField(rowTitle, prompt: L.t("doubao-seed-tts-3.0"), text: $doubaoResourceID)
            case .speaker:
                textField(rowTitle, prompt: L.t("multi_female_wenrouxiaoya_v3_uranus_bigtts"), text: $doubaoSpeaker)
            case .languageCode:
                languagePicker
            case .speed:
                speedRow(value: kind == .doubao ? $doubaoSpeed : $customSpeed)
            case .endpointURL:
                textField(rowTitle, prompt: L.t("https://voice.cn-beijing.volces.com/api/v3/text-to-speech"), text: $doubaoBaseURL)
            case .baseURL:
                textField(rowTitle, prompt: L.t("https://example.com/v1"), text: $customBaseURL)
            case .model:
                textField(rowTitle, prompt: L.t("Model"), text: $customModel)
            case .voice:
                textField(rowTitle, prompt: L.t("Voice"), text: $customVoice)
            case .testVoice:
                Button(isTesting ? L.t("Testing voice…") : L.t("Test Voice")) { testVoice() }
                    .disabled(isTesting)
                    .pointerCursor(isEnabled: !isTesting)
            }
        }
        .onChange(of: isFieldFocused) { wasFocused, isFocused in
            if wasFocused && !isFocused { save() }
        }
        .onReceive(shellSettingsRevision.$revision) { _ in
            if !isFieldFocused { reloadFromShellSettings() }
        }
        .onDisappear {
            testTask?.cancel()
            testPlayer?.stop()
            testPlayer = nil
            save()
        }
    }

    private func textField(_ title: String, prompt: String, text: Binding<String>, secret: Bool = false) -> some View {
        Group {
            if secret {
                SecureField("", text: text, prompt: Text(prompt))
            } else {
                TextField("", text: text, prompt: Text(prompt))
            }
        }
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        .frame(width: SettingsLook.Metric.controlWidth)
        .focused($isFieldFocused)
        .onChange(of: text.wrappedValue) { _, _ in
            if isFieldFocused { save() }
        }
        .onSubmit(save)
        .pointerCursor()
        .accessibilityLabel(title)
    }

    private var languagePicker: some View {
        Picker("", selection: $doubaoLanguageCode) {
            ForEach(Self.doubaoLanguages, id: \.code) { item in
                Text(item.label).tag(item.code)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(width: SettingsLook.Metric.controlWidth, alignment: .trailing)
        .onChange(of: doubaoLanguageCode) { _, _ in save() }
        .pointerCursor()
        .accessibilityLabel(rowTitle)
    }

    private func speedRow(value: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Slider(value: value, in: kind == .doubao ? 0.5...2 : 0.25...4) { editing in if !editing { save() } }
                .controlSize(.small)
                .tint(SettingsLook.accent)
                .frame(width: SettingsLook.Metric.controlWidth)
                .pointerCursor()
                .accessibilityLabel(L.t("Speed"))
            Text(L.f("{0}×", String(format: "%.2f", value.wrappedValue)))
                .font(SettingsLook.caption)
                .monospacedDigit()
                .frame(minWidth: 42, alignment: .trailing)
        }
    }

    private func save() {
        let current = OpenClickyConfiguration.settings
        var updated = current
        var changed = false
        switch (kind, field) {
        case (.doubao, .apiKey):
            let value = optional(doubaoAPIKey); changed = (current.doubaoTtsApiKey ?? "") != (value ?? ""); updated.doubaoTtsApiKey = value
        case (.doubao, .resourceID):
            let value = optional(doubaoResourceID); changed = DoubaoTTSClient.resolvedModelID(from: current.doubaoTtsResourceId) != (value ?? DoubaoTTSClient.defaultModelID); updated.doubaoTtsResourceId = value
        case (.doubao, .speaker):
            let value = optional(doubaoSpeaker); changed = (current.doubaoTtsSpeaker ?? "") != (value ?? ""); updated.doubaoTtsSpeaker = value
        case (.doubao, .languageCode):
            let value = optional(doubaoLanguageCode); changed = Self.initialDoubaoLanguage(current.doubaoTtsLanguageCode) != (value ?? DoubaoTTSClient.defaultLanguageCode); updated.doubaoTtsLanguageCode = value
        case (.doubao, .speed): changed = (current.doubaoTtsSpeed ?? 1) != doubaoSpeed; updated.doubaoTtsSpeed = doubaoSpeed
        case (.doubao, .endpointURL):
            let value = optional(doubaoBaseURL); changed = (current.doubaoTtsBaseUrl ?? "") != (value ?? ""); updated.doubaoTtsBaseUrl = value
        case (.customOpenAI, .apiKey):
            let value = optional(customAPIKey); changed = (current.customTtsApiKey ?? "") != (value ?? ""); updated.customTtsApiKey = value
        case (.customOpenAI, .baseURL):
            let value = optional(customBaseURL); changed = (current.customTtsBaseUrl ?? "") != (value ?? ""); updated.customTtsBaseUrl = value
        case (.customOpenAI, .model):
            let value = optional(customModel); changed = (current.customTtsModel ?? "") != (value ?? ""); updated.customTtsModel = value
        case (.customOpenAI, .voice):
            let value = optional(customVoice); changed = (current.customTtsVoice ?? "") != (value ?? ""); updated.customTtsVoice = value
        case (.customOpenAI, .speed): changed = (current.customTtsSpeed ?? 1) != customSpeed; updated.customTtsSpeed = customSpeed
        case (_, .testVoice), (.doubao, .baseURL), (.doubao, .model), (.doubao, .voice),
             (.customOpenAI, .resourceID), (.customOpenAI, .speaker), (.customOpenAI, .languageCode), (.customOpenAI, .endpointURL): return
        }
        guard changed else { return }
        OpenClickyConfiguration.update { $0 = updated }
        NotificationCenter.default.post(name: OpenClickyConfiguration.credentialsChangedNotification, object: nil)
        ShellSettingsRevision.shared.noteChanged()
        status = nil
    }

    private func reloadFromShellSettings() {
        let current = OpenClickyConfiguration.settings
        doubaoBaseURL = current.doubaoTtsBaseUrl ?? ""
        doubaoAPIKey = current.doubaoTtsApiKey ?? ""
        doubaoResourceID = DoubaoTTSClient.resolvedModelID(from: current.doubaoTtsResourceId)
        doubaoSpeaker = Self.initialDoubaoSpeaker(current.doubaoTtsSpeaker)
        doubaoLanguageCode = Self.initialDoubaoLanguage(current.doubaoTtsLanguageCode)
        doubaoSpeed = min(2, max(0.5, current.doubaoTtsSpeed ?? 1))
        customBaseURL = current.customTtsBaseUrl ?? ""
        customAPIKey = current.customTtsApiKey ?? ""
        customModel = current.customTtsModel ?? ""
        customVoice = current.customTtsVoice ?? ""
        customSpeed = min(4, max(0.25, current.customTtsSpeed ?? 1))
    }

    private func testVoice() {
        save()
        testTask?.cancel()
        testPlayer?.stop()
        testPlayer = nil
        isTesting = true
        status = L.t("Testing voice…")
        let voice: SpeechVoiceChoice = kind == .doubao ? .doubao : .customOpenAI
        testTask = Task { @MainActor in
            defer { isTesting = false }
            let result = await TTSTestProbe.run(voice: voice)
            guard !Task.isCancelled else { return }
            if let data = result.data, let latency = result.latency {
                do {
                    let player = try AVAudioPlayer(data: data)
                    guard player.play() else { throw CloudVoiceError.unreadable(voice.title) }
                    testPlayer = player
                    status = L.f("Voice test passed in {0} s", String(format: "%.1f", latency))
                } catch {
                    testPlayer = nil
                    status = L.f("Voice test failed: {0}", error.localizedDescription)
                }
            } else if let error = result.error {
                status = L.f("Voice test failed: {0}", error)
            }
            testTask = nil
        }
    }

    private static func initialDoubaoSpeaker(_ stored: String?) -> String {
        let trimmed = stored?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? DoubaoTTSClient.defaultVoiceID : trimmed
    }

    private static func initialDoubaoLanguage(_ stored: String?) -> String {
        let trimmed = stored?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? DoubaoTTSClient.defaultLanguageCode : trimmed
    }

    private func optional(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

