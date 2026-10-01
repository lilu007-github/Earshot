import AVFoundation
import Observation
import SwiftUI

enum AudioSource: CaseIterable {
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

/// A voice found by diarization. Slots are per source, so the same slot number on the
/// microphone and on system audio are different people.
struct SpeakerKey: Hashable {
    let source: AudioSource
    let slot: Int
}

struct Speaker {
    let number: Int
    var name: String?

    var displayName: String { name ?? "Speaker \(number)" }

    var color: Color {
        let palette: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown, .indigo]
        return palette[(number - 1) % palette.count]
    }
}

struct TranscriptEntry: Identifiable {
    let id = UUID()
    let speaker: SpeakerKey
    let startedAt: Date
    var text: String
    var lastUpdate: Date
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

@MainActor
@Observable
final class TranscriptStore {
    enum Status: Equatable {
        case idle
        case preparing(String)
        case running
        case failed(String)
    }

    /// The same speaker continues one paragraph unless they pause longer than this.
    private static let paragraphGap: TimeInterval = 10
    private static let localeID = "en-US"

    var status: Status = .idle
    var entries: [TranscriptEntry] = []
    var speakers: [SpeakerKey: Speaker] = [:]
    var previews: [AudioSource: LivePreview] = [:]
    var captureMicrophone = true
    var captureSystemAudio = true
    private(set) var sessionStart: Date?

    private var pipelines: [AudioSource: SourcePipeline] = [:]
    private var pipelineStart = Date.now
    private var microphone: MicrophoneCapture?
    private var systemAudio: SystemAudioCapture?

    var isRunning: Bool { status == .running }
    var isBusy: Bool { if case .preparing = status { true } else { false } }

    var plainText: String {
        entries
            .map { "\(speakers[$0.speaker]?.displayName ?? "Speaker"): \($0.text)" }
            .joined(separator: "\n\n")
    }

    func speaker(for key: SpeakerKey) -> Speaker {
        speakers[key] ?? Speaker(number: 0)
    }

    func rename(_ key: SpeakerKey, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        speakers[key]?.name = trimmed.isEmpty ? nil : trimmed
    }

    func start() async {
        guard !isRunning, !isBusy, captureMicrophone || captureSystemAudio else { return }

        do {
            status = .preparing("Loading Apple speech model…")
            let locale = try await LiveTranscriber.prepare(localeID: Self.localeID)

            status = .preparing("Loading Parakeet and speaker models (the first run downloads ~700 MB)…")
            let asr = try await ModelLibrary.shared.asrManager()

            if captureMicrophone {
                status = .preparing("Waiting for microphone access…")
                guard await MicrophoneCapture.requestPermission() else { throw MicrophoneError.permissionDenied }
            }

            status = .preparing("Starting…")
            let sources = AudioSource.allCases.filter { $0 == .microphone ? captureMicrophone : captureSystemAudio }
            for source in sources {
                let tracker = SpeakerTracker(models: try await ModelLibrary.shared.sortformerModels())
                let pipeline = SourcePipeline(tracker: tracker, asr: asr) { [weak self] event in
                    MainActor.assumeIsolated { self?.handle(event, from: source) }
                }
                try await pipeline.start(locale: locale)
                pipelines[source] = pipeline
            }

            pipelineStart = .now
            if let pipeline = pipelines[.microphone] {
                let capture = MicrophoneCapture()
                microphone = capture
                try capture.start { pipeline.append($0) }
            }
            if let pipeline = pipelines[.system] {
                let capture = SystemAudioCapture()
                systemAudio = capture
                try capture.start { pipeline.append($0) }
            }

            if sessionStart == nil { sessionStart = pipelineStart }
            status = .running
        } catch {
            await teardown()
            status = .failed(error.localizedDescription)
        }
    }

    func stop() async {
        guard isRunning else { return }
        status = .preparing("Finishing…")
        await teardown()
        status = .idle
    }

    func clear() {
        guard !isRunning, !isBusy else { return }
        entries.removeAll()
        speakers.removeAll()
        previews.removeAll()
        sessionStart = nil
    }

    private func teardown() async {
        microphone?.stop()
        systemAudio?.stop()
        microphone = nil
        systemAudio = nil
        for pipeline in pipelines.values {
            await pipeline.finish()
        }
        pipelines.removeAll()

        // Let events already queued on the main thread land before clearing the previews.
        await Task.yield()
        previews.removeAll()
    }

    private func handle(_ event: SourcePipeline.Event, from source: AudioSource) {
        switch event {
        case .volatile(let text):
            previews[source, default: LivePreview()].volatile = text
        case .pending(let id, let text):
            previews[source, default: LivePreview()].pending.append((id, text))
            previews[source]?.volatile = ""
        case .committed(let id, let pieces):
            previews[source]?.pending.removeAll { $0.id == id }
            for piece in pieces {
                add(piece, from: source)
            }
        }
    }

    private func add(_ piece: SourcePipeline.Piece, from source: AudioSource) {
        guard !piece.text.isEmpty else { return }
        let key = SpeakerKey(source: source, slot: piece.speaker)
        if speakers[key] == nil {
            speakers[key] = Speaker(number: speakers.count + 1)
        }

        let time = pipelineStart.addingTimeInterval(piece.start)
        if let last = entries.indices.last, entries[last].speaker == key,
           time.timeIntervalSince(entries[last].lastUpdate) < Self.paragraphGap {
            entries[last].text += " " + continuing(entries[last].text, with: piece.text)
            entries[last].lastUpdate = max(time, entries[last].lastUpdate)
        } else {
            entries.append(TranscriptEntry(speaker: key, startedAt: time, text: piece.text, lastUpdate: time))
        }
    }

    /// A sentence split across two clips comes back as "just" + "Small talk."; lowercase the join.
    private func continuing(_ previous: String, with next: String) -> String {
        guard let end = previous.last, !".?!".contains(end),
              let firstWord = next.split(separator: " ").first,
              !firstWord.hasPrefix("I'"), firstWord != "I",
              firstWord.dropFirst().allSatisfy({ !$0.isUppercase }) else { return next }
        return next.prefix(1).lowercased() + next.dropFirst()
    }
}
