import Foundation
import Testing
@testable import Earshot

@MainActor
struct SubtitlesAppTests {
    @Test func testsRunAsTheFullApp() {
        #expect(!AppLauncher.isSubtitlesApp)
    }

    @Test func fixesTheSettingsForWatchingVideo() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        SubtitlesApp.configure(store)
        #expect(store.languageChoice == nil)   // automatic at first
        #expect(!store.captureMicrophone && store.captureSystemAudio)
        #expect(store.showTranslation && store.translationTarget == .chinese)
        #expect(!store.saveAudio && !store.summarizeWhenDone && !store.recognizeVoices && !store.detectMeetings)
        #expect(store.defaults.bool(forKey: SubtitleStyle.speakerDotKey) == false)
        #expect(!store.showRecordingBar && store.recordingBar == nil)
    }

    /// The folder keeps the first name, Earshot Subtitles, so transcripts survive the rename to Hibiki.
    @Test func languagesStartAutomaticIntoChineseOnceThenStayTheUsers() {
        let defaults = MemoryDefaults()
        defaults.set("japanese", forKey: "language")   // saved when Japanese was fixed
        defaults.set("english", forKey: "translationTarget")
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        func launch() -> TranscriptStore {
            let store = TranscriptStore(defaults: defaults, library: SessionLibrary(directory: directory),
                                        translator: FakeTranslator(), summarizer: FakeSummarizer())
            SubtitlesApp.configure(store)
            return store
        }
        let first = launch()
        #expect(first.languageChoice == nil && first.translationTarget == .chinese)
        first.languageChoice = .korean
        first.translationTarget = .english
        let next = launch()
        #expect(next.languageChoice == .korean && next.translationTarget == .english)
    }

    @Test func keepsItsTranscriptsApartFromEarshots() {
        #expect(SubtitlesApp.libraryDirectory != SessionLibrary.defaultDirectory)
        #expect(SubtitlesApp.libraryDirectory.path(percentEncoded: false).contains("Earshot Subtitles"))
    }
}

struct SubtitleFileNamingTests {
    @Test func namesFilesBesideTheVideoByLanguage() {
        let video = URL(fileURLWithPath: "/Movies/My Show 01.mp4")
        let files = SubtitleFiles.urls(for: video, from: .japanese, to: .chinese)
        #expect(files.translated.path(percentEncoded: false) == "/Movies/My Show 01.zh.srt")
        #expect(files.bilingual?.path(percentEncoded: false) == "/Movies/My Show 01.ja-zh.srt")
        let english = SubtitleFiles.urls(for: video, from: .korean, to: .english)
        #expect(english.translated.lastPathComponent == "My Show 01.en.srt")
        #expect(english.bilingual?.lastPathComponent == "My Show 01.ko-en.srt")
        // Already in the subtitle language: one file, the original.
        let same = SubtitleFiles.urls(for: video, from: .chinese, to: .chinese)
        #expect(same.bilingual == nil && same.all == [same.translated])
    }

    @Test func theMainLanguageIsTheOneWithMostText() {
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        var session = TranscriptSession()
        session.entries = [TranscriptEntry(speaker: key, startedAt: .now, text: "OK.", lastUpdate: .now, spokenLanguage: .english),
                           TranscriptEntry(speaker: key, startedAt: .now, text: "안녕하세요, 반갑습니다.", lastUpdate: .now, spokenLanguage: .korean)]
        #expect(SubtitleFiles.mainLanguage(of: session) == .korean)
        #expect(SubtitleFiles.mainLanguage(of: TranscriptSession()) == nil)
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

    /// Translation that stalls without an error writes no files, instead of subtitles half in the original.
    /// Videos come in any language, so Hibiki's Automatic chooses among all of them whatever the system's.
    @Test func hibikiDetectsEveryLanguage() {
        let store = makeStore(FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)"))
        store.automaticLanguages = [.chinese, .english]
        SubtitlesApp.configure(store)
        #expect(store.automaticLanguages == TranscriptionLanguage.allCases)
    }

    @Test func writesNothingWhenTranslationStalls() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: folder.appending(path: "lib")),
                                    translator: StalledTranslator(), summarizer: FakeSummarizer(),
                                    fileTranscriber: FakeFileTranscriber(pieces: [.init(speaker: 0, text: "もしもし。", start: 0.5, language: .japanese)]))
        SubtitlesApp.configure(store)
        let video = folder.appending(path: "Clip.mp4")
        #expect(await store.makeSubtitleFiles(for: video, fallback: folder, patience: .milliseconds(300)) == nil)
        guard case .failed(let message) = store.status else { Issue.record("expected a failure, got \(store.status)"); return }
        #expect(message.contains("1 of 1 lines untranslated"))
        #expect(!SubtitleFiles.urls(for: video, from: .japanese, to: .chinese).all.contains {
            FileManager.default.fileExists(atPath: $0.path(percentEncoded: false))
        })
    }

    @Test func writesChineseAndBilingualFilesNextToTheVideo() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appending(path: "Episode 1.mp4")
        let store = makeStore(folder)
        let files = try #require(await store.makeSubtitleFiles(for: video, fallback: folder.appending(path: "fallback")))
        #expect(files == SubtitleFiles.urls(for: video, from: .japanese, to: .chinese))
        let chinese = try String(contentsOf: files.translated, encoding: .utf8)
        let bilingual = try String(contentsOf: try #require(files.bilingual), encoding: .utf8)
        #expect(chinese.contains("[ja→zh] もしもし。") && !chinese.contains("\nもしもし。"))
        #expect(bilingual.contains("もしもし。") && bilingual.contains("[ja→zh] もしもし。"))
        #expect(chinese.hasPrefix("1\n00:00:00,500 --> "))
        #expect(store.status == .idle)
    }

    /// For a TV: the subtitles drawn into a copy of the video, beside the files, when asked; not otherwise.
    @Test func burnsTheSubtitlesIntoACopyWhenAsked() async throws {
        let folder = try SubtitledVideoTests.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appending(path: "Episode 1.mp4")
        try await SubtitledVideoTests.makeGreyVideo(at: video)
        let store = makeStore(folder)
        let files = try #require(await store.makeSubtitleFiles(for: video, burnIn: true))
        let copy = try #require(files.video)
        #expect(copy == SubtitledVideo.url(for: video, languages: "zh"))
        #expect(files.all.count == 3 && FileManager.default.fileExists(atPath: copy.path(percentEncoded: false)))
        #expect(store.status == .idle && store.videoTask == nil)
        #expect(try #require(await store.makeSubtitleFiles(for: video)).video == nil)
    }

    @Test func aVideoThatIsGoneFailsAndLeavesNoCopy() async throws {
        let folder = try SubtitledVideoTests.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = makeStore(folder)
        store.session.sourceFile = folder.appending(path: "Gone.mp4")
        let output = folder.appending(path: "Gone.zh-subtitled.mp4")
        #expect(await !store.makeSubtitledVideo(.chinese, to: output))
        if case .failed = store.status {} else { Issue.record("expected a failure, got \(store.status)") }
        #expect(store.videoTask == nil && !FileManager.default.fileExists(atPath: output.path(percentEncoded: false)))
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
        #expect(files.translated.deletingLastPathComponent().standardizedFileURL == fallback.standardizedFileURL)
        #expect(FileManager.default.fileExists(atPath: files.translated.path(percentEncoded: false)))
    }

    @Test func reportsTranslationFailures() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let translator = FakeTranslator()
        await translator.setFailure(TranslatorError.languagePackMissing(.japanese, .chinese))
        let store = makeStore(folder, translator: translator)
        #expect(await store.makeSubtitleFiles(for: folder.appending(path: "x.mp4")) == nil)
        if case .failed = store.status {} else { Issue.record("expected a failure, got \(store.status)") }

        // The language pack is downloaded and another video dropped: the old failure must not fail it too.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        await translator.clearFailure()
        #expect(await store.makeSubtitleFiles(for: folder.appending(path: "y.mp4")) != nil)
        #expect(store.status == .idle)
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
        #expect(files.bilingual?.lastPathComponent == "conversation-ja.ja-zh.srt")   // recognized as Japanese
        let chinese = try String(contentsOf: files.translated, encoding: .utf8)
        #expect(chinese.contains("会议") || chinese.contains("星期三") || chinese.contains("周三"), "\(chinese)")
        print("Chinese subtitles:\n", chinese.prefix(400))
    }
}

/// Never finishes a translation, like a stalled session.
actor StalledTranslator: Translating {
    func translate(_ text: String, from source: TranscriptionLanguage, to target: TranscriptionLanguage) async throws -> String {
        try await Task.sleep(for: .seconds(3600))
        return text
    }
}
