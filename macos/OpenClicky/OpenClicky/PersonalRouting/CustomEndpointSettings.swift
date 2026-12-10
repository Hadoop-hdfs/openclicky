import SwiftUI

struct CustomEndpointSettingsRows: View {
    enum Field: Hashable { case protocolKind, baseURL, apiKey, model, test }

    let field: Field
    @State private var protocolKind = CustomEndpointProtocol(rawValue: OpenClickyConfiguration.settings.customEndpointProtocol ?? "openai") ?? .openai
    @State private var baseURL = OpenClickyConfiguration.settings.customEndpointBaseUrl ?? ""
    @State private var apiKey = OpenClickyConfiguration.settings.customEndpointApiKey ?? ""
    @State private var model = OpenClickyConfiguration.settings.customEndpointModel ?? ""
    @FocusState private var focusedField: Field?
    @State private var probeTask: Task<Void, Never>?
    @State private var isTesting = false
    @State private var status: String?
    @ObservedObject private var shellSettingsRevision = ShellSettingsRevision.shared

    var body: some View {
        let _ = shellSettingsRevision.revision
        Group {
            switch field {
            case .protocolKind:
                SettingsRow(title: L.t("Protocol"), detail: L.t("Choose the API format used by this endpoint.")) {
                    Picker(L.t("Protocol"), selection: $protocolKind) {
                        ForEach(CustomEndpointProtocol.allCases) { kind in Text(kind.displayName).tag(kind) }
                    }
                    .labelsHidden()
                    .frame(width: SettingsLook.Metric.controlWidth)
                    .onChange(of: protocolKind) { _, _ in save() }
                    .pointerCursor()
                }
            case .baseURL:
                SettingsRow(title: L.t("Base URL"), detail: L.t("The base address used for model requests.")) {
                    textField(L.t("Base URL"), prompt: L.t("https://example.com/v1"), text: $baseURL, focused: .baseURL)
                }
            case .apiKey:
                SettingsRow(title: L.t("Model API Key (optional)"), detail: L.t("Leave empty for local endpoints without authentication.")) {
                    textField(L.t("Model API Key (optional)"), prompt: L.t("API Key (optional)"), text: $apiKey, focused: .apiKey, secure: true)
                }
            case .model:
                SettingsRow(title: L.t("Endpoint model"), detail: L.t("The model name expected by this endpoint.")) {
                    textField(L.t("Endpoint model"), prompt: L.t("Model"), text: $model, focused: .model)
                }
            case .test:
                SettingsRow(title: L.t("Test Connection"), detail: status ?? L.t("Sends a one-token streaming request to measure TTFT and RTT.")) {
                    Button(isTesting ? L.t("Testing…") : L.t("Test Connection"), action: testConnection)
                        .disabled(isTesting)
                        .pointerCursor(isEnabled: !isTesting)
                }
            }
        }
        .onChange(of: focusedField) { previous, _ in if previous != nil { save() } }
        .onReceive(shellSettingsRevision.$revision) { _ in
            if focusedField == nil { reloadFromShellSettings() }
        }
        .onDisappear {
            save()
            probeTask?.cancel()
            isTesting = false
        }
    }

    private func textField(_ title: String, prompt: String, text: Binding<String>, focused: Field, secure: Bool = false) -> some View {
        Group {
            if secure {
                SecureField("", text: text, prompt: Text(prompt))
            } else {
                TextField("", text: text, prompt: Text(prompt))
            }
        }
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        .frame(width: SettingsLook.Metric.controlWidth)
        .focused($focusedField, equals: focused)
        .onSubmit(save)
        .pointerCursor()
        .accessibilityLabel(title)
    }

    private func save() {
        let current = OpenClickyConfiguration.settings
        var changed = false
        switch field {
        case .protocolKind:
            changed = current.customEndpointProtocol != protocolKind.rawValue
            guard changed else { return }
            OpenClickyConfiguration.update { $0.customEndpointProtocol = protocolKind.rawValue }
        case .baseURL:
            let value = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            changed = (current.customEndpointBaseUrl ?? "") != value
            guard changed else { return }
            OpenClickyConfiguration.update { $0.customEndpointBaseUrl = value }
        case .apiKey:
            let value = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            changed = (current.customEndpointApiKey ?? "") != value
            guard changed else { return }
            OpenClickyConfiguration.update { $0.customEndpointApiKey = value }
        case .model:
            let value = model.trimmingCharacters(in: .whitespacesAndNewlines)
            changed = (current.customEndpointModel ?? "") != value
            guard changed else { return }
            OpenClickyConfiguration.update { $0.customEndpointModel = value }
        case .test: return
        }
        NotificationCenter.default.post(name: OpenClickyConfiguration.credentialsChangedNotification, object: nil)
        ShellSettingsRevision.shared.noteChanged()
        status = nil
    }

    private func reloadFromShellSettings() {
        let current = OpenClickyConfiguration.settings
        protocolKind = CustomEndpointProtocol(rawValue: current.customEndpointProtocol ?? "openai") ?? .openai
        baseURL = current.customEndpointBaseUrl ?? ""
        apiKey = current.customEndpointApiKey ?? ""
        model = current.customEndpointModel ?? ""
    }

    private func testConnection() {
        save()
        guard let endpoint = CustomEndpointConfiguration(settings: OpenClickyConfiguration.settings) else {
            status = L.t("Enter a valid HTTP or HTTPS base URL and a model.")
            return
        }
        isTesting = true
        status = nil
        probeTask = Task { @MainActor in
            defer { isTesting = false }
            do {
                let result = try await CustomEndpointProbe.run(endpoint: endpoint)
                try Task.checkCancellation()
                let ttft = result.ttftSeconds.map { L.f("{0} ms", String(format: "%.0f", $0 * 1000)) } ?? L.t("No text token")
                status = L.f("TTFT {0} · RTT {1} ms", ttft, String(format: "%.0f", result.rttSeconds * 1000))
            } catch {
                if !Task.isCancelled { status = L.f("Connection failed · {0}", error.localizedDescription) }
            }
        }
    }
}

struct AskLimitSettingsRow: View {
    enum Kind {
        case history, output, input

        var title: String {
            switch self {
            case .history: return L.t("History Turns")
            case .output: return L.t("Max Output Tokens")
            case .input: return L.t("Max Input Characters")
            }
        }

        var detail: String {
            switch self {
            case .history: return L.t("Remember 0–30 exchanges. Zero sends no history.")
            case .output: return L.t("Limit each answer to 64–32768 tokens. Default is 1024.")
            case .input: return L.t("Limit question and context text. Zero or empty means unlimited.")
            }
        }

        var keyPath: WritableKeyPath<OpenClickyShellSettings, Int?> {
            switch self {
            case .history: return \.askHistoryTurns
            case .output: return \.askMaxOutputTokens
            case .input: return \.askMaxInputChars
            }
        }

        func value(in settings: OpenClickyShellSettings) -> Int {
            let limits = AskLimits(settings: settings)
            switch self {
            case .history: return limits.historyTurns
            case .output: return limits.maxOutputTokens
            case .input: return limits.maxInputChars ?? 0
            }
        }
    }

    let kind: Kind
    @State private var typed: String
    @State private var validation: String?
    @FocusState private var isFocused: Bool
    @ObservedObject private var shellSettingsRevision = ShellSettingsRevision.shared

    init(kind: Kind) {
        self.kind = kind
        _typed = State(initialValue: String(kind.value(in: OpenClickyConfiguration.settings)))
    }

    var body: some View {
        let _ = shellSettingsRevision.revision
        SettingsRow(title: kind.title, detail: validation ?? kind.detail) {
            TextField("", text: $typed, prompt: Text(kind.title))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 110)
                .focused($isFocused)
                .onSubmit(save)
                .onChange(of: isFocused) { _, focused in if !focused { save() } }
                .onReceive(shellSettingsRevision.$revision) { _ in
                    if !isFocused {
                        typed = String(kind.value(in: OpenClickyConfiguration.settings))
                        validation = nil
                    }
                }
                .onDisappear(perform: save)
                .pointerCursor()
                .accessibilityLabel(kind.title)
        }
    }

    private func save() {
        let input = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = input.isEmpty ? 0 : Int(input) else {
            validation = L.t("Enter a whole number.")
            return
        }
        var updated = OpenClickyConfiguration.settings
        updated[keyPath: kind.keyPath] = input.isEmpty && kind != .input ? nil : value
        let clamped = kind.value(in: updated)
        typed = String(clamped)
        validation = nil
        guard kind.value(in: OpenClickyConfiguration.settings) != clamped else { return }
        OpenClickyConfiguration.update { $0[keyPath: kind.keyPath] = clamped }
        ShellSettingsRevision.shared.noteChanged()
    }
}
