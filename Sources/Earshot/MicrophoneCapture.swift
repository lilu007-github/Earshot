import AVFoundation

enum MicrophoneError: LocalizedError {
    case permissionDenied
    case noInput

    var errorDescription: String? {
        switch self {
        case .permissionDenied: String(localized: "Microphone access is off. Turn it on in System Settings → Privacy & Security → Microphone.")
        case .noInput: String(localized: "No microphone was found.")
        }
    }
}

/// Captures a microphone chosen by `AudioInputDevices.choose` (by default the built-in one when the
/// system default is a Bluetooth headset). If the audio hardware changes mid-recording, for example AirPods
/// connecting, the engine stops; capture then restarts on whichever microphone should be used now.
final class MicrophoneCapture {
    private let engine = AVAudioEngine()
    private var chooseDevice: (() -> AudioObjectID?)?
    private var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    private var configurationObserver: NSObjectProtocol?
    /// The microphone currently recording.
    private(set) var deviceID: AudioObjectID?

    static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
    }

    /// `device` is asked for the microphone each time capture (re)starts; nil means the system default.
    func start(device: @escaping () -> AudioObjectID?, onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws {
        chooseDevice = device
        self.onBuffer = onBuffer
        try startEngine()
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restart() }
        }
    }

    func stop() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        onBuffer = nil
        stopEngine()
    }

    private func restart() {
        guard onBuffer != nil else { return }
        Log.audio.info("Microphone hardware changed; restarting capture")
        stopEngine()
        try? startEngine()
    }

    private func startEngine() throws {
        guard let onBuffer else { return }
        let input = engine.inputNode
        if let device = chooseDevice?(), let unit = input.audioUnit {
            var id = device
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &id, UInt32(MemoryLayout<AudioObjectID>.size))
            deviceID = device
        } else {
            deviceID = AudioInputDevices.defaultInputID()
        }

        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MicrophoneError.noInput }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            onBuffer(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    private func stopEngine() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}
