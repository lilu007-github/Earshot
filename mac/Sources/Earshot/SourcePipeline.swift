import AVFoundation
import FluidAudio

/// Loads each value once per app run, by key: a second request that arrives while the first is loading waits
/// for that load instead of starting another (two simultaneous loads of the same Core ML model corrupted memory,
/// LESSONS #33), and a failed load is forgotten so it can be tried again. The task is stored before the first
/// `await`, which is what makes this safe inside a reentrant actor.
actor LoadOnce<Key: Hashable, Value: Sendable> {
    private var loading: [Key: Task<Value, Error>] = [:]

    func value(for key: Key, load: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if let task = loading[key] { return try await task.value }
        let task = Task { try await load() }
        loading[key] = task
        do {
            return try await task.value
        } catch {
            loading[key] = nil   // try again next time
            throw error
        }
    }
}

/// Sortformer's Core ML models, loaded once and shared by every `SpeakerTracker`: the trackers keep their own
/// state and only run predictions on the models, which Core ML allows from any thread.
extension SortformerModels: @retroactive @unchecked Sendable {}

/// Loads the FluidAudio models once per app run. Files are cached in ~/Library/Application Support/FluidAudio after the first download.
/// Every model goes through `LoadOnce`: Sortformer once didn't, and each Start loaded it once per source, with the
/// setup assistant's Download able to start a second load of it over the first.
actor ModelLibrary {
    static let shared = ModelLibrary()
    private let asr = LoadOnce<TranscriptionLanguage, AsrManager>()
    private let senseVoiceModels = LoadOnce<Int, SenseVoiceModels>()
    /// Managers by SenseVoice language id (0 detects the language); they share one set of loaded models.
    private let senseVoice = LoadOnce<Int32, SenseVoiceManager>()
    private let sortformer = LoadOnce<Int, SortformerModels>()

    /// The Parakeet model for English or Japanese, downloaded the first time that language is used.
    func asrManager(for language: TranscriptionLanguage, progress: ProgressHandler? = nil) async throws -> AsrManager {
        guard let version = language.parakeetModel else { preconditionFailure("\(language) has no Parakeet model") }
        return try await asr.value(for: language) {
            Log.models.info("Loading Parakeet for \(language.rawValue, privacy: .public)")
            let models = try await Self.withFallback { try await AsrModels.downloadAndLoad(version: version, progressHandler: progress) }
            let manager = AsrManager()
            try await manager.loadModels(models)
            return manager
        }
    }

    /// SenseVoice, for Chinese and for detecting the language in "Automatic"; with `language`, one told to read
    /// that language instead of guessing (re-reading a sentence it guessed as a language the user doesn't speak).
    /// Every manager uses the same loaded models, so a forced one costs no second load (LESSONS #33).
    func senseVoiceManager(progress: ProgressHandler? = nil, language: TranscriptionLanguage? = nil) async throws -> SenseVoiceManager {
        let id = language?.senseVoiceLanguageID ?? 0
        return try await senseVoice.value(for: id) {
            let models = try await self.senseVoiceModels.value(for: 0) {
                try await Self.withFallback { try await SenseVoiceModels.downloadAndLoad(progressHandler: progress) }
            }
            return SenseVoiceManager(models: models, language: id, textNorm: SenseVoiceRecognizer.punctuatedTextNorm)
        }
    }

    /// The recognizer for a fixed language.
    func recognizer(for language: TranscriptionLanguage, progress: ProgressHandler? = nil) async throws -> any SpeechRecognizing {
        if language.parakeetModel != nil {
            return ParakeetRecognizer(language: language, asr: try await asrManager(for: language, progress: progress))
        }
        return SenseVoiceRecognizer(manager: try await senseVoiceManager(progress: progress), fixedLanguage: language,
                                    forced: { try? await ModelLibrary.shared.senseVoiceManager(language: $0) })
    }

    /// Sortformer, shared by every `SpeakerTracker` (the trackers keep their own state; the models are read-only).
    func sortformerModels(progress: ProgressHandler? = nil) async throws -> SortformerModels {
        try await sortformer.value(for: 0) {
            try await Self.withFallback { try await SortformerModels.loadFromHuggingFace(config: SpeakerTracker.config, progressHandler: progress) }
        }
    }

    /// Runs a model load; if it fails, tries once more from the other host (Hugging Face or its mirror), which
    /// then stays the host for this run. Fails with a plain explanation when neither works.
    static func withFallback<T: Sendable>(_ load: @Sendable () async throws -> T) async throws -> T {
        do {
            return try await load()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let other = ModelSource.fallback(for: ModelRegistry.baseURL)
            Log.models.error("Model load failed (\(error.localizedDescription, privacy: .public)); trying \(other, privacy: .public)")
            ModelRegistry.baseURL = other
            do {
                return try await load()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw ModelDownloadError(underlying: error.localizedDescription)
            }
        }
    }

    /// The status line for a model being fetched or prepared.
    static func status(of model: String, _ progress: DownloadProgress) -> String {
        switch progress.phase {
        case .listing: String(localized: "Checking \(model)…")
        case .downloading: String(localized: "Downloading \(model)… \(Int((progress.fractionCompleted * 100).rounded()))%")
        case .compiling: String(localized: "Preparing \(model)…")
        }
    }
}

/// Everything that happens to one audio source: Apple's live preview, speaker diarization,
/// and the accurate pass that turns each finished sentence into final, speaker-labelled text.
///
/// Sentences are delimited by diarization (a pause or a change of speaker), not by Apple's results:
/// Apple can hold back a "final" result for ten seconds or more, spanning several speakers.
///
/// With automatic language detection, the recognizer reports each sentence's language, and Apple's
/// preview is restarted in a new language once two sentences in a row are in it.
final class SourcePipeline: @unchecked Sendable {
    struct Piece {
        let speaker: Int
        let text: String
        /// Seconds since the pipeline started.
        let start: Double
        var language: TranscriptionLanguage = .english
        /// The language the recognizer heard when a fixed language overrode it (`Recognition.heard`).
        var heard: TranscriptionLanguage? = nil
    }

    enum Event {
        /// Apple's text that is not finalized yet; replaces the previous preview.
        case preview(String)
        case committed([Piece])
        /// The live preview now follows this language (automatic detection only).
        case languageDetected(TranscriptionLanguage)
    }

    private static let pollInterval: Duration = .milliseconds(150)
    /// Sentences in a row in another language before the preview switches to it.
    private static let switchAfter = 2

    private let automatic: Bool
    private let recognizer: any SpeechRecognizing
    private let tracker: SpeakerTracker

    /// Recent audio of one speaker, for recognizing their voice while recording.
    func audio(ofSpeaker slot: Int, maxSeconds: Double) -> [Float] {
        tracker.audio(of: slot, maxSeconds: maxSeconds)
    }
    private let recorder: AudioFileRecorder?
    private let floatConverter = PCMConverter.float16kMono()
    private let onEvent: @MainActor @Sendable (Event) -> Void
    private var commitTask: Task<Void, Never>?
    private var lastSpeaker = 0
    private var previewLanguage: TranscriptionLanguage
    private var recentLanguages: [TranscriptionLanguage] = []

    /// Apple's results, the current preview transcriber, and how far the transcript is committed;
    /// shared by the capture thread, the results tasks, and the commit task.
    private let lock = NSLock()
    private var transcriber = LiveTranscriber()
    private var finalRuns: [SentenceAligner.TimedText] = []
    private var volatileRuns: [SentenceAligner.TimedText] = []
    /// Where the last committed sentence's audio ended. Windows never overlap, so no word is read twice.
    private var committedUntil = 0.0

    /// `previewLanguage` is the language Apple's preview starts in; with `automatic`, it follows what is
    /// detected. `onEvent` is called on the main queue, in order.
    init(previewLanguage: TranscriptionLanguage, automatic: Bool = false, recognizer: any SpeechRecognizing,
         tracker: SpeakerTracker, recorder: AudioFileRecorder? = nil, onEvent: @escaping @MainActor @Sendable (Event) -> Void) {
        self.previewLanguage = previewLanguage
        self.automatic = automatic
        self.recognizer = recognizer
        self.tracker = tracker
        self.recorder = recorder
        self.onEvent = onEvent
    }

    func start() async throws {
        let locale = try await LiveTranscriber.prepare(localeID: previewLanguage.appleLocaleID)
        try await startPreview(transcriber, locale: locale)
        commitTask = Task { [self] in await commitLoop() }
    }

    /// True while someone is talking after the last committed sentence. Diarization, not Apple's live text:
    /// Apple gives a whole phrase one time range ending about half a second late, so its last words linger in
    /// the preview after the sentence is committed and held spoken translations back (LESSONS #37).
    var isSpeaking: Bool { isSpeaking(by: nil) }

    /// The same, counting only `speakers` (diarization slots) when given.
    func isSpeaking(by speakers: Set<Int>?) -> Bool {
        tracker.hasSpeech(after: lock.withLock { committedUntil } + Self.speakingMargin, by: speakers)
    }

    /// How far past the committed cut a speaker turn must reach to count as new speech; the turn that was just
    /// committed can end a little after the cut.
    static let speakingMargin = 0.25

    private var latestLevel: Float = 0
    /// How loud the latest audio was, 0 (silent) to 1, for the level meter.
    var level: Float { lock.withLock { latestLevel } }

    /// Called on the capture thread.
    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { transcriber }.append(buffer)
        if let samples = floatConverter.samples(from: buffer) {
            let level = AudioLevel.meter(samples)
            lock.withLock { latestLevel = level }
            tracker.append(samples)
            recorder?.write(samples)
        }
    }

    /// Flushes the last sentence through every stage.
    func finish() async {
        await lock.withLock { transcriber }.stop()
        tracker.finish()
        await commitTask?.value
        recorder?.finish()
    }

    private func emit(_ event: Event) {
        DispatchQueue.main.async { self.onEvent(event) }
    }

    private func emitPreview() {
        let text = lock.withLock { SentenceAligner.previewText(finalRuns + volatileRuns, after: committedUntil) }
        emit(.preview(text))
    }

    // MARK: - Preview

    /// The transcriber's times count from its first buffer; its `timeOffset` (set when it is put in place, so the
    /// audio received while it started is counted too) converts them into session time.
    private func startPreview(_ transcriber: LiveTranscriber, locale: Locale) async throws {
        try await transcriber.start(locale: locale) { [weak self, weak transcriber] runs, isFinal in
            guard let self else { return }
            let offset = transcriber?.timeOffset ?? 0
            let shifted = runs.map { SentenceAligner.TimedText(text: $0.text, start: $0.start + offset, end: $0.end + offset) }
            self.lock.withLock {
                if isFinal {
                    self.finalRuns += shifted
                    self.volatileRuns = []
                } else {
                    self.volatileRuns = shifted
                }
            }
            self.emitPreview()
        }
    }

    /// Restarts Apple's preview in another language, continuing the same timeline.
    private func switchPreview(to language: TranscriptionLanguage) async {
        guard let locale = try? await LiveTranscriber.prepare(localeID: language.appleLocaleID) else { return }
        let replacement = LiveTranscriber()
        guard (try? await startPreview(replacement, locale: locale)) != nil else { return }
        // The offset is taken at the swap, not before the start: starting the analyzer takes hundreds of
        // milliseconds of audio, and an offset read before it put every preview time that much too early, so
        // already-committed words came back in the grey text.
        let previous = lock.withLock {
            replacement.timeOffset = tracker.receivedSeconds
            defer { transcriber = replacement; volatileRuns = [] }
            return transcriber
        }
        previewLanguage = language
        Log.recording.info("Preview switched to \(language.rawValue, privacy: .public)")
        emit(.languageDetected(language))
        await previous.stop()
    }

    private func noteLanguage(_ language: TranscriptionLanguage) async {
        guard automatic else { return }
        recentLanguages = Array((recentLanguages + [language]).suffix(Self.switchAfter))
        if language != previewLanguage, recentLanguages.count == Self.switchAfter,
           recentLanguages.allSatisfy({ $0 == language }) {
            await switchPreview(to: language)
        }
    }

    // MARK: - Commit

    private func commitLoop() async {
        while true {
            let finished = tracker.isFinished
            let start = lock.withLock { committedUntil }
            let confirmed = tracker.confirmedSeconds
            let (_, turns) = tracker.snapshot(from: start, to: confirmed)

            if let plan = SentenceAligner.nextCut(turns: turns, after: start, confirmedUntil: confirmed) {
                await commit(from: start, plan: plan)
            } else if finished {
                let end = tracker.receivedSeconds
                if end > start {
                    await commit(from: start, plan: .init(searchFrom: end, searchTo: end, hasSpeech: !turns.isEmpty))
                }
                return
            } else {
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    private func commit(from start: Double, plan: SentenceAligner.CutPlan) async {
        let (searchAudio, turns) = tracker.snapshot(from: start, to: plan.searchTo)
        let cut = plan.searchFrom < plan.searchTo
            ? SentenceAligner.quietestTime(in: searchAudio, offset: start, from: plan.searchFrom, to: plan.searchTo)
            : plan.searchTo
        let appleRuns = lock.withLock { finalRuns + volatileRuns }
        let appleText = SentenceAligner.text(of: appleRuns, from: start, to: cut)

        var pieces: [Piece] = []
        // Silence is skipped unless Apple heard something there that diarization missed, and only if there is
        // sound at all: a stray punctuation mark from Apple over silence made SenseVoice invent a word.
        let audio = Array(searchAudio.prefix(max(0, Int((cut - start) * SpeakerTracker.sampleRate))))
        if (plan.hasSpeech || !appleText.isEmpty) && !SentenceAligner.isSilent(audio) {
            pieces = await transcribe(audio, from: start, to: cut, turns: turns, appleText: appleText)
        }

        lock.withLock {
            committedUntil = cut
            finalRuns.removeAll { $0.end <= cut }
        }
        if !pieces.isEmpty { emit(.committed(pieces)) }
        emitPreview()
        if let language = pieces.last?.language { await noteLanguage(language) }
    }

    /// How long a commit waits for Apple to finalize its window before keeping the second pass's text.
    static let appleFinalWait: Duration = .seconds(3)

    /// Apple's final words for the window once Apple has finalized all of it, or nil after `appleFinalWait`.
    private func appleFinalWords(from start: Double, to cut: Double) async -> [SentenceAligner.Word]? {
        let deadline = ContinuousClock.now + Self.appleFinalWait
        while true {
            let (finals, volatile) = lock.withLock { (finalRuns, volatileRuns) }
            if SentenceAligner.appleFinished(through: cut, volatile: volatile) {
                return SentenceAligner.appleWords(finals, from: start, to: cut)
            }
            guard ContinuousClock.now < deadline else { return nil }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func transcribe(_ audio: [Float], from start: Double, to cut: Double, turns: [SpeakerTurn],
                            appleText: String) async -> [Piece] {
        let fallback = SentenceAligner.dominantSpeaker(in: turns, from: start, to: cut) ?? lastSpeaker
        let pieces: [Piece]
        if var recognition = await recognizer.recognize(audio, offset: start) {
            // Korean set: Apple's final words replace the second pass's, unless the sentence was English.
            if !automatic, recognition.language == previewLanguage, previewLanguage.finalTextFromApple,
               let words = await appleFinalWords(from: start, to: cut) {
                recognition.words = words
            }
            let language = recognition.language
            let labelled = SentenceAligner.label(recognition.words, turns: turns, fallback: fallback)
            let grouped = SentenceAligner.group(labelled, defaultSpeaker: lastSpeaker, language: language)
            // Apple's text is only in the same language when the preview follows it.
            let punctuated = language == previewLanguage
                ? SentenceAligner.borrowFinalPunctuation(grouped, from: appleText, language: language)
                : grouped
            pieces = punctuated.map { piece in
                var piece = piece
                piece.heard = recognition.heard
                return piece
            }
        } else {
            // The recognizer heard nothing; keep Apple's text so nothing is lost.
            pieces = appleText.isEmpty ? [] : [Piece(speaker: fallback, text: appleText, start: start, language: previewLanguage)]
        }
        if let last = pieces.last { lastSpeaker = last.speaker }
        return pieces
    }
}

/// Loudness for the level meters.
enum AudioLevel {
    /// The root-mean-square of `samples` on a 0–1 scale that is linear in decibels from −50 dB (0) to 0 dB (1),
    /// which is how loudness is perceived: quiet speech still moves the meter.
    static func meter(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let rms = (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
        guard rms > 0 else { return 0 }
        return min(1, max(0, (20 * log10(rms) + 50) / 50))
    }
}
