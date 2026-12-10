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
/// The engine can also move itself to the system default some time after such a change, with no
/// notification — when a call app (WeChat) starts voice processing — so the device it is really connected to
/// is watched too, and put back.
///
/// Used on the main actor; only the buffer callback runs on the audio thread, so it is `@Sendable`. (In Swift 6
/// mode a non-Sendable closure made on the main actor is checked to run there, and the audio thread would crash it.)
@MainActor
final class MicrophoneCapture {
    private let engine = AVAudioEngine()
    private var chooseDevice: (() -> AudioObjectID?)?
    /// Each buffer with the host time it was captured at.
    private var onBuffer: (@Sendable (AVAudioPCMBuffer, UInt64) -> Void)?
    private var configurationObserver: NSObjectProtocol?
    /// The microphone currently recording.
    private(set) var deviceID: AudioObjectID?
    /// The microphone chosen for the engine, when one was (not just the system default); kept there.
    private var chosenDeviceID: AudioObjectID?
    private var watchedUnit: AudioUnit?
    private var driftCheckPending = false
    /// How long a move off the chosen microphone must last before capture is restarted: the engine moves
    /// around briefly while it reconfigures.
    static let driftCheckDelay = 0.3

    static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
    }

    /// `device` is asked for the microphone each time capture (re)starts; nil means the system default.
    func start(device: @escaping () -> AudioObjectID?, onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        try start(device: device, onTimedBuffer: { buffer, _ in onBuffer(buffer) })
    }

    /// Like `start(device:onBuffer:)`, with the host time each buffer was captured at.
    func start(device: @escaping () -> AudioObjectID?, onTimedBuffer onBuffer: @escaping @Sendable (AVAudioPCMBuffer, UInt64) -> Void) throws {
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
        stopWatchingDevice()
        stopEngine()
    }

    isolated deinit {
        // The Core Audio listener holds an unretained pointer to this object; it must not outlive it.
        stopWatchingDevice()
    }

    /// The device the engine's input is really connected to, read back from Core Audio.
    var connectedDeviceID: AudioObjectID? {
        guard let unit = engine.inputNode.audioUnit else { return nil }
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, &size) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    /// Called on the main queue when capture could not be restarted after a change (the device vanished, or Core
    /// Audio was still reconfiguring and the retry a second later failed too). Without it the run looked like it
    /// was recording while nothing arrived, until auto-stop ended it "for silence".
    var onFailure: ((Error) -> Void)?

    private func restart(reason: String = "hardware changed", retrying: Bool = false) {
        guard onBuffer != nil else { return }
        Log.audio.info("Microphone \(reason, privacy: .public); restarting capture")
        stopEngine()
        do {
            try startEngine()
        } catch where retrying {
            Log.audio.error("Microphone capture could not restart: \(error.localizedDescription, privacy: .public)")
            onFailure?(error)
        } catch {
            // The hardware may still be settling (a USB microphone unplugged, Bluetooth connecting); once more shortly.
            Log.audio.error("Microphone restart failed, retrying: \(error.localizedDescription, privacy: .public)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.restart(reason: reason, retrying: true) }
        }
    }

    /// Moves capture to whatever `device` now returns (the user chose another microphone mid-recording,
    /// such as AirPods put on during a call). The pipeline keeps going: only the input changes.
    func switchDevice() {
        restart(reason: "changed by the user")
    }

    /// Called by Core Audio whenever the input unit's device changes, including Earshot's own changes.
    private func watchDevice(of unit: AudioUnit) {
        guard watchedUnit != unit else { return }
        stopWatchingDevice()
        watchedUnit = unit
        AudioUnitAddPropertyListener(unit, kAudioOutputUnitProperty_CurrentDevice, Self.deviceListener,
                                     Unmanaged.passUnretained(self).toOpaque())
    }

    /// One function for adding and removing the listener (removal matches it by address).
    private static let deviceListener: AudioUnitPropertyListenerProc = { refCon, _, _, _, _ in
        let capture = Unmanaged<MicrophoneCapture>.fromOpaque(refCon).takeUnretainedValue()
        DispatchQueue.main.async { capture.deviceChanged() }
    }

    private func stopWatchingDevice() {
        guard let watchedUnit else { return }
        AudioUnitRemovePropertyListenerWithUserData(watchedUnit, kAudioOutputUnitProperty_CurrentDevice, Self.deviceListener,
                                                    Unmanaged.passUnretained(self).toOpaque())
        self.watchedUnit = nil
    }

    private func deviceChanged() {
        guard onBuffer != nil, chosenDeviceID != nil, !driftCheckPending else { return }
        driftCheckPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.driftCheckDelay) { [weak self] in
            guard let self else { return }
            driftCheckPending = false
            guard onBuffer != nil, let chosenDeviceID, connectedDeviceID != chosenDeviceID else { return }
            Log.audio.error("Microphone capture moved off the chosen device; putting it back")
            restart()
        }
    }

    private func startEngine() throws {
        guard let onBuffer else { return }
        let input = engine.inputNode
        if let device = chooseDevice?(), let unit = input.audioUnit {
            var id = device
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &id, UInt32(MemoryLayout<AudioObjectID>.size))
            deviceID = device
            chosenDeviceID = device
            watchDevice(of: unit)
        } else {
            deviceID = AudioInputDevices.defaultInputID()
            chosenDeviceID = nil
        }

        // The device's own format, read after it was chosen: the output side still reports the previous
        // microphone's rate after a switch, and a tap in that format is refused with an exception that ends the app.
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MicrophoneError.noInput }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable buffer, time in
            onBuffer(buffer, time.isHostTimeValid ? time.hostTime : mach_absolute_time())
        }
        engine.prepare()
        try engine.start()
    }

    private func stopEngine() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}
