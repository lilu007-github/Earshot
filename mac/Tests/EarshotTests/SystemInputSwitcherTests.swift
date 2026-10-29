import CoreAudio
import Foundation
import Testing
@testable import Earshot

/// A pretend system microphone setting.
final class FakeSystemInput: SystemInputControlling {
    var inputDevices: [AudioDevice]
    var defaultInputUID: String?
    private var onChange: (@MainActor @Sendable () -> Void)?
    var isObserving: Bool { onChange != nil }

    init(devices: [AudioDevice], default uid: String?) {
        inputDevices = devices
        defaultInputUID = uid
    }

    func setDefaultInput(uid: String) -> Bool {
        guard inputDevices.contains(where: { $0.uid == uid }) else { return false }
        defaultInputUID = uid
        return true
    }

    func observe(_ onChange: @escaping @MainActor @Sendable () -> Void) { self.onChange = onChange }
    func stopObserving() { onChange = nil }

    /// macOS changing the default by itself, as when AirPods connect.
    @MainActor func systemPicks(_ uid: String) {
        defaultInputUID = uid
        onChange?()
    }
}

@MainActor
struct SystemInputSwitcherTests {
    nonisolated static let builtIn = AudioDevice(id: 1, uid: "BuiltInMic", name: "MacBook Pro Microphone", transportType: kAudioDeviceTransportTypeBuiltIn)
    nonisolated static let airPods = AudioDevice(id: 2, uid: "AirPods", name: "AirPods Pro", transportType: kAudioDeviceTransportTypeBluetooth)
    nonisolated static let usb = AudioDevice(id: 3, uid: "USBMic", name: "USB Microphone", transportType: kAudioDeviceTransportTypeUSB)
    nonisolated static let blackHole = AudioDevice(id: 4, uid: "BlackHole2ch_UID", name: "BlackHole 2ch", transportType: kAudioDeviceTransportTypeVirtual)

    private func make(default uid: String = builtIn.uid) -> (SystemInputSwitcher, FakeSystemInput, UserDefaults) {
        let system = FakeSystemInput(devices: [Self.builtIn, Self.airPods, Self.usb, Self.blackHole], default: uid)
        let defaults = MemoryDefaults()
        return (SystemInputSwitcher(system: system, defaults: defaults), system, defaults)
    }

    @Test func switchesToTheMeetingDeviceAndBack() {
        let (switcher, system, defaults) = make()
        #expect(switcher.engage(meetingUID: Self.blackHole.uid))
        #expect(system.defaultInputUID == Self.blackHole.uid && system.isObserving)
        #expect(defaults.string(forKey: SystemInputSwitcher.restoreKey) == Self.builtIn.uid)   // survives a crash
        switcher.release()
        #expect(system.defaultInputUID == Self.builtIn.uid && !system.isObserving)
        #expect(defaults.string(forKey: SystemInputSwitcher.restoreKey) == nil)
    }

    /// macOS hands the default to AirPods when they connect; take it back, and give AirPods back afterwards.
    @Test func takesTheMicrophoneBackFromAirPodsThatConnect() {
        let (switcher, system, _) = make()
        switcher.engage(meetingUID: Self.blackHole.uid)
        system.systemPicks(Self.airPods.uid)
        #expect(system.defaultInputUID == Self.blackHole.uid)
        switcher.release()
        #expect(system.defaultInputUID == Self.airPods.uid)
    }

    @Test func aDeviceWithoutInputChangesNothing() {
        let (switcher, system, defaults) = make()
        #expect(!switcher.engage(meetingUID: "OutputOnly"))
        #expect(system.defaultInputUID == Self.builtIn.uid && !system.isObserving)
        #expect(defaults.string(forKey: SystemInputSwitcher.restoreKey) == nil)
    }

    @Test func alreadyTheDefaultIsLeftAsItWasAfterwards() {
        let (switcher, system, _) = make(default: Self.blackHole.uid)
        switcher.engage(meetingUID: Self.blackHole.uid)
        switcher.release()
        #expect(system.defaultInputUID == Self.blackHole.uid)   // the user had chosen it; nothing to restore
    }

    /// After a crash, the next launch restores the saved microphone, unless the user has picked another since.
    @Test func restoresAfterACrashOnlyWhileTheVirtualDeviceIsStillTheDefault() {
        let (switcher, system, defaults) = make(default: Self.blackHole.uid)
        defaults.set(Self.builtIn.uid, forKey: SystemInputSwitcher.restoreKey)
        switcher.restoreSaved()
        #expect(system.defaultInputUID == Self.builtIn.uid)

        let (other, otherSystem, otherDefaults) = make(default: Self.usb.uid)
        otherDefaults.set(Self.builtIn.uid, forKey: SystemInputSwitcher.restoreKey)
        other.restoreSaved()
        #expect(otherSystem.defaultInputUID == Self.usb.uid)
        #expect(otherDefaults.string(forKey: SystemInputSwitcher.restoreKey) == nil)
    }

    /// After a crash with AirPods as the microphone to restore, the next launch may find them in their case: the
    /// note must survive until they are back, or BlackHole stays every app's microphone for good.
    @Test func keepsTheNoteUntilTheSavedMicrophoneIsBack() {
        let system = FakeSystemInput(devices: [Self.builtIn, Self.blackHole], default: Self.blackHole.uid)
        let defaults = MemoryDefaults()
        defaults.set(Self.airPods.uid, forKey: SystemInputSwitcher.restoreKey)
        let switcher = SystemInputSwitcher(system: system, defaults: defaults)
        switcher.restoreSaved()
        #expect(system.defaultInputUID == Self.blackHole.uid)
        #expect(defaults.string(forKey: SystemInputSwitcher.restoreKey) == Self.airPods.uid)

        system.inputDevices.append(Self.airPods)
        switcher.restoreSaved()
        #expect(system.defaultInputUID == Self.airPods.uid)
        #expect(defaults.string(forKey: SystemInputSwitcher.restoreKey) == nil)
    }

    @Test func theStoreRestoresWhenItStarts() {
        let system = FakeSystemInput(devices: [Self.builtIn, Self.blackHole], default: Self.blackHole.uid)
        let defaults = MemoryDefaults()
        defaults.set(Self.builtIn.uid, forKey: SystemInputSwitcher.restoreKey)
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: defaults, library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer(), systemInputControl: system)
        #expect(system.defaultInputUID == Self.builtIn.uid)
        store.switchSystemMicrophone = true   // not speaking into a meeting: nothing switches yet
        #expect(system.defaultInputUID == Self.builtIn.uid)
        #expect(TranscriptStore(defaults: defaults, library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                summarizer: FakeSummarizer(), systemInputControl: system).switchSystemMicrophone)
    }
}

/// The real system setting: switch to BlackHole and back. Changes the Mac's microphone for a moment.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
@MainActor
struct SystemInputIntegrationTests {
    @Test func switchesTheRealSystemMicrophoneAndRestoresIt() throws {
        let system = CoreAudioSystemInput()
        guard let blackHole = system.inputDevices.first(where: { $0.name.localizedCaseInsensitiveContains("BlackHole") }),
              let original = system.defaultInputUID, original != blackHole.uid else { return }
        defer { _ = system.setDefaultInput(uid: original) }
        let switcher = SystemInputSwitcher(system: system, defaults: MemoryDefaults())
        #expect(switcher.engage(meetingUID: blackHole.uid))
        #expect(system.defaultInputUID == blackHole.uid)
        switcher.release()
        #expect(system.defaultInputUID == original)
    }
}
