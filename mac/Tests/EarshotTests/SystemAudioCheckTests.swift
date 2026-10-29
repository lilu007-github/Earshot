import Foundation
import Testing
@testable import Earshot

/// Telling a refused System Audio Recording permission from ordinary quiet.
struct SilentCaptureDetectorTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    /// `#expect` can't call a mutating method, so this does.
    private func observe(_ detector: inout SilentCaptureDetector, playing: Bool, level: Float, at seconds: TimeInterval) -> Bool {
        detector.observe(playing: playing, level: level, now: start + seconds)
    }

    @Test func concludesAfterSilenceWhileSomethingPlays() {
        var detector = SilentCaptureDetector(patience: 20)
        #expect(!observe(&detector, playing: true, level: 0, at: 0))
        #expect(!observe(&detector, playing: true, level: 0, at: 19))
        #expect(observe(&detector, playing: true, level: 0, at: 20))
        #expect(detector.isBlocked)
        // Reported once; the conclusion stands.
        #expect(!observe(&detector, playing: true, level: 0, at: 30))
        #expect(detector.isBlocked)
    }

    @Test func quietWithNothingPlayingProvesNothing() {
        var detector = SilentCaptureDetector(patience: 20)
        #expect(!observe(&detector, playing: false, level: 0, at: 0))
        #expect(!observe(&detector, playing: false, level: 0, at: 60))
        #expect(!detector.isBlocked)
        // The clock starts when something plays.
        #expect(!observe(&detector, playing: true, level: 0, at: 60))
        #expect(!observe(&detector, playing: true, level: 0, at: 79))
        #expect(observe(&detector, playing: true, level: 0, at: 80))
    }

    @Test func aGapInPlayingRestartsTheClock() {
        var detector = SilentCaptureDetector(patience: 20)
        #expect(!observe(&detector, playing: true, level: 0, at: 0))
        #expect(!observe(&detector, playing: false, level: 0, at: 15))
        #expect(!observe(&detector, playing: true, level: 0, at: 16))
        #expect(!observe(&detector, playing: true, level: 0, at: 35))
        #expect(observe(&detector, playing: true, level: 0, at: 36))
    }

    /// A quiet moment in a call is not a permission problem: a refused tap never delivers anything.
    @Test func anythingHeardRulesItOut() {
        var detector = SilentCaptureDetector(patience: 20)
        #expect(!observe(&detector, playing: true, level: 0.3, at: 0))
        #expect(!observe(&detector, playing: true, level: 0, at: 100))
        #expect(!observe(&detector, playing: true, level: 0, at: 200))
        #expect(!detector.isBlocked)
    }

    /// A pause stops the sampling, so the clock must not run through it.
    @Test func aPauseStopsTheClock() {
        var detector = SilentCaptureDetector(patience: 20)
        #expect(!observe(&detector, playing: true, level: 0, at: 0))
        detector.suspend()
        #expect(!observe(&detector, playing: true, level: 0, at: 100))
        #expect(!detector.isBlocked)
        #expect(observe(&detector, playing: true, level: 0, at: 120))
    }

    @Test func soundClearsTheConclusion() {
        var detector = SilentCaptureDetector(patience: 1)
        _ = observe(&detector, playing: true, level: 0, at: 0)
        #expect(observe(&detector, playing: true, level: 0, at: 1))
        #expect(!observe(&detector, playing: true, level: 0.2, at: 2))
        #expect(!detector.isBlocked)
    }
}

struct SystemAudioCheckTests {
    @Test func anyAppCountsUnlessCaptureIsLimitedToOne() {
        #expect(SystemAudioCheck.playingApp(["com.apple.Music"], app: nil) == "com.apple.Music")
        #expect(SystemAudioCheck.playingApp([], app: nil) == nil)
        #expect(SystemAudioCheck.playingApp(["com.apple.Music"], app: "com.apple.Safari") == nil)
        #expect(SystemAudioCheck.playingApp(["com.apple.Safari"], app: "com.apple.Safari") == "com.apple.Safari")
        // Browsers play from helper processes.
        #expect(SystemAudioCheck.playingApp(["com.google.Chrome.helper"], app: "com.google.Chrome") == "com.google.Chrome.helper")
        #expect(SystemAudioCheck.playingApp(["com.google.Chromeless"], app: "com.google.Chrome") == nil)
    }

    /// Call apps keep their output running through silence, so they never count, even as the captured app.
    @Test func callAppsDoNotCount() {
        #expect(SystemAudioCheck.isCallApp("us.zoom.xos"))
        #expect(SystemAudioCheck.isCallApp("com.microsoft.teams2.helper"))
        #expect(!SystemAudioCheck.isCallApp("com.apple.Music"))
        #expect(SystemAudioCheck.playingApp(["us.zoom.xos", "com.apple.FaceTime"], app: nil) == nil)
        #expect(SystemAudioCheck.playingApp(["us.zoom.xos"], app: "us.zoom.xos") == nil)
        #expect(SystemAudioCheck.playingApp(["us.zoom.xos", "com.apple.Music"], app: nil) == "com.apple.Music")
    }

    @Test func theSetupAssistantsVerdict() {
        #expect(SystemAudioCheck.verdict(heard: true, playing: true, firstAsk: true) == .heard)
        #expect(SystemAudioCheck.verdict(heard: true, playing: false, firstAsk: false) == .heard)
        #expect(SystemAudioCheck.verdict(heard: false, playing: true, firstAsk: false) == .blocked)
        // The permission question swallows the first capture's audio, so that silence says nothing.
        #expect(SystemAudioCheck.verdict(heard: false, playing: true, firstAsk: true) == .unknown)
        #expect(SystemAudioCheck.verdict(heard: false, playing: false, firstAsk: false) == .unknown)
    }

    @Test func theFlagRemembersAnySound() {
        let flag = SoundFlag()
        flag.note(level: 0)
        #expect(!flag.heard)
        flag.note(level: 0.01)
        flag.note(level: 0)
        #expect(flag.heard)
    }
}

/// The store feeds the detector and the status bar shows the conclusion.
@MainActor
struct SystemAudioBlockedStoreTests {
    private func makeStore() -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator())
        store.silentCapture = SilentCaptureDetector(patience: 5)
        return store
    }

    @Test func theStatusBarNamesTheAppWhenCaptureIsBlocked() {
        let store = makeStore()
        let now = Date()
        store.noteSystemAudio(level: 0, playing: ["com.apple.Music"], now: now)
        #expect(store.systemAudioBlocked == nil)
        store.noteSystemAudio(level: 0, playing: ["com.apple.Music"], now: now + 5)
        #expect(store.systemAudioBlocked == "Music")   // not running here, so the identifier's last part
        store.status = .running
        #expect(StatusLine.make(StatusLine.State(store: store)) == .systemAudioBlocked(app: "Music"))
        // Blocked stays until sound, whatever is playing now.
        store.noteSystemAudio(level: 0, playing: [], now: now + 6)
        #expect(store.systemAudioBlocked == "Music")
        store.noteSystemAudio(level: 0.4, playing: ["com.apple.Music"], now: now + 7)
        #expect(store.systemAudioBlocked == nil)
        #expect(StatusLine.make(StatusLine.State(store: store)) == .listening(store.language, detected: store.languageChoice == nil))
    }

    @Test func onlyTheCapturedAppCounts() {
        let store = makeStore()
        store.systemAudioApp = "com.apple.Safari"
        let now = Date()
        store.noteSystemAudio(level: 0, playing: ["com.apple.Music"], now: now)
        store.noteSystemAudio(level: 0, playing: ["com.apple.Music"], now: now + 10)
        #expect(store.systemAudioBlocked == nil)
        store.noteSystemAudio(level: 0, playing: ["com.apple.Safari.helper"], now: now + 10)
        store.noteSystemAudio(level: 0, playing: ["com.apple.Safari.helper"], now: now + 15)
        #expect(store.systemAudioBlocked != nil)
    }

    /// Once something was heard the detector can't conclude, so the app scan is skipped for the rest of the run.
    @Test func theScanStopsOnceSoundWasHeard() async {
        let store = makeStore()
        let scans = Counter()
        store.playingApps = { scans.increment(); return ["com.apple.Music"] }
        await store.checkSystemAudio(level: 0)
        await store.checkSystemAudio(level: 0.5)
        await store.checkSystemAudio(level: 0)
        await store.checkSystemAudio(level: 0)
        #expect(scans.value == 2)
        #expect(store.systemAudioBlocked == nil)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
