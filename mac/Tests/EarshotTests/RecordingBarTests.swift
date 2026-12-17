import Foundation
import Testing
@testable import Earshot

/// The floating recording bar: shown while recording, with a time that stands still while paused.
@MainActor
struct RecordingBarTests {
    private final class FakeBar: RecordingBarPresenting {
        var shown = false
        var shows = 0
        func show(store: TranscriptStore) { shown = true; shows += 1 }
        func hide() { shown = false }
    }

    private func makeStore(defaults: MemoryDefaults = MemoryDefaults()) -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        return TranscriptStore(defaults: defaults, library: SessionLibrary(directory: directory),
                               translator: FakeTranslator(), summarizer: FakeSummarizer())
    }

    @Test func pausedTimeIsNotCounted() {
        let start = Date(timeIntervalSince1970: 1000)
        var clock = RecordingClock(startedAt: start)
        #expect(clock.recorded(at: start.addingTimeInterval(10)) == 10)
        clock.pause(at: start.addingTimeInterval(10))
        #expect(clock.recorded(at: start.addingTimeInterval(25)) == 10)   // stands still while paused
        clock.pause(at: start.addingTimeInterval(20))                      // a second pause changes nothing
        clock.resume(at: start.addingTimeInterval(30))
        #expect(clock.recorded(at: start.addingTimeInterval(35)) == 15)
        #expect(clock.countingFrom == start.addingTimeInterval(20))
        clock.resume(at: start.addingTimeInterval(40))                     // resuming when not paused changes nothing
        #expect(clock.recorded(at: start.addingTimeInterval(40)) == 20)
    }

    @Test func showsWhileRecordingAndHidesAfter() {
        let store = makeStore()
        let bar = FakeBar()
        store.recordingBar = bar
        #expect(store.showRecordingBar)   // on by default
        store.status = .preparing("Starting…")
        #expect(!bar.shown)
        store.status = .running
        #expect(bar.shown)
        store.status = .preparing("Finishing…")
        #expect(!bar.shown)
        store.status = .idle
        #expect(!bar.shown)
    }

    @Test func theSettingTurnsItOffAndIsKept() {
        let defaults = MemoryDefaults()
        let store = makeStore(defaults: defaults)
        let bar = FakeBar()
        store.recordingBar = bar
        store.status = .running
        #expect(bar.shown)
        store.showRecordingBar = false
        #expect(!bar.shown)
        store.status = .idle
        store.status = .running
        #expect(!bar.shown)
        #expect(!makeStore(defaults: defaults).showRecordingBar)
        store.showRecordingBar = true
        #expect(bar.shown)
    }

    /// Open Earshot (recording bar, menu bar) brings the main window forward rather than making a second one,
    /// which a window group did. Scenes can't run in a test, so this checks how they are declared.
    @Test(arguments: ["EarshotApp.swift", "SubtitlesApp.swift"])
    func theMainWindowIsASingleWindow(_ file: String) throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources/Earshot")
        let text = try String(contentsOf: sources.appending(path: file), encoding: .utf8)
        #expect(!text.contains("WindowGroup("))
        #expect(text.contains("Window(\"Earshot\", id: Self.mainWindowID)") || text.contains("Window(\"Hibiki\", id: Self.mainWindowID)"))
    }

    /// Pause and resume from the bar go through the same store method as the toolbar, which keeps the clock.
    @Test func pausingStopsTheClock() {
        let store = makeStore()
        store.status = .running
        store.recordingClock = RecordingClock(startedAt: .now.addingTimeInterval(-60))
        store.togglePause()
        #expect(store.isPaused && store.recordingClock.pausedSince != nil)
        store.togglePause()
        #expect(!store.isPaused && store.recordingClock.pausedSince == nil)
        #expect(store.recordingClock.pausedTotal >= 0)
    }

    /// Sharing the screen in the call being recorded leaves the bar out; never shown, so no window opens.
    @Test func theBarIsLeftOutOfScreenSharing() {
        #expect(RecordingBarPanel().sharingType == .none)
    }
}
