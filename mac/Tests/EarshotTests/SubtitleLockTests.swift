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
        #expect(defaults.bool(forKey: "subtitlesLocked"))
        #expect(makeStore(defaults: defaults).subtitlesLocked)
    }

    @Test func theLockedPanelIgnoresTheMouse() {
        let store = makeStore()
        let controller = SubtitlePanelController.shared
        store.subtitlesLocked = true
        controller.show(store: store)
        #expect(controller.isLocked)
        store.subtitlesLocked = false
        #expect(!controller.isLocked)
        controller.hide()
    }
}
