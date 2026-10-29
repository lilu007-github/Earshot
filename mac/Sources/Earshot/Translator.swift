import AppKit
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

    /// A session moved between tasks. `TranslationSession` isn't `Sendable`, but it is only ever used by one
    /// request at a time: `run` queues every request for a pair behind the one before.
    private final class Shared: @unchecked Sendable {
        let session: TranslationSession
        init(_ session: TranslationSession) { self.session = session }
    }

    /// One session per language pair, created once even when several requests arrive together: the actor
    /// is reentrant, so without this two first requests each created a session and one replaced the other
    /// while it was still translating.
    private var sessions: [Pair: Task<Shared, Error>] = [:]
    /// The last request queued per pair: a session translates one text at a time.
    private var queues: [Pair: Task<Void, Never>] = [:]

    func translate(_ text: String, from source: TranscriptionLanguage, to target: TranscriptionLanguage) async throws -> String {
        guard source != target else { return text }
        do {
            return try await run(text, Pair(source: source, target: target))
        } catch TranslatorError.unsupported where source != .english && target != .english {
            // Apple can't translate every pair directly (Cantonese → Chinese); go through English.
            let english = try await run(text, Pair(source: source, target: .english))
            return try await run(english, Pair(source: .english, target: target))
        }
    }

    /// Translates after every earlier request for the same pair has finished.
    private func run(_ text: String, _ pair: Pair) async throws -> String {
        let session = try await session(for: pair)
        let previous = queues[pair]
        let job = Task { () async throws -> String in
            await previous?.value
            return try await session.session.translate(text).targetText
        }
        queues[pair] = Task { _ = try? await job.value }
        return try await job.value
    }

    private func session(for pair: Pair) async throws -> Shared {
        if let existing = sessions[pair] { return try await existing.value }
        let creating = Task { () async throws -> Shared in
            let source = Locale.Language(identifier: pair.source.translationCode)
            let target = Locale.Language(identifier: pair.target.translationCode)
            switch await LanguageAvailability().status(from: source, to: target) {
            case .installed:
                return Shared(TranslationSession(installedSource: source, target: target))
            case .supported:
                throw TranslatorError.languagePackMissing(pair.source, pair.target)
            default:
                throw TranslatorError.unsupported(pair.source, pair.target)
            }
        }
        sessions[pair] = creating
        do {
            return try await creating.value
        } catch {
            sessions[pair] = nil   // try again next time (a language pack may have been downloaded meanwhile)
            throw error
        }
    }
}

/// Opens panes of System Settings the user needs for Earshot to work.
enum SystemSettingsLink {
    /// General → Language & Region, where Translation Languages are downloaded.
    static let translationLanguages = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")!

    /// Privacy & Security, with Microphone and Screen & System Audio Recording.
    static let privacy = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!
    /// Apple Intelligence & Siri.
    static let appleIntelligence = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!

    @MainActor static func openTranslationLanguages() {
        NSWorkspace.shared.open(translationLanguages)
    }

    @MainActor static func openPrivacy() {
        NSWorkspace.shared.open(privacy)
    }

    @MainActor static func openAppleIntelligence() {
        NSWorkspace.shared.open(appleIntelligence)
    }
}
