import Foundation
import Testing
@testable import Earshot

/// Reading the other side's words, translated, to the user.
@MainActor
struct ReadingAloudTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    private func makeStore(reading: Bool = true) -> (store: TranscriptStore, listener: FakeSpeaker, speaker: FakeSpeaker) {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(),
                                    voiceStore: VoiceProfileStore(directory: directory.appending(path: "voice")))
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.translationTarget = .chinese
        store.readOtherSideAloud = reading
        let (listener, speaker) = (FakeSpeaker(), FakeSpeaker())
        store.listener = listener
        store.speakTranslation = true
        store.spokenLanguage = .english
        store.speaker = speaker
        return (store, listener, speaker)
    }

    private func settle(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func isOffByDefault() {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(),
                                    voiceStore: VoiceProfileStore(directory: directory.appending(path: "voice")))
        #expect(!store.readOtherSideAloud)
    }

    @Test func readsTheOtherSideTranslatedInOrder() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, listener, _) = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "Thank you for calling.", start: 0, language: .english),
                                 .init(speaker: 0, text: "How can I help?", start: 1, language: .english)]), from: .system)
        try await settle { listener.said.count == 2 }
        #expect(listener.said == ["[en→zh] Thank you for calling.", "[en→zh] How can I help?"])
        #expect(listener.languages == [.chinese, .chinese])
    }

    @Test func readsNothingWhenOff() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, listener, _) = makeStore(reading: false)
        store.handle(.committed([.init(speaker: 0, text: "Hello.", start: 0, language: .english)]), from: .system)
        try await Task.sleep(for: .milliseconds(200))
        #expect(listener.said.isEmpty)
    }

    /// In the same room, or with the other side's speaker loud, their microphone sends the user's words back: that
    /// copy must not be read to the user as if the other side had said it, while what the other side really says
    /// still is (BACKLOG 11c).
    @Test func doesNotReadTheUsersOwnWordsSentBack() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, listener, _) = makeStore()
        store.removeSpeakerEcho = true
        store.systemAudioActive = true
        store.speakTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "Can you hear me now?", start: 10, language: .english)]), from: .microphone)
        store.handle(.committed([.init(speaker: 0, text: "Can you hear me now?", start: 10.4, language: .english)]), from: .system)
        store.handle(.committed([.init(speaker: 1, text: "Yes, I can.", start: 13, language: .english)]), from: .system)
        try await settle { !listener.said.isEmpty }
        try await Task.sleep(for: .milliseconds(200))
        #expect(listener.said == ["[en→zh] Yes, I can."])
    }

    /// A paragraph removed before its turn to be read (echo removal's `farEndCopy` taking out the system copy,
    /// or the user deleting it) isn't read.
    @Test func aParagraphRemovedBeforeItsTurnIsNotRead() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, listener, _) = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "Can you hear me now?", start: 10, language: .english)]), from: .system)
        store.session.entries.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        #expect(listener.said.isEmpty)
    }

    /// The microphone hearing the speakers starts at the same moment as system audio: the other side's words are
    /// still read, not taken for the user's.
    @Test func stillReadsTheOtherSideHeardByTheMicrophone() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, listener, _) = makeStore()
        store.removeSpeakerEcho = true
        store.systemAudioActive = true
        store.speakTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "Thank you for calling.", start: 5.02, language: .english)]), from: .microphone)
        store.handle(.committed([.init(speaker: 0, text: "Thank you for calling.", start: 5, language: .english)]), from: .system)
        try await settle { !listener.said.isEmpty }
        #expect(listener.said == ["[en→zh] Thank you for calling."])
    }

    /// The user understands their own language, and their own words are never read back to them.
    @Test func skipsTheUsersLanguageAndTheMicrophone() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, listener, _) = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "你好。", start: 0, language: .chinese)]), from: .system)
        store.handle(.committed([.init(speaker: 0, text: "I see.", start: 1, language: .english)]), from: .microphone)
        try await Task.sleep(for: .milliseconds(200))
        #expect(listener.said.isEmpty)
    }

    /// Without headphones the microphone hears what was read to the user; that must not go back to the other side.
    @Test func doesNotSendWhatWasReadAloudBackToTheOtherSide() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, listener, speaker) = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "Who am I speaking with?", start: 0, language: .english)]), from: .system)
        try await settle { !listener.said.isEmpty }
        let heard = try #require(listener.said.first)
        #expect(store.isReadAloudEcho(heard))
        #expect(!store.isReadAloudEcho("我的名字是李路。"))

        store.handle(.committed([.init(speaker: 0, text: heard, start: 3, language: .chinese)]), from: .microphone)
        store.handle(.committed([.init(speaker: 0, text: "我的名字是李路。", start: 20, language: .chinese)]), from: .microphone)
        try await settle { !speaker.said.isEmpty }
        #expect(speaker.said == ["[zh→en] 我的名字是李路。"])
    }

    /// With sentences queued, one may start playing long after it was queued; the echo window counts from when it
    /// finished playing, so what the microphone hears then is still recognised as the echo.
    @Test func theEchoWindowCountsFromTheEndOfPlayback() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, listener, _) = makeStore()
        listener.holdsPlayback = true
        store.handle(.committed([.init(speaker: 0, text: "Who am I speaking with?", start: 0, language: .english)]), from: .system)
        try await settle { !listener.said.isEmpty }
        let heard = try #require(listener.said.first)

        // Queued 20 s ago and only now played: measured from queueing, the window would have closed.
        store.readAloudRecently.items = store.readAloudRecently.items.map { ($0.text, $0.time.addingTimeInterval(-20)) }
        #expect(!store.isReadAloudEcho(heard))
        listener.finishPlaying()
        try await settle { store.isReadAloudEcho(heard) }
        #expect(store.isReadAloudEcho(heard))
    }
}
