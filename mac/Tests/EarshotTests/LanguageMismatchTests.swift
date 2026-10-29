import Foundation
import Testing
@testable import Earshot

/// A fixed language that isn't what is being spoken is pointed out after several sentences agree.
struct LanguageMismatchTests {
    @Test func threeSentencesInARowAreNeeded() {
        var mismatch = LanguageMismatch(required: 3)
        #expect(mismatch.note(heard: .english) == nil)
        #expect(mismatch.note(heard: .english) == nil)
        #expect(mismatch.note(heard: .english) == .english)
        #expect(mismatch.note(heard: .english) == nil, "said once")
    }

    @Test func agreementOrAnotherLanguageRestartsTheCount() {
        var mismatch = LanguageMismatch(required: 3)
        _ = mismatch.note(heard: .english)
        _ = mismatch.note(heard: .english)
        #expect(mismatch.note(heard: nil) == nil)
        #expect(mismatch.note(heard: .english) == nil)
        #expect(mismatch.note(heard: .japanese) == nil)
        #expect(mismatch.note(heard: .japanese) == nil)
        #expect(mismatch.note(heard: .japanese) == .japanese)
    }
}

/// The store keeps the mismatch for the status bar and drops it when the language setting changes.
@MainActor
struct LanguageMismatchStoreTests {
    private func makeStore() -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        return TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator())
    }

    private func piece(_ text: String, heard: TranscriptionLanguage?) -> SourcePipeline.Piece {
        SourcePipeline.Piece(speaker: 0, text: text, start: 0, language: .chinese, heard: heard)
    }

    @Test func theStatusBarSuggestsTheLanguageHeard() {
        let store = makeStore()
        store.languageChoice = .chinese
        store.status = .running
        for _ in 0..<2 { store.handle(.committed([piece("hello there", heard: .english)]), from: .system) }
        #expect(store.languageMismatch == nil)
        store.handle(.committed([piece("how are you", heard: .english)]), from: .system)
        #expect(store.languageMismatch == .english)
        #expect(StatusLine.make(StatusLine.State(store: store)) == .languageMismatch(heard: .english, fixed: .chinese))
        store.languageChoice = nil
        #expect(store.languageMismatch == nil)
        #expect(StatusLine.make(StatusLine.State(store: store)) == .listening(store.language, detected: true))
    }

    @Test func automaticNeverComplains() {
        let store = makeStore()
        store.languageChoice = nil
        for _ in 0..<4 { store.handle(.committed([piece("hello", heard: .english)]), from: .system) }
        #expect(store.languageMismatch == nil)
    }

    /// Chinese spoken into the microphone doesn't hide that the video on system audio is English.
    @Test func eachSourceIsJudgedOnItsOwn() {
        let store = makeStore()
        store.languageChoice = .chinese
        for _ in 0..<3 {
            store.handle(.committed([piece("hello there", heard: .english)]), from: .system)
            store.handle(.committed([piece("你好", heard: nil)]), from: .microphone)
        }
        #expect(store.mismatchBySource[.system] == .english)
        #expect(store.mismatchBySource[.microphone] == nil)
        #expect(store.languageMismatch == .english)
        // The video switches to Chinese: that source agrees again and the hint goes.
        store.handle(.committed([piece("大家好", heard: nil)]), from: .system)
        #expect(store.languageMismatch == nil)
    }
}

/// What SenseVoice reports as heard, compared with the fixed language rather than the reported one.
struct HeardLanguageTests {
    @Test func englishUnderAFixedChineseIsHeard() {
        #expect(SenseVoiceRecognizer.heard(fixed: .chinese, detected: .english) == .english)
        #expect(SenseVoiceRecognizer.heard(fixed: .korean, detected: .japanese) == .japanese)
    }

    @Test func agreementAutomaticAndMandarinCantoneseAreNotMismatches() {
        #expect(SenseVoiceRecognizer.heard(fixed: .chinese, detected: .chinese) == nil)
        #expect(SenseVoiceRecognizer.heard(fixed: nil, detected: .english) == nil)
        #expect(SenseVoiceRecognizer.heard(fixed: .chinese, detected: nil) == nil)
        #expect(SenseVoiceRecognizer.heard(fixed: .chinese, detected: .cantonese) == nil)
        #expect(SenseVoiceRecognizer.heard(fixed: .cantonese, detected: .chinese) == nil)
    }
}
