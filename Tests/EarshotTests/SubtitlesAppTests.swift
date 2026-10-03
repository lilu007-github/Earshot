import Foundation
import Testing
@testable import Earshot

@MainActor
struct SubtitlesAppTests {
    @Test func testsRunAsTheFullApp() {
        #expect(!AppLauncher.isSubtitlesApp)
    }

    @Test func fixesTheSettingsForJapaneseVideoWithChineseSubtitles() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        SubtitlesApp.configure(store)
        #expect(store.languageChoice == .japanese)
        #expect(!store.captureMicrophone && store.captureSystemAudio)
        #expect(store.showTranslation && store.translationTarget == .chinese)
        #expect(!store.saveAudio && !store.summarizeWhenDone && !store.recognizeVoices && !store.detectMeetings)
        #expect(store.defaults.bool(forKey: SubtitleStyle.speakerDotKey) == false)
    }

    /// The folder keeps the first name, Earshot Subtitles, so transcripts survive the rename to Hibiki.
    @Test func keepsItsTranscriptsApartFromEarshots() {
        #expect(SubtitlesApp.libraryDirectory != SessionLibrary.defaultDirectory)
        #expect(SubtitlesApp.libraryDirectory.path(percentEncoded: false).contains("Earshot Subtitles"))
    }
}

struct SubtitleFileNamingTests {
    @Test func namesFilesBesideTheVideo() {
        let files = SubtitleFiles.urls(for: URL(fileURLWithPath: "/Movies/My Show 01.mp4"))
        #expect(files.chinese.path(percentEncoded: false) == "/Movies/My Show 01.zh.srt")
        #expect(files.bilingual.path(percentEncoded: false) == "/Movies/My Show 01.ja-zh.srt")
    }
}

@MainActor
struct SubtitleFileMakingTests {
    private func makeStore(_ directory: URL, translator: FakeTranslator = FakeTranslator()) -> TranscriptStore {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "lib")),
                                    translator: translator, summarizer: FakeSummarizer(),
                                    fileTranscriber: FakeFileTranscriber(pieces: [
                                        .init(speaker: 0, text: "もしもし。", start: 0.5, language: .japanese),
                                        .init(speaker: 1, text: "はい。", start: 3, language: .japanese),
                                    ]))
        SubtitlesApp.configure(store)
        return store
    }

    @Test func writesChineseAndBilingualFilesNextToTheVideo() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appending(path: "Episode 1.mp4")
        let store = makeStore(folder)
        let files = try #require(await store.makeSubtitleFiles(for: video, fallback: folder.appending(path: "fallback")))
        #expect(files == SubtitleFiles.urls(for: video))
        let chinese = try String(contentsOf: files.chinese, encoding: .utf8)
        let bilingual = try String(contentsOf: files.bilingual, encoding: .utf8)
        #expect(chinese.contains("[ja→zh] もしもし。") && !chinese.contains("\nもしもし。"))
        #expect(bilingual.contains("もしもし。") && bilingual.contains("[ja→zh] もしもし。"))
        #expect(chinese.hasPrefix("1\n00:00:00,500 --> "))
        #expect(store.status == .idle)
    }

    @Test func fallsBackWhenTheVideosFolderIsReadOnly() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let readOnly = folder.appending(path: "ro")
        try FileManager.default.createDirectory(at: readOnly, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnly.path(percentEncoded: false))
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnly.path(percentEncoded: false))
            try? FileManager.default.removeItem(at: folder)
        }
        let fallback = folder.appending(path: "Downloads")
        let files = try #require(await makeStore(folder).makeSubtitleFiles(for: readOnly.appending(path: "Clip.mov"), fallback: fallback))
        #expect(files.chinese.deletingLastPathComponent().standardizedFileURL == fallback.standardizedFileURL)
        #expect(FileManager.default.fileExists(atPath: files.chinese.path(percentEncoded: false)))
    }

    @Test func reportsTranslationFailures() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let translator = FakeTranslator()
        await translator.setFailure(TranslatorError.languagePackMissing(.japanese, .chinese))
        let store = makeStore(folder, translator: translator)
        #expect(await store.makeSubtitleFiles(for: folder.appending(path: "x.mp4")) == nil)
        if case .failed = store.status {} else { Issue.record("expected a failure, got \(store.status)") }
    }
}

/// Real models and Apple's translation over the Japanese fixture.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct SubtitleFileIntegrationTests {
    @Test(.timeLimit(.minutes(10)))
    func makesChineseSubtitlesForAJapaneseFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try #require(Bundle.module.url(forResource: "conversation-ja", withExtension: "wav", subdirectory: "Fixtures"))
        let video = folder.appending(path: "conversation-ja.wav")
        try FileManager.default.copyItem(at: source, to: video)
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: folder.appending(path: "lib")))
        SubtitlesApp.configure(store)
        let files = try #require(await store.makeSubtitleFiles(for: video))
        let chinese = try String(contentsOf: files.chinese, encoding: .utf8)
        #expect(chinese.contains("会议") || chinese.contains("星期三") || chinese.contains("周三"), "\(chinese)")
        print("Chinese subtitles:\n", chinese.prefix(400))
    }
}
