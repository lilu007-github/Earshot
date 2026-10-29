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
        #expect(SystemAudioCheck.isPlaying(["com.apple.Music"], app: nil))
        #expect(!SystemAudioCheck.isPlaying([], app: nil))
        #expect(!SystemAudioCheck.isPlaying(["com.apple.Music"], app: "us.zoom.xos"))
        #expect(SystemAudioCheck.isPlaying(["us.zoom.xos"], app: "us.zoom.xos"))
        // Browsers play from helper processes.
        #expect(SystemAudioCheck.isPlaying(["com.google.Chrome.helper"], app: "com.google.Chrome"))
        #expect(!SystemAudioCheck.isPlaying(["com.google.Chromeless"], app: "com.google.Chrome"))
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

    @Test func theStatusBarSaysWhenCaptureIsBlocked() {
        let store = makeStore()
        store.playingApps = { ["com.apple.Music"] }
        let now = Date()
        store.noteSystemAudio(level: 0, now: now)
        #expect(!store.systemAudioBlocked)
        store.noteSystemAudio(level: 0, now: now + 5)
        #expect(store.systemAudioBlocked)
        store.status = .running
        #expect(StatusLine.make(StatusLine.State(store: store)) == .systemAudioBlocked)
        store.noteSystemAudio(level: 0.4, now: now + 6)
        #expect(!store.systemAudioBlocked)
        #expect(StatusLine.make(StatusLine.State(store: store)) == .listening(store.language, detected: store.languageChoice == nil))
    }

    @Test func onlyTheCapturedAppCounts() {
        let store = makeStore()
        store.systemAudioApp = "us.zoom.xos"
        store.playingApps = { ["com.apple.Music"] }
        let now = Date()
        store.noteSystemAudio(level: 0, now: now)
        store.noteSystemAudio(level: 0, now: now + 10)
        #expect(!store.systemAudioBlocked)
        store.playingApps = { ["us.zoom.xos.helper"] }
        store.noteSystemAudio(level: 0, now: now + 10)
        store.noteSystemAudio(level: 0, now: now + 15)
        #expect(store.systemAudioBlocked)
    }
}
