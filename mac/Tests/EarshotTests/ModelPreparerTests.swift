import FluidAudio
import Foundation
import Testing
@testable import Earshot

/// Counts loads that have started and lets each wait until all of them have.
private actor StartedLoads {
    private(set) var started: [String] = []

    func start(_ name: String) { started.append(name) }

    /// Waits until `count` loads have started; throws after `timeout`, which is what one-after-another loads do.
    func waitForAll(_ count: Int, timeout: Duration = .seconds(5)) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while started.count < count {
            guard clock.now < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private struct LoadFailed: Error, LocalizedError {
    var errorDescription: String? { "The model would not load" }
}

private struct FakeRecognizer: SpeechRecognizing {
    func recognize(_ audio: [Float], offset: Double) async -> Recognition? { nil }
}

struct ModelPreparerTests {
    /// Each load waits for the other two to have started, so this only finishes when they run at the same time.
    @Test func theThreeLoadsRunAtTheSameTime() async throws {
        let loads = StartedLoads()
        let preparer = ModelPreparer(
            prepareSpeech: { _ in await loads.start("speech"); try await loads.waitForAll(3) },
            loadRecognition: { _, _ in
                await loads.start("recognizer")
                try await loads.waitForAll(3)
                return .fixed(FakeRecognizer())
            },
            loadSpeakers: { _ in await loads.start("speakers"); try await loads.waitForAll(3) })
        let recognition = try await preparer.prepare(choice: .english, previewLanguage: .english)
        guard case .fixed = recognition else { Issue.record("expected the fixed recognizer"); return }
        #expect(Set(await loads.started) == ["speech", "recognizer", "speakers"])
    }

    @Test func passesTheLanguagesOn() async throws {
        let seen = StartedLoads()
        let preparer = ModelPreparer(
            prepareSpeech: { await seen.start("speech \($0)") },
            loadRecognition: { choice, _ in
                await seen.start("recognizer \(choice?.rawValue ?? "automatic")")
                return .fixed(FakeRecognizer())
            },
            loadSpeakers: { _ in })
        _ = try await preparer.prepare(choice: nil, previewLanguage: .japanese)
        #expect(Set(await seen.started) == ["speech \(TranscriptionLanguage.japanese.appleLocaleID)", "recognizer automatic"])
    }

    @Test func aFailedLoadFailsThePreparation() async {
        let preparer = ModelPreparer(prepareSpeech: { _ in }, loadRecognition: { _, _ in .fixed(FakeRecognizer()) },
                                     loadSpeakers: { _ in throw LoadFailed() })
        await #expect(throws: LoadFailed.self) {
            _ = try await preparer.prepare(choice: .english, previewLanguage: .english)
        }
    }
}

@MainActor
struct ModelPreparerStoreTests {
    @Test func startUsesTheStoresPreparerAndSaysWhyItFailed() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator())
        store.captureMicrophone = true
        store.modelPreparer = ModelPreparer(prepareSpeech: { _ in }, loadRecognition: { _, _ in throw LoadFailed() },
                                            loadSpeakers: { _ in })
        await store.start()
        #expect(store.status == .failed("The model would not load"))
        #expect(!store.isRunning)
    }
}

/// After a macOS update the models compile for minutes; the status line says so instead of just "Loading…".
@MainActor
struct SlowLoadingTests {
    private static let slowLine = TranscriptStore.Status.preparing(
        String(localized: "Preparing the speech models for this Mac. After a macOS update this takes a few minutes, once…"))

    private func makeStore() -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator())
        store.slowLoadingAfter = .milliseconds(50)
        return store
    }

    @Test func aSlowLoadSaysWhy() async throws {
        let store = makeStore()
        store.captureMicrophone = true
        let release = StartedLoads()
        store.modelPreparer = ModelPreparer(prepareSpeech: { _ in }, loadRecognition: { _, _ in
            try await release.waitForAll(1, timeout: .seconds(30))   // until the test has seen the notice
            throw LoadFailed()
        }, loadSpeakers: { _ in })
        let start = Task { await store.start() }
        let deadline = ContinuousClock.now + .seconds(10)
        while store.status != Self.slowLine, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.status == Self.slowLine)
        await release.start("seen")
        await start.value
        #expect(store.status == .failed("The model would not load"))
    }

    @Test func aQuickLoadSaysNothingMore() async throws {
        let store = makeStore()
        store.captureMicrophone = true
        store.modelPreparer = ModelPreparer(prepareSpeech: { _ in }, loadRecognition: { _, _ in throw LoadFailed() },
                                            loadSpeakers: { _ in })
        await store.start()
        try await Task.sleep(for: .milliseconds(150))
        #expect(store.status == .failed("The model would not load"))
    }

    @Test func aDownloadInProgressIsLeftAlone() async throws {
        let store = makeStore()
        store.status = .preparing("Loading language detection…")
        let notice = store.explainSlowLoading()
        store.status = .preparing("Downloading SenseVoice… 12%")
        await notice.value
        #expect(store.status == .preparing("Downloading SenseVoice… 12%"))
    }
}

/// The apps load the next recording's models in the background, so Start finds them ready.
@MainActor
struct PrewarmTests {
    private func makeStore(onDisk: Bool = true) -> (TranscriptStore, StartedLoads) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator())
        let loads = StartedLoads()
        store.modelsOnDisk = { _ in onDisk }
        store.modelPreparer = ModelPreparer(prepareSpeech: { await loads.start("speech \($0)") },
                                            loadRecognition: { choice, _ in
                                                await loads.start("recognizer \(choice?.rawValue ?? "automatic")")
                                                return .fixed(FakeRecognizer())
                                            },
                                            loadSpeakers: { _ in await loads.start("speakers") })
        return (store, loads)
    }

    @Test func launchLoadsTheChosenLanguagesModels() async {
        let (store, loads) = makeStore()
        store.languageChoice = .japanese
        store.startPrewarming(after: .zero)
        await store.prewarmTask?.value
        #expect(Set(await loads.started) == ["speech \(TranscriptionLanguage.japanese.appleLocaleID)", "recognizer japanese", "speakers"])
    }

    @Test func changingTheLanguageLoadsItsModels() async {
        let (store, loads) = makeStore()
        store.languageChoice = .english
        store.startPrewarming(after: .zero)
        await store.prewarmTask?.value
        store.languageChoice = nil
        await store.prewarmTask?.value
        #expect(await loads.started.contains("recognizer automatic"))
    }

    @Test func nothingIsLoadedBeforeTheAppAsks() async {
        let (store, loads) = makeStore()
        store.languageChoice = .english
        #expect(store.prewarmModels() == nil)
        #expect(await loads.started.isEmpty)
    }

    /// A first download is Start's or the setup assistant's to announce, not something done unasked at launch.
    @Test func modelsNotYetDownloadedAreLeftForStart() async {
        let (store, loads) = makeStore(onDisk: false)
        store.startPrewarming(after: .zero)
        #expect(store.prewarmTask == nil)
        #expect(await loads.started.isEmpty)
    }

    @Test func nothingIsLoadedWhileRecording() {
        let (store, _) = makeStore()
        store.prewarms = true
        store.status = .running
        #expect(store.prewarmModels() == nil)
    }
}
