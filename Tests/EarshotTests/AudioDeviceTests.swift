import CoreAudio
import Foundation
import Testing
@testable import Earshot

@MainActor
struct AudioDeviceObserverTests {
    private func wait(_ seconds: Double) async throws {
        try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    @Test func coalescesABurstOfNotificationsIntoOneChange() async throws {
        var changes = 0
        let observer = AudioDeviceObserver(selectors: [kAudioHardwarePropertyDefaultOutputDevice], delay: 0.05) { changes += 1 }
        observer.propertyChanged()
        observer.propertyChanged()
        observer.propertyChanged()
        try await wait(0.3)
        #expect(changes == 1)

        observer.propertyChanged()
        try await wait(0.3)
        #expect(changes == 2)
        observer.invalidate()
    }

    @Test func invalidatingCancelsAPendingChange() async throws {
        var changes = 0
        let observer = AudioDeviceObserver(selectors: [kAudioHardwarePropertyDefaultOutputDevice], delay: 0.1) { changes += 1 }
        observer.propertyChanged()
        observer.invalidate()
        observer.invalidate()   // safe to call twice
        try await wait(0.3)
        #expect(changes == 0)
    }
}

struct MicrophoneChoiceTests {
    private let builtIn = AudioInputDevice(id: 1, uid: "BuiltInMic", name: "MacBook Pro Microphone",
                                           transportType: kAudioDeviceTransportTypeBuiltIn)
    private let airPods = AudioInputDevice(id: 2, uid: "AirPods", name: "AirPods Pro",
                                           transportType: kAudioDeviceTransportTypeBluetooth)
    private let usb = AudioInputDevice(id: 3, uid: "USBMic", name: "USB Microphone",
                                       transportType: kAudioDeviceTransportTypeUSB)

    @Test func prefersTheBuiltInMicOverABluetoothDefault() {
        #expect(AudioInputDevices.choose(from: [builtIn, airPods], preferredUID: nil, defaultID: airPods.id) == builtIn)
        #expect(airPods.isBluetooth && !builtIn.isBluetooth)
    }

    @Test func usesANonBluetoothDefault() {
        #expect(AudioInputDevices.choose(from: [builtIn, usb], preferredUID: nil, defaultID: usb.id) == usb)
    }

    @Test func aPickedMicrophoneWinsEvenIfBluetooth() {
        #expect(AudioInputDevices.choose(from: [builtIn, airPods], preferredUID: "AirPods", defaultID: builtIn.id) == airPods)
    }

    @Test func fallsBackWhenThePickedMicrophoneIsGone() {
        #expect(AudioInputDevices.choose(from: [builtIn, usb], preferredUID: "AirPods", defaultID: usb.id) == usb)
    }

    @Test func usesTheBluetoothMicWhenItIsTheOnlyOne() {
        #expect(AudioInputDevices.choose(from: [airPods], preferredUID: nil, defaultID: airPods.id) == airPods)
        #expect(AudioInputDevices.choose(from: [], preferredUID: nil, defaultID: nil) == nil)
    }

    @Test func listsThisMacsMicrophones() {
        let devices = AudioInputDevices.all()
        #expect(!devices.isEmpty)
        #expect(devices.allSatisfy { !$0.uid.isEmpty && !$0.name.isEmpty })
        #expect(!devices.contains { $0.name == SystemAudioCapture.deviceName })
        print("Microphones:", devices.map { "\($0.name)\($0.isBuiltIn ? " [built-in]" : "")\($0.isBluetooth ? " [bluetooth]" : "")" })
    }
}
