import AVFoundation

/// Reads a paragraph aloud with the system voice for its language, a little slower than normal so you
/// can repeat after it (shadowing) and hear how it is pronounced.
@MainActor
final class ReadAloud {
    static let shared = ReadAloud()
    /// Slightly slower than AVSpeechUtteranceDefaultSpeechRate (0.5).
    static let learnerRate: Float = 0.42

    private let synthesizer = AVSpeechSynthesizer()

    var isSpeaking: Bool { synthesizer.isSpeaking }

    static func utterance(_ text: String, language: TranscriptionLanguage) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language.appleLocaleID)
        utterance.rate = learnerRate
        return utterance
    }

    func speak(_ text: String, language: TranscriptionLanguage) {
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(Self.utterance(text, language: language))
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}
