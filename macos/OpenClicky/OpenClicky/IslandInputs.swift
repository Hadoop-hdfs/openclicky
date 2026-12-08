import Combine
import CoreGraphics
import Foundation

/// High-frequency audio level bus isolated from `CompanionManager` and `NotchHUDView`.
/// Only waveform views subscribe to this bus so 21-47 Hz audio meter updates never invalidate
/// the island shell or full-screen overlay hierarchy.
@MainActor
final class AudioLevelBus: ObservableObject {
    @Published private(set) var level: CGFloat = 0

    private var lastPublishTime: CFTimeInterval = 0
    private let minInterval: CFTimeInterval = 1.0 / 30.0
    private let epsilon: CGFloat = 0.015

    func publish(_ newLevel: CGFloat, now: CFTimeInterval = CFAbsoluteTimeGetCurrent()) {
        let clamped = min(max(newLevel, 0), 1)
        if clamped == 0 {
            if level != 0 {
                level = 0
                lastPublishTime = now
            }
            return
        }
        guard now - lastPublishTime >= minInterval else { return }
        guard abs(clamped - level) >= epsilon else { return }
        level = clamped
        lastPublishTime = now
    }

    func reset() {
        if level != 0 {
            level = 0
        }
        lastPublishTime = 0
    }
}

/// Low-frequency state snapshot for the Dynamic Island shell (`NotchHUDView`).
/// Decouples `NotchHUDView` from observing the full 40+ `@Published` surface of `CompanionManager`.
@MainActor
final class IslandInputs: ObservableObject {
    @Published var voiceState: CompanionVoiceState = .idle
    @Published var agentActivityText: String? = nil
    @Published var isAskInFlight: Bool = false
    @Published var answeringSourceName: String? = nil
    @Published var isClickyCursorEnabled: Bool = false
    @Published var isPreparingDrawing: Bool = false

    let audioLevelBus = AudioLevelBus()

    func update(
        voiceState: CompanionVoiceState,
        agentActivityText: String?,
        isAskInFlight: Bool,
        answeringSourceName: String?,
        isClickyCursorEnabled: Bool,
        isPreparingDrawing: Bool
    ) {
        if self.voiceState != voiceState { self.voiceState = voiceState }
        if self.agentActivityText != agentActivityText { self.agentActivityText = agentActivityText }
        if self.isAskInFlight != isAskInFlight { self.isAskInFlight = isAskInFlight }
        if self.answeringSourceName != answeringSourceName { self.answeringSourceName = answeringSourceName }
        if self.isClickyCursorEnabled != isClickyCursorEnabled { self.isClickyCursorEnabled = isClickyCursorEnabled }
        if self.isPreparingDrawing != isPreparingDrawing { self.isPreparingDrawing = isPreparingDrawing }
    }
}
