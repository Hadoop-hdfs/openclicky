//
//  SenseVoiceDictationTests.swift
//  OpenClickyTests
//
//  The offline SenseVoice engine: which languages it hears, what it says it needs, and the
//  session's live and final words (the helper replaced by an injected transcriber).
//

import Foundation
@testable import OpenClicky
import Testing

struct SenseVoiceDictationTests {
    @Test func hearsAutoDetectChineseEnglishJapaneseKoreanAndCantonese() {
        #expect(SenseVoiceDictation.hears(bareLanguageCode: nil))
        #expect(SenseVoiceDictation.hears(bareLanguageCode: "zh"))
        #expect(SenseVoiceDictation.hears(bareLanguageCode: "en"))
        #expect(SenseVoiceDictation.hears(bareLanguageCode: "ja"))
        #expect(SenseVoiceDictation.hears(bareLanguageCode: "ko"))
        #expect(SenseVoiceDictation.hears(bareLanguageCode: "yue"))
        #expect(!SenseVoiceDictation.hears(bareLanguageCode: "hi"))
        #expect(!SenseVoiceDictation.hears(bareLanguageCode: "fr"))
    }

    @Test func theLanguageHintIsSentOnlyForALanguageItHears() {
        #expect(SenseVoiceDictation.languageHint(forBareLanguageCode: "zh") == "zh")
        #expect(SenseVoiceDictation.languageHint(forBareLanguageCode: "yue") == "yue")
        #expect(SenseVoiceDictation.languageHint(forBareLanguageCode: nil) == nil)
        #expect(SenseVoiceDictation.languageHint(forBareLanguageCode: "hi") == nil)
    }

    @Test func theEngineSaysWhatItNeeds() {
        func reason(installed: Bool, language: String?) -> String? {
            DictationEngineResolver.unavailableReason(for: .senseVoice, kind: .signedOut, isConfigured: false, signedIn: false, sarvamKey: nil,
                                                      senseVoiceInstalled: installed, bareLanguageCode: language)
        }
        #expect(reason(installed: true, language: nil) == nil)
        #expect(reason(installed: true, language: "ja") == nil)
        #expect(reason(installed: false, language: "en")?.contains("155 MB") == true)
        #expect(reason(installed: true, language: "hi") == DictationEngineResolver.senseVoiceLanguageNotHeardReason)
    }

    @Test func theNewEastAsianLanguagesAreOffered() {
        #expect(DictationLanguage.named("ja-JP").bareCode == "ja")
        #expect(DictationLanguage.named("ko-KR").bareCode == "ko")
        #expect(DictationLanguage.named("yue-HK").bareCode == "yue")
        #expect(DictationLanguage.choices.contains { $0.code == "ja-JP" })
        #expect(DictationLanguage.choices.contains { $0.code == "ko-KR" })
        #expect(DictationLanguage.choices.contains { $0.code == "yue-HK" })
    }

    @Test func theFinalWordsReadTheWholeTake() async {
        let heard = SenseVoiceHeardLog()
        let session = SenseVoiceTranscriptionSession(
            onTranscriptUpdate: { _ in }, onFinalTranscriptReady: { heard.final($0) }, onError: { _ in },
            transcribe: { _ in "the whole take" })
        session.appendPCM16(Data(count: 3200))
        session.appendPCM16(Data(count: 3200))
        session.requestFinalTranscript()
        #expect(await heard.waitForFinal() == "the whole take")
    }

    @Test func aCancelledTakeSaysNothing() async {
        let heard = SenseVoiceHeardLog()
        let session = SenseVoiceTranscriptionSession(
            onTranscriptUpdate: { _ in }, onFinalTranscriptReady: { heard.final($0) }, onError: { _ in },
            transcribe: { _ in try await Task.sleep(nanoseconds: 200_000_000); return "words" })
        session.appendPCM16(Data(count: 3200))
        session.requestFinalTranscript()
        session.cancel()
        try? await Task.sleep(nanoseconds: 500_000_000)
        #expect(heard.finals.isEmpty)
    }

    @Test func liveWordsArriveWhileTheKeyIsHeld() async {
        let heard = SenseVoiceHeardLog()
        let session = SenseVoiceTranscriptionSession(
            onTranscriptUpdate: { heard.partial($0) }, onFinalTranscriptReady: { heard.final($0) }, onError: { _ in },
            transcribe: { _ in "so far" })
        session.appendPCM16(Data(count: 32_000))
        // The live words come once a second; a busy CI runner can be late, so wait up to 5 s.
        #expect(await heard.waitForPartial("so far"))
        session.cancel()
    }

    /// Every live read re-reads the whole take, so past 30 s of audio the live words stop; the
    /// final words still read all of it.
    @Test func liveWordsStopPastThirtySecondsButTheFinalReadsEverything() async {
        let heard = SenseVoiceHeardLog()
        let session = SenseVoiceTranscriptionSession(
            onTranscriptUpdate: { heard.partial($0) }, onFinalTranscriptReady: { heard.final($0) }, onError: { _ in },
            transcribe: { _ in "the whole take" })
        let longTakeBytes = SenseVoiceTranscriptionSession.liveWordsAudioLimitBytes + 32_000
        session.appendPCM16(Data(count: longTakeBytes))
        try? await Task.sleep(nanoseconds: 1_400_000_000)
        #expect(heard.partials.isEmpty)
        session.requestFinalTranscript()
        #expect(await heard.waitForFinal() == "the whole take")
    }

    /// The live-words loop holds the session only weakly: a session nobody keeps goes away.
    @Test func theLiveWordsLoopDoesNotKeepTheSessionAlive() {
        weak var releasedSession: SenseVoiceTranscriptionSession?
        do {
            let session = SenseVoiceTranscriptionSession(
                onTranscriptUpdate: { _ in }, onFinalTranscriptReady: { _ in }, onError: { _ in },
                transcribe: { _ in "words" })
            releasedSession = session
        }
        #expect(releasedSession == nil)
    }
}

/// What a session reported, from whichever thread it reported on.
private final class SenseVoiceHeardLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storedFinals: [String] = []
    private var storedPartials: [String] = []

    var finals: [String] { lock.withLock { storedFinals } }
    var partials: [String] { lock.withLock { storedPartials } }
    func final(_ text: String) { lock.withLock { storedFinals.append(text) } }
    func partial(_ text: String) { lock.withLock { storedPartials.append(text) } }

    func waitForPartial(_ words: String) async -> Bool {
        for _ in 0..<250 {
            if partials.contains(words) { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return false
    }

    /// Up to 15 s: a hosted runner stalls whole tests for ten seconds, and one second was not
    /// enough there (CI, 2026-11-21, twice in a row). It returns as soon as the final is in.
    func waitForFinal() async -> String? {
        for _ in 0..<750 {
            if let first = finals.first { return first }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return nil
    }
}
