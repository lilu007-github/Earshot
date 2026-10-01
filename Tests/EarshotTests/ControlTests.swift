import Carbon.HIToolbox
import Foundation
import Testing
@testable import Earshot

@MainActor
struct GlobalHotKeyTests {
    @Test func shortcutsAreControlOptionLetters() {
        #expect(GlobalHotKey.Shortcut.toggleRecording.keyCode == UInt32(kVK_ANSI_E))
        #expect(GlobalHotKey.Shortcut.toggleSubtitles.keyCode == UInt32(kVK_ANSI_S))
        #expect(GlobalHotKey.Shortcut.highlight.keyCode == UInt32(kVK_ANSI_H))
        for shortcut in [GlobalHotKey.Shortcut.toggleRecording, .toggleSubtitles, .highlight] {
            #expect(shortcut.modifiers == UInt32(controlKey | optionKey))
            #expect(shortcut.display.hasPrefix("⌃⌥"))
        }
    }

    @Test func registersAndDispatchesToItsAction() throws {
        // An unusual combination so the test does not collide with the running app's shortcuts.
        let shortcut = GlobalHotKey.Shortcut(keyCode: UInt32(kVK_F19), modifiers: UInt32(controlKey | optionKey | shiftKey),
                                             display: "⌃⌥⇧F19")
        var presses = 0
        let hotKey = try #require(GlobalHotKey(shortcut) { presses += 1 })
        GlobalHotKey.fire(hotKey.id)
        GlobalHotKey.fire(hotKey.id)
        #expect(presses == 2)

        hotKey.unregister()
        GlobalHotKey.fire(hotKey.id)
        #expect(presses == 2)
    }

    @Test func eachHotKeyGetsItsOwnID() throws {
        let a = try #require(GlobalHotKey(.init(keyCode: UInt32(kVK_F18), modifiers: UInt32(controlKey | optionKey | shiftKey), display: "")) {})
        let b = try #require(GlobalHotKey(.init(keyCode: UInt32(kVK_F17), modifiers: UInt32(controlKey | optionKey | shiftKey), display: "")) {})
        #expect(a.id != b.id)
        a.unregister()
        b.unregister()
    }
}

@MainActor
struct ToggleRecordingTests {
    @Test func doesNothingWithoutAnAudioSource() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(library: SessionLibrary(directory: directory), translator: FakeTranslator())
        store.captureMicrophone = false
        store.captureSystemAudio = false
        await store.toggleRecording()
        #expect(store.status == .idle)
    }
}

@MainActor
struct AppPresenceTests {
    /// Only reads the status: registering would make the test runner a login item.
    @Test func readsTheLoginItemStatus() {
        _ = AppPresence.launchesAtLogin
    }
}

@MainActor
struct DockPreferenceTests {
    @Test func hidingTheDockIconUsesTheAccessoryPolicy() {
        #expect(AppPresence.activationPolicy(showInDock: true) == .regular)
        #expect(AppPresence.activationPolicy(showInDock: false) == .accessory)
    }
}
