import FluidAudio
import Foundation

/// What was said in one sentence window, and in which language.
struct Recognition {
    var words: [SentenceAligner.Word]
    var language: TranscriptionLanguage
    /// With a fixed language, the language SenseVoice heard instead, when it disagreed; nil when it agreed, when
    /// the language is detected automatically, or with Parakeet, which detects nothing (English and Japanese).
    var heard: TranscriptionLanguage? = nil
}

/// Turns one sentence window of 16 kHz mono audio into words. Word times are in session time
/// (`offset` is where the window starts).
protocol SpeechRecognizing: Sendable {
    func recognize(_ audio: [Float], offset: Double) async -> Recognition?
}

/// Runs async jobs one at a time, in the order they were submitted.
final class SerialQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Task<Void, Never>?

    func run<T: Sendable>(_ job: @escaping @Sendable () async -> T) async -> T {
        let task: Task<T, Never> = lock.withLock {
            let previous = last
            let task = Task { () async -> T in
                await previous?.value
                return await job()
            }
            last = Task { _ = await task.value }
            return task
        }
        return await task.value
    }
}

/// Parakeet: accurate English or Japanese with a time for every word, so a window that two people share
/// can be split between them.
struct ParakeetRecognizer: SpeechRecognizing {
    let language: TranscriptionLanguage
    let asr: AsrManager
    /// The microphone and system audio share one `AsrManager` per language. It is an actor, but it awaits
    /// between model calls, so two transcriptions interleave and Core ML writes into the same reused buffers —
    /// that corrupted memory and crashed the app a few seconds into recording (LESSONS #33). One at a time.
    static let queue = SerialQueue()

    func recognize(_ audio: [Float], offset: Double) async -> Recognition? {
        guard audio.count >= Int(0.3 * SpeakerTracker.sampleRate) else { return nil }
        // Parakeet needs at least a second of input; pad short clips with silence.
        var padded = audio
        let minimum = Int(SpeakerTracker.sampleRate)
        if padded.count < minimum { padded += [Float](repeating: 0, count: minimum - padded.count) }

        let asr = self.asr, input = padded
        let result = await Self.queue.run { () async -> ASRResult? in
            var state = TdtDecoderState.make()
            return try? await asr.transcribe(input, decoderState: &state)
        }
        guard let tokens = result?.tokenTimings else { return nil }
        let words = SentenceAligner.words(
            from: tokens.map { SentenceAligner.Token(text: $0.token, start: $0.startTime, end: $0.endTime) },
            offset: offset, language: language)
        return words.isEmpty ? nil : Recognition(words: words, language: language)
    }
}

/// SenseVoice: Chinese (and many other languages), detecting the language itself. It gives no word times,
/// so the window's text is one unit starting where the window starts and matched to a speaker at its middle;
/// windows already end where the speaker changes.
struct SenseVoiceRecognizer: SpeechRecognizing {
    static let modelSize = ModelCatalog.senseVoice.sizeText
    /// SenseVoice's text-normalization setting that adds punctuation ("withitn").
    static let punctuatedTextNorm: Int32 = 14

    let manager: SenseVoiceManager
    /// Report every window as this language instead of the detected one.
    var fixedLanguage: TranscriptionLanguage?
    /// SenseVoice told to read one language, for re-reading a sentence it took for another (as `AutomaticRecognizer`).
    var forced: (@Sendable (TranscriptionLanguage) async -> SenseVoiceManager?)? = nil

    /// The text and the language SenseVoice detected, if it is one Earshot supports.
    func detect(_ audio: [Float]) async -> (text: String, language: TranscriptionLanguage?)? {
        guard audio.count >= Int(0.3 * SpeakerTracker.sampleRate),
              let result = try? await manager.transcribeDetailed(audio: audio) else { return nil }
        let text = result.text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (text, TranscriptionLanguage.detected(result.language))
    }

    func recognize(_ audio: [Float], offset: Double) async -> Recognition? {
        guard var (text, detected) = await detect(audio) else { return nil }
        let language = Self.language(fixed: fixedLanguage, detected: detected, text: text)
        // Korean set, yet SenseVoice took a sentence for Japanese and wrote kana: read it again as Korean.
        if Self.needsReread(fixed: fixedLanguage, detected: detected, reported: language), let fixedLanguage,
           let manager = await forced?(fixedLanguage),
           let reread = await SenseVoiceRecognizer(manager: manager).detect(audio) {
            text = reread.text
        }
        var recognition = Self.recognition(text: text, language: language, offset: offset,
                                           duration: Double(audio.count) / SpeakerTracker.sampleRate)
        recognition.heard = Self.heard(fixed: fixedLanguage, detected: detected)
        return recognition
    }

    /// The language SenseVoice heard when it disagrees with the fixed one, for the status bar's hint. Compared
    /// with the fixed language, not the reported one: with 中文 fixed, an English sentence is reported as English
    /// (code switching), yet it is exactly the case the hint is for. Mandarin and Cantonese count as agreeing:
    /// SenseVoice labels one as the other often enough to cry wolf.
    /// Whether a sentence must be read again bound to the fixed language: SenseVoice heard another language (or one
    /// Earshot doesn't support) and the sentence is still reported in the fixed one, so its text is in the wrong
    /// script. Not English that stays English (code switching), nor Mandarin and Cantonese taken for each other.
    static func needsReread(fixed: TranscriptionLanguage?, detected: TranscriptionLanguage?,
                            reported: TranscriptionLanguage) -> Bool {
        guard let fixed, reported == fixed else { return false }
        return detected == nil || heard(fixed: fixed, detected: detected) != nil
    }

    static func heard(fixed: TranscriptionLanguage?, detected: TranscriptionLanguage?) -> TranscriptionLanguage? {
        guard let fixed, let detected, detected != fixed else { return nil }
        let chinese: Set<TranscriptionLanguage> = [.chinese, .cantonese]
        if chinese.contains(fixed), chinese.contains(detected) { return nil }
        return detected
    }

    /// The language a window is reported in. With a fixed language, an English sentence (SenseVoice says English
    /// and the text is Latin letters) is still English: marked Chinese, its words ran together and it was never
    /// translated (a friend watching an English video with the language set to Chinese).
    static func language(fixed: TranscriptionLanguage?, detected: TranscriptionLanguage?, text: String) -> TranscriptionLanguage {
        guard let fixed else { return detected ?? .chinese }
        if detected == .english, isMostlyLatin(text) { return .english }
        return fixed
    }

    static func isMostlyLatin(_ text: String) -> Bool {
        let letters = text.filter(\.isLetter)
        guard !letters.isEmpty else { return false }
        return Double(letters.filter(\.isASCII).count) / Double(letters.count) >= 0.8
    }

    static func recognition(text: String, language: TranscriptionLanguage, offset: Double, duration: Double) -> Recognition {
        // The paragraph starts where the window starts: with the middle as its start, a 12 s Chinese sentence
        // was stamped 6 s late, and subtitles and playback with it.
        Recognition(words: [SentenceAligner.Word(text: text, time: offset + duration / 2, start: offset)], language: language)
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
    /// The languages to choose among (the user's, `automaticLanguages`), in order of preference.
    private let allowed: [TranscriptionLanguage]
    /// SenseVoice told to read one language, for re-reading a sentence whose guess was overruled.
    private let forced: @Sendable (TranscriptionLanguage) async -> SenseVoiceManager?

    init(senseVoice: SenseVoiceManager, initialLanguage: TranscriptionLanguage,
         allowed: [TranscriptionLanguage] = TranscriptionLanguage.allCases,
         forced: @escaping @Sendable (TranscriptionLanguage) async -> SenseVoiceManager? = {
             try? await ModelLibrary.shared.senseVoiceManager(language: $0)
         }) {
        self.senseVoice = SenseVoiceRecognizer(manager: senseVoice)
        self.allowed = allowed.isEmpty ? TranscriptionLanguage.allCases : allowed
        lastLanguage = self.allowed.contains(initialLanguage) ? initialLanguage : self.allowed[0]
        self.forced = forced
    }

    func recognize(_ audio: [Float], offset: Double) async -> Recognition? {
        guard let first = await senseVoice.detect(audio) else { return nil }
        var text = first.text
        let detected = first.language
        let duration = Double(audio.count) / SpeakerTracker.sampleRate
        let language = Self.language(detected: Self.allowedGuess(detected, among: allowed), text: text,
                                     duration: duration, last: lastLanguage)
        lastLanguage = language
        // The guess was overruled (a language the user doesn't speak, or a short sentence keeping the one before):
        // what SenseVoice wrote is in the wrong language ("ハのーハの" for "哈喽哈喽"), so read it again as the
        // chosen one. Parakeet languages are read again below anyway.
        if let detected, detected != language, language.parakeetModel == nil, let manager = await forced(language),
           let reread = await SenseVoiceRecognizer(manager: manager).detect(audio) {
            text = reread.text
        }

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

    /// SenseVoice's guess if it is one of `allowed`; otherwise nil, so the sentence keeps the language before it.
    static func allowedGuess(_ detected: TranscriptionLanguage?, among allowed: [TranscriptionLanguage]) -> TranscriptionLanguage? {
        guard let detected, allowed.contains(detected) else { return nil }
        return detected
    }

    /// Windows shorter than this are too little for SenseVoice to tell the language by.
    static let shortWindow = 1.5

    /// The language of a window. A short one ("uh", "yeah", "mm") keeps the language before it: in a real English
    /// meeting, 34 of 239 sentences came out as Japanese "うん", "そうです" or Cantonese "哎呀". It is then read
    /// again by that language's model, so an English "yeah" comes back as English.
    static func language(detected: TranscriptionLanguage?, text: String, duration: Double,
                         last: TranscriptionLanguage) -> TranscriptionLanguage {
        guard let detected else { return last }
        if detected != last, duration < shortWindow || isShort(text) { return last }
        return detected
    }

    /// One English word, or up to three characters of Chinese, Japanese, Korean.
    static func isShort(_ text: String) -> Bool {
        let letters = text.filter { $0.isLetter || $0.isNumber }
        if letters.allSatisfy(\.isASCII) {
            return text.split { !$0.isLetter && !$0.isNumber && $0 != "'" }.count <= 1
        }
        return letters.count <= 3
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
