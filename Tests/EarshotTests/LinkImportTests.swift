import Foundation
import Testing
@testable import Earshot

struct YTDLPOutputTests {
    @Test func readsProgressAndTheFinalFile() {
        #expect(YTDLPDownloader.progress(in: "[earshot]  42.5%") == 0.425)
        #expect(YTDLPDownloader.progress(in: "[download] Destination: x") == nil)
        let output = "[earshot] 100.0%\nMe at the zoo\t/tmp/abc/source.m4a\n"
        #expect(YTDLPDownloader.result(in: output)?.title == "Me at the zoo")
        #expect(YTDLPDownloader.result(in: output)?.path == "/tmp/abc/source.m4a")
        #expect(YTDLPDownloader.result(in: "nothing useful") == nil)
    }
}

/// "Downloads" by copying a test recording.
private struct FakeDownloader: MediaDownloading {
    var fails = false
    func download(_ link: URL, into folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws
        -> (title: String, file: URL) {
        if fails { throw YTDLPDownloader.Failure(message: "Couldn't download the audio: ERROR: Video unavailable") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = try #require(Bundle.module.url(forResource: "conversation", withExtension: "wav", subdirectory: "Fixtures"))
        let file = folder.appending(path: "source.wav")
        try FileManager.default.copyItem(at: source, to: file)
        progress(1)
        return ("A talk about small talk", file)
    }
}

@MainActor
struct LinkImportStoreTests {
    private func makeStore(_ downloader: FakeDownloader) -> (TranscriptStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(),
                                    fileTranscriber: FakeFileTranscriber(pieces: [.init(speaker: 0, text: "Hello.", start: 0)]),
                                    downloader: downloader)
        store.showTranslation = false
        return (store, directory)
    }

    @Test func downloadsIntoTheTranscriptsFolderAndTranscribes() async throws {
        let (store, _) = makeStore(FakeDownloader())
        let link = URL(string: "https://www.youtube.com/watch?v=abc")!
        #expect(await store.importLink(link))
        #expect(store.session.title == "A talk about small talk")
        #expect(store.session.sourceLink == link)
        let file = try #require(store.session.sourceFile)
        #expect(file.deletingLastPathComponent().standardizedFileURL == store.library.audioDirectory(for: store.session.id).standardizedFileURL)
        #expect(TranscriptExporter.markdown(store.session, clean: false).contains("<https://www.youtube.com/watch?v=abc>"))

        store.delete(store.session.id)   // the downloaded audio goes with the transcript
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test func reportsDownloadFailuresAndLeavesNothingBehind() async {
        let (store, _) = makeStore(FakeDownloader(fails: true))
        #expect(!(await store.importLink(URL(string: "https://example.com/v")!)))
        #expect(store.status == .failed("Couldn't download the audio: ERROR: Video unavailable"))
        #expect(store.library.sessions.isEmpty)
    }
}

/// The real yt-dlp and models: YouTube's first video, "Me at the zoo" (19 seconds).
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct LinkImportIntegrationTests {
    @Test(.timeLimit(.minutes(5)))
    func downloadsAndTranscribesAYouTubeVideo() async throws {
        guard YTDLPDownloader.executable != nil else { return }
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.showTranslation = false
        store.languageChoice = .english
        #expect(await store.importLink(URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!))
        let text = store.session.entries.map(\.text).joined(separator: " ").lowercased()
        #expect(store.session.title == "Me at the zoo")
        #expect(text.contains("elephant"), "\(text)")
        print("Transcript:", text)
    }
}
