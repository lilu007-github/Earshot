import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import Earshot

/// Records what would have been said.
final class FakeSpeaker: Speaking, @unchecked Sendable {
    private let lock = NSLock()
    private var spoken: [(text: String, language: TranscriptionLanguage)] = []
    var said: [String] { lock.withLock { spoken.map(\.text) } }
    var languages: [TranscriptionLanguage] { lock.withLock { spoken.map(\.language) } }

    func speak(_ text: String, in language: TranscriptionLanguage) {
        lock.withLock { spoken.append((text, language)) }
    }
}

@MainActor
struct SpokenTranslationTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    private func makeStore(profile: Bool = false) throws -> (TranscriptStore, FakeSpeaker) {
        let voices = VoiceProfileStore(directory: directory.appending(path: "voice"))
        if profile { try voices.save(VoiceProfile(name: "我", samples: [0.1])) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(), voiceStore: voices)
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.speakTranslation = true
        store.spokenLanguage = .english
        let speaker = FakeSpeaker()
        store.speaker = speaker
        return (store, speaker)
    }

    private func settle(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func speaksTheMicrophoneTranslatedInOrder() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        store.handle(.committed([.init(speaker: 0, text: "我想改时间。", start: 0, language: .chinese),
                                 .init(speaker: 0, text: "星期三可以吗？", start: 1, language: .chinese)]), from: .microphone)
        try await settle { speaker.said.count == 2 }

        #expect(speaker.said == ["[zh→en] 我想改时间。", "[zh→en] 星期三可以吗？"])
        #expect(speaker.languages == [.english, .english])
        #expect(store.session.entries.first?.spokenTranslation == "[zh→en] 我想改时间。 [zh→en] 星期三可以吗？")
    }

    @Test func doesNotSpeakSystemAudioOrWordsAlreadyInTheSpokenLanguage() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        store.handle(.committed([.init(speaker: 0, text: "From Zoom.", start: 0, language: .chinese)]), from: .system)
        store.handle(.committed([.init(speaker: 0, text: "Already English.", start: 1, language: .english)]), from: .microphone)
        try await Task.sleep(for: .milliseconds(100))
        #expect(speaker.said.isEmpty)
    }

    @Test func withAVoiceProfileOnlyTheUserIsSpoken() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore(profile: true)
        store.microphoneMeSlot = 1
        store.handle(.committed([.init(speaker: 0, text: "旁边的人说的。", start: 0, language: .chinese)]), from: .microphone)
        store.handle(.committed([.init(speaker: 1, text: "我说的。", start: 1, language: .chinese)]), from: .microphone)
        try await settle { !speaker.said.isEmpty }
        try await Task.sleep(for: .milliseconds(50))
        #expect(speaker.said == ["[zh→en] 我说的。"])
    }

    @Test func doesNothingWhenOff() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        store.speakTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "我想改时间。", start: 0, language: .chinese)]), from: .microphone)
        try await Task.sleep(for: .milliseconds(100))
        #expect(speaker.said.isEmpty)
    }

    @Test func changingTheSpokenLanguageResetsTheVoice() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, _) = try makeStore()
        store.speechVoiceID = "some.voice"
        store.spokenLanguage = .japanese
        #expect(store.speechVoiceID == nil)
    }
}

struct SpeechOutputTests {
    private let speakers = AudioDevice(id: 1, uid: "Speakers", name: "MacBook Pro Speakers",
                                       transportType: kAudioDeviceTransportTypeBuiltIn)
    private let blackHole = AudioDevice(id: 2, uid: "BlackHole2ch_UID", name: "BlackHole 2ch",
                                        transportType: kAudioDeviceTransportTypeVirtual)
    private let teams = AudioDevice(id: 3, uid: "Teams", name: "Microsoft Teams Audio",
                                    transportType: kAudioDeviceTransportTypeVirtual)

    @Test func picksBlackHoleForMeetings() {
        #expect(AudioOutputDevices.choose(from: [speakers, teams, blackHole], preferredUID: nil) == blackHole)
        #expect(AudioOutputDevices.choose(from: [speakers, teams], preferredUID: nil) == teams)   // any virtual device
        #expect(AudioOutputDevices.choose(from: [speakers], preferredUID: nil) == nil)          // never the speakers
        #expect(AudioOutputDevices.choose(from: [speakers, blackHole], preferredUID: "Speakers") == speakers)
    }

    @Test func listsVoicesBestFirst() throws {
        let voices = SpeechOutput.voices(for: .english)
        try #require(!voices.isEmpty, "this Mac has no English voices")
        let allEnglish = voices.allSatisfy { $0.language.hasPrefix("en") }
        let bestFirst = zip(voices, voices.dropFirst()).allSatisfy { $0.quality.rawValue >= $1.quality.rawValue }
        #expect(allEnglish)
        #expect(bestFirst)
        #expect(SpeechOutput.voice(for: .english, preferred: "not.a.voice")?.language.hasPrefix("en") == true)
    }

    @Test func findsThisMacsOutputDevices() {
        let hasBuiltIn = AudioOutputDevices.all().contains(where: \.isBuiltIn)
        #expect(hasBuiltIn)
    }
}

/// Real speech synthesis; runs with the other integration tests.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct SpeechSynthesisIntegrationTests {
    @Test(.timeLimit(.minutes(1)))
    func synthesizesEnglishAudio() async {
        let buffers = await SpeechOutput.synthesize("I want to move next week's meeting to Wednesday afternoon.", in: .english)
        let seconds = buffers.reduce(0.0) { $0 + Double($1.frameLength) / $1.format.sampleRate }
        #expect(seconds > 1.5, "only \(seconds) s of audio")
    }
}

@MainActor
struct ReadAloudTests {
    @Test func usesTheLanguagesVoiceAtALearnerPace() {
        for language in TranscriptionLanguage.allCases {
            let utterance = ReadAloud.utterance("Hello", language: language)
            #expect(utterance.rate == ReadAloud.learnerRate)
            if let voice = utterance.voice {   // every Mac has at least one voice per language, but don't depend on it
                #expect(voice.language.hasPrefix(String(language.appleLocaleID.prefix(2))))
            }
        }
    }
}
