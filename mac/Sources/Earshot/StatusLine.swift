import Foundation

/// The one message the main window's status bar shows, chosen from everything that may want it. Problems the
/// user must fix come before progress and the plain "Saved"; the order is tested here instead of living in a
/// view's `switch` (BACKLOG 6).
enum StatusLine: Equatable {
    case summarizing(String)
    /// Missing translation language packs stop every translation and only the user can fix them, so they come
    /// first after a summary in progress (a friend once never saw why nothing was translated).
    case languagePacksMissing(String)
    case problem(String)
    case blackHoleFailed(String)
    case updateAvailable(version: String, url: URL)
    case unreadableTranscripts([URL])
    case blockedLink
    case updateChecked(String)
    case stoppedForSilence(minutes: Int)
    /// An app is playing sound but system audio capture hears none of it: the permission is probably off.
    case systemAudioBlocked(app: String)
    /// The recognizer keeps hearing `heard` while the language is set to `fixed`.
    case languageMismatch(heard: TranscriptionLanguage, fixed: TranscriptionLanguage)
    case ready
    case saved
    case preparing(String, cancellable: Bool)
    case paused
    case listening(TranscriptionLanguage, detected: Bool)

    /// What the status bar is choosing from.
    struct State {
        var status: TranscriptStore.Status = .idle
        var isPaused = false
        var isImporting = false
        var summaryProgress: String?
        var translationNeedsLanguagePacks = false
        var translationError: String?
        var summaryError: String?
        var captureError: String?
        var blackHoleInstallError: String?
        var speechError: String?
        var availableUpdate: (version: String, url: URL)?
        var libraryError: String?
        var unreadable: [URL] = []
        var blockedLinkCommand = false
        var updateCheckMessage: String?
        var stoppedForSilence = false
        var autoStopMinutes = 0
        var systemAudioBlocked: String?
        var languageMismatch: TranscriptionLanguage?
        var hasEntries = false
        var language: TranscriptionLanguage = .english
        var languageDetected = false
    }

    static func make(_ state: State) -> StatusLine {
        if let progress = state.summaryProgress { return .summarizing(progress) }
        if state.translationNeedsLanguagePacks { return .languagePacksMissing(state.translationError ?? "") }
        if let error = state.summaryError { return .problem(error) }
        if let error = state.captureError { return .problem(error) }
        if let error = state.blackHoleInstallError { return .blackHoleFailed(error) }
        if let error = state.speechError { return .problem(error) }
        switch state.status {
        case .idle, .running:
            if let error = state.translationError { return .problem(error) }
        default: break
        }
        switch state.status {
        case .idle:
            if let update = state.availableUpdate { return .updateAvailable(version: update.version, url: update.url) }
            if let error = state.libraryError { return .problem(error) }
            if !state.unreadable.isEmpty { return .unreadableTranscripts(state.unreadable) }
            if state.blockedLinkCommand { return .blockedLink }
            if let message = state.updateCheckMessage { return .updateChecked(message) }
            if state.stoppedForSilence { return .stoppedForSilence(minutes: state.autoStopMinutes) }
            return state.hasEntries ? .saved : .ready
        case .preparing(let message):
            return .preparing(message, cancellable: state.isImporting)
        case .running:
            if state.isPaused { return .paused }
            if let app = state.systemAudioBlocked { return .systemAudioBlocked(app: app) }
            if let heard = state.languageMismatch, !state.languageDetected {
                return .languageMismatch(heard: heard, fixed: state.language)
            }
            return .listening(state.language, detected: state.languageDetected)
        case .failed(let message):
            return .problem(message)
        }
    }
}

extension StatusLine.State {
    @MainActor
    init(store: TranscriptStore) {
        self.init(status: store.status, isPaused: store.isPaused, isImporting: store.isImporting,
                  summaryProgress: store.summaryProgress,
                  translationNeedsLanguagePacks: store.translationNeedsLanguagePacks,
                  translationError: store.translationError, summaryError: store.summaryError,
                  captureError: store.captureError, blackHoleInstallError: store.blackHoleInstallError,
                  speechError: store.speechError,
                  availableUpdate: store.availableUpdate.map { ($0.version, $0.url) },
                  libraryError: store.library.lastError, unreadable: store.library.unreadable,
                  blockedLinkCommand: store.blockedLinkCommand, updateCheckMessage: store.updateCheckMessage,
                  stoppedForSilence: store.stoppedForSilence, autoStopMinutes: store.autoStopMinutes,
                  systemAudioBlocked: store.systemAudioBlocked, languageMismatch: store.languageMismatch,
                  hasEntries: !store.session.entries.isEmpty, language: store.language,
                  languageDetected: store.languageChoice == nil)
    }
}
