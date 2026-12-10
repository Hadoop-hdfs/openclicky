import AppKit
import Testing
@testable import OpenClicky

struct CursorStateAppearanceTests {
    @Test func stateColorsMatchCursorStatesAndAgentWork() {
        let cases: [(CompanionVoiceState, Bool, String)] = [
            (.listening, false, "#2EC4B6"),
            (.listening, true, "#2EC4B6"),
            (.processing, false, "#FFB224"),
            (.processing, true, "#FFB224"),
            (.responding, false, "#34C77B"),
            (.responding, true, "#34C77B"),
            (.idle, false, "#F0452B"),
            (.idle, true, "#5B8CFF"),
        ]
        for (voiceState, isAgentWorking, expected) in cases {
            #expect(CursorAppearanceResolver.resolveColor(
                voiceState: voiceState,
                isAgentWorking: isAgentWorking,
                idleColorHex: "#F0452B",
                stateColorEnabled: true
            ) == expected)
        }
    }

    @Test func disabledStateColorAlwaysUsesCustomIdleColor() {
        for voiceState in [CompanionVoiceState.idle, .listening, .processing, .responding] {
            for isAgentWorking in [false, true] {
                #expect(CursorAppearanceResolver.resolveColor(
                    voiceState: voiceState,
                    isAgentWorking: isAgentWorking,
                    idleColorHex: "#123abc",
                    stateColorEnabled: false
                ) == "#123abc")
            }
        }
    }

    @Test func invalidHexFallsBackToOpenClickyCoral() {
        let color = NSColor(hexString: "not a color")
        #expect(abs(color.redComponent - CGFloat(0xF0) / 255) < 0.001)
        #expect(abs(color.greenComponent - CGFloat(0x45) / 255) < 0.001)
        #expect(abs(color.blueComponent - CGFloat(0x2B) / 255) < 0.001)
        #expect(CursorAppearanceResolver.validHexOrFallback("#12") == "#F0452B")
        #expect(CursorAppearanceResolver.validHexOrFallback("") == "#F0452B")
        #expect(CursorAppearanceResolver.validHexOrFallback("+12345") == "#F0452B")
        #expect(CursorAppearanceResolver.validHexOrFallback("-12345") == "#F0452B")
        #expect(CursorAppearanceResolver.validHexOrFallback("#GGGGGG") == "#F0452B")
        #expect(CursorAppearanceResolver.validHexOrFallback(" 34c77b ") == "#34C77B")
        #expect(CursorAppearanceResolver.validHexOrFallback("#F0A") == "#FF00AA")
    }

    @Test func agentBadgePrefersLiveCountThenActivityText() {
        #expect(CursorAppearanceResolver.agentBadgeCount(agentActivityText: nil, liveSessionCount: 3) == 3)
        #expect(CursorAppearanceResolver.agentBadgeCount(agentActivityText: "working", liveSessionCount: 0) == 1)
        #expect(CursorAppearanceResolver.agentBadgeCount(agentActivityText: "  ", liveSessionCount: 0) == 0)
        #expect(CursorAppearanceResolver.agentBadgeCount(agentActivityText: nil, liveSessionCount: 0) == 0)
    }

    @MainActor
    @Test func cursorPreferencesPersistInAnIsolatedDefaultsSuite() {
        let suiteName = "CursorStateAppearanceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = DictationSettings(defaults: defaults)
        #expect(settings.cursorIdleColorChoice == CursorIdleColorPreset.coral.rawValue)
        #expect(settings.cursorIdleColorHex == "#F0452B")
        #expect(settings.cursorStateColorEnabled)
        #expect(settings.cursorAgentBadgeEnabled)

        settings.cursorIdleColorChoice = CursorIdleColorPreset.custom.rawValue
        settings.cursorIdleColorHex = "#123456"
        settings.cursorStateColorEnabled = false
        settings.cursorAgentBadgeEnabled = false
        settings.preferredMicrophoneUID = "mic-uid-123"

        let restored = DictationSettings(defaults: defaults)
        #expect(restored.cursorIdleColorChoice == CursorIdleColorPreset.custom.rawValue)
        #expect(restored.cursorIdleColorHex == "#123456")
        #expect(!restored.cursorStateColorEnabled)
        #expect(!restored.cursorAgentBadgeEnabled)
        #expect(restored.preferredMicrophoneUID == "mic-uid-123")
        restored.resetOrbToDefaults()
        #expect(restored.cursorIdleColorChoice == CursorIdleColorPreset.coral.rawValue)
        #expect(restored.cursorIdleColorHex == "#F0452B")
        #expect(restored.cursorStateColorEnabled)
        #expect(restored.cursorAgentBadgeEnabled)
    }
}
