import AVFoundation
import FluidAudio

/// Loads the FluidAudio models once per app run. Files are cached in ~/.cache/fluidaudio after the first download.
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

    private struct Word {
        let text: String
        let time: Double
        var speaker: Int?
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
        let cut = quietestTime(in: searchAudio, offset: start,
                               from: max(start, utterance.end - Self.cutSearch.before),
                               to: utterance.end + Self.cutSearch.after)
        let audio = Array(searchAudio.prefix(max(0, Int((cut - start) * SpeakerTracker.sampleRate))))
        lastCut = cut

        let words = await recognizeWords(audio, offset: start)
        let pieces: [Piece]
        if words.isEmpty {
            // Parakeet heard nothing; keep Apple's text so nothing is lost.
            let text = utterance.text.trimmingCharacters(in: .whitespaces)
            pieces = text.isEmpty ? [] : [Piece(speaker: dominantSpeaker(in: turns, from: utterance.start, to: utterance.end),
                                                text: text, start: utterance.start)]
        } else {
            var labelled = group(label(words, turns: turns, fallback: dominantSpeaker(in: turns, from: start, to: cut)))
            // Parakeet often drops the final punctuation on short clips; borrow Apple's.
            if let last = labelled.indices.last, let mark = utterance.text.last, ".?!".contains(mark),
               let end = labelled[last].text.last, !end.isPunctuation,
               lastWord(of: labelled[last].text) == lastWord(of: utterance.text) {
                labelled[last] = Piece(speaker: labelled[last].speaker, text: labelled[last].text + String(mark),
                                       start: labelled[last].start)
            }
            pieces = labelled
        }
        if let last = pieces.last { lastSpeaker = last.speaker }
        return pieces
    }

    private func recognizeWords(_ audio: [Float], offset: Double) async -> [Word] {
        guard audio.count >= Int(0.3 * SpeakerTracker.sampleRate) else { return [] }
        // Parakeet needs at least a second of input; pad short clips with silence.
        var padded = audio
        let minimum = Int(SpeakerTracker.sampleRate)
        if padded.count < minimum { padded += [Float](repeating: 0, count: minimum - padded.count) }

        var state = TdtDecoderState.make()
        guard let result = try? await asr.transcribe(padded, decoderState: &state),
              let tokens = result.tokenTimings else { return [] }

        // Tokens that start with a space (or SentencePiece's ▁) begin a new word; punctuation attaches.
        var words: [(text: String, start: Double, end: Double)] = []
        for token in tokens {
            let text = token.token.replacingOccurrences(of: "▁", with: " ")
            if text.hasPrefix(" ") || words.isEmpty {
                words.append((text, token.startTime, token.endTime))
            } else {
                words[words.count - 1].text += text
                words[words.count - 1].end = token.endTime
            }
        }
        return words
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { Word(text: $0.text, time: offset + ($0.start + $0.end) / 2) }
    }

    /// Gives each word the speaker talking at that moment, then smooths out one-word blips.
    private func label(_ words: [Word], turns: [SpeakerTurn], fallback: Int) -> [Word] {
        var words = words
        for i in words.indices {
            let t = words[i].time
            if let turn = turns.filter({ $0.start <= t && t <= $0.end }).max(by: { ($0.end - $0.start) < ($1.end - $1.start) }) {
                words[i].speaker = turn.speaker
            } else if let nearest = turns.min(by: { distance(t, $0) < distance(t, $1) }), distance(t, nearest) < 1 {
                words[i].speaker = nearest.speaker
            }
        }

        // Unlabelled words inherit from their neighbours.
        var previous: Int? = nil
        for i in words.indices {
            if let speaker = words[i].speaker { previous = speaker } else { words[i].speaker = previous }
        }
        var next: Int? = nil
        for i in words.indices.reversed() {
            if let speaker = words[i].speaker { next = speaker } else { words[i].speaker = next ?? fallback }
        }

        // A single word sandwiched between the same speaker is almost always a labelling error.
        if words.count >= 3 {
            for i in 1..<(words.count - 1)
            where words[i - 1].speaker == words[i + 1].speaker && words[i].speaker != words[i - 1].speaker {
                words[i].speaker = words[i - 1].speaker
            }
        }
        return words
    }

    /// Parakeet sometimes writes the pronoun as a lowercase "i" ("i it's", "i'm").
    private static func tidy(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
            .split(separator: " ", omittingEmptySubsequences: false)
            .map { word in
                let bare = word.trimmingCharacters(in: .punctuationCharacters)
                return bare == "i" || bare.hasPrefix("i'") ? word.replacingCharacters(in: word.range(of: "i")!, with: "I") : String(word)
            }
            .joined(separator: " ")
    }

    private func group(_ words: [Word]) -> [Piece] {
        var pieces: [Piece] = []
        var text = ""
        var speaker = words.first?.speaker ?? lastSpeaker
        var start = words.first?.time ?? 0
        for word in words {
            let wordSpeaker = word.speaker ?? speaker
            if wordSpeaker != speaker, !text.isEmpty {
                pieces.append(Piece(speaker: speaker, text: Self.tidy(text), start: start))
                text = ""
                start = word.time
            }
            speaker = wordSpeaker
            text += word.text
        }
        if !text.isEmpty {
            pieces.append(Piece(speaker: speaker, text: Self.tidy(text), start: start))
        }
        return pieces
    }

    private func lastWord(of text: String) -> String {
        text.split(separator: " ").last.map { $0.lowercased().filter(\.isLetter) } ?? ""
    }

    /// The centre of the quietest 20 ms frame between two times, where cutting cannot split a word.
    private func quietestTime(in audio: [Float], offset: Double, from lower: Double, to upper: Double) -> Double {
        let frame = Int(0.02 * SpeakerTracker.sampleRate)
        let first = max(0, Int((lower - offset) * SpeakerTracker.sampleRate))
        let last = min(audio.count, Int((upper - offset) * SpeakerTracker.sampleRate)) - frame
        guard first <= last else { return min(upper, offset + Double(audio.count) / SpeakerTracker.sampleRate) }

        var best = (energy: Float.infinity, index: first)
        for index in stride(from: first, through: last, by: frame / 2) {
            var energy: Float = 0
            for sample in audio[index..<(index + frame)] { energy += sample * sample }
            if energy < best.energy { best = (energy, index) }
        }
        return offset + Double(best.index + frame / 2) / SpeakerTracker.sampleRate
    }

    private func dominantSpeaker(in turns: [SpeakerTurn], from start: Double, to end: Double) -> Int {
        var overlap: [Int: Double] = [:]
        for turn in turns {
            overlap[turn.speaker, default: 0] += max(0, min(end, turn.end) - max(start, turn.start))
        }
        return overlap.max { $0.value < $1.value }?.key ?? lastSpeaker
    }

    private func distance(_ t: Double, _ turn: SpeakerTurn) -> Double {
        t < turn.start ? turn.start - t : max(0, t - turn.end)
    }
}
