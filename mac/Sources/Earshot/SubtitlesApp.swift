import SwiftUI

/// Hibiki (同声字幕): video in any language Earshot knows in, subtitles out. Live floating subtitles for anything playing,
/// and subtitle files for video files. It is Earshot underneath, with the settings fixed for this one job.
struct SubtitlesApp: App {
    static let mainWindowID = "subtitles-main"
    /// Its own transcripts, apart from Earshot's; the models are shared. The folder keeps the app's first name,
    /// Earshot Subtitles, so transcripts made before the rename are still there.
    nonisolated static let libraryDirectory = URL.applicationSupportDirectory
        .appending(path: "Earshot Subtitles", directoryHint: .isDirectory)
        .appending(path: "Transcripts", directoryHint: .isDirectory)

    @State private var store: TranscriptStore
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        let store = TranscriptStore(library: SessionLibrary(directory: Self.libraryDirectory))
        Self.configure(store)
        _store = State(initialValue: store)
        AppDelegate.store = store
        store.startPrewarming()
    }

    /// Set once languages became the user's choice: before that Japanese was fixed (and saved).
    static let languagesChosenKey = "languagesChosen"

    /// What the Mac plays, translated; nothing Earshot does for meetings. The video language (automatic at first)
    /// and the subtitle language (Chinese at first) are the user's to choose.
    @MainActor
    static func configure(_ store: TranscriptStore) {
        if !store.defaults.bool(forKey: languagesChosenKey) {
            store.languageChoice = nil
            store.translationTarget = .chinese
            store.defaults.set(true, forKey: languagesChosenKey)
        }
        // Videos come in any language (Japanese shows most of all), whatever the system's.
        store.automaticLanguages = TranscriptionLanguage.allCases
        store.captureMicrophone = false
        store.captureSystemAudio = true
        store.showTranslation = true
        store.saveAudio = false
        store.summarizeWhenDone = false
        store.recognizeVoices = false
        store.detectMeetings = false
        store.speakTranslation = false
        store.nameFromCalendar = false
        store.removeSpeakerEcho = false
        store.showRecordingBar = false   // the subtitles already show it's listening
        // One stream of dialogue: speaker colours would only distract.
        if store.defaults.object(forKey: SubtitleStyle.speakerDotKey) == nil {
            store.defaults.set(false, forKey: SubtitleStyle.speakerDotKey)
        }
    }

    var body: some Scene {
        Window("Hibiki", id: Self.mainWindowID) {   // one window, as in Earshot
            SubtitlesView(store: store)
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .help) {
                Button("Third-Party Notices") { ThirdPartyNotices.open() }
            }
        }
    }
}
