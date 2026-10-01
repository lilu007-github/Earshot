import FluidAudio
import Foundation

/// What was said in one sentence window, and in which language.
struct Recognition {
    var words: [SentenceAligner.Word]
    var language: TranscriptionLanguage
}

/// Turns one sentence window of 16 kHz mono audio into words. Word times are in session time
/// (`offset` is where the window starts).
protocol SpeechRecognizing: Sendable {
    func recognize(_ audio: [Float], offset: Double) async -> Recognition?
}

/// Parakeet: accurate English or Japanese with a time for every word, so a window that two people share
/// can be split between them.
struct ParakeetRecognizer: SpeechRecognizing {
    let language: TranscriptionLanguage
    let asr: AsrManager

    func recognize(_ audio: [Float], offset: Double) async -> Recognition? {
        guard audio.count >= Int(0.3 * SpeakerTracker.sampleRate) else { return nil }
        // Parakeet needs at least a second of input; pad short clips with silence.
        var padded = audio
        let minimum = Int(SpeakerTracker.sampleRate)
        if padded.count < minimum { padded += [Float](repeating: 0, count: minimum - padded.count) }

        var state = TdtDecoderState.make()
        guard let result = try? await asr.transcribe(padded, decoderState: &state),
              let tokens = result.tokenTimings else { return nil }
        let words = SentenceAligner.words(
            from: tokens.map { SentenceAligner.Token(text: $0.token, start: $0.startTime, end: $0.endTime) },
            offset: offset, language: language)
        return words.isEmpty ? nil : Recognition(words: words, language: language)
    }
}

/// SenseVoice: Chinese (and many other languages), detecting the language itself. It gives no word times,
/// so the window's text is one unit placed at its middle; windows already end where the speaker changes.
struct SenseVoiceRecognizer: SpeechRecognizing {
    static let modelSize = "460 MB"
    /// SenseVoice's text-normalization setting that adds punctuation ("withitn").
    static let punctuatedTextNorm: Int32 = 14

    let manager: SenseVoiceManager
    /// Report every window as this language instead of the detected one.
    var fixedLanguage: TranscriptionLanguage?

    /// The text and the language SenseVoice detected, if it is one Earshot supports.
    func detect(_ audio: [Float]) async -> (text: String, language: TranscriptionLanguage?)? {
        guard audio.count >= Int(0.3 * SpeakerTracker.sampleRate),
              let result = try? await manager.transcribeDetailed(audio: audio) else { return nil }
        let text = result.text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (text, TranscriptionLanguage.detected(result.language))
    }

    func recognize(_ audio: [Float], offset: Double) async -> Recognition? {
        guard let (text, detected) = await detect(audio) else { return nil }
        return Self.recognition(text: text, language: fixedLanguage ?? detected ?? .chinese,
                                offset: offset, duration: Double(audio.count) / SpeakerTracker.sampleRate)
    }

    static func recognition(text: String, language: TranscriptionLanguage, offset: Double, duration: Double) -> Recognition {
        Recognition(words: [SentenceAligner.Word(text: text, time: offset + duration / 2)], language: language)
    }
}

/// For "Automatic": SenseVoice detects each sentence's language. English and Japanese are then read again
/// by Parakeet, which is more accurate for them; its model is downloaded the first time that language
/// is heard, and SenseVoice's text is used until it is ready. Languages Earshot does not support are
/// treated as the last supported language heard.
actor AutomaticRecognizer: SpeechRecognizing {
    private let senseVoice: SenseVoiceRecognizer
    private var parakeet: [TranscriptionLanguage: AsrManager] = [:]
    private var loading: Set<TranscriptionLanguage> = []
    private var lastLanguage: TranscriptionLanguage

    init(senseVoice: SenseVoiceManager, initialLanguage: TranscriptionLanguage) {
        self.senseVoice = SenseVoiceRecognizer(manager: senseVoice)
        lastLanguage = initialLanguage
    }

    func recognize(_ audio: [Float], offset: Double) async -> Recognition? {
        guard let (text, detected) = await senseVoice.detect(audio) else { return nil }
        let language = detected ?? lastLanguage
        lastLanguage = language

        if language.parakeetModel != nil {
            if let asr = parakeet[language],
               let better = await ParakeetRecognizer(language: language, asr: asr).recognize(audio, offset: offset) {
                return better
            }
            loadParakeet(for: language)
        }
        return SenseVoiceRecognizer.recognition(text: text, language: language, offset: offset,
                                                duration: Double(audio.count) / SpeakerTracker.sampleRate)
    }

    private func loadParakeet(for language: TranscriptionLanguage) {
        guard parakeet[language] == nil, loading.insert(language).inserted else { return }
        Task {
            let manager = try? await ModelLibrary.shared.asrManager(for: language)
            finishLoading(language, manager)
        }
    }

    private func finishLoading(_ language: TranscriptionLanguage, _ manager: AsrManager?) {
        loading.remove(language)
        parakeet[language] = manager
    }
}
