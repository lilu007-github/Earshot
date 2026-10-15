import Carbon.HIToolbox
import Foundation
import SwiftUI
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
                                             keyName: "F19")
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
        let a = try #require(GlobalHotKey(.init(keyCode: UInt32(kVK_F18), modifiers: UInt32(controlKey | optionKey | shiftKey), keyName: "")) {})
        let b = try #require(GlobalHotKey(.init(keyCode: UInt32(kVK_F17), modifiers: UInt32(controlKey | optionKey | shiftKey), keyName: "")) {})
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
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator())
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

struct ShortcutSettingsTests {
    @Test func showsModifierSymbolsInMacOrder() {
        let shortcut = GlobalHotKey.Shortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey | controlKey | optionKey),
                                             keyName: "K")
        #expect(shortcut.display == "⌃⌥⇧⌘K")
        #expect(GlobalHotKey.Shortcut.toggleRecording.display == "⌃⌥E")
    }

    @Test func convertsAppKitModifiers() {
        #expect(GlobalHotKey.Shortcut.carbonModifiers([.control, .option]) == UInt32(controlKey | optionKey))
        #expect(GlobalHotKey.Shortcut.carbonModifiers([.command, .shift]) == UInt32(cmdKey | shiftKey))
        #expect(GlobalHotKey.Shortcut.carbonModifiers([]) == 0)
    }

    /// Control or Option: Command alone (⌘C, ⌘Q) would take that key away from every app.
    @Test func needsControlOrOption() {
        #expect(!GlobalHotKey.Shortcut(keyCode: 0, modifiers: 0, keyName: "A").isUsable)
        #expect(!GlobalHotKey.Shortcut(keyCode: 0, modifiers: UInt32(shiftKey), keyName: "A").isUsable)
        #expect(!GlobalHotKey.Shortcut(keyCode: 0, modifiers: UInt32(cmdKey | shiftKey), keyName: "A").isUsable)
        #expect(GlobalHotKey.Shortcut(keyCode: 0, modifiers: UInt32(controlKey | cmdKey), keyName: "A").isUsable)
        #expect(GlobalHotKey.Shortcut(keyCode: 0, modifiers: UInt32(optionKey), keyName: "A").isUsable)
    }

    @Test func savesLoadsAndResetsAShortcut() throws {
        let defaults = try #require(UserDefaults(suiteName: "EarshotTests-\(UUID().uuidString)"))
        let action = GlobalHotKey.Action.highlight
        #expect(action.shortcut(in: defaults) == .highlight)

        let custom = GlobalHotKey.Shortcut(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | optionKey), keyName: "M")
        action.save(custom, in: defaults)
        #expect(action.shortcut(in: defaults) == custom)

        action.save(nil, in: defaults)
        #expect(action.shortcut(in: defaults) == .highlight)
        action.save(.highlight, in: defaults)   // saving the default stores nothing
        #expect(defaults.dictionary(forKey: "shortcut.highlight") == nil)
    }
}

@MainActor
struct SilenceStopTests {
    private func makeStore() -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.removeSpeakerEcho = false
        return store
    }

    @Test func speechResetsTheSilenceClock() {
        let store = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "Hello.", start: 0)]), from: .system)
        let heard = store.lastActivity
        #expect(!store.isSilentTooLong(now: heard.addingTimeInterval(14 * 60)))
        #expect(store.isSilentTooLong(now: heard.addingTimeInterval(15 * 60)))

        store.handle(.preview("and then"), from: .microphone)
        #expect(store.lastActivity >= heard)
        let previewed = store.lastActivity
        store.handle(.preview(""), from: .microphone)
        #expect(store.lastActivity == previewed)
    }

    @Test func neverStopsWhenTurnedOff() {
        let store = makeStore()
        store.autoStopMinutes = 0
        defer { store.autoStopMinutes = 15 }
        #expect(!store.isSilentTooLong(now: .now.addingTimeInterval(24 * 3600)))
    }

    @Test func theSilenceNoteClearsWithAnotherTranscript() {
        let store = makeStore()
        store.markStoppedForSilence()
        store.handle(.committed([.init(speaker: 0, text: "Hello.", start: 0)]), from: .system)
        #expect(store.stoppedForSilence)   // same transcript
        store.newSession()
        #expect(!store.stoppedForSilence)
    }

    @Test func notRecordingHasNoStartTime() {
        #expect(makeStore().recordingStartedAt == nil)
    }
}

/// Stands in for a recognizer; only its identity matters.
private final class StubRecognizer: SpeechRecognizing {
    func recognize(_ audio: [Float], offset: Double) async -> Recognition? { nil }
}

@MainActor
struct RecognizerPerSourceTests {
    /// Automatic detection remembers the previous sentence's language, so the microphone and the computer must
    /// not share one: a short "yeah" on the microphone would take the language of what the computer just said.
    @Test func automaticDetectionGetsARecognizerPerSource() {
        var made = 0
        let recognizers = TranscriptStore.recognizers(for: [.microphone, .system]) { made += 1; return StubRecognizer() }
        #expect(made == 2)
        #expect((recognizers[.microphone] as AnyObject) !== (recognizers[.system] as AnyObject))
    }

    @Test func aFixedLanguageCanShareOne() {
        let shared = StubRecognizer()
        let recognizers = TranscriptStore.recognizers(for: [.microphone, .system]) { shared }
        #expect(recognizers.count == 2)
        #expect((recognizers[.microphone] as AnyObject) === (recognizers[.system] as AnyObject))
    }
}

@MainActor
struct CaptureFailureTests {
    /// A source that dies mid-recording says so in the status bar instead of recording silence.
    @Test func aCaptureFailureIsReportedWhileRecording() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.captureFailed(.microphone, MicrophoneError.noInput)
        #expect(store.captureError == nil)   // not recording: a late callback from a stopped run is ignored
        store.status = .running
        store.captureFailed(.microphone, MicrophoneError.noInput)
        let message = store.captureError ?? ""
        #expect(message.contains("No microphone was found.") && message.contains("Stop and start again"), "\(message)")
    }
}

@MainActor
struct QuitTests {
    private func makeStore() -> (TranscriptStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.recognizeVoices = false
        store.summarizeWhenDone = false
        return (store, directory)
    }

    @Test func quittingSavesWhatWasWaitingForTheSaveDelay() async {
        let (store, directory) = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "Last words.", start: 0)]), from: .system)
        #expect(SessionLibrary(directory: directory).sessions.isEmpty)   // the save is still a second away
        await store.prepareToQuit()
        #expect(SessionLibrary(directory: directory).sessions.first?.entries.map(\.text) == ["Last words."])
    }

    @Test func quittingWhileRecordingStopsAndSavesFirst() async {
        let (store, directory) = makeStore()
        store.status = .running
        store.handle(.committed([.init(speaker: 0, text: "Still talking.", start: 0)]), from: .microphone)
        await store.prepareToQuit()
        #expect(store.isIdle)
        #expect(SessionLibrary(directory: directory).sessions.first?.entries.map(\.text) == ["Still talking."])
    }
}

@MainActor
struct SettingsStorageTests {
    @Test func settingsLiveInTheGivenDefaults() {
        let defaults = MemoryDefaults()
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: defaults, library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        #expect(store.translationTarget == .chinese)
        #expect(store.summarizeWhenDone)
        store.translationTarget = .japanese
        store.autoStopMinutes = 30
        store.wordReplacements = [WordReplacement(find: "a", replace: "b")]

        let reopened = TranscriptStore(defaults: defaults, library: SessionLibrary(directory: directory),
                                       translator: FakeTranslator(), summarizer: FakeSummarizer())
        #expect(reopened.translationTarget == .japanese)
        #expect(reopened.autoStopMinutes == 30)
        #expect(reopened.wordReplacements.map(\.replace) == ["b"])
        #expect(TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                translator: FakeTranslator(), summarizer: FakeSummarizer()).translationTarget == .chinese)
    }
}

@MainActor
struct ShortcutHelpTests {
    @Test func listsTheUsersGlobalShortcuts() {
        let defaults = MemoryDefaults()
        GlobalHotKey.Action.highlight.save(GlobalHotKey.Shortcut(keyCode: 4, modifiers: UInt32(cmdKey | shiftKey), keyName: "J"),
                                           in: defaults)
        let global = ShortcutsView.rows(defaults: defaults)[0].rows
        #expect(global.map(\.keys) == ["⌃⌥E", "⌃⌥S", "⇧⌘J"])
    }

    @Test func menuShortcutsFollowTheGlobalOnes() {
        let shortcut = GlobalHotKey.Shortcut(keyCode: 4, modifiers: UInt32(controlKey | optionKey), keyName: "H").keyboardShortcut
        #expect(shortcut?.key == KeyEquivalent("h"))
        #expect(shortcut?.modifiers == [.control, .option])
        #expect(GlobalHotKey.Shortcut(keyCode: 96, modifiers: UInt32(controlKey), keyName: "F5").keyboardShortcut == nil)
    }
}

@MainActor
struct ShortcutConflictTests {
    @Test func findsAnotherActionUsingTheSameKeys() {
        let defaults = MemoryDefaults()
        let subtitles = GlobalHotKey.Action.toggleSubtitles.shortcut(in: defaults)
        #expect(GlobalHotKey.Action.highlight.conflict(with: subtitles, in: defaults) == .toggleSubtitles)
        #expect(GlobalHotKey.Action.toggleSubtitles.conflict(with: subtitles, in: defaults) == nil)   // its own keys
        let fresh = GlobalHotKey.Shortcut(keyCode: 4, modifiers: UInt32(cmdKey | shiftKey), keyName: "J")
        #expect(GlobalHotKey.Action.highlight.conflict(with: fresh, in: defaults) == nil)
    }
}

@MainActor
struct URLCommandTests {
    @Test func parsesCommands() {
        #expect(URLCommand(URL(string: "earshot://start")!) == .start)
        #expect(URLCommand(URL(string: "EARSHOT://Stop")!) == .stop)
        #expect(URLCommand(URL(string: "earshot:toggle")!) == .toggle)
        #expect(URLCommand(URL(string: "earshot://note?text=Ask%20about%20budget")!) == .note("Ask about budget"))
        #expect(URLCommand(URL(string: "earshot://note?text=%20")!) == nil)
        #expect(URLCommand(URL(string: "earshot://launch-missiles")!) == nil)
        #expect(URLCommand(URL(string: "https://start")!) == nil)
    }

    /// Any web page can open earshot:// links. Until the user allows it, they can't turn on the microphone, stop
    /// or pause a recording, or write notes; the status bar says how to allow it. Highlight and subtitles work.
    @Test func linksCantControlRecordingUntilAllowed() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        #expect(!store.allowLinkControl)
        await store.perform(.note("from a web page"))
        #expect(store.session.notes == nil)
        #expect(store.blockedLinkCommand)
        await store.perform(.start)
        #expect(store.isIdle)
        await store.perform(.subtitles)
        #expect(store.showSubtitles)
        store.showSubtitles = false

        store.allowLinkControl = true
        #expect(!store.blockedLinkCommand)
        await store.perform(.note("from Shortcuts"))
        #expect(store.session.notes == "from Shortcuts")
        #expect(URLCommand.start.needsPermission && URLCommand.note("x").needsPermission)
        #expect(!URLCommand.highlight.needsPermission && !URLCommand.subtitles.needsPermission)
    }

    @Test func capsNoteText() {
        let long = String(repeating: "a", count: 5000)
        #expect(URLCommand(URL(string: "earshot://note?text=\(long)")!) == .note(String(repeating: "a", count: URLCommand.longestNote)))
    }

    /// The log names the command only; a note's text stays out of it.
    @Test func logsTheCommandNameWithoutTheNoteText() {
        #expect(URLCommand.start.name == "start")
        #expect(URLCommand.note("secret plans").name == "note")
    }

    @Test func addsNotesAndTogglesSubtitles() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.allowLinkControl = true
        await store.perform(.note("First"))
        await store.perform(.note("Second"))
        #expect(store.session.notes == "First\nSecond")
        store.handle(.committed([.init(speaker: 0, text: "Hello.", start: 0)]), from: .system)
        await store.perform(.highlight)
        #expect(store.session.entries[0].isHighlighted == true)
    }
}

@MainActor
struct PauseTests {
    @Test func notRecordingShowsNoTime() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        #expect(store.elapsedSeconds == 0)
        #expect(formatDuration(Double(754)) == "12:34")   // how the menu bar shows it
    }

    @Test func onlyARunningRecordingCanPause() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.togglePause()
        #expect(!store.isPaused)
        #expect(URLCommand(URL(string: "earshot://pause")!) == .pause)
    }

    @Test func theFlagIsSafeToReadFromCaptureThreads() async {
        let flag = PauseFlag()
        flag.isOn = true
        let seen = await Task.detached { flag.isOn }.value
        #expect(seen)
    }
}
