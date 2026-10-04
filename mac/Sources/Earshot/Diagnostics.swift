import Foundation
import OSLog

/// Earshot's log, readable in Console.app (subsystem com.luli.Earshot) and exported with "Export Diagnostics".
/// Never log what people said: transcripts stay private.
enum Log {
    static let subsystem = "com.luli.Earshot"
    static let recording = Logger(subsystem: subsystem, category: "recording")
    static let models = Logger(subsystem: subsystem, category: "models")
    static let audio = Logger(subsystem: subsystem, category: "audio")
    static let translation = Logger(subsystem: subsystem, category: "translation")
    static let storage = Logger(subsystem: subsystem, category: "storage")
}

/// A plain-text report for troubleshooting: versions, settings, devices, models, and this run's log.
enum Diagnostics {
    @MainActor
    static func report(store: TranscriptStore, logLimit: Int = 2_000) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "development"
        let build = info["CFBundleVersion"] as? String ?? "-"
        var lines = [
            "Earshot diagnostics — \(Date.now.formatted(.iso8601))",
            "",
            "Earshot \(version) (\(build))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Languages: \(Locale.preferredLanguages.joined(separator: ", "))",
            "",
            "Settings",
            "  language: \(store.languageChoice?.rawValue ?? "automatic"), translate: \(store.showTranslation) into \(store.translationTarget.rawValue)",
            "  microphone: \(store.captureMicrophone) (\(store.microphoneUID ?? "automatic")), system audio: \(store.captureSystemAudio)",
            "  echo removal: \(store.removeSpeakerEcho), save audio: \(store.saveAudio), voice profile: \(store.voiceProfile != nil)",
            "  speak to meeting: \(store.speakTranslation) into \(store.spokenLanguage.rawValue), output: \(store.speechOutputUID ?? "automatic")",
            "  summaries: automatic \(store.summarizeWhenDone), style \(store.summaryStyle.rawValue); auto stop: \(store.autoStopMinutes) min",
            "  voices: recognize \(store.recognizeVoices), \(store.voiceLibrary.voices.count) known; custom words: \(store.wordReplacements.count); calendar naming: \(store.nameFromCalendar)",
            "  Claude: key \(store.claudeAPIKey?.isEmpty == false ? "set" : "not set"), polish \(store.polishWithClaude), summaries \(store.useClaudeForAI), model \(store.claudeModel.rawValue)",
            "  status: \(store.status)",
            "",
            "Input devices: \(AudioInputDevices.all().map(\.name).joined(separator: ", "))",
            "Output devices: \(AudioOutputDevices.all().map(\.name).joined(separator: ", "))",
            "Models: " + Storage.models().map { "\($0.folder.lastPathComponent) \(Storage.format($0.bytes))" }.joined(separator: ", "),
            "Transcripts: \(store.library.sessions.count)",
            "",
            "Log (this run)",
        ]
        lines += recentLog(limit: logLimit)
        return lines.joined(separator: "\n")
    }

    /// This process's log entries from Earshot's subsystem, oldest first.
    static func recentLog(limit: Int) -> [String] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier) else { return ["(log unavailable)"] }
        let predicate = NSPredicate(format: "subsystem == %@", Log.subsystem)
        guard let entries = try? store.getEntries(matching: predicate) else { return ["(log unavailable)"] }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withTime, .withColonSeparatorInTime, .withFractionalSeconds]
        let lines = entries.compactMap { $0 as? OSLogEntryLog }.map { entry in
            "  \(formatter.string(from: entry.date)) [\(entry.category)] \(entry.composedMessage)"
        }
        return Array(lines.suffix(limit))
    }
}
