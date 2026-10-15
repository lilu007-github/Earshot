import AVFoundation
import FluidAudio

/// Whether the natural voice is a woman's or a man's, so the translation sounds like the person speaking.
enum NaturalVoice: String, CaseIterable, Identifiable, Sendable {
    case female, male

    var id: Self { self }

    /// The Kokoro voice pack for each language. Male voices were picked by pitch (about 100–130 Hz) and by
    /// SenseVoice reading the Mandarin candidates back word for word.
    func kokoroName(for variant: KokoroAneVariant) -> String {
        switch (self, variant) {
        case (.female, _): variant.defaultVoice
        case (.male, .english): "am_michael"
        case (.male, .mandarin): "zm_009"
        case (.male, .japanese): "jm_kumo"
        case (.male, _): variant.defaultVoice
        }
    }
}

/// Turns text into one finished piece of audio (mono Float32), ready to play in one go.
protocol SpeechSynthesizing: Sendable {
    /// `voice` picks the natural voice; synthesizers with voices of their own ignore it.
    func render(_ text: String, in language: TranscriptionLanguage, voice: NaturalVoice) async throws -> (samples: [Float], sampleRate: Double)
    /// Loads whatever the voice needs ahead of time.
    func prepare(_ language: TranscriptionLanguage, voice: NaturalVoice) async throws
}

extension SpeechSynthesizing {
    func prepare(_ language: TranscriptionLanguage, voice: NaturalVoice) async throws {
        _ = try await render("Okay.", in: language, voice: voice)
    }
}

/// Kokoro, a small neural voice running on this Mac (FluidAudio): far more natural than the compact system
/// voices macOS ships with. English, Mandarin, and Japanese; about 120 MB downloaded the first time.
actor KokoroSynthesizer: SpeechSynthesizing {
    static let shared = KokoroSynthesizer()
    static let modelName = "Kokoro"
    /// One manager per language, loaded once however many renders ask for it while it loads (this actor is
    /// reentrant: it used to check `managers`, await the load, then store it, so two renders of the same
    /// language could each load the model).
    private let managers = LoadOnce<TranscriptionLanguage, KokoroAneManager>()
    /// Each manager synthesizes one text at a time: it awaits mid-synthesis, so two at once would share its
    /// buffers (the same hazard as Parakeet, LESSONS #34). `SpeechOutput` serialises its own sentences, but the
    /// meeting output, the read-aloud output, and `prepareNaturalVoice` can all ask for the same language at once.
    private var queues: [TranscriptionLanguage: SerialQueue] = [:]

    static func variant(for language: TranscriptionLanguage) -> KokoroAneVariant? {
        switch language {
        case .english: .english
        case .chinese: .mandarin
        case .japanese: .japanese
        case .korean, .cantonese: nil
        }
    }

    static func supports(_ language: TranscriptionLanguage) -> Bool { variant(for: language) != nil }

    func render(_ text: String, in language: TranscriptionLanguage, voice: NaturalVoice) async throws -> (samples: [Float], sampleRate: Double) {
        guard let variant = Self.variant(for: language) else { throw SpeechSynthesisError.unsupported(language) }
        let manager = try await managers.value(for: language) {
            let manager = KokoroAneManager(variant: variant)
            try await manager.initialize()
            return manager
        }
        let queue = queue(for: language)
        let name = voice.kokoroName(for: variant)
        let result = await queue.run { () async -> Result<(samples: [Float], sampleRate: Double), Error> in
            do {
                let detailed = try await manager.synthesizeDetailed(text: text, voice: name)
                return .success((detailed.samples, Double(detailed.sampleRate)))
            } catch {
                return .failure(error)
            }
        }
        return try result.get()
    }

    private func queue(for language: TranscriptionLanguage) -> SerialQueue {
        if let queue = queues[language] { return queue }
        let queue = SerialQueue()
        queues[language] = queue
        return queue
    }
}

/// The system voices (AVSpeechSynthesizer), rendered completely before playing.
struct SystemVoiceSynthesizer: SpeechSynthesizing {
    var voiceIdentifier: String?

    func render(_ text: String, in language: TranscriptionLanguage, voice: NaturalVoice = .female) async throws -> (samples: [Float], sampleRate: Double) {
        let buffers = await SpeechOutput.synthesize(text, in: language, voiceIdentifier: voiceIdentifier)
        guard let format = buffers.first?.format else { throw SpeechSynthesisError.noAudio }
        let converter = PCMConverter(outputFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate,
                                                                 channels: 1, interleaved: false)!)
        let samples = buffers.flatMap { converter.samples(from: $0) ?? [] }
        guard !samples.isEmpty else { throw SpeechSynthesisError.noAudio }
        return (samples, format.sampleRate)
    }
}

enum SpeechSynthesisError: LocalizedError {
    case unsupported(TranscriptionLanguage)
    case noAudio

    var errorDescription: String? {
        switch self {
        case .unsupported(let language): String(localized: "No natural voice for \(language.displayName).")
        case .noAudio: String(localized: "Speech synthesis produced no audio.")
        }
    }
}

enum SpeechAudio {
    /// Resamples to `rate` in one pass (no chunk seams) and fades the first and last few milliseconds, so
    /// back-to-back sentences don't click.
    static func prepared(_ samples: [Float], from sourceRate: Double, to rate: Double, fadeMilliseconds: Double = 8) -> [Float] {
        var output = samples
        if sourceRate != rate, !samples.isEmpty,
           let input = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 1, interleaved: false),
           let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
           let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(samples.count)) {
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            output = PCMConverter(outputFormat: target).samples(from: buffer) ?? samples
        }
        let fade = min(Int(rate * fadeMilliseconds / 1000), output.count / 2)
        for i in 0..<fade {
            let gain = Float(i) / Float(fade)
            output[i] *= gain
            output[output.count - 1 - i] *= gain
        }
        return output
    }
}

/// Gathers the user's finished sentences into whole utterances before they are translated and spoken.
/// Speaking each piece the moment it is finalized chops a sentence wherever the speaker paused for breath;
/// instead, wait until they have stopped talking (no live text) for `pause`, or the utterance is long.
struct UtteranceCollector {
    /// A sentence only arrives once diarization has confirmed a pause (about a second after speech ends), and
    /// live text on the microphone still counts as talking, so a short extra wait is enough.
    static let pause: TimeInterval = 0.4
    static let maxCharacters = 160

    private(set) var text = ""
    private(set) var language: TranscriptionLanguage?
    /// The paragraph the utterance's first piece went into, to note what was said aloud.
    private(set) var entryID: TranscriptEntry.ID?
    private(set) var lastAdded: Date?
    /// The microphone speakers (diarization slots) whose words make up the utterance. Only they still talking
    /// holds it back: the other side's voice or Earshot reading aloud, heard from the speakers, is someone else.
    private(set) var speakers: Set<Int> = []
    /// Set once the log has said someone else was ignored while waiting for this utterance.
    var notedOthers = false

    var isEmpty: Bool { text.isEmpty }

    /// Adds a finished piece. Returns what was pending when the language changed, to be spoken first.
    mutating func add(_ piece: String, language: TranscriptionLanguage, entryID: TranscriptEntry.ID, speaker: Int = 0,
                      at now: Date) -> (text: String, language: TranscriptionLanguage, entryID: TranscriptEntry.ID)? {
        let earlier = self.language != nil && self.language != language ? take() : nil
        let piece = piece.trimmingCharacters(in: .whitespaces)
        guard !piece.isEmpty else { return earlier }
        text += text.isEmpty ? piece : (language.usesWordSpacing ? " " : "") + piece
        self.language = language
        if self.entryID == nil { self.entryID = entryID }
        speakers.insert(speaker)
        lastAdded = now
        return earlier
    }

    /// True once the speaker has paused long enough (nothing live on the microphone), or there is a lot.
    func isReady(at now: Date, stillSpeaking: Bool) -> Bool {
        guard !text.isEmpty, let lastAdded else { return false }
        return text.count >= Self.maxCharacters || (!stillSpeaking && now.timeIntervalSince(lastAdded) >= Self.pause)
    }

    /// Hands over the utterance and starts a new one. Copies the value out first and resets after: written as
    /// `defer { self = UtteranceCollector() }`, the optimized build released the text it was returning, and the
    /// caller translated freed memory — the crash a few seconds into recording (LESSONS #33).
    mutating func take() -> (text: String, language: TranscriptionLanguage, entryID: TranscriptEntry.ID)? {
        let taken = self
        self = UtteranceCollector()
        guard !taken.text.isEmpty, let language = taken.language, let entryID = taken.entryID else { return nil }
        return (taken.text, language, entryID)
    }
}
