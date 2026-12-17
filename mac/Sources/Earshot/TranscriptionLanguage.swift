import FluidAudio
import Foundation

/// A spoken language Earshot can transcribe. Each one needs an Apple speech locale for the live preview
/// and a model for the accurate pass: Parakeet for English and Japanese, SenseVoice for Chinese, Korean,
/// and Cantonese.
enum TranscriptionLanguage: String, CaseIterable, Codable, Identifiable {
    case english
    case japanese
    case chinese
    case korean
    case cantonese

    /// Languages transcripts can be translated into (and summaries written in). Apple can't translate into
    /// Cantonese, and summaries have prompts for these three.
    static let translationTargets: [TranscriptionLanguage] = [.chinese, .english, .japanese]

    var id: Self { self }

    var displayName: String {
        switch self {
        case .english: "English"
        case .japanese: "日本語"
        case .chinese: "中文"
        case .korean: "한국어"
        case .cantonese: "粵語"
        }
    }

    /// The language's name in English, for prompts.
    var englishName: String {
        switch self {
        case .english: "English"
        case .japanese: "Japanese"
        case .chinese: "Simplified Chinese"
        case .korean: "Korean"
        case .cantonese: "Cantonese"
        }
    }

    var appleLocaleID: String {
        switch self {
        case .english: "en-US"
        case .japanese: "ja-JP"
        case .chinese: "zh-CN"
        case .korean: "ko-KR"
        case .cantonese: "yue-CN"
        }
    }

    /// The Parakeet model for the final text, or nil when SenseVoice is used instead.
    var parakeetModel: AsrModelVersion? {
        switch self {
        case .english: .v2
        case .japanese: .tdtJa
        case .chinese, .korean, .cantonese: nil
        }
    }

    /// The final-pass model's name, for progress messages.
    var modelName: String {
        switch self {
        case .english: String(localized: "Parakeet (English)")
        case .japanese: String(localized: "Parakeet (Japanese)")
        case .chinese, .korean, .cantonese: "SenseVoice"
        }
    }

    /// Approximate first-run download for the language's model (`ModelCatalog`).
    var modelSize: String { ModelCatalog.recognizer(for: self).sizeText }

    /// The language SenseVoice reports ("zh", "yue", "en", "ja", …), if Earshot supports it.
    static func detected(_ code: String?) -> TranscriptionLanguage? {
        switch code?.lowercased() {
        case "zh": .chinese
        case "yue": .cantonese
        case "en": .english
        case "ja": .japanese
        case "ko": .korean
        default: nil
        }
    }

    /// Whether words are separated by spaces. English and Korean are; Japanese and Chinese are not.
    var usesWordSpacing: Bool {
        self == .english || self == .korean
    }

    /// Whether the final text comes from Apple's own final results rather than the second pass, with the language
    /// set. Korean: in the accuracy benchmark SenseVoice repeated syllables in noise and made more errors than Apple
    /// alone in every condition (DESIGN "Accuracy measured").
    var finalTextFromApple: Bool { self == .korean }

    /// SenseVoice's id for reading this language without guessing (its language embedding; 0 is automatic).
    var senseVoiceLanguageID: Int32 {
        switch self {
        case .chinese: 3
        case .english: 4
        case .cantonese: 7
        case .japanese: 11
        case .korean: 12
        }
    }

    /// The languages Automatic chooses among by default: the system language and English. Guessing among all five
    /// turned a friend's "哈喽哈喽" into Japanese "ハのーハの"; most people speak one or two. Systems in another
    /// language keep all five.
    static func defaultAutomaticLanguages(preferred: [String] = Locale.preferredLanguages) -> [TranscriptionLanguage] {
        let code = preferred.first?.lowercased() ?? ""
        if code.hasPrefix("zh-hk") || code.hasPrefix("yue") { return [.cantonese, .chinese, .english] }
        if code.hasPrefix("zh") { return [.chinese, .english] }
        if code.hasPrefix("ja") { return [.japanese, .english] }
        if code.hasPrefix("ko") { return [.korean, .english] }
        return allCases
    }

    /// Language code for Apple's Translation framework.
    var translationCode: String {
        switch self {
        case .english: "en"
        case .japanese: "ja"
        case .chinese: "zh-Hans"
        case .korean: "ko"
        case .cantonese: "yue"
        }
    }

    /// Code in subtitle file names ("Movie.zh.srt"), the ISO 639 code players recognize.
    var fileCode: String {
        switch self {
        case .english: "en"
        case .japanese: "ja"
        case .chinese: "zh"
        case .korean: "ko"
        case .cantonese: "yue"
        }
    }

    /// Name of the translation language pack in System Settings.
    var translationName: String {
        switch self {
        case .english: "English"
        case .japanese: "Japanese"
        case .chinese: "Chinese (Simplified)"
        case .korean: "Korean"
        case .cantonese: "Cantonese"
        }
    }

    /// Prefix of the system speech voices for this language ("en-US", "en-GB"… all start with "en").
    var speechVoicePrefix: String {
        switch self {
        case .english: "en"
        case .japanese: "ja"
        case .chinese: "zh"
        case .korean: "ko"
        case .cantonese: "zh-HK"
        }
    }

    /// Typical speaking rate, to estimate how long a text took to say. Japanese and Chinese pack more
    /// meaning into each character than English letters do.
    var charactersPerSecond: Double {
        switch self {
        case .english: 14
        case .japanese: 7
        case .chinese, .cantonese: 5
        case .korean: 7
        }
    }

    /// Characters that end a sentence.
    var sentenceEndings: Set<Character> {
        switch self {
        case .english, .korean: [".", "?", "!"]
        case .japanese, .chinese, .cantonese: ["。", "？", "！", ".", "?", "!"]
        }
    }
}
