import FluidAudio
import Foundation

/// A spoken language Earshot can transcribe. Each one needs an Apple speech locale for the live preview
/// and a Parakeet model for the accurate pass.
enum TranscriptionLanguage: String, CaseIterable, Codable, Identifiable {
    case english
    case japanese

    var id: Self { self }

    var displayName: String {
        switch self {
        case .english: "English"
        case .japanese: "日本語"
        }
    }

    var appleLocaleID: String {
        switch self {
        case .english: "en-US"
        case .japanese: "ja-JP"
        }
    }

    var asrModel: AsrModelVersion {
        switch self {
        case .english: .v2
        case .japanese: .tdtJa
        }
    }

    /// Approximate first-run download for the Parakeet model.
    var modelSize: String {
        switch self {
        case .english: "450 MB"
        case .japanese: "610 MB"
        }
    }

    /// Whether words are separated by spaces. Japanese is written without them.
    var usesWordSpacing: Bool {
        self == .english
    }

    /// Language code for Apple's Translation framework.
    var translationCode: String {
        switch self {
        case .english: "en"
        case .japanese: "ja"
        }
    }

    /// Name of the translation language pack in System Settings.
    var translationName: String {
        switch self {
        case .english: "English"
        case .japanese: "Japanese"
        }
    }

    /// Characters that end a sentence.
    var sentenceEndings: Set<Character> {
        switch self {
        case .english: [".", "?", "!"]
        case .japanese: ["。", "？", "！", ".", "?", "!"]
        }
    }
}
