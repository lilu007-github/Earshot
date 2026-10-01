import Foundation
import Translation

/// Translates transcript text between languages, on-device.
protocol Translating: Sendable {
    func translate(_ text: String, from source: TranscriptionLanguage, to target: TranscriptionLanguage) async throws -> String
}

extension Translating {
    /// Into Simplified Chinese, the language the transcript is read in.
    func translate(_ text: String, from source: TranscriptionLanguage) async throws -> String {
        try await translate(text, from: source, to: .chinese)
    }
}

enum TranslatorError: LocalizedError {
    case languagePackMissing(TranscriptionLanguage, TranscriptionLanguage)
    case unsupported(TranscriptionLanguage, TranscriptionLanguage)

    var errorDescription: String? {
        switch self {
        case .languagePackMissing(let source, let target):
            String(localized: "Translation from \(source.displayName) to \(target.displayName) needs language packs. Download “\(source.translationName)” and “\(target.translationName)” in System Settings → General → Language & Region → Translation Languages.")
        case .unsupported(let source, let target):
            String(localized: "This Mac cannot translate \(source.displayName) to \(target.displayName).")
        }
    }
}

/// Apple's on-device translation. Language packs are managed by macOS and shared with other apps.
actor AppleTranslator: Translating {
    private struct Pair: Hashable {
        let source: TranscriptionLanguage
        let target: TranscriptionLanguage
    }

    private var sessions: [Pair: TranslationSession] = [:]

    func translate(_ text: String, from source: TranscriptionLanguage, to target: TranscriptionLanguage) async throws -> String {
        guard source != target else { return text }
        do {
            return try await session(for: Pair(source: source, target: target)).translate(text).targetText
        } catch TranslatorError.unsupported where source != .english && target != .english {
            // Apple can't translate every pair directly (Cantonese → Chinese); go through English.
            let english = try await session(for: Pair(source: source, target: .english)).translate(text).targetText
            return try await session(for: Pair(source: .english, target: target)).translate(english).targetText
        }
    }

    private func session(for pair: Pair) async throws -> TranslationSession {
        if let session = sessions[pair] { return session }
        let source = Locale.Language(identifier: pair.source.translationCode)
        let target = Locale.Language(identifier: pair.target.translationCode)
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed:
            let session = TranslationSession(installedSource: source, target: target)
            sessions[pair] = session
            return session
        case .supported:
            throw TranslatorError.languagePackMissing(pair.source, pair.target)
        default:
            throw TranslatorError.unsupported(pair.source, pair.target)
        }
    }
}
