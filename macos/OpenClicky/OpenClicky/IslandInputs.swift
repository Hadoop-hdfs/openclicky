import Combine
import CoreGraphics
import Foundation
import os

/// High-frequency audio level bus isolated from `CompanionManager` and `NotchHUDView`.
/// Only waveform views subscribe to this bus so 21-47 Hz audio meter updates never invalidate
/// the island shell or full-screen overlay hierarchy.
@MainActor
final class AudioLevelBus: ObservableObject {
    @Published private(set) var level: CGFloat = 0

    private var lastPublishTime: CFTimeInterval = 0
    private let minInterval: CFTimeInterval = 1.0 / 30.0
    private let epsilon: CGFloat = 0.015

    /// What an audio/render thread handed over, and whether a main-actor drain is already
    /// scheduled for it. At most one pending value and one drain exist at any moment, which is
    /// what keeps a fast tap from ever building up main-queue work.
    private struct HandOff {
        var value: CGFloat?
        var isDrainScheduled = false
    }

    private let handOff = OSAllocatedUnfairLock(initialState: HandOff())

    /// The main-actor entry point, throttled to about 30 Hz with an epsilon so a level that has
    /// not visibly moved is not republished.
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

    /// The audio tap's entry point: safe to call on a non-main render thread, at buffer rate.
    ///
    /// It only stores the newest level under a lock and, the first time, schedules exactly one
    /// main-actor drain. A 47 Hz meter therefore costs at most one pending value and one queued
    /// task, never one queued closure per buffer.
    nonisolated func publishFromAudioThread(_ newLevel: CGFloat) {
        let clamped = min(max(newLevel, 0), 1)
        let needsDrain = handOff.withLock { state -> Bool in
            state.value = clamped
            guard !state.isDrainScheduled else { return false }
            state.isDrainScheduled = true
            return true
        }
        guard needsDrain else { return }
        Task { @MainActor [weak self] in
            self?.drainHandOff()
        }
    }

    /// Publishes the level an audio thread left behind, if any. A value handed over while this
    /// runs finds the flag cleared and schedules the next drain itself, so nothing is stranded.
    private func drainHandOff() {
        let newestLevel = handOff.withLock { state -> CGFloat? in
            let value = state.value
            state.value = nil
            state.isDrainScheduled = false
            return value
        }
        if let newestLevel { publish(newestLevel) }
    }

    func reset() {
        if level != 0 {
            level = 0
        }
        lastPublishTime = 0
        handOff.withLock { $0.value = nil }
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

    /// The rest of the compact status line's inputs, all read straight off `CompanionManager`
    /// by `NotchHUDView` today: the last thing heard, whether a dictation take is typing into the
    /// app in front, hands-free, the ask lane's own caption, and the guide's current step.
    @Published var lastTranscript: String? = nil
    @Published var isDictatingToFrontApp: Bool = false
    @Published var isAlwaysListening: Bool = false
    @Published var askIslandStatus: String? = nil
    @Published var guideStepUnderWay: Int? = nil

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

    /// The compact status line's inputs. Same rule as `update`: only a value that actually
    /// changed is written, so no view is invalidated for an unchanged snapshot.
    func updateStatus(
        lastTranscript: String?,
        isDictatingToFrontApp: Bool,
        isAlwaysListening: Bool,
        askIslandStatus: String?,
        guideStepUnderWay: Int?
    ) {
        if self.lastTranscript != lastTranscript { self.lastTranscript = lastTranscript }
        if self.isDictatingToFrontApp != isDictatingToFrontApp { self.isDictatingToFrontApp = isDictatingToFrontApp }
        if self.isAlwaysListening != isAlwaysListening { self.isAlwaysListening = isAlwaysListening }
        if self.askIslandStatus != askIslandStatus { self.askIslandStatus = askIslandStatus }
        if self.guideStepUnderWay != guideStepUnderWay { self.guideStepUnderWay = guideStepUnderWay }
    }
}
