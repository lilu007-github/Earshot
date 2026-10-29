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
/// rebuilt on the new device automatically.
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
    /// How many times capture moved to a new output device; for diagnostics.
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

    /// Rebuilds capture on the new output device. Called on the main queue.
    func outputDeviceChanged() {
        guard onBuffer != nil else { return }
        disconnect()
        do {
            try connect()
            reconnections += 1
            Log.audio.info("System audio moved to the new output device")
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

        let outputUID = try defaultOutputDeviceUID()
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
        guard let format = AVAudioFormat(streamDescription: &streamDescription) else {
            throw CoreAudioError(step: "read tap format", status: -1)
        }

        try check("create IO proc", AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { @Sendable _, inputData, inputTime, _, _ in
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: inputData, deallocator: nil) else { return }
            let time = inputTime.pointee
            onBuffer(buffer, time.mFlags.contains(.hostTimeValid) ? time.mHostTime : mach_absolute_time())
        })
        try check("start device", AudioDeviceStart(aggregateID, procID))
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

    private func defaultOutputDeviceUID() throws -> String {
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
        return uid.takeRetainedValue() as String
    }

    private func check(_ step: String, _ status: OSStatus) throws {
        guard status == noErr else { throw CoreAudioError(step: step, status: status) }
    }
}
