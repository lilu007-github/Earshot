import AVFoundation
import CoreAudio

/// Says text aloud, from first sentence to `stop()`: everything the store does with a voice goes through here,
/// so tests that put in a fake exercise the same calls as the real output (BACKLOG 4).
protocol Speaking: AnyObject {
    func speak(_ text: String, in language: TranscriptionLanguage)
    /// Like `speak`, and calls `played` once the text has finished playing (or at once, if it never will).
    func speak(_ text: String, in language: TranscriptionLanguage, played: @escaping @Sendable () -> Void)
    /// Stops for good: nothing more is said, not even what is already queued.
    func stop()
    /// Speak with the best installed system voice instead of the natural one.
    var useSystemVoice: Bool { get set }
    var naturalVoice: NaturalVoice { get set }
    func naturalVoiceIsReady(for language: TranscriptionLanguage) -> Bool
    /// Loads the natural voice for `language` in the background; the system voice speaks until it is ready.
    func prepareNaturalVoice(for language: TranscriptionLanguage)
    var originalVolume: Float { get set }
}

extension Speaking {
    func speak(_ text: String, in language: TranscriptionLanguage, played: @escaping @Sendable () -> Void) {
        speak(text, in: language)
        played()
    }
}

enum SpeechOutputError: LocalizedError {
    case noMeetingDevice
    case cannotUseDevice(OSStatus)

    var errorDescription: String? {
        switch self {
        case .noMeetingDevice:
            String(localized: "Spoken translation needs a virtual audio device that the meeting app can use as its microphone. Choose Install BlackHole in the Speak to Meeting menu, then choose BlackHole as the microphone in the meeting app.")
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
    /// Utterances play strictly one after another: each is rendered completely, then scheduled as one buffer.
    private var chain: Task<Void, Never>?
    private let chainLock = NSLock()
    /// Set by `stop()`: nothing is said after it, and the engine is never restarted (a sentence still rendering
    /// used to find the engine stopped, start it again on the meeting device, and play after the user had
    /// turned Speak to Meeting off).
    private var _stopped = false
    var isStopped: Bool { chainLock.withLock { _stopped } }
    private let natural: any SpeechSynthesizing
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    /// Converts the user's own voice on the capture thread (converters are not thread-safe).
    private let originalConverter: PCMConverter
    private var _useSystemVoice = false
    var useSystemVoice: Bool {
        get { chainLock.withLock { _useSystemVoice } }
        set { chainLock.withLock { _useSystemVoice = newValue } }
    }

    /// How loud the user's own voice is mixed in, 0…1.
    var originalVolume: Float {
        get { originalPlayer.volume }
        set { originalPlayer.volume = newValue }
    }

    /// The meeting device (BlackHole) speech must go to; nil follows the system's default output (the user's
    /// headphones or speakers).
    private let deviceID: AudioObjectID?
    private var configurationObserver: NSObjectProtocol?
    /// Engine restarts happen one at a time here, never inside the notification callback itself.
    private let engineQueue = DispatchQueue(label: "com.luli.Earshot.SpeechOutput.engine")

    init(deviceID: AudioObjectID?, originalVolume: Float = 0, natural: any SpeechSynthesizing = KokoroSynthesizer.shared) throws {
        self.natural = natural
        self.deviceID = deviceID
        originalConverter = PCMConverter(outputFormat: format)
        if let deviceID {
            let status = Self.setDevice(deviceID, of: engine)
            guard status == noErr else { throw SpeechOutputError.cannotUseDevice(status) }
        }

        engine.attach(speechPlayer)
        engine.attach(originalPlayer)
        engine.connect(speechPlayer, to: engine.mainMixerNode, format: format)
        engine.connect(originalPlayer, to: engine.mainMixerNode, format: format)
        originalPlayer.volume = originalVolume
        engine.prepare()
        try engine.start()
        speechPlayer.play()
        originalPlayer.play()
        // When audio hardware changes (AirPods connect, another app reconfigures audio), the engine stops and
        // can fall back to the default output — the Mac's speakers, not the meeting. Put it back on BlackHole.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.engineQueue.async { self.restoreDevice(reason: "configuration change", rebuild: true) }
        }
    }

    deinit {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
    }

    private static func setDevice(_ device: AudioObjectID, of engine: AVAudioEngine) -> OSStatus {
        guard let unit = engine.outputNode.audioUnit else { return -1 }
        var id = device
        return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &id, UInt32(MemoryLayout<AudioObjectID>.size))
    }

    /// The device the engine is playing into right now.
    var currentDeviceID: AudioObjectID? {
        guard let unit = engine.outputNode.audioUnit else { return nil }
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, &size)
        return status == noErr ? id : nil
    }

    /// Points the engine back at the meeting device and restarts it if it drifted or stopped. After a
    /// configuration change (`rebuild`) it always restarts and reconnects the output, whose format (sample rate)
    /// may have changed; otherwise speech comes out garbled at the old rate.
    private func restoreDevice(reason: String, rebuild: Bool = false) {
        guard !isStopped else { return }
        guard rebuild || (deviceID != nil && currentDeviceID != deviceID) || !engine.isRunning else { return }
        Log.audio.info("Spoken translation: back to the meeting device after \(reason, privacy: .public)")
        // Drop what was scheduled before the engine stopped: it would never play, and stopping the players
        // reports those sentences finished, so the queue moves on.
        speechPlayer.stop()
        originalPlayer.stop()
        engine.stop()
        if let deviceID { _ = Self.setDevice(deviceID, of: engine) }
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        engine.prepare()
        try? engine.start()
        speechPlayer.play()
        originalPlayer.play()
    }

    private struct NaturalKey: Hashable {
        let language: TranscriptionLanguage
        let voice: NaturalVoice
    }

    /// Natural voices that have finished loading; until then the system voice speaks, so the first sentence
    /// isn't held up by the one-time download (each voice pack is downloaded the first time it is used).
    private var naturalReady: Set<NaturalKey> = []
    private var _naturalVoice = NaturalVoice.female

    /// A woman's or a man's natural voice. Set it, then call `prepareNaturalVoice(for:)`.
    var naturalVoice: NaturalVoice {
        get { chainLock.withLock { _naturalVoice } }
        set { chainLock.withLock { _naturalVoice = newValue } }
    }

    func naturalVoiceIsReady(for language: TranscriptionLanguage) -> Bool {
        chainLock.withLock { naturalReady.contains(NaturalKey(language: language, voice: _naturalVoice)) }
    }

    func prepareNaturalVoice(for language: TranscriptionLanguage) {
        let natural = self.natural
        let key = NaturalKey(language: language, voice: naturalVoice)
        Task { [weak self] in
            do {
                try await natural.prepare(language, voice: key.voice)
                guard let self else { return }
                self.chainLock.withLock { _ = self.naturalReady.insert(key) }
            } catch {
                Log.audio.error("Natural voice unavailable: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Queues `text`. With no voice picked, the natural (Kokoro) voice in `naturalVoice` speaks when it supports the language,
    /// and the system voice otherwise or if it fails. Utterances play one after another, never overlapping.
    func speak(_ text: String, in language: TranscriptionLanguage) {
        speak(text, in: language) {}
    }

    /// `played` is called once the sentence has finished playing, or as soon as it is known it won't (stopped, or
    /// nothing could be rendered), so the caller's bookkeeping is never left waiting.
    func speak(_ text: String, in language: TranscriptionLanguage, played: @escaping @Sendable () -> Void) {
        let system = SystemVoiceSynthesizer()
        let voice = naturalVoice
        let (ready, systemOnly) = chainLock.withLock {
            (naturalReady.contains(NaturalKey(language: language, voice: voice)), _useSystemVoice)
        }
        let natural = (!systemOnly && ready) ? self.natural : nil
        let queued: Bool = chainLock.withLock {
            guard !_stopped else { return false }
            let previous = chain
            // Detached: speech must not wait for the main thread, which may be busy drawing the transcript.
            chain = Task.detached { [weak self] in
                defer { played() }
                // Strictly one sentence at a time, synthesis included: rendering the next sentence while the
                // previous one is still being rendered ran two Kokoro syntheses at once on one manager, an actor
                // that awaits mid-synthesis. Waiting costs a fraction of a second between sentences.
                await previous?.value
                guard !Task.isCancelled else { return }
                var rendered = try? await natural?.render(text, in: language, voice: voice)
                if rendered == nil { rendered = try? await system.render(text, in: language) }
                guard let self, let rendered, !self.isStopped else { return }
                await self.play(SpeechAudio.prepared(rendered.samples, from: rendered.sampleRate, to: self.format.sampleRate))
            }
            return true
        }
        if !queued { played() }
    }

    /// Plays samples in the output format and returns when they have been played.
    private func play(_ samples: [Float]) async {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        engineQueue.sync { restoreDevice(reason: "a check before speaking") }
        // When the hardware reconfigures mid-sentence the engine stops and the sentence may never report that it
        // was played; waiting for it alone held every later sentence forever. Give up after its length plus a
        // margin (LESSONS #35).
        let seconds = Double(samples.count) / format.sampleRate + Self.playbackMargin
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resume = ResumeOnce(continuation)
            speechPlayer.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in resume() }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { resume() }
        }
    }

    /// How long past a sentence's own length to wait for it to finish playing.
    static let playbackMargin = 2.0

    /// Mixes microphone audio into the output when `originalVolume` is above zero. Called on the capture thread.
    func passThrough(_ buffer: AVAudioPCMBuffer) {
        guard originalPlayer.volume > 0, let converted = originalConverter.convert(buffer) else { return }
        originalPlayer.scheduleBuffer(converted)
    }

    func stop() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        chainLock.withLock {
            _stopped = true
            chain?.cancel()
        }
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
    static func synthesize(_ text: String, in language: TranscriptionLanguage,
                           voiceIdentifier: String? = nil) async -> [AVAudioPCMBuffer] {
        let synthesizer = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice(for: language, preferred: voiceIdentifier)
        let collector = BufferCollector()
        return await withCheckedContinuation { (continuation: CheckedContinuation<BufferCollector.Finished, Never>) in
            synthesizer.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    if let finished = collector.complete(keeping: synthesizer) { continuation.resume(returning: finished) }
                } else {
                    collector.add(pcm)
                }
            }
        }.buffers
    }
}

/// The speech output the microphone's audio is mixed into (`passThrough`). Speak to Meeting can start and stop
/// mid-recording, so the capture thread reads it from here rather than holding the one from the start.
final class PassThroughSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var output: SpeechOutput?

    func set(_ output: SpeechOutput?) {
        lock.withLock { self.output = output }
    }

    var current: SpeechOutput? { lock.withLock { output } }

    func passThrough(_ buffer: AVAudioPCMBuffer) {
        current?.passThrough(buffer)
    }
}

/// Gathers synthesized buffers across the synthesizer's callbacks.
final class BufferCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffers: [AVAudioPCMBuffer] = []
    private var finished = false

    func add(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { buffers.append(buffer) }
    }

    /// The buffers handed over at the end: nothing writes them any more.
    struct Finished: @unchecked Sendable { let buffers: [AVAudioPCMBuffer] }

    /// The buffers, the first time synthesis reports its end; nil afterwards. `synthesizer` is passed only
    /// to keep it alive until then.
    func complete(keeping synthesizer: AVSpeechSynthesizer) -> Finished? {
        lock.withLock {
            guard !finished else { return nil }
            finished = true
            _ = synthesizer
            return Finished(buffers: buffers)
        }
    }
}

/// Resumes a continuation exactly once, whichever of several callbacks comes first.
final class ResumeOnce<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func callAsFunction(_ value: Value) {
        let pending = lock.withLock { () -> CheckedContinuation<Value, Never>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}

extension ResumeOnce where Value == Void {
    func callAsFunction() { self(()) }
}

/// Waits for `task` to finish, but at most `seconds`. True if it finished in time.
func wait(for task: Task<Void, Never>, atMost seconds: Double) async -> Bool {
    await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
        let resume = ResumeOnce(continuation)
        Task { await task.value; resume(true) }
        Task { try? await Task.sleep(for: .seconds(seconds)); resume(false) }
    }
}
