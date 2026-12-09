import AVFoundation
import SwiftUI

struct ExpressiveTTSSettingsRows: View {
    enum Kind { case doubao, customOpenAI }

    let kind: Kind
    @State private var doubaoBaseURL = OpenClickyConfiguration.settings.doubaoTtsBaseUrl ?? ""
    @State private var doubaoAPIKey = OpenClickyConfiguration.settings.doubaoTtsApiKey ?? ""
    @State private var doubaoAppID = OpenClickyConfiguration.settings.doubaoTtsAppId ?? ""
    @State private var doubaoResourceID = OpenClickyConfiguration.settings.doubaoTtsResourceId ?? "seed-tts-2.0"
    @State private var doubaoSpeaker = OpenClickyConfiguration.settings.doubaoTtsSpeaker ?? ""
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

    var body: some View {
        Group {
            switch kind {
            case .doubao: doubaoRows
            case .customOpenAI: customRows
            }
        }
        .onChange(of: isFieldFocused) { wasFocused, isFocused in
            if wasFocused && !isFocused { save() }
        }
        .onDisappear {
            testTask?.cancel()
            testPlayer?.stop()
            testPlayer = nil
            save()
        }
    }

    private var doubaoRows: some View {
        Group {
            field(L.t("API Key"), prompt: L.t("API Key"), text: $doubaoAPIKey, secret: true)
            field(L.t("Resource ID"), prompt: L.t("seed-tts-2.0"), text: $doubaoResourceID)
            field(L.t("Speaker ID"), prompt: L.t("Speaker ID"), text: $doubaoSpeaker)
            speedRow(value: $doubaoSpeed, range: 0.5...2, label: L.t("Doubao speed"))
            field(L.t("Endpoint URL (optional)"), prompt: L.t("https://openspeech.bytedance.com/api/v3/tts/unidirectional"), text: $doubaoBaseURL)
            field(L.t("App ID (optional)"), prompt: L.t("App ID"), text: $doubaoAppID)
            testButton(voice: .doubao)
        }
    }

    private var customRows: some View {
        Group {
            field(L.t("Base URL"), prompt: L.t("https://example.com/v1"), text: $customBaseURL)
            field(L.t("API Key (optional)"), prompt: L.t("API Key (optional)"), text: $customAPIKey, secret: true)
            field(L.t("Model"), prompt: L.t("Model"), text: $customModel)
            field(L.t("Voice"), prompt: L.t("Voice"), text: $customVoice)
            speedRow(value: $customSpeed, range: 0.25...4, label: L.t("Custom TTS speed"))
            testButton(voice: .customOpenAI)
        }
    }

    private func field(_ title: String, prompt: String, text: Binding<String>, secret: Bool = false) -> some View {
        SettingsRow(title: title, detail: nil) {
            Group {
                if secret {
                    SecureField(prompt, text: text)
                } else {
                    TextField(prompt, text: text)
                }
            }
            .textFieldStyle(.roundedBorder)
            .focused($isFieldFocused)
            .onSubmit(save)
        }
    }

    private func speedRow(value: Binding<Double>, range: ClosedRange<Double>, label: String) -> some View {
        SettingsRow(title: L.t("Speed"), detail: nil) {
            Slider(value: value, in: range) { editing in if !editing { save() } }
                .frame(width: 130)
            Text(L.f("Speed {0}×", String(format: "%.2f", value.wrappedValue)))
                .font(SettingsLook.caption)
                .monospacedDigit()
                .frame(minWidth: 58, alignment: .trailing)
                .accessibilityLabel(label)
        }
    }

    private func testButton(voice: SpeechVoiceChoice) -> some View {
        SettingsRow(title: L.t("Test Voice"), detail: status) {
            Button(isTesting ? L.t("Testing voice…") : L.t("Test Voice")) { test(voice) }
                .disabled(isTesting)
                .pointerCursor()
        }
    }

    private func save() {
        let current = OpenClickyConfiguration.settings
        var updated = current
        var changed = false
        switch kind {
        case .doubao:
            let baseURL = optional(doubaoBaseURL)
            let apiKey = optional(doubaoAPIKey)
            let appID = optional(doubaoAppID)
            let resourceID = optional(doubaoResourceID)
            let speaker = optional(doubaoSpeaker)
            changed = (current.doubaoTtsBaseUrl ?? "") != (baseURL ?? "")
                || (current.doubaoTtsApiKey ?? "") != (apiKey ?? "")
                || (current.doubaoTtsAppId ?? "") != (appID ?? "")
                || (current.doubaoTtsResourceId ?? "seed-tts-2.0") != (resourceID ?? "seed-tts-2.0")
                || (current.doubaoTtsSpeaker ?? "") != (speaker ?? "")
                || (current.doubaoTtsSpeed ?? 1) != doubaoSpeed
            updated.doubaoTtsBaseUrl = baseURL
            updated.doubaoTtsApiKey = apiKey
            updated.doubaoTtsAppId = appID
            updated.doubaoTtsResourceId = resourceID
            updated.doubaoTtsSpeaker = speaker
            updated.doubaoTtsSpeed = doubaoSpeed
        case .customOpenAI:
            let baseURL = optional(customBaseURL)
            let apiKey = optional(customAPIKey)
            let model = optional(customModel)
            let voice = optional(customVoice)
            changed = (current.customTtsBaseUrl ?? "") != (baseURL ?? "")
                || (current.customTtsApiKey ?? "") != (apiKey ?? "")
                || (current.customTtsModel ?? "") != (model ?? "")
                || (current.customTtsVoice ?? "") != (voice ?? "")
                || (current.customTtsSpeed ?? 1) != customSpeed
            updated.customTtsBaseUrl = baseURL
            updated.customTtsApiKey = apiKey
            updated.customTtsModel = model
            updated.customTtsVoice = voice
            updated.customTtsSpeed = customSpeed
        }
        guard changed else { return }
        OpenClickyConfiguration.update { $0 = updated }
        NotificationCenter.default.post(name: OpenClickyConfiguration.credentialsChangedNotification, object: nil)
        ShellSettingsRevision.shared.noteChanged()
        status = nil
    }

    private func test(_ voice: SpeechVoiceChoice) {
        save()
        testTask?.cancel()
        testPlayer?.stop()
        testPlayer = nil
        isTesting = true
        status = L.t("Testing voice…")
        testTask = Task { @MainActor in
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
            isTesting = false
            testTask = nil
        }
    }

    private func optional(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
