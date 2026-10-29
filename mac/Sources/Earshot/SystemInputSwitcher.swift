import CoreAudio
import Foundation

/// The system default microphone, behind a protocol so tests don't change the real setting.
protocol SystemInputControlling: AnyObject {
    var inputDevices: [AudioDevice] { get }
    var defaultInputUID: String? { get }
    @discardableResult func setDefaultInput(uid: String) -> Bool
    /// Calls `onChange` on the main queue when the default microphone changes or devices come and go.
    func observe(_ onChange: @escaping @MainActor @Sendable () -> Void)
    func stopObserving()
}

final class CoreAudioSystemInput: SystemInputControlling {
    private var observer: AudioDeviceObserver?

    var inputDevices: [AudioDevice] { AudioInputDevices.all() }

    var defaultInputUID: String? {
        guard let id = AudioInputDevices.defaultInputID() else { return nil }
        return inputDevices.first { $0.id == id }?.uid
    }

    func setDefaultInput(uid: String) -> Bool {
        guard var id = inputDevices.first(where: { $0.uid == uid })?.id else { return false }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                          UInt32(MemoryLayout<AudioObjectID>.size), &id) == noErr
    }

    func observe(_ onChange: @escaping @MainActor @Sendable () -> Void) {
        observer = AudioDeviceObserver(selectors: [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices],
                                       onChange: onChange)
    }

    func stopObserving() {
        observer?.invalidate()
        observer = nil
    }
}

/// For apps with no microphone setting, such as WeChat: while Speak to Meeting runs, makes the meeting device
/// (BlackHole) the system microphone, takes it back when macOS hands the default to AirPods that just
/// connected, and afterwards restores the microphone the user had. That microphone is saved in the defaults, so
/// after a crash the next launch restores it instead of leaving every app listening to BlackHole.
@MainActor
final class SystemInputSwitcher {
    static let restoreKey = "systemInputToRestore"
    private let system: SystemInputControlling
    private let defaults: UserDefaults
    /// The device being kept as the system microphone, while engaged.
    private(set) var meetingUID: String?

    init(system: SystemInputControlling, defaults: UserDefaults) {
        self.system = system
        self.defaults = defaults
    }

    /// Makes `meetingUID` the system microphone until `release()`. False if it has no input (nothing changes).
    @discardableResult func engage(meetingUID: String) -> Bool {
        guard system.inputDevices.contains(where: { $0.uid == meetingUID }) else { return false }
        self.meetingUID = meetingUID
        enforce()
        system.observe { [weak self] in MainActor.assumeIsolated { self?.enforce() } }
        return true
    }

    /// Puts the meeting device back as the default if something else took over, remembering that device as
    /// the one to restore (AirPods that connected meanwhile are what the user would have had).
    private func enforce() {
        guard let meetingUID, let current = system.defaultInputUID, current != meetingUID else { return }
        defaults.set(current, forKey: Self.restoreKey)
        if system.setDefaultInput(uid: meetingUID) {
            Log.audio.info("System microphone set to the meeting device")
        }
    }

    func release() {
        guard meetingUID != nil else { return }
        system.stopObserving()
        meetingUID = nil
        restoreSaved()
    }

    /// Restores the microphone saved by an engagement that didn't end cleanly (or just ended) — but only while a
    /// virtual device is still the default; if the user picked another microphone since, that choice stays.
    func restoreSaved() {
        guard let saved = defaults.string(forKey: Self.restoreKey) else { return }
        let devices = system.inputDevices
        guard let current = devices.first(where: { $0.uid == system.defaultInputUID }), current.isVirtual else {
            // The user has picked another microphone since: nothing to restore.
            defaults.removeObject(forKey: Self.restoreKey)
            return
        }
        // The saved microphone isn't connected right now (AirPods in their case): keep the note, so a later
        // launch can still put it back while a virtual device holds the default. Forgetting it here left
        // BlackHole as every app's microphone for good.
        guard devices.contains(where: { $0.uid == saved }) else { return }
        if system.setDefaultInput(uid: saved) {
            defaults.removeObject(forKey: Self.restoreKey)
            Log.audio.info("System microphone restored")
        }
    }
}
