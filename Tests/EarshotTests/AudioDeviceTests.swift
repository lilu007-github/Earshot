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
