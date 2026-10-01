import Foundation
import Translation

/// Translates finished transcript text into Simplified Chinese.
protocol Translating: Sendable {
    func translate(_ text: String, from language: TranscriptionLanguage) async throws -> String
}

enum TranslatorError: LocalizedError {
    case languagePackMissing(TranscriptionLanguage)
    case unsupported(TranscriptionLanguage)

    var errorDescription: String? {
        switch self {
        case .languagePackMissing(let language):
            "Translation from \(language.displayName) to Chinese needs language packs. Download “\(language.translationName)” and “Chinese (Simplified)” in System Settings → General → Language & Region → Translation Languages."
        case .unsupported(let language):
            "This Mac cannot translate \(language.displayName) to Chinese."
        }
    }
}

/// Apple's on-device translation. Language packs are managed by macOS and shared with other apps.
actor AppleTranslator: Translating {
    static let target = Locale.Language(identifier: "zh-Hans")
    private var sessions: [TranscriptionLanguage: TranslationSession] = [:]

    func translate(_ text: String, from language: TranscriptionLanguage) async throws -> String {
        try await session(for: language).translate(text).targetText
    }

    private func session(for language: TranscriptionLanguage) async throws -> TranslationSession {
        if let session = sessions[language] { return session }
        let source = Locale.Language(identifier: language.translationCode)
        switch await LanguageAvailability().status(from: source, to: Self.target) {
        case .installed:
            let session = TranslationSession(installedSource: source, target: Self.target)
            sessions[language] = session
            return session
        case .supported:
            throw TranslatorError.languagePackMissing(language)
        default:
            throw TranslatorError.unsupported(language)
        }
    }
}
