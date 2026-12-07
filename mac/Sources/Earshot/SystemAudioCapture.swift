import AppKit
import AVFoundation
import CoreAudio

struct CoreAudioError: LocalizedError {
    let step: String
    let status: OSStatus

    var errorDescription: String? {
        String(localized: "Could not capture system audio (\(step), error \(Int(status))). Check System Settings → Privacy & Security → Screen & System Audio Recording.")
    }
}

/// The app chosen as the only source of system audio is not running.
struct AppNotRunningError: LocalizedError {
    let bundleID: String

    var errorDescription: String? {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? bundleID
        return String(localized: "“\(name)” is not running. Open it first, or capture system audio from all apps.")
    }
}

/// Captures everything this Mac plays, using a Core Audio process tap (macOS 14.2+).
/// The tap feeds a private aggregate device, whose IO callback delivers the audio.
///
/// The aggregate device is clocked by the current output device. When that changes (AirPods connect or
/// disconnect, or the user picks other speakers) the old device stops delivering audio, so capture is
/// rebuilt on the new device automatically. The same when the device's sample rate changes (a call app
/// switching it): the audio then arrives at the new rate while the tap's own format still says the old one,
/// and once came out one and a half times too fast, chopped with silence (LESSONS #58).
/// Used on the main actor; the IO block runs on `queue`, so it and the buffer callback are `@Sendable`.
@MainActor
final class SystemAudioCapture {
    nonisolated static let deviceName = "Earshot System Audio"

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "Earshot.SystemAudio", qos: .userInitiated)
    /// Each buffer with the host time it was captured at.
    private var onBuffer: (@Sendable (AVAudioPCMBuffer, UInt64) -> Void)?
    /// Capture only this app (and its helper processes); nil captures every app except Earshot.
    private var appBundleID: String?
    private var outputObserver: AudioDeviceObserver?
    /// The output device's sample rate while capturing; `nil` before `start`.
    private var rateObserver: AudioDeviceObserver?
    /// The rate the audio arrives at: the output device's, which the aggregate device follows; the tap's own
    /// format keeps saying the rate the device had when the tap was made.
    private(set) var sampleRate: Double = 0
    /// The tap's buffers alone, filled from each IO cycle's list (see `tapBuffers`); allocated once per capture.
    private var tapList: UnsafeMutableAudioBufferListPointer?
    /// How many times capture was rebuilt, on a new output device or a new sample rate; for diagnostics.
    private(set) var reconnections = 0
    /// Called on the main queue when capture could not be rebuilt on the new output device, after the retry.
    var onFailure: ((Error) -> Void)?

    func start(app bundleID: String? = nil, onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        try start(app: bundleID, onTimedBuffer: { buffer, _ in onBuffer(buffer) })
    }

    /// Like `start(app:onBuffer:)`, with the host time each buffer was captured at.
    func start(app bundleID: String? = nil, onTimedBuffer onBuffer: @escaping @Sendable (AVAudioPCMBuffer, UInt64) -> Void) throws {
        self.onBuffer = onBuffer
        appBundleID = bundleID
        try connect()
        outputObserver = AudioDeviceObserver(
            selectors: [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice]
        ) { [weak self] in self?.outputDeviceChanged() }
    }

    func stop() {
        outputObserver?.invalidate()
        outputObserver = nil
        onBuffer = nil
        disconnect()
    }

    /// Rebuilds capture on the new output device, or on the same device at its new sample rate. Called on the
    /// main queue.
    func outputDeviceChanged() {
        guard onBuffer != nil else { return }
        disconnect()
        do {
            try connect()
            reconnections += 1
            Log.audio.info("System audio capture rebuilt on the output device at \(self.sampleRate, privacy: .public) Hz")
        } catch {
            Log.audio.error("System audio reconnect failed, retrying: \(error.localizedDescription, privacy: .public)")
            // The new device may still be coming up (Bluetooth takes a moment); try once more shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.onBuffer != nil, self.aggregateID == kAudioObjectUnknown else { return }
                do {
                    try self.connect()
                    self.reconnections += 1
                } catch {
                    Log.audio.error("System audio could not reconnect: \(error.localizedDescription, privacy: .public)")
                    self.onFailure?(error)
                }
            }
        }
    }

    private func connect() throws {
        do {
            try buildCapture()
        } catch {
            disconnect()   // do not leave a half-built tap or aggregate device behind
            throw error
        }
    }

    private func buildCapture() throws {
        guard let onBuffer else { return }
        let description: CATapDescription
        if let appBundleID {
            let processes = AudioProcesses.processes(of: appBundleID, in: AudioProcesses.all())
            guard !processes.isEmpty else { throw AppNotRunningError(bundleID: appBundleID) }
            description = CATapDescription(stereoMixdownOfProcesses: processes)
        } else {
            // Leave out Earshot's own sound: spoken translation must not be transcribed as someone else.
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: Self.ownProcessObject().map { [$0] } ?? [])
        }
        description.uuid = UUID()
        description.name = "Earshot"

        try check("create tap", AudioHardwareCreateProcessTap(description, &tapID))

        let (outputID, outputUID) = try defaultOutputDevice()
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: Self.deviceName,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        try check("create aggregate device", AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID))

        var streamDescription = try tapFormat()
        // The audio comes at the aggregate device's rate, its clock device's current one; the tap's format only
        // says what the device ran at when the tap was created, and a call app may have changed it since.
        let rate = try nominalSampleRate(of: aggregateID)
        if rate > 0, rate != streamDescription.mSampleRate {
            Log.audio.info("System audio: the tap says \(streamDescription.mSampleRate, privacy: .public) Hz but the output device runs at \(rate, privacy: .public) Hz")
            streamDescription.mSampleRate = rate
        }
        sampleRate = streamDescription.mSampleRate
        guard let format = AVAudioFormat(streamDescription: &streamDescription) else {
            throw CoreAudioError(step: "read tap format", status: -1)
        }

        // The IO list holds the tap's buffers last, after any input streams of the output device itself (BlackHole,
        // a USB interface, a headset): wrapping the whole list fails for those devices, and every cycle was dropped
        // without a word (LESSONS #58). `tapList` is only touched on `queue`, the IO proc's.
        let tapBufferCount = format.isInterleaved ? 1 : Int(format.channelCount)
        let tapList = AudioBufferList.allocate(maximumBuffers: tapBufferCount)
        self.tapList = tapList
        nonisolated(unsafe) let list = tapList
        try check("create IO proc", AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { @Sendable _, inputData, inputTime, _, _ in
            let buffers = Self.tapBuffers(in: inputData, count: tapBufferCount)
            guard buffers.count == tapBufferCount else { return }
            list.count = buffers.count
            for (index, buffer) in buffers.enumerated() { list[index] = buffer }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list.unsafePointer, deallocator: nil) else { return }
            let time = inputTime.pointee
            onBuffer(buffer, time.mFlags.contains(.hostTimeValid) ? time.mHostTime : mach_absolute_time())
        })
        try check("start device", AudioDeviceStart(aggregateID, procID))
        rateObserver = AudioDeviceObserver(object: outputID, selectors: [kAudioDevicePropertyNominalSampleRate]) { [weak self] in
            self?.outputDeviceChanged()
        }
    }

    /// The tap's own buffers out of an IO cycle's list: the last `count`. An aggregate device lists its
    /// sub-device's input streams first and the tap's after them, so with an output device that also records
    /// (BlackHole, a USB interface, a headset) the list has more buffers than the tap format says.
    nonisolated static func tapBuffers(in list: UnsafePointer<AudioBufferList>, count: Int) -> [AudioBuffer] {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard buffers.count >= count else { return [] }
        return Array(buffers.suffix(count))
    }

    /// Earshot's own process as a Core Audio object, if the audio server knows it yet.
    static func ownProcessObject() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid = ProcessInfo.processInfo.processIdentifier
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    private func disconnect() {
        rateObserver?.invalidate()
        rateObserver = nil
        if aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, procID)
            if let procID { AudioDeviceDestroyIOProcID(aggregateID, procID) }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        if let tapList { queue.sync { free(tapList.unsafeMutablePointer) } }   // after the IO proc's last cycle
        tapList = nil
    }

    private func tapFormat() throws -> AudioStreamBasicDescription {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check("read tap format", AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &description))
        return description
    }

    private func nominalSampleRate(of device: AudioObjectID) throws -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate = 0.0
        var size = UInt32(MemoryLayout<Double>.size)
        try check("read device sample rate", AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate))
        return rate
    }

    private func defaultOutputDevice() throws -> (id: AudioObjectID, uid: String) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check("find output device", AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID))

        address.mSelector = kAudioDevicePropertyDeviceUID
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check("read output device UID", AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &uid))
        guard let uid else { throw CoreAudioError(step: "read output device UID", status: -1) }
        return (deviceID, uid.takeRetainedValue() as String)
    }

    private func check(_ step: String, _ status: OSStatus) throws {
        guard status == noErr else { throw CoreAudioError(step: step, status: status) }
    }
}
