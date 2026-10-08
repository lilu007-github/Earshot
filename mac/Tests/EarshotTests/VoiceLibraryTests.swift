import AVFoundation
import Foundation
import Testing
@testable import Earshot

@MainActor
struct VoiceLibraryTests {
    private let url = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)/Voices.json")

    @Test func remembersMatchesAndForgets() {
        let library = VoiceLibrary(url: url)
        library.remember("Kim", embedding: [1, 0, 0])
        library.remember("Ravi", embedding: [0, 1, 0])
        #expect(library.match([0.9, 0.1, 0])?.voice.name == "Kim")
        #expect(library.match([0, 0, 1]) == nil)                 // nobody close enough
        #expect(library.match([0.7, 0.7, 0]) == nil)             // too close to both to tell

        let reloaded = VoiceLibrary(url: url)
        #expect(reloaded.voices.map(\.name) == ["Kim", "Ravi"])
        reloaded.forget(reloaded.voices[0].id)
        #expect(VoiceLibrary(url: url).voices.map(\.name) == ["Ravi"])
    }

    @Test func averagesNewSamplesIntoAKnownVoice() {
        let library = VoiceLibrary(url: url)
        library.remember("Kim", embedding: [1, 0])
        library.remember("Kim", embedding: [0, 1])
        let kim = library.voices[0]
        #expect(library.voices.count == 1)
        #expect(kim.samples == 2)
        #expect(abs(kim.embedding[0] - kim.embedding[1]) < 0.001)
        library.remember("  ", embedding: [1, 0])
        #expect(library.voices.count == 1)
    }

    @Test func renamingMovesOrMergesAVoice() {
        let library = VoiceLibrary(url: url)
        library.remember("Jonh", embedding: [1, 0])
        library.rename("Jonh", to: "John")
        #expect(library.voices.map(\.name) == ["John"])
        library.remember("Kim", embedding: [0, 1])
        library.rename("Kim", to: "John")   // they were the same person all along
        #expect(library.voices.map(\.name) == ["John"])
        #expect(library.voices[0].samples == 2)
        library.rename("Nobody", to: "X")
        #expect(library.voices.count == 1)
    }

    @Test func clipsRunUntilTheNextParagraphInTheSameFile() {
        var session = TranscriptSession()
        let start = Date(timeIntervalSince1970: 1000)
        session.startedAt = start
        let kim = SpeakerKey(run: 1, source: .system, slot: 0)
        let ravi = SpeakerKey(run: 1, source: .system, slot: 1)
        let me = SpeakerKey(run: 1, source: .microphone, slot: 0)
        session.recordings = [Recording(run: 1, source: .system, fileName: "run1-system.m4a", startedAt: start),
                              Recording(run: 1, source: .microphone, fileName: "run1-microphone.m4a", startedAt: start)]
        func entry(_ key: SpeakerKey, _ seconds: Double) -> TranscriptEntry {
            TranscriptEntry(speaker: key, startedAt: start.addingTimeInterval(seconds), text: "x",
                            lastUpdate: start.addingTimeInterval(seconds))
        }
        session.entries = [entry(kim, 2), entry(me, 4), entry(ravi, 6), entry(kim, 30)]
        let clips = SpeakerAudio.clips(of: kim, in: session, audioDirectory: URL(fileURLWithPath: "/tmp/a"))
        #expect(clips.map(\.url.lastPathComponent) == ["run1-system.m4a", "run1-system.m4a"])
        #expect(clips.map(\.offset) == [2, 30])
        #expect(clips.map(\.duration) == [4, 15])   // until Ravi (the microphone is another file), then the cap
    }
}

/// Speaker audio whose first sample says who it is; the fake embedder turns that into a voiceprint.
private struct FakeSpeakerAudio: SpeakerAudioReading {
    func samples(of speaker: SpeakerKey, in session: TranscriptSession, audioDirectory: URL, maxSeconds: Double) async -> [Float]? {
        [Float](repeating: 0.1 + Float(speaker.slot) * 0.1, count: 16_000 * 5)
    }
}

private struct FakeEmbedder: VoiceEmbedding {
    func embedding(of samples: [Float]) async throws -> [Float] {
        let slot = Int(((samples.first ?? 0) - 0.1) / 0.1 + 0.5)
        return (0..<4).map { $0 == slot ? 1 : 0 }
    }
}

@MainActor
struct VoiceRecognitionStoreTests {
    private let voicesURL = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)/Voices.json")

    private func makeStore(_ library: VoiceLibrary) -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(), voiceLibrary: library,
                                    embedder: FakeEmbedder(), speakerAudio: FakeSpeakerAudio())
        store.showTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "Hello.", start: 0)]), from: .system)
        store.handle(.committed([.init(speaker: 1, text: "Hi.", start: 5)]), from: .system)
        return store
    }

    @Test func namingASpeakerTeachesTheVoiceAndLaterTranscriptsUseIt() async {
        let library = VoiceLibrary(url: voicesURL)
        let first = makeStore(library)
        let kim = first.session.entries[0].speaker
        first.rename(kim, to: "Kim")
        for _ in 0..<100 where library.voices.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(library.voices.map(\.name) == ["Kim"])

        let second = makeStore(library)
        await second.recognizeKnownVoices()
        #expect(second.session.speakers[second.session.entries[0].speaker]?.name == "Kim")
        #expect(second.session.speakers[second.session.entries[1].speaker]?.name == nil)
    }

    @Test func recognizesASpeakerFromLiveAudioOnce() async {
        let library = VoiceLibrary(url: voicesURL)
        library.remember("Ravi", embedding: [0, 1, 0, 0])
        let store = makeStore(library)
        let first = store.session.entries[0].speaker, second = store.session.entries[1].speaker
        let raviAudio = [Float](repeating: 0.2, count: 16_000 * 5)   // slot 1's fake voice
        await store.recognize(first, from: [Float](repeating: 0.2, count: 100))   // too short to judge
        #expect(store.session.speakers[first]?.name == nil)
        await store.recognize(second, from: raviAudio)
        #expect(store.session.speakers[second]?.name == "Ravi")
        await store.recognize(first, from: raviAudio)                // Ravi already has a speaker
        #expect(store.session.speakers[first]?.name == nil)
    }

    @Test func correctingANameDoesNotLearnTheVoiceTwice() async {
        let library = VoiceLibrary(url: voicesURL)
        let store = makeStore(library)
        let key = store.session.entries[0].speaker
        store.rename(key, to: "Jonh")
        for _ in 0..<100 where library.voices.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        store.rename(key, to: "John")
        for _ in 0..<100 where library.voices.first?.samples != 2 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(library.voices.map(\.name) == ["John"])
    }

    /// Undoing a rename also forgets what the rename taught the voice library, and redo brings it back.
    @Test func undoingARenamePutsTheVoiceLibraryBack() async {
        let library = VoiceLibrary(url: voicesURL)
        let store = makeStore(library)
        let undo = UndoManager()
        store.undoManager = undo
        let key = store.session.entries[0].speaker
        store.rename(key, to: "Kim")
        for _ in 0..<100 where library.voices.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(library.voices.map(\.name) == ["Kim"])

        undo.undo()
        #expect(store.session.speakers[key]?.name == nil)
        #expect(library.voices.isEmpty)
        undo.redo()
        #expect(store.session.speakers[key]?.name == "Kim")
        #expect(library.voices.map(\.name) == ["Kim"])
    }

    @Test func doesNothingWhenTurnedOff() async {
        let library = VoiceLibrary(url: voicesURL)
        library.remember("Kim", embedding: [1, 0, 0, 0])
        let store = makeStore(library)
        store.recognizeVoices = false
        await store.recognizeKnownVoices()
        #expect(store.session.speakers.values.allSatisfy { $0.name == nil })
    }
}

/// The real WeSpeaker model over the fixtures: the enrolled female voice is recognized in the
/// conversation, and the male voice is not.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct VoiceprintIntegrationTests {
    private func load(_ name: String) throws -> [Float] {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "wav", subdirectory: "Fixtures"))
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return try #require(PCMConverter.float16kMono().samples(from: buffer))
    }

    @Test(.timeLimit(.minutes(5)))
    func recognizesAVoiceAcrossRecordings() async throws {
        let library = VoiceLibrary(url: FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)/Voices.json"))
        library.remember("Samantha", embedding: try await WeSpeakerEmbedder.shared.embedding(of: try load("enroll-samantha")))
        let conversation = try load("conversation")
        func window(_ start: Double) -> [Float] { Array(conversation[Int(start * 16_000)..<Int((start + 3) * 16_000)]) }
        let female = try await WeSpeakerEmbedder.shared.embedding(of: window(10.5))   // "Sure, small talk…"
        let male = try await WeSpeakerEmbedder.shared.embedding(of: window(4.5))      // "Not too much. Just small talk."
        #expect(library.match(female)?.voice.name == "Samantha")
        #expect(library.match(male) == nil)
        let other = try await WeSpeakerEmbedder.shared.embedding(of: Array(try load("conversation-ja").prefix(16_000 * 4)))
        #expect(library.match(other) == nil)
    }

    /// While recording, the diarizer's audio for each speaker is enough to recognize them.
    @Test(.timeLimit(.minutes(5)))
    func recognizesAVoiceFromTheDiarizersAudio() async throws {
        let library = VoiceLibrary(url: FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)/Voices.json"))
        library.remember("Samantha", embedding: try await WeSpeakerEmbedder.shared.embedding(of: try load("enroll-samantha")))
        let tracker = SpeakerTracker(models: try await ModelLibrary.shared.sortformerModels())
        let conversation = try load("conversation")
        for start in stride(from: 0, to: conversation.count, by: 1_600) {
            tracker.append(Array(conversation[start..<min(start + 1_600, conversation.count)]))
        }
        tracker.finish()
        var names: [String?] = []
        for slot in 0..<4 {
            let audio = tracker.audio(of: slot, maxSeconds: 30)
            guard VoiceProfile.speechSeconds(in: audio) >= 3 else { continue }
            names.append(library.match(try await WeSpeakerEmbedder.shared.embedding(of: audio))?.voice.name)
        }
        #expect(names.count == 2)
        #expect(names.filter { $0 == "Samantha" }.count == 1)
    }
}

/// Reading clips from a real (short) audio file, including clips that point past its end.
struct RecordedSpeakerAudioTests {
    @Test func skipsClipsBeyondTheEndOfTheFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        // Two seconds of a tone.
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_000)!
        buffer.frameLength = 32_000
        for i in 0..<32_000 { buffer.floatChannelData![0][i] = sin(Float(i) * 0.1) * 0.3 }
        do {
            let file = try AVAudioFile(forWriting: directory.appending(path: "run1-system.caf"), settings: format.settings)
            try file.write(from: buffer)
        }

        var session = TranscriptSession()
        let start = Date(timeIntervalSince1970: 0)
        session.startedAt = start
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.recordings = [Recording(run: 1, source: .system, fileName: "run1-system.caf", startedAt: start)]
        session.entries = [0.5, 10, 30].map {
            TranscriptEntry(speaker: key, startedAt: start.addingTimeInterval($0), text: "x", lastUpdate: start.addingTimeInterval($0))
        }
        let samples = await RecordedSpeakerAudio().samples(of: key, in: session, audioDirectory: directory, maxSeconds: 30)
        #expect(abs(Double(samples?.count ?? 0) / 16_000 - 1.5) < 0.05)   // only the part of the first clip inside the file
    }
}
