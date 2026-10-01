import SwiftUI

enum AudioSource: String, CaseIterable, Codable {
    case microphone
    case system

    var label: String {
        switch self {
        case .microphone: "Microphone"
        case .system: "System Audio"
        }
    }

    var systemImage: String {
        switch self {
        case .microphone: "mic"
        case .system: "speaker.wave.2"
        }
    }
}

/// A voice found by diarization. Diarization starts over on every Start and slots are per source,
/// so the same slot in another run or on the other source is a different speaker.
struct SpeakerKey: Hashable, Codable {
    let run: Int
    let source: AudioSource
    let slot: Int
}

struct Speaker: Codable {
    let number: Int
    var name: String?

    var displayName: String { name ?? "Speaker \(number)" }

    var color: Color {
        let palette: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown, .indigo]
        return palette[max(number - 1, 0) % palette.count]
    }
}

struct TranscriptEntry: Identifiable, Codable {
    var id = UUID()
    let speaker: SpeakerKey
    let startedAt: Date
    var text: String
    var lastUpdate: Date
}

/// One recording, possibly spanning several Start/Stop runs. Saved as one JSON file.
struct TranscriptSession: Identifiable, Codable {
    var id = UUID()
    var createdAt = Date.now
    /// When audio first started; transcript timestamps count from here.
    var startedAt: Date?
    var entries: [TranscriptEntry] = []
    var speakers: [SpeakerKey: Speaker] = [:]
    var runs = 0

    var title: String {
        (startedAt ?? createdAt).formatted(date: .abbreviated, time: .shortened)
    }

    var preview: String {
        entries.first?.text ?? "Empty transcript"
    }

    var duration: TimeInterval {
        guard let start = startedAt, let end = entries.map(\.lastUpdate).max() else { return 0 }
        return end.timeIntervalSince(start)
    }

    func speaker(for key: SpeakerKey) -> Speaker {
        speakers[key] ?? Speaker(number: 0)
    }

    func plainText(clean: Bool) -> String {
        entries
            .map { (speaker(for: $0.speaker).displayName, clean ? TextCleaner.clean($0.text) : $0.text) }
            .filter { !$0.1.isEmpty }
            .map { "\($0.0): \($0.1)" }
            .joined(separator: "\n\n")
    }
}

/// Text Apple has recognized but the accurate pass has not finalized yet.
struct LivePreview {
    var pending: [(id: UUID, text: String)] = []
    var volatile = ""

    var text: String {
        (pending.map(\.text) + [volatile])
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
