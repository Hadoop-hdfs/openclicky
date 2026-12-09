import SwiftUI

struct CustomEndpointSettingsRows: View {
    private enum Field: Hashable { case baseURL, apiKey, model }
    @State private var protocolKind = CustomEndpointProtocol(rawValue: OpenClickyConfiguration.settings.customEndpointProtocol ?? "openai") ?? .openai
    @State private var baseURL = OpenClickyConfiguration.settings.customEndpointBaseUrl ?? ""
    @State private var apiKey = OpenClickyConfiguration.settings.customEndpointApiKey ?? ""
    @State private var model = OpenClickyConfiguration.settings.customEndpointModel ?? ""
    @FocusState private var focusedField: Field?
    @State private var probeTask: Task<Void, Never>?
    @State private var isTesting = false
    @State private var status: String?

    var body: some View {
        Group {
            SettingsRow(title: L.t("Protocol"), detail: nil) {
                Picker(L.t("Protocol"), selection: $protocolKind) {
                    ForEach(CustomEndpointProtocol.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .labelsHidden()
                .frame(width: 230)
                .onChange(of: protocolKind) { _, _ in save() }
            }
            SettingsRow(title: L.t("Base URL"), detail: nil) {
                TextField(L.t("Base URL"), text: $baseURL)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 230)
                    .focused($focusedField, equals: .baseURL)
                    .onSubmit(save)
            }
            SettingsRow(title: L.t("API Key (optional)"), detail: L.t("Leave empty for local endpoints without authentication.")) {
                SecureField(L.t("API Key (optional)"), text: $apiKey)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 230)
                    .focused($focusedField, equals: .apiKey)
                    .onSubmit(save)
            }
            SettingsRow(title: L.t("Model"), detail: nil) {
                TextField(L.t("Model"), text: $model)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 230)
                    .focused($focusedField, equals: .model)
                    .onSubmit(save)
            }
            SettingsRow(title: L.t("Test Connection"), detail: status ?? L.t("Sends a one-token streaming request to measure TTFT and RTT.")) {
                Button(isTesting ? L.t("Testing…") : L.t("Test Connection"), action: testConnection)
                    .disabled(isTesting)
                    .pointerCursor(isEnabled: !isTesting)
            }
        }
        .onChange(of: focusedField) { previous, _ in if previous != nil { save() } }
        .onDisappear {
            save()
            probeTask?.cancel()
            isTesting = false
        }
    }

    private func save() {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = OpenClickyConfiguration.settings
        guard current.customEndpointProtocol != protocolKind.rawValue
                || (current.customEndpointBaseUrl ?? "") != trimmedBase
                || (current.customEndpointApiKey ?? "") != trimmedKey
                || (current.customEndpointModel ?? "") != trimmedModel else { return }
        OpenClickyConfiguration.update {
            $0.customEndpointProtocol = protocolKind.rawValue
            $0.customEndpointBaseUrl = trimmedBase
            $0.customEndpointApiKey = trimmedKey
            $0.customEndpointModel = trimmedModel
        }
        NotificationCenter.default.post(name: OpenClickyConfiguration.credentialsChangedNotification, object: nil)
        ShellSettingsRevision.shared.noteChanged()
        status = nil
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

    init(kind: Kind) {
        self.kind = kind
        _typed = State(initialValue: String(kind.value(in: OpenClickyConfiguration.settings)))
    }

    var body: some View {
        SettingsRow(title: kind.title, detail: validation ?? kind.detail) {
            TextField(kind.title, text: $typed)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 110)
                .focused($isFocused)
                .onSubmit(save)
                .onChange(of: isFocused) { _, focused in if !focused { save() } }
                .onDisappear(perform: save)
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
