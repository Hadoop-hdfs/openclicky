import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SoulPersonaSettingsRow: View {
    @State private var path = OpenClickyConfiguration.settings.soulMarkdownPath ?? ""
    @FocusState private var isFocused: Bool
    @ObservedObject private var shellSettingsRevision = ShellSettingsRevision.shared

    private var detail: String {
        if path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L.t("Add personal instructions from a Markdown or text file.")
        }
        guard let text = SoulPersonaLoader.load(path: path) else {
            return L.t("File missing, unreadable, or empty.")
        }
        return L.f("Loaded {0} characters", text.count)
    }

    var body: some View {
        let _ = shellSettingsRevision.revision
        SettingsRow(title: L.t("SOUL.md persona"), detail: detail) {
            HStack(spacing: 8) {
                TextField("", text: $path, prompt: Text(L.t("SOUL.md file path")))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: SettingsLook.Metric.controlWidth)
                    .focused($isFocused)
                    .onSubmit(save)
                    .pointerCursor()
                    .accessibilityLabel(L.t("SOUL.md file path"))
                Button(L.t("Choose…"), action: chooseFile)
                    .fixedSize()
                    .pointerCursor()
                Button(L.t("Clear")) {
                    path = ""
                    save()
                }
                .fixedSize()
                .disabled(path.isEmpty)
                .pointerCursor(isEnabled: !path.isEmpty)
            }
        }
        .onChange(of: isFocused) { _, focused in if !focused { save() } }
        .onReceive(shellSettingsRevision.$revision) { _ in
            if !isFocused { path = OpenClickyConfiguration.settings.soulMarkdownPath ?? "" }
        }
        .onDisappear(perform: save)
    }

    private func save() {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        path = trimmed
        let savedPath = trimmed.isEmpty ? nil : trimmed
        guard OpenClickyConfiguration.settings.soulMarkdownPath != savedPath else { return }
        OpenClickyConfiguration.update { $0.soulMarkdownPath = savedPath }
        ShellSettingsRevision.shared.noteChanged()
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ["md", "txt"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        path = url.path
        save()
    }
}

struct AskPromptToggleRow: View {
    enum Kind {
        case screenshots, compact

        var title: String {
            switch self {
            case .screenshots: return L.t("Send screenshots")
            case .compact: return L.t("Compact system prompt")
            }
        }

        var detail: String {
            switch self {
            case .screenshots: return L.t("Turn off to send OCR text only, saving tokens and speeding up local models.")
            case .compact: return L.t("Use shorter instructions for faster local and low-cost model replies.")
            }
        }

        var keyPath: WritableKeyPath<OpenClickyShellSettings, Bool?> {
            switch self {
            case .screenshots: return \.askSendScreenshots
            case .compact: return \.askCompactPrompt
            }
        }
    }

    let kind: Kind
    @ObservedObject private var shellSettingsRevision = ShellSettingsRevision.shared

    var body: some View {
        let _ = shellSettingsRevision.revision
        SettingsRow(title: kind.title, detail: kind.detail) {
            SettingsSwitch(isOn: Binding(
                get: { OpenClickyConfiguration.settings[keyPath: kind.keyPath] ?? (kind == .screenshots) },
                set: { value in
                    OpenClickyConfiguration.update { $0[keyPath: kind.keyPath] = value }
                    ShellSettingsRevision.shared.noteChanged()
                }))
                .accessibilityLabel(kind.title)
        }
    }
}
