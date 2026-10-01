import FluidAudio
import Foundation

/// A spoken language Earshot can transcribe. Each one needs an Apple speech locale for the live preview
/// and a model for the accurate pass: Parakeet for English and Japanese, SenseVoice for Chinese.
enum TranscriptionLanguage: String, CaseIterable, Codable, Identifiable {
    case english
    case japanese
    case chinese

    var id: Self { self }

    var displayName: String {
        switch self {
        case .english: "English"
        case .japanese: "日本語"
        case .chinese: "中文"
        }
    }

    /// The language's name in English, for prompts.
    var englishName: String {
        switch self {
        case .english: "English"
        case .japanese: "Japanese"
        case .chinese: "Simplified Chinese"
        }
    }

    var appleLocaleID: String {
        switch self {
        case .english: "en-US"
        case .japanese: "ja-JP"
        case .chinese: "zh-CN"
        }
    }

    /// The Parakeet model for the final text, or nil when SenseVoice is used instead.
    var parakeetModel: AsrModelVersion? {
        switch self {
        case .english: .v2
        case .japanese: .tdtJa
        case .chinese: nil
        }
    }

    /// The final-pass model's name, for progress messages.
    var modelName: String {
        switch self {
        case .english: String(localized: "Parakeet (English)")
        case .japanese: String(localized: "Parakeet (Japanese)")
        case .chinese: "SenseVoice"
        }
    }

    /// Approximate first-run download for the language's model.
    var modelSize: String {
        switch self {
        case .english: "450 MB"
        case .japanese: "610 MB"
        case .chinese: SenseVoiceRecognizer.modelSize
        }
    }

    /// The language SenseVoice reports ("zh", "yue", "en", "ja", …), if Earshot supports it.
    static func detected(_ code: String?) -> TranscriptionLanguage? {
        switch code?.lowercased() {
        case "zh", "yue": .chinese
        case "en": .english
        case "ja": .japanese
        default: nil
        }
    }

    /// Whether words are separated by spaces. Japanese and Chinese are written without them.
    var usesWordSpacing: Bool {
        self == .english
    }

    /// Language code for Apple's Translation framework.
    var translationCode: String {
        switch self {
        case .english: "en"
        case .japanese: "ja"
        case .chinese: "zh-Hans"
        }
    }

    /// Name of the translation language pack in System Settings.
    var translationName: String {
        switch self {
        case .english: "English"
        case .japanese: "Japanese"
        case .chinese: "Chinese (Simplified)"
        }
    }

    /// Prefix of the system speech voices for this language ("en-US", "en-GB"… all start with "en").
    var speechVoicePrefix: String {
        switch self {
        case .english: "en"
        case .japanese: "ja"
        case .chinese: "zh"
        }
    }

    /// Typical speaking rate, to estimate how long a text took to say. Japanese and Chinese pack more
    /// meaning into each character than English letters do.
    var charactersPerSecond: Double {
        switch self {
        case .english: 14
        case .japanese: 7
        case .chinese: 5
        }
    }

    /// Characters that end a sentence.
    var sentenceEndings: Set<Character> {
        switch self {
        case .english: [".", "?", "!"]
        case .japanese, .chinese: ["。", "？", "！", ".", "?", "!"]
        }
    }
}
