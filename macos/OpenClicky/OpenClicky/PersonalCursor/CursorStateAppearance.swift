import AppKit
import SwiftUI

/// Idle colours offered for the overlay cursor. Custom values are stored separately in settings.
enum CursorIdleColorPreset: String, CaseIterable, Identifiable {
    case coral
    case classicGreen
    case upstreamBlue
    case amber
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .coral: return L.t("OpenClicky Coral")
        case .classicGreen: return L.t("Classic Green")
        case .upstreamBlue: return L.t("Upstream Blue")
        case .amber: return L.t("Amber")
        case .custom: return L.t("Custom")
        }
    }

    var hex: String? {
        switch self {
        case .coral: return "#F0452B"
        case .classicGreen: return "#34C77B"
        case .upstreamBlue: return "#3380FF"
        case .amber: return "#FFB224"
        case .custom: return nil
        }
    }
}

enum CursorAppearanceResolver {
    static let fallbackIdleColorHex = "#F0452B"

    static func resolveColor(
        voiceState: CompanionVoiceState,
        isAgentWorking: Bool,
        idleColorHex: String,
        stateColorEnabled: Bool
    ) -> String {
        guard stateColorEnabled else { return idleColorHex }
        switch voiceState {
        case .listening: return "#2EC4B6"
        case .processing: return "#FFB224"
        case .responding: return "#34C77B"
        case .idle: return isAgentWorking ? "#5B8CFF" : idleColorHex
        }
    }

    static func agentBadgeCount(agentActivityText: String?, liveSessionCount: Int) -> Int {
        if liveSessionCount > 0 { return liveSessionCount }
        return agentActivityText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? 1 : 0
    }

    static func validHexOrFallback(_ hexString: String) -> String {
        let trimmed = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        if digits.count == 3, digits.allSatisfy(\.isHexDigit) {
            return "#" + digits.map { String(repeating: String($0).uppercased(), count: 2) }.joined()
        }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return fallbackIdleColorHex }
        return "#" + digits.uppercased()
    }
}

extension NSColor {
    convenience init(hexString: String) {
        let hex = CursorAppearanceResolver.validHexOrFallback(hexString)
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0xF0452B
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension Color {
    init(hexString: String) {
        self.init(nsColor: NSColor(hexString: hexString))
    }
}
