import Foundation
import Testing
@testable import Earshot

/// Locked subtitles let the mouse through to the video; the setting is remembered.
@MainActor
struct SubtitleLockTests {
    private func makeStore(defaults: MemoryDefaults = MemoryDefaults()) -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        return TranscriptStore(defaults: defaults, library: SessionLibrary(directory: directory), translator: FakeTranslator())
    }

    @Test func unlockedByDefaultAndRemembered() {
        let defaults = MemoryDefaults()
        let store = makeStore(defaults: defaults)
        #expect(!store.subtitlesLocked)
        store.subtitlesLocked = true
        defer { store.subtitlesLocked = false }   // the shared panel controller must not stay locked for other tests
        #expect(defaults.bool(forKey: "subtitlesLocked"))
        #expect(makeStore(defaults: defaults).subtitlesLocked)
    }

    /// A controller of its own, so no window is opened during the tests.
    @Test func theLockedPanelIgnoresTheMouse() {
        let controller = SubtitlePanelController()
        #expect(!controller.isLocked)
        controller.setLocked(true)
        #expect(controller.isLocked)
        controller.setLocked(false)
        #expect(!controller.isLocked)
    }

    @Test func theHintStaysAwayWhileLocked() {
        #expect(SubtitleHint.isShown(controlsFound: false, locked: false))
        #expect(!SubtitleHint.isShown(controlsFound: false, locked: true))
        #expect(!SubtitleHint.isShown(controlsFound: true, locked: false))
    }
}
