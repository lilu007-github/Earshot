import CoreAudio
import Foundation

/// Watches audio device settings: system-wide ones such as the default output changing when AirPods connect,
/// or one device's, such as its sample rate. Core Audio often reports one change several times in a row, so
/// notifications are coalesced and `onChange` runs once, on the main queue, after things settle.
final class AudioDeviceObserver: @unchecked Sendable {
    private let object: AudioObjectID
    private let selectors: [AudioObjectPropertySelector]
    private let delay: TimeInterval
    private let onChange: @MainActor @Sendable () -> Void
    private let queue = DispatchQueue(label: "Earshot.AudioDeviceObserver")
    private var listener: AudioObjectPropertyListenerBlock?
    private var pending: DispatchWorkItem?

    init(object: AudioObjectID = AudioObjectID(kAudioObjectSystemObject), selectors: [AudioObjectPropertySelector],
         delay: TimeInterval = 0.3, onChange: @escaping @MainActor @Sendable () -> Void) {
        self.object = object
        self.selectors = selectors
        self.delay = delay
        self.onChange = onChange
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.propertyChanged() }
        self.listener = listener
        for selector in selectors {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(object, &address, queue, listener)
        }
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        guard let listener else { return }
        for selector in selectors {
            var address = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(object, &address, queue, listener)
        }
        self.listener = nil
        queue.sync { pending?.cancel() }
    }

    /// Called for every Core Audio notification; schedules a single `onChange`.
    func propertyChanged() {
        queue.async { [self] in
            pending?.cancel()
            let work = DispatchWorkItem { [onChange] in DispatchQueue.main.async(execute: onChange) }
            pending = work
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }
}

/// An audio device, for recording or playback.
struct AudioDevice: Identifiable, Equatable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let transportType: UInt32

    /// Bluetooth headsets such as AirPods drop to low-quality "call" audio, for playback too, while their
    /// microphone is in use.
    var isBluetooth: Bool {
        transportType == kAudioDeviceTransportTypeBluetooth || transportType == kAudioDeviceTransportTypeBluetoothLE
    }

    var isBuiltIn: Bool { transportType == kAudioDeviceTransportTypeBuiltIn }

    /// A software device such as BlackHole, which other apps can use as a microphone.
    var isVirtual: Bool { transportType == kAudioDeviceTransportTypeVirtual }
}

enum AudioInputDevices {
    /// Every device with at least one input channel, except Earshot's own capture device.
    static func all() -> [AudioDevice] {
        devices(scope: kAudioObjectPropertyScopeInput)
    }

    /// Every device with at least one channel in `scope`, except Earshot's own capture device.
    static func devices(scope: AudioObjectPropertyScope) -> [AudioDevice] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr
        else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr
        else { return [] }

        return ids.compactMap { id in
            guard channelCount(id, scope: scope) > 0, let uid = string(kAudioDevicePropertyDeviceUID, of: id),
                  let name = string(kAudioObjectPropertyName, of: id), name != SystemAudioCapture.deviceName
            else { return nil }
            return AudioDevice(id: id, uid: uid, name: name, transportType: uint32(kAudioDevicePropertyTransportType, of: id))
        }
    }

    static func defaultInputID() -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyDefaultInputDevice)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    /// The microphone to record from. A device the user picked wins if it is connected. Otherwise the
    /// system default is used, unless it is a Bluetooth headset — then the built-in microphone is used, so the
    /// headset keeps playing in full quality — or a virtual device such as BlackHole: apps without a
    /// microphone setting (WeChat) need BlackHole as the system default for Speak to Meeting, and recording
    /// from it Earshot would hear only its own translations.
    static func choose(from devices: [AudioDevice], preferredUID: String?, defaultID: AudioObjectID?) -> AudioDevice? {
        if let preferredUID, let preferred = devices.first(where: { $0.uid == preferredUID }) {
            return preferred
        }
        let systemDefault = devices.first { $0.id == defaultID }
        if let systemDefault, !systemDefault.isBluetooth, !systemDefault.isVirtual {
            return systemDefault
        }
        let real = devices.filter { !$0.isVirtual }
        return real.first(where: \.isBuiltIn)
            ?? systemDefault.flatMap { $0.isVirtual ? nil : $0 }
            ?? real.first
            ?? systemDefault ?? devices.first
    }

    /// `choose` applied to the devices connected right now.
    static func current(preferredUID: String?) -> AudioDevice? {
        choose(from: all(), preferredUID: preferredUID, defaultID: defaultInputID())
    }

    // MARK: - Core Audio helpers

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func channelCount(_ id: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let buffers = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ selector: AudioObjectPropertySelector, of id: AudioObjectID) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func uint32(_ selector: AudioObjectPropertySelector, of id: AudioObjectID) -> UInt32 {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value)
        return value
    }
}

enum AudioOutputDevices {
    static func all() -> [AudioDevice] {
        AudioInputDevices.devices(scope: kAudioObjectPropertyScopeOutput)
    }

    /// Where spoken translation goes: the device the user picked, otherwise a virtual device that meeting
    /// apps can use as their microphone (BlackHole first).
    static func choose(from devices: [AudioDevice], preferredUID: String?) -> AudioDevice? {
        if let preferredUID, let preferred = devices.first(where: { $0.uid == preferredUID }) {
            return preferred
        }
        return devices.first { $0.name.localizedCaseInsensitiveContains("BlackHole") }
            ?? devices.first(where: \.isVirtual)
    }

    static func current(preferredUID: String?) -> AudioDevice? {
        choose(from: all(), preferredUID: preferredUID)
    }
}
