import FluidAudio
import Foundation

/// The recognizer a recording uses: one shared by both sources for a fixed language, or SenseVoice for automatic
/// detection, from which each source gets its own `AutomaticRecognizer` (it remembers the previous sentence's language).
enum PreparedRecognition: Sendable {
    case fixed(any SpeechRecognizing)
    case automatic(SenseVoiceManager)
}

/// Loads what a recording needs before it can start: Apple's speech model for the preview language, the recognizer,
/// and Sortformer for speakers. The three loads run at the same time; one after another, Start used to wait for the
/// sum (measured: Apple's model 0.1 to 4 s in a fresh process, SenseVoice and Sortformer about 0.2 s each with their
/// compiled cache, minutes each after a macOS update). The loads are replaced in tests.
struct ModelPreparer: Sendable {
    /// Apple's speech model for a locale identifier.
    var prepareSpeech: @Sendable (String) async throws -> Void
    /// The recognizer for a fixed language, or for automatic detection when nil.
    var loadRecognition: @Sendable (TranscriptionLanguage?, ProgressHandler?) async throws -> PreparedRecognition
    /// Sortformer, for speakers.
    var loadSpeakers: @Sendable (ProgressHandler?) async throws -> Void

    static let live = ModelPreparer(
        prepareSpeech: { _ = try await LiveTranscriber.prepare(localeID: $0) },
        loadRecognition: { choice, progress in
            if let choice {
                return .fixed(try await ModelLibrary.shared.recognizer(for: choice, progress: progress))
            }
            // Language detection is SenseVoice, the Chinese model.
            return .automatic(try await ModelLibrary.shared.senseVoiceManager(progress: progress))
        },
        loadSpeakers: { _ = try await ModelLibrary.shared.sortformerModels(progress: $0) })

    /// Loads all three at once and returns the recognizer; throws the first error.
    func prepare(choice: TranscriptionLanguage?, previewLanguage: TranscriptionLanguage,
                 recognitionProgress: ProgressHandler? = nil, speakerProgress: ProgressHandler? = nil) async throws -> PreparedRecognition {
        async let speech: Void = prepareSpeech(previewLanguage.appleLocaleID)
        async let speakers: Void = loadSpeakers(speakerProgress)
        let recognition = try await loadRecognition(choice, recognitionProgress)
        try await speech
        try await speakers
        return recognition
    }
}
