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

    @Test func keepsItsTranscriptsApartFromEarshots() {
        #expect(SubtitlesApp.libraryDirectory != SessionLibrary.defaultDirectory)
        #expect(SubtitlesApp.libraryDirectory.path(percentEncoded: false).contains("Earshot Subtitles"))
    }
}
