import Foundation
import Testing
@testable import Earshot

struct BlackHoleInstallerTests {
    @Test func checksumsAreSHA256() {
        #expect(BlackHoleInstaller.hexDigest(of: Data("abc".utf8))
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    /// The pinned installer is the developer's own package for the pinned version.
    @Test func pinsTheOfficialPackage() {
        #expect(BlackHoleInstaller.url.host() == "existential.audio")
        #expect(BlackHoleInstaller.url.lastPathComponent == "BlackHole2ch-\(BlackHoleInstaller.version).pkg")
        #expect(BlackHoleInstaller.sha256.count == 64)
    }
}

/// The install's progress belongs to the store, so the menu bar (whose items vanish when the menu closes) still
/// shows a failure on reopening, and a second click doesn't start a second download.
@MainActor
struct BlackHoleInstallProgressTests {
    private func makeStore() -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        return TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                               summarizer: FakeSummarizer())
    }

    @Test func aFailureStaysUntilTriedAgain() async {
        let store = makeStore()
        store.blackHoleInstaller = { throw BlackHoleInstaller.Failure.checksum }
        await store.installBlackHole()
        #expect(store.blackHoleInstall == .failed(BlackHoleInstaller.Failure.checksum.localizedDescription))
        #expect(store.blackHoleInstallError?.contains("existential.audio") == true)

        store.blackHoleInstaller = {}
        await store.installBlackHole()
        #expect(store.blackHoleInstall == .opened)
        #expect(store.blackHoleInstallError == nil)
    }

    @Test func onlyOneDownloadAtATime() async {
        let store = makeStore()
        let gate = GatedTranslator()   // anything that waits until released
        store.blackHoleInstaller = { _ = try await gate.translate("", from: .english, to: .chinese) }
        let first = Task { await store.installBlackHole() }
        for _ in 0..<50 where await gate.calls.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(store.blackHoleInstall == .downloading)
        await store.installBlackHole()   // ignored: still downloading
        #expect(await gate.calls.count == 1)
        await gate.releaseAll()
        await first.value
        #expect(store.blackHoleInstall == .opened)
    }
}

/// Downloads the real installer and checks it, without opening it.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct BlackHoleDownloadTests {
    @Test(.timeLimit(.minutes(2)))
    func downloadsTheInstallerAndChecksIt() async throws {
        let file = try await BlackHoleInstaller.download()
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try Data(contentsOf: file)
        #expect(BlackHoleInstaller.hexDigest(of: data) == BlackHoleInstaller.sha256)
        #expect(data.count > 10_000)
    }
}
