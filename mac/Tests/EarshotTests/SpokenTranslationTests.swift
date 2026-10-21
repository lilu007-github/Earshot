import AVFoundation
import CoreAudio
import FluidAudio
import Foundation
import Testing
@testable import Earshot

/// Records what would have been said. Playback finishes at once unless `holdsPlayback`, when it finishes only
/// on `finishPlaying()`, like a real output with sentences queued.
final class FakeSpeaker: Speaking, @unchecked Sendable {
    private let lock = NSLock()
    private var spoken: [(text: String, language: TranscriptionLanguage)] = []
    private var pending: [@Sendable () -> Void] = []
    var holdsPlayback = false
    var said: [String] { lock.withLock { spoken.map(\.text) } }
    var languages: [TranscriptionLanguage] { lock.withLock { spoken.map(\.language) } }

    func speak(_ text: String, in language: TranscriptionLanguage) {
        speak(text, in: language) {}
    }

    func speak(_ text: String, in language: TranscriptionLanguage, played: @escaping @Sendable () -> Void) {
        let held: Bool = lock.withLock {
            spoken.append((text, language))
            if holdsPlayback { pending.append(played) }
            return holdsPlayback
        }
        if !held { played() }
    }

    private(set) var isStopped = false
    var useSystemVoice = false
    var naturalVoice = NaturalVoice.female
    var originalVolume: Float = 0
    private(set) var prepared: [TranscriptionLanguage] = []

    func stop() {
        isStopped = true
    }

    func naturalVoiceIsReady(for language: TranscriptionLanguage) -> Bool {
        prepared.contains(language)
    }

    func prepareNaturalVoice(for language: TranscriptionLanguage) {
        prepared.append(language)
    }

    func finishPlaying() {
        let callbacks: [@Sendable () -> Void] = lock.withLock { defer { pending.removeAll() }; return pending }
        callbacks.forEach { $0() }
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
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }

    private func settle(_ condition: () async -> Bool) async throws {
        for _ in 0..<300 where !(await condition()) { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func speaksAWholeUtteranceOnceTheUserPauses() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        store.handle(.committed([.init(speaker: 0, text: "我想改时间。", start: 0, language: .chinese),
                                 .init(speaker: 0, text: "星期三可以吗？", start: 1, language: .chinese)]), from: .microphone)
        try await settle { !speaker.said.isEmpty }

        // One sentence, translated together, rather than one fragment per breath.
        #expect(speaker.said == ["[zh→en] 我想改时间。星期三可以吗？"])
        #expect(speaker.languages == [.english])
        #expect(store.session.entries.first?.spokenTranslation == "[zh→en] 我想改时间。星期三可以吗？")
    }

    /// Without headphones on their side, the other side's speaker plays the translation into the user's room; the
    /// microphone hearing it must not become a speaker in the transcript, nor be said to the other side again.
    @Test func ignoresTheMicrophoneHearingOurOwnTranslation() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        store.handle(.committed([.init(speaker: 0, text: "我叫李璐。", start: 0, language: .chinese)]), from: .microphone)
        try await settle { !speaker.said.isEmpty }
        let said = try #require(speaker.said.first)

        // Heard back a little later, misheard, with a filler in front.
        store.handle(.committed([.init(speaker: 1, text: "Hmm? " + said.replacingOccurrences(of: "→", with: " "), start: 4,
                                       language: .english)]), from: .microphone)
        store.previews[.microphone] = said
        #expect(store.visiblePreviews[.microphone] == nil)
        store.previews[.microphone] = nil
        store.handle(.committed([.init(speaker: 0, text: "延迟还是挺大的。", start: 20, language: .chinese)]), from: .microphone)
        try await settle { speaker.said.count > 1 }
        try await Task.sleep(for: .milliseconds(300))

        #expect(speaker.said == [said, "[zh→en] 延迟还是挺大的。"])
        #expect(store.session.entries.map(\.text) == ["我叫李璐。", "延迟还是挺大的。"])
        #expect(store.session.speakers.count == 1)
    }

    /// The echo window counts from the end of playback, and once it closes the same words count as speech again.
    @Test func ourOwnTranslationIsAnEchoOnlyForAWhileAfterItPlays() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        speaker.holdsPlayback = true
        store.sayIntroduction()
        let said = try #require(speaker.said.first)
        store.spokenRecently.items = store.spokenRecently.items.map { ($0.text, $0.time.addingTimeInterval(-20)) }
        #expect(!store.isSpokenEcho(said))
        speaker.finishPlaying()
        try await settle { store.isSpokenEcho(said) }
        #expect(store.isSpokenEcho(said))
        #expect(!store.isSpokenEcho("我的名字是李路。"))
    }

    /// Turning Speak to Meeting off mid-recording stops it at once; while not recording, the switch only saves.
    @Test func turningItOffWhileRecordingStopsSpeaking() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, _) = try makeStore()
        store.speakTranslation = false
        store.speakTranslation = true
        #expect(store.speaker != nil)   // not recording: nothing started or stopped
        store.status = .running
        store.speakTranslation = false
        #expect(store.speaker == nil)
        #expect(store.passThroughSlot.current == nil)
    }

    /// Turned off while the utterance is still being translated: when the translation arrives, it is not said.
    @Test func aSentenceStillBeingTranslatedIsNotSaidAfterTurningItOff() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = GatedTranslator()
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), speechTranslator: gate, summarizer: FakeSummarizer(),
                                    voiceStore: VoiceProfileStore(directory: directory.appending(path: "voice")))
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.speakTranslation = true
        store.spokenLanguage = .english
        let speaker = FakeSpeaker()
        store.speaker = speaker
        store.status = .running

        store.handle(.committed([.init(speaker: 0, text: "我想改时间。", start: 0, language: .chinese)]), from: .microphone)
        try await settle { store.speakingQueue.hasQueued }   // the utterance is complete and waiting for its translation
        #expect(await !gate.calls.isEmpty)

        store.speakTranslation = false
        #expect(store.speaker == nil)
        await gate.releaseAll()
        try await Task.sleep(for: .milliseconds(100))
        #expect(speaker.said.isEmpty)
    }

    /// The introduction is said in the language the other side hears, straight away, and only while speaking.
    @Test func saysTheIntroductionInTheOtherSidesLanguage() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        store.spokenLanguage = .japanese
        store.sayIntroduction()
        #expect(speaker.said == [TranscriptStore.introduction(in: .japanese, recording: false)])
        #expect(speaker.languages == [.japanese])

        store.speaker = nil
        store.sayIntroduction()
        #expect(speaker.said.count == 1)
    }

    @Test func theIntroductionSaysAPersonIsUsingATranslator() {
        #expect(TranscriptStore.introduction(in: .english, recording: false).contains("real person using a live translator"))
        #expect(TranscriptStore.introduction(in: .chinese, recording: false).contains("实时翻译"))
        #expect(TranscriptStore.introduction(in: .japanese, recording: false).contains("翻訳"))
    }

    /// All-party-consent places (Washington, California) require everyone to know: the introduction says the call
    /// is transcribed, and recorded when audio is saved.
    @Test(arguments: [TranscriptionLanguage.english, .chinese, .japanese])
    func theIntroductionDisclosesTranscriptionAndRecording(_ language: TranscriptionLanguage) {
        let transcribed = TranscriptStore.introduction(in: language, recording: false)
        let recorded = TranscriptStore.introduction(in: language, recording: true)
        let (transcribedWord, recordedWord) = switch language {
        case .chinese: ("转写", "录音")
        case .japanese: ("文字に起こ", "録音")
        default: ("transcribed", "recorded")
        }
        #expect(transcribed.contains(transcribedWord) && !transcribed.contains(recordedWord))
        #expect(recorded.contains(transcribedWord) && recorded.contains(recordedWord))
    }

    @Test func theIntroductionSaysRecordedWhileAudioIsSaved() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        store.isSavingAudio = true
        store.sayIntroduction()
        #expect(speaker.said == [TranscriptStore.introduction(in: .english, recording: true)])
    }

    /// Calls (Speak to Meeting on) can keep only their text; other recordings still save audio.
    @Test func callsCanKeepOnlyText() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, _) = try makeStore()
        store.saveAudio = true
        #expect(store.saveAudioWhenSpeaking)
        #expect(store.savesAudioThisRun)
        store.saveAudioWhenSpeaking = false
        #expect(!store.savesAudioThisRun)
        store.speakTranslation = false
        #expect(store.savesAudioThisRun)
        store.saveAudio = false
        #expect(!store.savesAudioThisRun)
    }

    /// Speak to Meeting translates on its own sessions, so a busy transcript translation doesn't hold it up.
    @Test func speechIsNotQueuedBehindTranscriptTranslation() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: SlowTranslator(), speechTranslator: FakeTranslator(), summarizer: FakeSummarizer(),
                                    voiceStore: VoiceProfileStore(directory: directory.appending(path: "voice")))
        store.showTranslation = true
        store.removeSpeakerEcho = false
        store.speakTranslation = true
        store.spokenLanguage = .english
        let speaker = FakeSpeaker()
        store.speaker = speaker
        store.handle(.committed([.init(speaker: 0, text: "我想改时间。", start: 0, language: .chinese)]), from: .microphone)
        try await settle { !speaker.said.isEmpty }
        #expect(speaker.said == ["[zh→en] 我想改时间。"])
    }

    /// Translation starts as soon as a sentence arrives, during the wait to be sure the user has finished, and that
    /// translation is the one spoken; a sentence that follows in time starts a new one for the whole utterance.
    @Test func translatesWhileWaitingForTheUserToFinish() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let translator = RecordingTranslator()
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), speechTranslator: translator, summarizer: FakeSummarizer(),
                                    voiceStore: VoiceProfileStore(directory: directory.appending(path: "voice")))
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.speakTranslation = true
        store.spokenLanguage = .english
        let speaker = FakeSpeaker()
        store.speaker = speaker

        store.handle(.committed([.init(speaker: 0, text: "我想改时间，", start: 0, language: .chinese)]), from: .microphone)
        store.handle(.preview("星期三"), from: .microphone)   // still talking
        try await settle { !(await translator.requests).isEmpty }
        #expect(speaker.said.isEmpty)                         // waiting, but already translating
        store.handle(.preview(""), from: .microphone)
        store.handle(.committed([.init(speaker: 0, text: "星期三可以吗？", start: 1, language: .chinese)]), from: .microphone)
        try await settle { !speaker.said.isEmpty }
        #expect(speaker.said == ["[zh→en] 我想改时间，星期三可以吗？"])
        #expect(await translator.requests == ["我想改时间，", "我想改时间，星期三可以吗？"])   // not translated again
    }

    @Test func aRealTranslatorIsNotSharedWithSpeech() {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    summarizer: FakeSummarizer())
        let transcript = store.translator as? AppleTranslator, speech = store.speechTranslator as? AppleTranslator
        #expect(transcript != nil && speech != nil && transcript !== speech)
    }

    @Test func waitsWhileTheUserIsStillTalking() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        store.handle(.committed([.init(speaker: 0, text: "我想改时间，", start: 0, language: .chinese)]), from: .microphone)
        store.handle(.preview("星期三"), from: .microphone)   // still speaking
        try await Task.sleep(for: .milliseconds(1_200))
        #expect(speaker.said.isEmpty)

        store.handle(.preview(""), from: .microphone)
        store.handle(.committed([.init(speaker: 0, text: "星期三可以吗？", start: 2, language: .chinese)]), from: .microphone)
        try await settle { !speaker.said.isEmpty }
        #expect(speaker.said == ["[zh→en] 我想改时间，星期三可以吗？"])
    }

    @Test func doesNotSpeakSystemAudio() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        store.handle(.committed([.init(speaker: 0, text: "From Zoom.", start: 0, language: .chinese)]), from: .system)
        try await Task.sleep(for: .milliseconds(100))
        #expect(speaker.said.isEmpty)
    }

    /// Speaking the other side's language with Polish off used to send nothing at all: on an English call to a
    /// clinic, the receptionist heard silence. Now the user's own voice goes through; the sentence that showed it
    /// is said once, since it was spoken before the voice went through. Back in Chinese, translation takes over.
    @Test func speakingTheirLanguagePassesTheUsersOwnVoice() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        #expect(store.originalVoiceLevel == 0)
        store.handle(.committed([.init(speaker: 0, text: "My date of birth is May 29.", start: 0, language: .english)]),
                     from: .microphone)
        #expect(store.passingOwnVoice)
        #expect(store.originalVoiceLevel == TranscriptStore.ownVoiceVolume)
        try await settle { !speaker.said.isEmpty }
        #expect(speaker.said == ["My date of birth is May 29."])

        // Heard live from now on: not said again.
        store.handle(.committed([.init(speaker: 0, text: "Can you hear me now?", start: 5, language: .english)]),
                     from: .microphone)
        try await Task.sleep(for: .milliseconds(100))
        #expect(speaker.said.count == 1)

        store.handle(.committed([.init(speaker: 0, text: "我想改时间。", start: 20, language: .chinese)]), from: .microphone)
        #expect(!store.passingOwnVoice)
        #expect(store.originalVoiceLevel == 0)
        try await settle { speaker.said.count > 1 }
        #expect(speaker.said.last == "[zh→en] 我想改时间。")
    }

    @Test func ownVoiceFollowsTheSettings() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (store, speaker) = try makeStore()
        // Also Send My Own Voice already let the first sentence through: it isn't repeated.
        store.sendOriginalVoice = true
        #expect(store.originalVoiceLevel == TranscriptStore.originalVoiceVolume)
        store.handle(.committed([.init(speaker: 0, text: "Hello there.", start: 0, language: .english)]), from: .microphone)
        #expect(store.passingOwnVoice)
        #expect(speaker.said.isEmpty)
        // Polishing means the other side hears the corrected words instead.
        store.polishSpeech = true
        #expect(!store.passingOwnVoice)
        #expect(store.originalVoiceLevel == TranscriptStore.originalVoiceVolume)
        // Recognizing only the language they hear, the voice goes through from the start.
        store.polishSpeech = false
        store.languageChoice = .english
        #expect(store.speaksSpokenLanguageOnly)
        store.languageChoice = .chinese
        #expect(!store.speaksSpokenLanguageOnly)
    }

    /// Choosing a fixed language mid-call turns the voice on or off at once, rather than letting one sentence of
    /// the other language through at full volume before its translation.
    @Test func choosingAFixedLanguageDecidesAtOnce() throws {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        defer { try? FileManager.default.removeItem(at: directory) }
        store.spokenLanguage = .english
        store.speaker = FakeSpeaker()
        store.languageChoice = .english
        #expect(store.passingOwnVoice)
        store.languageChoice = .chinese
        #expect(!store.passingOwnVoice)
        store.languageChoice = .english
        store.languageChoice = nil   // Automatic: left as it is until the next sentence
        #expect(store.passingOwnVoice)
    }

    /// Settings changed mid-call and stopping reach the voice through `Speaking`, so a fake sees what the real
    /// output would: there used to be a second, concrete variable for these that tests never set.
    @Test func voiceSettingsAndStoppingReachTheSpeaker() throws {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        defer { try? FileManager.default.removeItem(at: directory) }
        store.spokenLanguage = .english
        store.useSystemVoice = true
        let speaker = FakeSpeaker()
        store.speaker = speaker
        store.useSystemVoice = false
        #expect(!speaker.useSystemVoice)
        store.naturalVoice = .male
        #expect(speaker.naturalVoice == .male)
        #expect(store.naturalVoiceReady)   // the fake prepared it
        store.sendOriginalVoice = true
        #expect(speaker.originalVolume == TranscriptStore.originalVoiceVolume)

        let listener = FakeSpeaker()
        store.listener = listener
        store.stopSpeechOutput()
        store.stopReadingAloud()
        #expect(speaker.isStopped && listener.isStopped)
        #expect(store.speaker == nil && store.listener == nil)
    }

    /// Without headphones the microphone also hears the other side and Earshot reading aloud. Only the speaker
    /// whose words are waiting (or the recognized user) still talking holds the utterance back.
    @Test func waitsOnlyForTheSpeakerWhoseWordsAreWaiting() {
        var utterance = UtteranceCollector()
        let id = UUID()
        _ = utterance.add("我想改时间。", language: .chinese, entryID: id, speaker: 2, at: .now)
        _ = utterance.add("星期三可以吗？", language: .chinese, entryID: id, speaker: 2, at: .now)
        #expect(utterance.speakers == [2])
        #expect(TranscriptStore.speakersToWaitFor(utterance: utterance.speakers, me: nil) == [2])
        #expect(TranscriptStore.speakersToWaitFor(utterance: utterance.speakers, me: 0) == [0])
        // A new utterance starts with nobody.
        _ = utterance.take()
        #expect(utterance.speakers.isEmpty)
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

    /// A system voice chosen by identifier in an earlier version means "the system voice" now.
    @Test func anOldSystemVoiceChoiceStillMeansTheSystemVoice() {
        let defaults = MemoryDefaults()
        defaults.set("com.apple.voice.compact.en-US.Samantha", forKey: "speechVoiceID")
        let store = TranscriptStore(defaults: defaults, library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        #expect(store.spokenVoice == .system)
        #expect(defaults.string(forKey: "speechVoiceID") == nil)
    }
}

struct UtteranceCollectorTests {
    private let start = Date(timeIntervalSince1970: 0)
    private let entry = UUID()

    @Test func joinsPiecesAndWaitsForAPause() {
        var collector = UtteranceCollector()
        _ = collector.add("I want to", language: .english, entryID: entry, at: start)
        _ = collector.add("move it.", language: .english, entryID: UUID(), at: start.addingTimeInterval(0.5))
        #expect(collector.text == "I want to move it.")
        #expect(!collector.isReady(at: start.addingTimeInterval(0.5 + UtteranceCollector.pause - 0.1), stillSpeaking: false))
        #expect(!collector.isReady(at: start.addingTimeInterval(5), stillSpeaking: true))     // live text: still talking
        #expect(collector.isReady(at: start.addingTimeInterval(0.51 + UtteranceCollector.pause), stillSpeaking: false))
        let taken = collector.take()
        #expect(taken?.text == "I want to move it." && taken?.entryID == entry)
        #expect(collector.isEmpty)
    }

    @Test func aLongUtteranceGoesWithoutWaiting() {
        var collector = UtteranceCollector()
        _ = collector.add(String(repeating: "很长的一句话", count: 30), language: .chinese, entryID: entry, at: start)
        #expect(collector.isReady(at: start, stillSpeaking: true))
    }

    @Test func aChangeOfLanguageSpeaksWhatCameBefore() {
        var collector = UtteranceCollector()
        _ = collector.add("我想改时间。", language: .chinese, entryID: entry, at: start)
        let earlier = collector.add("もしもし。", language: .japanese, entryID: UUID(), at: start)
        #expect(earlier?.text == "我想改时间。" && earlier?.language == .chinese)
        #expect(collector.text == "もしもし。" && collector.language == .japanese)
    }

    /// What `take()` hands back must stay valid after the collector moves on. Written with `defer`, an optimized
    /// build released the text while returning it, and the caller translated freed memory (LESSONS #33). Long
    /// texts so the strings live on the heap; run optimized with the address sanitizer to see it.
    @Test func takenTextOutlivesTheCollector() {
        var collector = UtteranceCollector()
        let first = String(repeating: "我想把会议改到星期三下午。", count: 4)
        _ = collector.add(first, language: .chinese, entryID: entry, at: start)
        let earlier = collector.add(String(repeating: "もしもし、聞こえますか。", count: 4), language: .japanese, entryID: UUID(), at: start)
        for i in 0..<50 { _ = collector.add("追加の文\(i)、ここに少し長いテキスト。", language: .japanese, entryID: UUID(), at: start) }
        let taken = collector.take()
        _ = collector.add(String(repeating: "Something else entirely. ", count: 8), language: .english, entryID: UUID(), at: start)
        #expect(earlier?.text == first)
        #expect(taken?.text.hasPrefix("もしもし、聞こえますか。") == true)
    }
}

struct SpeechAudioTests {
    @Test func resamplesInOnePassAndFadesTheEnds() {
        let tone = (0..<24_000).map { _ in Float(0.5) }   // one second at 24 kHz
        let prepared = SpeechAudio.prepared(tone, from: 24_000, to: 48_000)
        #expect(abs(prepared.count - 48_000) < 600)
        #expect(prepared.first == 0 && abs(prepared.last ?? 1) < 0.01)   // no click at either end
        #expect(abs(prepared[prepared.count / 2] - 0.5) < 0.01)
    }

    @Test func leavesTheRateAloneWhenItAlreadyMatches() {
        let prepared = SpeechAudio.prepared([Float](repeating: 0.3, count: 4_800), from: 48_000, to: 48_000)
        #expect(prepared.count == 4_800)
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

/// Choosing a woman's or a man's natural voice.
@MainActor
struct NaturalVoiceTests {
    @Test func eachVoiceIsAPackKokoroHas() {
        for variant in [KokoroAneVariant.english, .mandarin, .japanese] {
            for voice in NaturalVoice.allCases {
                #expect(variant.knownVoices.contains(voice.kokoroName(for: variant)), "\(voice) \(variant)")
            }
            #expect(NaturalVoice.female.kokoroName(for: variant) == variant.defaultVoice)
            #expect(NaturalVoice.male.kokoroName(for: variant) != variant.defaultVoice)
        }
    }

    @Test func thePickerSwitchesBetweenNaturalAndSystemVoicesAndRemembers() {
        let defaults = MemoryDefaults()
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let make = { TranscriptStore(defaults: defaults, library: SessionLibrary(directory: directory),
                                     translator: FakeTranslator(), summarizer: FakeSummarizer()) }
        let store = make()
        #expect(store.spokenVoice == .natural(.female))

        store.spokenVoice = .natural(.male)
        #expect(store.naturalVoice == .male && !store.useSystemVoice)
        #expect(make().spokenVoice == .natural(.male))

        store.spokenVoice = .system
        #expect(store.spokenVoice == .system && make().spokenVoice == .system)
        store.spokenVoice = .natural(.male)
        #expect(!store.useSystemVoice && store.naturalVoice == .male)
    }

    /// The picker can tell whether the natural voice is on disk; a language Kokoro doesn't speak is never "ready".
    @Test func knowsWhetherTheNaturalVoiceIsDownloaded() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = directory.appending(path: "kokoro")
        #expect(!Storage.hasKokoro(in: folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("model".utf8).write(to: folder.appending(path: "weights.bin"))
        #expect(Storage.hasKokoro(in: folder))
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.spokenLanguage = .korean   // Kokoro has no Korean: never "ready"
        #expect(!store.naturalVoiceReady)
    }
}

/// The male voices really sound like men: Kokoro renders them at a man's pitch.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct NaturalVoiceIntegrationTests {
    /// Median pitch of the voiced 40 ms frames, by autocorrelation between 70 and 400 Hz.
    static func pitch(_ samples: [Float], rate: Double) -> Double {
        let size = Int(rate * 0.04)
        var pitches: [Double] = []
        for start in stride(from: 0, to: samples.count - size, by: size) {
            let frame = Array(samples[start..<start + size])
            guard frame.reduce(0, { $0 + $1 * $1 }) / Float(size) > 1e-3 else { continue }
            var best = 0, bestValue: Float = 0
            for lag in Int(rate / 400)...Int(rate / 70) {
                var value: Float = 0
                for k in 0..<(size - lag) { value += frame[k] * frame[k + lag] }
                if value > bestValue { (best, bestValue) = (lag, value) }
            }
            if best > 0 { pitches.append(rate / Double(best)) }
        }
        return pitches.sorted()[pitches.count / 2]
    }

    @Test(.timeLimit(.minutes(5)), arguments: [
        (TranscriptionLanguage.english, "Let's move the meeting to Wednesday afternoon."),
        (.chinese, "我们把会议改到星期三下午吧。"),
        (.japanese, "会議を水曜日の午後に変更しましょう。"),
    ])
    func maleVoicesAreLowerThanFemaleOnes(language: TranscriptionLanguage, text: String) async throws {
        let female = try await KokoroSynthesizer.shared.render(text, in: language, voice: .female)
        let male = try await KokoroSynthesizer.shared.render(text, in: language, voice: .male)
        let (high, low) = (Self.pitch(female.samples, rate: female.sampleRate), Self.pitch(male.samples, rate: male.sampleRate))
        #expect(low < 160, "male \(low) Hz")
        #expect(high > 180, "female \(high) Hz")
    }

    /// Renders of one language asked for at the same time (the meeting output and the read-aloud output, or a
    /// voice switch mid-sentence) share one model and take turns, rather than loading it twice or interleaving.
    @Test(.timeLimit(.minutes(5)))
    func concurrentRendersOfOneLanguageTakeTurns() async throws {
        let lengths = try await withThrowingTaskGroup(of: Int.self) { group in
            for text in ["One.", "Two.", "Three.", "Four."] {
                group.addTask { try await KokoroSynthesizer.shared.render(text, in: .english, voice: .female).samples.count }
            }
            return try await group.reduce(into: [Int]()) { $0.append($1) }
        }
        #expect(lengths.count == 4 && lengths.allSatisfy { $0 > 1000 }, "\(lengths)")
    }
}

/// Takes a minute per request, like a translation queue that is backed up.
actor SlowTranslator: Translating {
    func translate(_ text: String, from source: TranscriptionLanguage, to target: TranscriptionLanguage) async throws -> String {
        try await Task.sleep(for: .seconds(60))
        return text
    }
}

/// Translates like `FakeTranslator` and remembers what it was asked.
actor RecordingTranslator: Translating {
    private(set) var requests: [String] = []

    func translate(_ text: String, from source: TranscriptionLanguage, to target: TranscriptionLanguage) async throws -> String {
        requests.append(text)
        return try await FakeTranslator().translate(text, from: source, to: target)
    }
}

/// Diarization tells whether someone is still talking after the last committed sentence.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct StillSpeakingIntegrationTests {
    @Test(.timeLimit(.minutes(3)))
    func speechThenSilence() async throws {
        let url = try #require(Bundle.module.url(forResource: "conversation", withExtension: "wav", subdirectory: "Fixtures"))
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let speech = try #require(PCMConverter.float16kMono().samples(from: buffer))
        let audio = speech + [Float](repeating: 0, count: 16_000 * 4)
        let tracker = SpeakerTracker(models: try await ModelLibrary.shared.sortformerModels())
        for start in stride(from: 0, to: audio.count, by: 1_600) {
            tracker.append(Array(audio[start..<min(start + 1_600, audio.count)]))
        }
        tracker.finish()
        let speechSeconds = Double(speech.count) / 16_000
        #expect(tracker.hasSpeech(after: 1))
        #expect(!tracker.hasSpeech(after: speechSeconds + 1))
    }
}

/// Waiting for a task with a time limit, used where a callback or stream may never end.
struct WaitTests {
    @Test func reportsATaskThatFinishesInTime() async {
        let task = Task<Void, Never> { try? await Task.sleep(for: .milliseconds(20)) }
        // Generous: it returns as soon as the task ends, and model loading in the integration run can hold the
        // task's 20 ms sleep up for seconds.
        #expect(await wait(for: task, atMost: 30))
    }

    @Test func givesUpOnATaskThatNeverEnds() async {
        let task = Task<Void, Never> { try? await Task.sleep(for: .seconds(60)) }
        let start = Date.now
        #expect(!(await wait(for: task, atMost: 0.2)))
        #expect(Date.now.timeIntervalSince(start) < 2 * TestLoad.factor)
        task.cancel()
    }
}

/// Stopping the live transcription never hangs, even with no audio at all (LESSONS #38).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct LiveTranscriberStopTests {
    @Test(.timeLimit(.minutes(1)))
    func stopsPromptlyWithoutAnyAudio() async throws {
        let locale = try await LiveTranscriber.prepare(localeID: "en-US")
        let transcriber = LiveTranscriber()
        try await transcriber.start(locale: locale) { _, _ in }
        try await Task.sleep(for: .seconds(1))
        let start = Date.now
        await transcriber.stop()
        #expect(Date.now.timeIntervalSince(start) < LiveTranscriber.finishTimeout + 2)
    }
}

struct SpokenTextLanguageTests {
    @Test func tellsTheLanguageOfWhatWasSaid() {
        #expect(ReadAloud.language(of: "Oh, Li Le is back. Can you hear me?") == .english)
        #expect(ReadAloud.language(of: "我想把会议改到星期三下午。") == .chinese)
        #expect(ReadAloud.language(of: "会議を水曜日に変更したいです。") == .japanese)
        #expect(ReadAloud.language(of: "회의를 수요일로 바꾸고 싶어요.") == .korean)
        #expect(ReadAloud.language(of: "") == .english)
    }
}
