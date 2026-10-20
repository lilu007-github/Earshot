import Foundation
import Testing
@testable import Earshot

/// How committed speech becomes paragraphs and speakers, on the session itself (it used to live in the store
/// and could only be tested by driving a whole recording).
struct SessionAppendTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let alice = SpeakerKey(run: 1, source: .system, slot: 0)
    private let bob = SpeakerKey(run: 1, source: .system, slot: 1)

    @Test func theSameSpeakerContinuesAParagraph() {
        var session = TranscriptSession()
        let first = session.append("Hello there.", language: .english, at: t0, from: alice)
        let second = session.append("How are you?", language: .english, at: t0.addingTimeInterval(3), from: alice)
        #expect(first == second)
        #expect(session.entries.map(\.text) == ["Hello there. How are you?"])
        // lastUpdate is when the newest piece began, not when it ended.
        #expect(session.entries[0].startedAt == t0 && session.entries[0].lastUpdate == t0.addingTimeInterval(3))
    }

    @Test func anotherSpeakerALongPauseOrAnotherLanguageStartsANewOne() {
        var session = TranscriptSession()
        session.append("Hi.", language: .english, at: t0, from: alice)
        session.append("Hello.", language: .english, at: t0.addingTimeInterval(1), from: bob)
        session.append("Yes.", language: .english, at: t0.addingTimeInterval(2 + TranscriptSession.paragraphGap), from: bob)
        session.append("是的。", language: .chinese, at: t0.addingTimeInterval(13), from: bob)
        session.append("对。", language: .chinese, at: t0.addingTimeInterval(14), from: bob)
        #expect(session.entries.map(\.text) == ["Hi.", "Hello.", "Yes.", "是的。对。"])
    }

    @Test func aLongParagraphIsSplit() {
        var session = TranscriptSession()
        let sentence = String(repeating: "word ", count: 30) + "end."
        var time = t0
        for _ in 0..<8 {
            session.append(sentence, language: .english, at: time, from: alice)
            time.addTimeInterval(2)
        }
        #expect(session.entries.count > 1)
        #expect(session.entries.allSatisfy { $0.text.count < TranscriptSession.maxParagraphCharacters + sentence.count + 1 })

        var long = TranscriptSession()
        long.append("One.", language: .english, at: t0, from: alice)
        for second in stride(from: 5.0, through: TranscriptSession.maxParagraphDuration + 5, by: 5) {
            long.append("More.", language: .english, at: t0.addingTimeInterval(second), from: alice)
        }
        #expect(long.entries.count == 2)
    }

    /// Numbers are handed out once per speaker and never twice, across runs and after a transcript is reopened
    /// (two people once shared a number and colour).
    @Test func everySpeakerGetsItsOwnNumberOnce() throws {
        var session = TranscriptSession()
        session.append("A.", language: .english, at: t0, from: alice)
        session.append("B.", language: .english, at: t0.addingTimeInterval(1), from: bob)
        session.append("A again.", language: .english, at: t0.addingTimeInterval(2), from: alice)
        let nextRun = SpeakerKey(run: 2, source: .system, slot: 0)
        session.append("New run.", language: .english, at: t0.addingTimeInterval(100), from: nextRun)
        #expect(session.speakers[alice]?.number == 1 && session.speakers[bob]?.number == 2)
        #expect(session.speakers[nextRun]?.number == 3)

        session.merge(bob, into: alice)   // frees number 2, which is not given out again
        var reopened = try SessionLibrary.decoder().decode(TranscriptSession.self, from: SessionLibrary.encoder().encode(session))
        let later = SpeakerKey(run: 3, source: .microphone, slot: 0)
        reopened.append("Later.", language: .english, at: t0.addingTimeInterval(200), from: later)
        #expect(reopened.speakers[later]?.number == 4)
    }

    /// The store's run is the transcript's latest run, so committed speech is keyed to the run it was said in,
    /// including in a transcript that already had runs.
    @Test @MainActor func piecesGoToTheTranscriptsLatestRun() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.removeSpeakerEcho = false
        store.session.runs = 3
        #expect(store.run == 3)
        store.handle(.committed([.init(speaker: 1, text: "Third run.", start: 0)]), from: .system)
        #expect(store.session.entries.last?.speaker == SpeakerKey(run: 3, source: .system, slot: 1))
    }

    /// The open transcript as it is now, in place of its saved copy, or first while it isn't saved yet.
    @Test @MainActor func allTranscriptsIncludeTheOpenOneAsItIsNow() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        var saved = TranscriptSession()
        saved.notes = "saved"
        store.library.save(saved)
        #expect(store.allSessions.first?.id == store.session.id)   // the new, empty one
        #expect(store.allSessions.count == 2)

        store.open(saved.id)
        store.session.notes = "changed"
        #expect(store.allSessions.count == 1)
        #expect(store.allSessions.first?.notes == "changed")
    }

    @Test func theUsersVoiceIsNamedAfterThem() {
        var session = TranscriptSession()
        let me = SpeakerKey(run: 1, source: .microphone, slot: 2)
        session.append("Hi.", language: .english, at: t0, from: me, me: (true, "Lu"))
        session.append("Hello.", language: .english, at: t0.addingTimeInterval(1), from: alice, me: (false, "Lu"))
        #expect(session.speakers[me]?.name == "Lu" && session.speakers[me]?.isMe == true)
        #expect(session.speakers[alice]?.name == nil && session.speakers[alice]?.isMe == nil)
    }

    /// A paragraph the user corrected still takes the speaker's next words, as before.
    @Test func newWordsJoinAnEditedParagraph() {
        var session = TranscriptSession()
        let id = session.append("Helo.", language: .english, at: t0, from: alice)
        session.entries[0].text = "Hello."
        #expect(session.append("Again.", language: .english, at: t0.addingTimeInterval(2), from: alice) == id)
        #expect(session.entries.map(\.text) == ["Hello. Again."])
    }
}
