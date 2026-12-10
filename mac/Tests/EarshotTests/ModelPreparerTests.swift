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
