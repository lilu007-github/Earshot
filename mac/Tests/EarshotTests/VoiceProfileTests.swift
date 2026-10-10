import AVFoundation
import Foundation
import Testing
@testable import Earshot

struct VoiceProfileTests {
    private func tone(seconds: Double, amplitude: Float = 0.2) -> [Float] {
        (0..<Int(seconds * VoiceProfile.sampleRate)).map { amplitude * sin(Float($0) * 0.1) }
    }

    @Test func measuresSpeech() {
        let silence = [Float](repeating: 0, count: Int(3 * VoiceProfile.sampleRate))
        #expect(VoiceProfile.speechSeconds(in: silence) == 0)
        #expect(abs(VoiceProfile.speechSeconds(in: tone(seconds: 5) + silence) - 5) < 0.11)
        #expect(VoiceProfile.speechSeconds(in: []) == 0)
    }

    @Test func needsEnoughSpeech() {
        #expect(!VoiceProfile.hasEnoughSpeech(tone(seconds: 2)))
        #expect(VoiceProfile.hasEnoughSpeech(tone(seconds: 6)))
        #expect(!VoiceProfile.hasEnoughSpeech(tone(seconds: 10, amplitude: 0.001)))   // too quiet
    }

    @Test func savesLoadsAndDeletes() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = VoiceProfileStore(directory: directory)
        #expect(store.load() == nil)

        let profile = VoiceProfile(name: "Lu", samples: tone(seconds: 1))
        try store.save(profile)
        #expect(store.load() == profile)

        store.delete()
        #expect(store.load() == nil)
    }
}

@MainActor
struct RecognizeMeTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    private func makeStore(withProfile: Bool) throws -> TranscriptStore {
        let voices = VoiceProfileStore(directory: directory.appending(path: "voice"))
        if withProfile { try voices.save(VoiceProfile(name: "我", samples: [0.1, 0.2])) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(), voiceStore: voices)
        store.showTranslation = false
        store.removeSpeakerEcho = false
        return store
    }

    @Test func labelsTheEnrolledMicrophoneSpeakerAsMe() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try makeStore(withProfile: true)
        store.microphoneMeSlot = 1
        store.handle(.committed([.init(speaker: 1, text: "Hi.", start: 0)]), from: .microphone)
        store.handle(.committed([.init(speaker: 0, text: "Hello.", start: 1)]), from: .microphone)
        store.handle(.committed([.init(speaker: 1, text: "From Zoom.", start: 2)]), from: .system)

        let names = store.session.entries.map { store.session.speaker(for: $0.speaker) }
        #expect(names.map(\.displayName) == ["我", "Speaker 2", "Speaker 3"])
        #expect(names.map { $0.isMe == true } == [true, false, false])
    }

    @Test func noProfileMeansNoMe() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try makeStore(withProfile: false)
        store.microphoneMeSlot = 0
        store.handle(.committed([.init(speaker: 0, text: "Hi.", start: 0)]), from: .microphone)
        #expect(store.session.speaker(for: store.session.entries[0].speaker).displayName == "Speaker 1")
    }

    @Test func renamesAndForgetsTheProfile() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try makeStore(withProfile: true)
        try store.renameVoiceProfile(to: "  Lu ")
        #expect(store.voiceProfile?.name == "Lu")
        try store.renameVoiceProfile(to: "")
        #expect(store.voiceProfile?.name == "我")
        store.forgetVoiceProfile()
        #expect(store.voiceProfile == nil)
        #expect(VoiceProfileStore(directory: directory.appending(path: "voice")).load() == nil)
    }
}

@MainActor
struct ThisIsMeTests {
    /// "This Is Me" makes one speaker the user and takes the mark off whoever had it.
    @Test func marksOneSpeakerAsTheUser() {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: FileManager.default.temporaryDirectory
                                        .appending(path: "EarshotTests-\(UUID().uuidString)")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        let (a, b) = (SpeakerKey(run: 1, source: .microphone, slot: 0), SpeakerKey(run: 1, source: .system, slot: 0))
        store.session.speakers = [a: Speaker(number: 1), b: Speaker(number: 2)]
        store.markAsMe(a)
        #expect(store.session.speakers[a]?.isMe == true && store.session.speakers[b]?.isMe == nil)
        store.markAsMe(b)
        #expect(store.session.speakers[a]?.isMe == nil && store.session.speakers[b]?.isMe == true)
    }
}
