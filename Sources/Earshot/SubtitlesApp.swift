import SwiftUI

/// Hibiki (同声字幕): Japanese video in, Chinese subtitles out. Live floating subtitles for anything playing,
/// and subtitle files for video files. It is Earshot underneath, with the settings fixed for this one job.
struct SubtitlesApp: App {
    static let mainWindowID = "subtitles-main"
    /// Its own transcripts, apart from Earshot's; the models are shared. The folder keeps the app's first name,
    /// Earshot Subtitles, so transcripts made before the rename are still there.
    nonisolated static let libraryDirectory = URL.applicationSupportDirectory
        .appending(path: "Earshot Subtitles", directoryHint: .isDirectory)
        .appending(path: "Transcripts", directoryHint: .isDirectory)

    @State private var store: TranscriptStore

    init() {
        let store = TranscriptStore(library: SessionLibrary(directory: Self.libraryDirectory))
        Self.configure(store)
        _store = State(initialValue: store)
    }

    /// Japanese from what the Mac plays, translated into Chinese; nothing Earshot does for meetings.
    @MainActor
    static func configure(_ store: TranscriptStore) {
        store.languageChoice = .japanese
        store.captureMicrophone = false
        store.captureSystemAudio = true
        store.translationTarget = .chinese
        store.showTranslation = true
        store.saveAudio = false
        store.summarizeWhenDone = false
        store.recognizeVoices = false
        store.detectMeetings = false
        store.speakTranslation = false
        store.nameFromCalendar = false
        store.removeSpeakerEcho = false
        // One stream of dialogue: speaker colours would only distract.
        if store.defaults.object(forKey: SubtitleStyle.speakerDotKey) == nil {
            store.defaults.set(false, forKey: SubtitleStyle.speakerDotKey)
        }
    }

    var body: some Scene {
        WindowGroup("Hibiki", id: Self.mainWindowID) {
            SubtitlesView(store: store)
        }
        .windowResizability(.contentSize)
    }
}
