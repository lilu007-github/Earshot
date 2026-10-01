import AVFoundation
import CoreAudio

/// Says text aloud.
protocol Speaking: AnyObject {
    func speak(_ text: String, in language: TranscriptionLanguage)
}

enum SpeechOutputError: LocalizedError {
    case noMeetingDevice
    case cannotUseDevice(OSStatus)

    var errorDescription: String? {
        switch self {
        case .noMeetingDevice:
            String(localized: "Spoken translation needs a virtual audio device that the meeting app can use as its microphone. Install BlackHole (brew install blackhole-2ch), restart the Mac, then choose BlackHole as the microphone in Zoom.")
        case .cannotUseDevice(let status):
            String(localized: "Could not play into the chosen output device (error \(Int(status))).")
        }
    }
}

/// Speaks translations into an output device: for meetings, a virtual device such as BlackHole that Zoom uses
/// as its microphone, so the other side hears the translation. The user's own microphone can be mixed in too.
final class SpeechOutput: Speaking, @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let speechPlayer = AVAudioPlayerNode()
    private let originalPlayer = AVAudioPlayerNode()
    private let synthesizer = AVSpeechSynthesizer()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    /// Converters are not thread-safe: speech arrives on the synthesizer's queue, the original voice on the
    /// capture thread, so each has its own.
    private let speechConverter: PCMConverter
    private let originalConverter: PCMConverter
    /// Voice per language, by identifier; missing languages use the best installed voice.
    var voiceIdentifiers: [TranscriptionLanguage: String] = [:]

    /// How loud the user's own voice is mixed in, 0…1.
    var originalVolume: Float {
        get { originalPlayer.volume }
        set { originalPlayer.volume = newValue }
    }

    init(deviceID: AudioObjectID, originalVolume: Float = 0) throws {
        speechConverter = PCMConverter(outputFormat: format)
        originalConverter = PCMConverter(outputFormat: format)
        guard let unit = engine.outputNode.audioUnit else { throw SpeechOutputError.cannotUseDevice(-1) }
        var id = deviceID
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                          &id, UInt32(MemoryLayout<AudioObjectID>.size))
        guard status == noErr else { throw SpeechOutputError.cannotUseDevice(status) }

        engine.attach(speechPlayer)
        engine.attach(originalPlayer)
        engine.connect(speechPlayer, to: engine.mainMixerNode, format: format)
        engine.connect(originalPlayer, to: engine.mainMixerNode, format: format)
        originalPlayer.volume = originalVolume
        engine.prepare()
        try engine.start()
        speechPlayer.play()
        originalPlayer.play()
    }

    /// Queues `text`; utterances play one after another.
    func speak(_ text: String, in language: TranscriptionLanguage) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice(for: language, preferred: voiceIdentifiers[language])
        synthesizer.write(utterance) { [weak self] buffer in
            guard let self, let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0,
                  let converted = speechConverter.convert(pcm) else { return }
            speechPlayer.scheduleBuffer(converted)
        }
    }

    /// Mixes microphone audio into the output when `originalVolume` is above zero. Called on the capture thread.
    func passThrough(_ buffer: AVAudioPCMBuffer) {
        guard originalPlayer.volume > 0, let converted = originalConverter.convert(buffer) else { return }
        originalPlayer.scheduleBuffer(converted)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        speechPlayer.stop()
        originalPlayer.stop()
        engine.stop()
    }

    // MARK: - Voices

    /// Installed voices for a language, best quality first.
    static func voices(for language: TranscriptionLanguage) -> [AVSpeechSynthesisVoice] {
        let prefix = language.speechVoicePrefix
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(prefix) }
            .sorted { lhs, rhs in
                if lhs.quality != rhs.quality { return lhs.quality.rawValue > rhs.quality.rawValue }
                // Prefer the main regional variant (en-US, ja-JP, zh-CN), then alphabetical.
                let lhsMain = lhs.language == language.appleLocaleID, rhsMain = rhs.language == language.appleLocaleID
                if lhsMain != rhsMain { return lhsMain }
                return lhs.name < rhs.name
            }
    }

    static func voice(for language: TranscriptionLanguage, preferred identifier: String?) -> AVSpeechSynthesisVoice? {
        if let identifier, let voice = AVSpeechSynthesisVoice(identifier: identifier) { return voice }
        return voices(for: language).first
    }

    /// Renders `text` to audio buffers without playing it; used to check speech synthesis works.
    static func synthesize(_ text: String, in language: TranscriptionLanguage) async -> [AVAudioPCMBuffer] {
        let synthesizer = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice(for: language, preferred: nil)
        let collector = BufferCollector()
        return await withCheckedContinuation { continuation in
            synthesizer.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    if let buffers = collector.complete(keeping: synthesizer) { continuation.resume(returning: buffers) }
                } else {
                    collector.add(pcm)
                }
            }
        }
    }
}

/// Gathers synthesized buffers across the synthesizer's callbacks.
private final class BufferCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffers: [AVAudioPCMBuffer] = []
    private var finished = false

    func add(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { buffers.append(buffer) }
    }

    /// The buffers, the first time synthesis reports its end; nil afterwards. `synthesizer` is passed only
    /// to keep it alive until then.
    func complete(keeping synthesizer: AVSpeechSynthesizer) -> [AVAudioPCMBuffer]? {
        lock.withLock {
            guard !finished else { return nil }
            finished = true
            _ = synthesizer
            return buffers
        }
    }
}
