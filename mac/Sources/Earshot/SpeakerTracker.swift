import FluidAudio
import Foundation

struct SpeakerTurn {
    let speaker: Int
    let start: Double
    let end: Double
}

/// Keeps the recent 16 kHz audio of one source and runs streaming speaker diarization over it.
/// All state lives on one serial queue; the public methods are safe to call from any thread.
final class SpeakerTracker: @unchecked Sendable {
    static let sampleRate = 16_000.0
    /// Audio older than this is dropped; commits only ever look a few seconds back.
    private static let keepSeconds = 120.0

    private let queue = DispatchQueue(label: "Earshot.SpeakerTracker", qos: .userInitiated)
    private let diarizer: SortformerDiarizer
    private var samples: [Float] = []
    private var firstSampleIndex = 0
    private var diarizedSeconds = 0.0
    private var finished = false
    /// Whether a diarization failure has been logged this run: once is enough, and it would otherwise log at
    /// every chunk. Without any log, a failing model left the run "recording" with nothing ever committed.
    private var reportedFailure = false
    /// Whether a commit point behind the kept audio has been logged.
    private var reportedLag = false

    static let config = SortformerConfig.balancedV2
    static let modelName = "Sortformer"

    /// The speaker slot the enrolled voice was given, if any.
    let enrolledSlot: Int?

    /// With `enrollment` (the user's voice sample), the diarizer is primed so that voice gets its own slot,
    /// reported as `enrolledSlot`.
    init(models: SortformerModels, enrollment: [Float]? = nil) {
        diarizer = SortformerDiarizer(config: Self.config)
        diarizer.initialize(models: models)
        if let enrollment, !enrollment.isEmpty {
            enrolledSlot = (try? diarizer.enrollSpeaker(withAudio: enrollment, named: "Me"))?.index
        } else {
            enrolledSlot = nil
        }
    }

    /// Seconds of audio whose speaker labels are final.
    var confirmedSeconds: Double { queue.sync { diarizedSeconds } }
    /// Seconds of audio received so far.
    var receivedSeconds: Double { queue.sync { Double(firstSampleIndex + samples.count) / Self.sampleRate } }
    var isFinished: Bool { queue.sync { finished } }

    func append(_ chunk: [Float]) {
        queue.async { [self] in
            guard !finished else { return }
            samples.append(contentsOf: chunk)
            let limit = Int((Self.keepSeconds + 60) * Self.sampleRate)
            if samples.count > limit {
                let drop = samples.count - Int(Self.keepSeconds * Self.sampleRate)
                samples.removeFirst(drop)
                firstSampleIndex += drop
            }
            do {
                _ = try diarizer.process(samples: chunk, sourceSampleRate: nil)
            } catch {
                if !reportedFailure {
                    reportedFailure = true
                    Log.audio.error("Speaker separation failed; no sentence can be finalized: \(error.localizedDescription, privacy: .public)")
                }
            }
            updateDiarizedSeconds()
        }
    }

    /// Flushes the diarizer so the last words get speaker labels too.
    func finish() {
        queue.sync {
            guard !finished else { return }
            _ = try? diarizer.finalizeSession()
            updateDiarizedSeconds()
            finished = true
        }
    }

    /// Audio and speaker turns between two times (seconds since the first sample).
    func snapshot(from start: Double, to end: Double) -> (audio: [Float], turns: [SpeakerTurn]) {
        queue.sync {
            if Int(start * Self.sampleRate) < firstSampleIndex, !reportedLag {
                // The audio from `start` is gone (commits fell more than the kept window behind): what is
                // returned begins later than asked, so word times and speakers will be off until it catches up.
                reportedLag = true
                Log.audio.error("Commits fell \(Int(Double(self.firstSampleIndex) / Self.sampleRate - start), privacy: .public) s behind the kept audio")
            }
            let lower = max(Int(start * Self.sampleRate) - firstSampleIndex, 0)
            let upper = min(Int(end * Self.sampleRate) - firstSampleIndex, samples.count)
            let audio = lower < upper ? Array(samples[lower..<upper]) : []

            var turns: [SpeakerTurn] = []
            for (index, speaker) in diarizer.timeline.speakers {
                for segment in speaker.finalizedSegments + speaker.tentativeSegments {
                    let turn = SpeakerTurn(speaker: index, start: Double(segment.startTime), end: Double(segment.endTime))
                    if turn.end > start && turn.start < end { turns.append(turn) }
                }
            }
            return (audio, turns.sorted { $0.start < $1.start })
        }
    }

    /// True if diarization, tentative labels included, hears anyone speaking after `time`; only `speakers`,
    /// when given.
    func hasSpeech(after time: Double, by speakers: Set<Int>? = nil) -> Bool {
        queue.sync {
            diarizer.timeline.speakers.contains { index, speaker in
                (speakers?.contains(index) ?? true)
                    && (speaker.finalizedSegments + speaker.tentativeSegments).contains { Double($0.endTime) > time }
            }
        }
    }

    /// The most recent audio (up to `maxSeconds`) in which `speaker` was talking, oldest first.
    func audio(of speaker: Int, maxSeconds: Double) -> [Float] {
        queue.sync {
            guard let segments = diarizer.timeline.speakers[speaker]?.finalizedSegments else { return [] }
            var pieces: [ArraySlice<Float>] = []
            var total = 0
            let limit = Int(maxSeconds * Self.sampleRate)
            for segment in segments.sorted(by: { $0.startTime > $1.startTime }) where total < limit {
                let lower = max(Int(Double(segment.startTime) * Self.sampleRate) - firstSampleIndex, 0)
                let upper = min(Int(Double(segment.endTime) * Self.sampleRate) - firstSampleIndex, samples.count)
                guard lower < upper else { continue }
                let slice = samples[max(lower, upper - (limit - total))..<upper]
                pieces.append(slice)
                total += slice.count
            }
            return pieces.reversed().flatMap { $0 }
        }
    }

    private func updateDiarizedSeconds() {
        diarizedSeconds = Double(diarizer.numFramesProcessed) * Double(Self.config.frameDurationSeconds)
    }
}
