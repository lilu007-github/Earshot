import Foundation
import Testing
@testable import Earshot

struct FileWindowTests {
    private func turn(_ speaker: Int, _ start: Double, _ end: Double) -> SpeakerTurn {
        SpeakerTurn(speaker: speaker, start: start, end: end)
    }

    @Test func cutsAtPausesAndSpeakerChangesAndSkipsSilence() {
        let turns = [turn(0, 1, 3), turn(1, 3.1, 5), turn(1, 8, 10)]
        let windows = FileTranscriber.windows(turns: turns, duration: 12)
        // 0–3.1: speaker 0 until the change at 3.1 (cut in the middle of 2.9…3.3 = 3.1);
        // 3.1–6.5: speaker 1 until the pause 5…8; silence after 10 is skipped.
        #expect(windows.count == 3)
        #expect(abs(windows[0].end - 3.1) < 1e-9)
        #expect(abs(windows[1].end - 6.5) < 1e-9)
        #expect(windows[2].start == 6.5)
        #expect(windows[2].end == 11)
    }

    @Test func aFileThatEndsMidSentenceKeepsTheLastWindow() {
        let windows = FileTranscriber.windows(turns: [turn(0, 0.5, 4)], duration: 4)
        #expect(windows.count == 1)
        #expect(windows[0] == (0, 4))
    }

    @Test func anInterjectionInsideASentenceMakesOneCutNotDozens() {
        let windows = FileTranscriber.windows(turns: [turn(0, 0, 5), turn(1, 1.0, 1.6)], duration: 6)
        #expect(windows.count == 2)
        #expect(abs(windows[0].end - 1.0) < 1e-9)
        #expect(abs(windows[1].start - 1.0) < 1e-9 && abs(windows[1].end - 5.5) < 1e-9)
    }

    @Test func silenceOnlyHasNoWindows() {
        #expect(FileTranscriber.windows(turns: [], duration: 30).isEmpty)
    }

    @Test func usesTheProvidedCutPoint() {
        let windows = FileTranscriber.windows(turns: [turn(0, 0, 2), turn(0, 3, 4)], duration: 4) { from, _ in from }
        #expect(windows.first?.end == 2)
    }
}

struct MediaDecodingTests {
    private func fixture(_ name: String, _ ext: String) throws -> URL {
        try #require(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures"))
    }

    @Test func decodesAudioFiles() async throws {
        let samples = try await FileTranscriber.loadSamples(try fixture("conversation", "wav"))
        #expect(abs(Double(samples.count) / 16_000 - 25.09) < 0.05)
    }

    @Test func decodesTheAudioTrackOfAVideo() async throws {
        let samples = try await FileTranscriber.loadSamples(try fixture("conversation-video", "mp4"))
        #expect(abs(Double(samples.count) / 16_000 - 25.09) < 0.2)
        #expect(samples.contains { abs($0) > 0.1 })
    }

    @Test func rejectsFilesWithoutAudio() async {
        let text = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString).txt")
        try? "not audio".write(to: text, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: text) }
        await #expect(throws: (any Error).self) { _ = try await FileTranscriber.loadSamples(text) }
    }
}

/// Returns fixed pieces as if a file had been transcribed, remembering what it was asked for.
final class FakeFileTranscriber: FileTranscribing, @unchecked Sendable {
    let pieces: [SourcePipeline.Piece]
    private(set) var lastSeed: TranscriptionLanguage?
    private(set) var lastAllowed: [TranscriptionLanguage] = []

    init(pieces: [SourcePipeline.Piece]) {
        self.pieces = pieces
    }

    func transcribe(_ url: URL, language: TranscriptionLanguage?, seed: TranscriptionLanguage, among allowed: [TranscriptionLanguage],
                    progress: @escaping @Sendable (Double) -> Void) async throws -> [SourcePipeline.Piece] {
        lastSeed = seed
        lastAllowed = allowed
        progress(0.5)
        return pieces
    }
}

@MainActor
struct ImportStoreTests {
    /// Imports detect among the user's languages too.
    @Test func importPassesTheUsersLanguages() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let fake = FakeFileTranscriber(pieces: [.init(speaker: 0, text: "你好。", start: 0, language: .chinese)])
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer(), fileTranscriber: fake)
        store.showTranslation = false
        store.languageChoice = nil
        store.automaticLanguages = [.chinese, .english]
        let file = directory.appending(path: "a.m4a")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([0]).write(to: file)
        _ = await store.importFile(file)
        #expect(fake.lastAllowed == [.chinese, .english])
        store.automaticLanguages = []   // at least one stays
        #expect(store.automaticLanguages == [.chinese, .english])
    }

    @Test func importCreatesANamedTranscriptAndTranslatesIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let fake = FakeFileTranscriber(pieces: [
            .init(speaker: 0, text: "もしもし。", start: 0.5, language: .japanese),
            .init(speaker: 1, text: "はい。", start: 3, language: .japanese),
        ])
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer(), fileTranscriber: fake)
        store.showTranslation = true
        store.languageChoice = nil
        store.detectedLanguage = .chinese   // what the window shows under "Automatic"
        await store.importFile(URL(fileURLWithPath: "/tmp/Interview Tokyo.m4a"))

        #expect(fake.lastSeed == .chinese)   // detection starts from the language shown, not English
        #expect(store.session.title == "Interview Tokyo")
        #expect(store.session.sourceFile?.lastPathComponent == "Interview Tokyo.m4a")
        #expect(store.session.entries.map(\.text) == ["もしもし。", "はい。"])
        #expect(store.status == .idle)
        #expect(!store.isImporting)
        for _ in 0..<100 where store.session.entries.contains(where: { $0.translation == nil }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.session.entries.map(\.translation) == ["[ja→zh] もしもし。", "[ja→zh] はい。"])
        #expect(SessionLibrary(directory: directory).sessions.first?.name == "Interview Tokyo")
    }
}

/// Real models over the fixtures.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"), .serialized)
struct FileTranscriberIntegrationTests {
    private func fixture(_ name: String, _ ext: String) throws -> URL {
        try #require(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures"))
    }

    @Test(.timeLimit(.minutes(5)))
    func transcribesAVideoFileWithTwoSpeakers() async throws {
        let pieces = try await FileTranscriber().transcribe(try fixture("conversation-video", "mp4"), language: .english, seed: .english, among: TranscriptionLanguage.allCases) { _ in }
        let text = pieces.map(\.text).joined(separator: " ").lowercased()
        for phrase in ["what's up", "small talk", "sleep more in the winter", "seasons do"] {
            #expect(text.contains(phrase), "missing \"\(phrase)\" in: \(text)")
        }
        #expect(Set(pieces.map(\.speaker)).count == 2, "\(pieces.map { ($0.speaker, $0.text) })")
        let male = pieces.first { $0.text.lowercased().contains("what's up") }?.speaker
        let female = pieces.first { $0.text.lowercased().contains("anything on your mind") }?.speaker
        #expect(male != nil && female != nil && male != female)
    }

    @Test(.timeLimit(.minutes(10)))
    func detectsLanguagesInAFile() async throws {
        let pieces = try await FileTranscriber().transcribe(try fixture("conversation-mixed", "wav"), language: nil, seed: .english, among: TranscriptionLanguage.allCases) { _ in }
        func language(of phrase: String) -> TranscriptionLanguage? {
            pieces.first { $0.text.lowercased().contains(phrase) }?.language
        }
        let described = pieces.map { "\($0.language): \($0.text)" }.joined(separator: "\n")
        #expect(language(of: "会議") == .japanese, "\(described)")
        #expect(language(of: "星期三") == .chinese, "\(described)")
        #expect(language(of: "winter") == .english, "\(described)")
    }
}

@MainActor
struct BatchImportTests {
    @Test func importsEachFileIntoItsOwnTranscript() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let long = String(repeating: "We agreed to ship the new onboarding flow next week. ", count: 5)
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(),
                                    fileTranscriber: FakeFileTranscriber(pieces: [.init(speaker: 0, text: long, start: 0)]))
        store.showTranslation = false
        let names = ["Lecture 1", "Lecture 2", "Lecture 3"]
        await store.importFiles(names.map { URL(fileURLWithPath: "/tmp/\($0).m4a") })
        let saved = SessionLibrary(directory: directory).sessions
        #expect(Set(saved.compactMap(\.name)) == Set(names))
        #expect(saved.allSatisfy { $0.summary != nil })   // each was summarized before the next replaced it
        #expect(store.importQueue == nil)
        #expect(store.isIdle)
    }

    @Test func staysBusyWhileRecognizingVoicesAfterAnImport() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let library = VoiceLibrary(url: directory.appending(path: "Voices.json"))
        library.remember("Kim", embedding: [1, 0, 0, 0])
        let embedder = SlowEmbedder()
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(),
                                    fileTranscriber: FakeFileTranscriber(pieces: [.init(speaker: 0, text: "Hello.", start: 0)]),
                                    voiceLibrary: library, embedder: embedder, speakerAudio: LoudSpeakerAudio())
        store.showTranslation = false
        let task = Task { await store.importFiles([URL(fileURLWithPath: "/tmp/A.m4a"), URL(fileURLWithPath: "/tmp/B.m4a")]) }
        for _ in 0..<200 where !(await embedder.started) { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(!store.isIdle)   // recognizing voices for A; B must not see Earshot as idle and be skipped
        await embedder.release()
        await task.value
        #expect(Set(store.library.sessions.compactMap(\.name)) == ["A", "B"])
    }
}

private struct LoudSpeakerAudio: SpeakerAudioReading {
    func samples(of speaker: SpeakerKey, in session: TranscriptSession, audioDirectory: URL, maxSeconds: Double) async -> [Float]? {
        [Float](repeating: 0.1, count: 16_000 * 5)
    }
}

/// Holds the first voiceprint until released, so the test can look at the store meanwhile.
private actor SlowEmbedder: VoiceEmbedding {
    var started = false
    private var released = false
    func release() { released = true }
    func embedding(of samples: [Float]) async throws -> [Float] {
        started = true
        while !released { try await Task.sleep(for: .milliseconds(10)) }
        return [1, 0, 0, 0]
    }
}
