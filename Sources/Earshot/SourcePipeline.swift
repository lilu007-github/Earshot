import AVFoundation
import FluidAudio

/// Loads the FluidAudio models once per app run. Files are cached in ~/Library/Application Support/FluidAudio after the first download.
actor ModelLibrary {
    static let shared = ModelLibrary()
    private var asr: AsrManager?

    func asrManager() async throws -> AsrManager {
        if let asr { return asr }
        let models = try await AsrModels.downloadAndLoad(version: .v2)  // English-only, most accurate
        let manager = AsrManager()
        try await manager.loadModels(models)
        asr = manager
        return manager
    }

    func sortformerModels() async throws -> SortformerModels {
        try await SortformerModels.loadFromHuggingFace(config: SpeakerTracker.config)
    }
}

/// Everything that happens to one audio source: Apple's live preview, speaker diarization,
/// and the accurate Parakeet pass that turns each finished sentence into final, speaker-labelled text.
final class SourcePipeline: @unchecked Sendable {
    struct Piece {
        let speaker: Int
        let text: String
        /// Seconds since the pipeline started.
        let start: Double
    }

    enum Event {
        case volatile(String)
        case pending(id: UUID, text: String)
        case committed(id: UUID, pieces: [Piece])
    }

    private struct Utterance {
        let id: UUID
        let text: String
        let start: Double
        let end: Double
    }

    /// How long a commit waits for diarization to catch up before using tentative labels.
    private static let diarizationWait: TimeInterval = 3
    /// Apple's sentence boundaries are approximate, so the cut is placed at the quietest
    /// moment within this window around the reported end.
    private static let cutSearch = (before: 0.15, after: 0.5)
    /// Audio before a sentence that is still read, in case Apple clipped its first word.
    private static let maxLeadIn = 2.0

    private let transcriber = LiveTranscriber()
    private let tracker: SpeakerTracker
    private let asr: AsrManager
    private let floatConverter = PCMConverter.float16kMono()
    private let onEvent: (Event) -> Void
    private let utterances: AsyncStream<Utterance>
    private let utteranceInput: AsyncStream<Utterance>.Continuation
    private var commitTask: Task<Void, Never>?
    /// Where the previous sentence's audio ended. Windows never overlap, so no word is read twice.
    private var lastCut = 0.0
    private var lastSpeaker = 0

    /// `onEvent` is called on the main queue, in order.
    init(tracker: SpeakerTracker, asr: AsrManager, onEvent: @escaping (Event) -> Void) {
        self.tracker = tracker
        self.asr = asr
        self.onEvent = onEvent
        (utterances, utteranceInput) = AsyncStream<Utterance>.makeStream()
    }

    func start(locale: Locale) async throws {
        commitTask = Task { [self] in
            for await utterance in utterances {
                let pieces = await commit(utterance)
                emit(.committed(id: utterance.id, pieces: pieces))
            }
        }
        try await transcriber.start(locale: locale) { [self] text, isFinal, start, end in
            guard isFinal else {
                emit(.volatile(text))
                return
            }
            let utterance = Utterance(id: UUID(), text: text, start: start, end: end)
            emit(.pending(id: utterance.id, text: text))
            utteranceInput.yield(utterance)
        }
    }

    /// Called on the capture thread.
    func append(_ buffer: AVAudioPCMBuffer) {
        transcriber.append(buffer)
        if let samples = floatConverter.samples(from: buffer) {
            tracker.append(samples)
        }
    }

    /// Flushes the last sentence through every stage.
    func finish() async {
        await transcriber.stop()
        tracker.finish()
        utteranceInput.finish()
        await commitTask?.value
    }

    private func emit(_ event: Event) {
        DispatchQueue.main.async { self.onEvent(event) }
    }

    // MARK: - Commit

    private func commit(_ utterance: Utterance) async -> [Piece] {
        let deadline = Date.now.addingTimeInterval(Self.diarizationWait)
        while tracker.confirmedSeconds < utterance.end + Self.cutSearch.after, !tracker.isFinished, Date.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }

        let start = max(lastCut, utterance.start - Self.maxLeadIn)
        let (searchAudio, turns) = tracker.snapshot(from: start, to: utterance.end + Self.cutSearch.after)
        let cut = SentenceAligner.quietestTime(in: searchAudio, offset: start,
                                               from: max(start, utterance.end - Self.cutSearch.before),
                                               to: utterance.end + Self.cutSearch.after)
        let audio = Array(searchAudio.prefix(max(0, Int((cut - start) * SpeakerTracker.sampleRate))))
        lastCut = cut

        let words = await recognizeWords(audio, offset: start)
        let pieces: [Piece]
        if words.isEmpty {
            // Parakeet heard nothing; keep Apple's text so nothing is lost.
            let text = utterance.text.trimmingCharacters(in: .whitespaces)
            let speaker = SentenceAligner.dominantSpeaker(in: turns, from: utterance.start, to: utterance.end) ?? lastSpeaker
            pieces = text.isEmpty ? [] : [Piece(speaker: speaker, text: text, start: utterance.start)]
        } else {
            let fallback = SentenceAligner.dominantSpeaker(in: turns, from: start, to: cut) ?? lastSpeaker
            let labelled = SentenceAligner.label(words, turns: turns, fallback: fallback)
            pieces = SentenceAligner.borrowFinalPunctuation(SentenceAligner.group(labelled, defaultSpeaker: lastSpeaker),
                                                            from: utterance.text)
        }
        if let last = pieces.last { lastSpeaker = last.speaker }
        return pieces
    }

    private func recognizeWords(_ audio: [Float], offset: Double) async -> [SentenceAligner.Word] {
        guard audio.count >= Int(0.3 * SpeakerTracker.sampleRate) else { return [] }
        // Parakeet needs at least a second of input; pad short clips with silence.
        var padded = audio
        let minimum = Int(SpeakerTracker.sampleRate)
        if padded.count < minimum { padded += [Float](repeating: 0, count: minimum - padded.count) }

        var state = TdtDecoderState.make()
        guard let result = try? await asr.transcribe(padded, decoderState: &state),
              let tokens = result.tokenTimings else { return [] }
        return SentenceAligner.words(
            from: tokens.map { SentenceAligner.Token(text: $0.token, start: $0.startTime, end: $0.endTime) },
            offset: offset)
    }
}
