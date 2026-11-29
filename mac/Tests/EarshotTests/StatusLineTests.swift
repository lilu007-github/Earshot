import Foundation
import Testing
@testable import Earshot

/// Which message the status bar shows when several want it.
struct StatusLineTests {
    private typealias State = StatusLine.State
    private let file = URL(fileURLWithPath: "/tmp/a.json")
    private let update = (version: "0.13", url: URL(string: "https://example.com/e.dmg")!)

    @Test func idleSaysReadyOrSaved() {
        #expect(StatusLine.make(State()) == .ready)
        #expect(StatusLine.make(State(hasEntries: true)) == .saved)
    }

    /// Missing language packs come before any other problem; only a summary in progress is shown over them.
    @Test func missingLanguagePacksComeFirst() {
        let state = State(translationNeedsLanguagePacks: true, translationError: "packs", summaryError: "summary",
                          captureError: "mic", speechError: "speech")
        #expect(StatusLine.make(state) == .languagePacksMissing("packs"))
        var summarizing = state
        summarizing.summaryProgress = "1/3"
        #expect(StatusLine.make(summarizing) == .summarizing("1/3"))
    }

    @Test func problemsComeInOrder() {
        var state = State(status: .running, translationError: "translation", summaryError: "summary",
                          captureError: "capture", blackHoleInstallError: "blackhole", speechError: "speech")
        #expect(StatusLine.make(state) == .problem("summary"))
        state.summaryError = nil
        #expect(StatusLine.make(state) == .problem("capture"))
        state.captureError = nil
        #expect(StatusLine.make(state) == .blackHoleFailed("blackhole"))
        state.blackHoleInstallError = nil
        #expect(StatusLine.make(state) == .problem("speech"))
        state.speechError = nil
        #expect(StatusLine.make(state) == .problem("translation"))
        state.translationError = nil
        #expect(StatusLine.make(state) == .listening(.english, detected: false))
    }

    /// Silence while another app plays is shown instead of "Listening"; a pause or a real problem still wins.
    @Test func blockedSystemAudioReplacesListening() {
        var state = State(status: .running, systemAudioBlocked: "Zoom")
        #expect(StatusLine.make(state) == .systemAudioBlocked(app: "Zoom"))
        state.isPaused = true
        #expect(StatusLine.make(state) == .paused)
        state.isPaused = false
        state.captureError = "capture"
        #expect(StatusLine.make(state) == .problem("capture"))
        #expect(StatusLine.make(State(status: .idle, systemAudioBlocked: "Zoom")) == .ready)
    }

    /// A heard-language mismatch shows instead of "Listening", under a blocked capture.
    @Test func languageMismatchShowsWhileListening() {
        var state = State(status: .running, languageMismatch: .english, language: .chinese)
        #expect(StatusLine.make(state) == .languageMismatch(heard: .english, fixed: .chinese))
        state.systemAudioBlocked = "Music"
        #expect(StatusLine.make(state) == .systemAudioBlocked(app: "Music"))
        state.systemAudioBlocked = nil
        state.languageDetected = true
        #expect(StatusLine.make(state) == .listening(.chinese, detected: true))
    }

    /// A translation error isn't shown over progress: preparing or importing says what it's doing.
    @Test func translationErrorsWaitWhilePreparing() {
        let state = State(status: .preparing("Loading…"), isImporting: true, translationError: "translation")
        #expect(StatusLine.make(state) == .preparing("Loading…", cancellable: true))
    }

    @Test func idleNoticesComeInOrder() {
        var state = State(availableUpdate: update, libraryError: "disk", unreadable: [file], blockedLinkCommand: true,
                          updateCheckMessage: "Up to date", stoppedForSilence: true, autoStopMinutes: 15, hasEntries: true)
        #expect(StatusLine.make(state) == .updateAvailable(version: "0.13", url: update.url))
        state.availableUpdate = nil
        #expect(StatusLine.make(state) == .problem("disk"))
        state.libraryError = nil
        #expect(StatusLine.make(state) == .unreadableTranscripts([file]))
        state.unreadable = []
        #expect(StatusLine.make(state) == .blockedLink)
        state.blockedLinkCommand = false
        #expect(StatusLine.make(state) == .updateChecked("Up to date"))
        state.updateCheckMessage = nil
        #expect(StatusLine.make(state) == .stoppedForSilence(minutes: 15))
        state.stoppedForSilence = false
        #expect(StatusLine.make(state) == .saved)
    }

    /// Notices for an idle window don't show while recording.
    @Test func recordingShowsListeningOrPaused() {
        var state = State(status: .running, availableUpdate: update, unreadable: [file], blockedLinkCommand: true,
                          language: .japanese, languageDetected: true)
        #expect(StatusLine.make(state) == .listening(.japanese, detected: true))
        state.isPaused = true
        #expect(StatusLine.make(state) == .paused)
        #expect(StatusLine.make(State(status: .failed("No microphone"))) == .problem("No microphone"))
    }
}

/// What Hibiki's window shows of the status line.
struct HibikiStatusTests {
    /// Missing language packs and other translation problems are shown even after the subtitles stop: that is
    /// when someone looks for the reason. "Ready", "Saved" and updates are Earshot's.
    @Test func problemsAreShownWhileReadyAndSavedAreNot() {
        let packs = StatusLine.make(StatusLine.State(translationNeedsLanguagePacks: true, translationError: "packs"))
        #expect(packs == .languagePacksMissing("packs"))
        #expect(HibikiStatus.shows(packs))
        #expect(HibikiStatus.shows(StatusLine.make(StatusLine.State(translationError: "failed"))))
        #expect(HibikiStatus.shows(.systemAudioBlocked(app: "Safari")))
        #expect(HibikiStatus.shows(.listening(.japanese, detected: true)))
        #expect(!HibikiStatus.shows(.ready))
        #expect(!HibikiStatus.shows(StatusLine.make(StatusLine.State(hasEntries: true))))
        #expect(!HibikiStatus.shows(.updateAvailable(version: "1", url: URL(string: "https://example.com")!)))
    }
}
