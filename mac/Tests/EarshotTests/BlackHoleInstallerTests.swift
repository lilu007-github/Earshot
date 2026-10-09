import Foundation
import Testing
@testable import Earshot

struct BlackHoleInstallerTests {
    @Test func checksumsAreSHA256() {
        #expect(BlackHoleInstaller.hexDigest(of: Data("abc".utf8))
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    /// The mirror in Earshot's releases comes first, the developer's site second, both for the pinned version.
    @Test func triesTheMirrorThenTheDeveloper() {
        #expect(BlackHoleInstaller.sources == [BlackHoleInstaller.mirrorURL, BlackHoleInstaller.officialURL])
        #expect(BlackHoleInstaller.mirrorURL.absoluteString.contains("Earshot-releases/releases/download/blackhole-0.7.1/"))
        #expect(BlackHoleInstaller.officialURL.host() == "existential.audio")
        for url in BlackHoleInstaller.sources {
            #expect(url.lastPathComponent == "BlackHole2ch-\(BlackHoleInstaller.version).pkg")
        }
    }

    /// A source that fails or sends another file is skipped for the next; when none delivers the expected file,
    /// a wrong file is reported as such, and only network failures as a download problem.
    @Test func fallsBackWhenASourceFailsOrSendsAnotherFile() async throws {
        let first = URL(string: "https://mirror.example/a.pkg")!, second = URL(string: "https://official.example/a.pkg")!
        do {
            _ = try await BlackHoleInstaller.download(from: [first, second]) { url in
                if url == first { throw URLError(.timedOut) }
                return (Data("not the installer".utf8), 200)
            }
            Issue.record("expected a failure")
        } catch let failure as BlackHoleInstaller.Failure {
            if case .checksum = failure {} else { Issue.record("expected a checksum failure, got \(failure)") }
        }
        do {
            _ = try await BlackHoleInstaller.download(from: [first]) { _ in throw URLError(.notConnectedToInternet) }
            Issue.record("expected a failure")
        } catch let failure as BlackHoleInstaller.Failure {
            if case .download = failure {} else { Issue.record("expected a download failure, got \(failure)") }
        }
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

        store.blackHoleInstaller = { .openedInstaller }
        await store.installBlackHole()
        #expect(store.blackHoleInstall == .opened)
        #expect(store.blackHoleInstallError == nil)
    }

    @Test func onlyOneDownloadAtATime() async {
        let store = makeStore()
        let gate = GatedTranslator()   // anything that waits until released
        store.blackHoleInstaller = {
            _ = try await gate.translate("", from: .english, to: .chinese)
            return .openedInstaller
        }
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

/// Installing directly: one password prompt, then BlackHole is there; cancelling changes nothing; a failure
/// falls back to Apple's Installer window.
@MainActor
struct BlackHoleDirectInstallTests {
    private let package = URL(fileURLWithPath: "/tmp/Black Hole's.pkg")

    @Test func installsWithThePackageAndRestartsAudio() async throws {
        let commands = CommandLog()
        var appeared = false
        let outcome = try await BlackHoleInstaller.install(download: { package }, runAsAdmin: { command in
            commands.add(command)
        }, isInstalled: {
            defer { appeared = true }   // shows up a moment after the audio service restarts
            return appeared
        }, openInstaller: { _ in Issue.record("the Installer shouldn't open") })
        #expect(outcome == .installed(appeared: true))
        let command = try #require(commands.all.first)
        // Root copies the download out of the user's reach, checks the copy, and installs that copy.
        #expect(command.contains("/bin/cp '/tmp/Black Hole'\\''s.pkg' \"$D/BlackHole.pkg\""))
        #expect(command.contains("shasum -a 256 \"$D/BlackHole.pkg\" | /usr/bin/grep -q '^\(BlackHoleInstaller.sha256) '"))
        #expect(command.contains("/usr/sbin/installer -pkg \"$D/BlackHole.pkg\" -target /"))
        #expect(command.contains("killall coreaudiod"))
    }

    @Test func cancellingThePasswordPromptChangesNothing() async throws {
        let outcome = try await BlackHoleInstaller.install(download: { package },
                                                           runAsAdmin: { _ in throw BlackHoleInstaller.AdminFailure.cancelled },
                                                           isInstalled: { false },
                                                           openInstaller: { _ in Issue.record("the Installer shouldn't open") })
        #expect(outcome == .cancelled)
    }

    @Test func aFailedDirectInstallOpensTheInstaller() async throws {
        var opened: URL?
        let outcome = try await BlackHoleInstaller.install(download: { package },
                                                           runAsAdmin: { _ in throw BlackHoleInstaller.AdminFailure.failed("no") },
                                                           isInstalled: { false }, openInstaller: { opened = $0 })
        #expect(outcome == .openedInstaller)
        #expect(opened == package)
    }

    /// Installing restarts the audio service, so it waits until a recording stops.
    @Test func doesNotInstallWhileRecording() async {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: FileManager.default.temporaryDirectory
                                        .appending(path: "EarshotTests-\(UUID().uuidString)")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.status = .running
        store.blackHoleInstaller = { Issue.record("shouldn't install while recording"); return .cancelled }
        await store.installBlackHole()
        #expect(store.blackHoleInstall == .idle)
    }

    @Test func theStoreFollowsTheOutcome() async {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: FileManager.default.temporaryDirectory
                                        .appending(path: "EarshotTests-\(UUID().uuidString)")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        for (outcome, progress) in [(BlackHoleInstaller.Outcome.installed(appeared: true), TranscriptStore.BlackHoleInstallProgress.installed),
                                    (.installed(appeared: false), .needsRestart), (.cancelled, .idle), (.openedInstaller, .opened)] {
            store.blackHoleInstall = .idle
            store.blackHoleInstaller = { outcome }
            await store.installBlackHole()
            #expect(store.blackHoleInstall == progress)
        }
    }
}

private final class CommandLog: @unchecked Sendable {
    private let lock = NSLock()
    private var commands: [String] = []
    func add(_ command: String) { lock.withLock { commands.append(command) } }
    var all: [String] { lock.withLock { commands } }
}

/// Downloads the real installer and checks it, without opening it.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct BlackHoleDownloadTests {
    /// Each source, the mirror and the developer's site, serves the same checked file.
    @Test(.timeLimit(.minutes(2)), arguments: BlackHoleInstaller.sources)
    func downloadsTheInstallerAndChecksIt(_ source: URL) async throws {
        let file = try await BlackHoleInstaller.download(from: [source])
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try Data(contentsOf: file)
        #expect(BlackHoleInstaller.hexDigest(of: data) == BlackHoleInstaller.sha256)
        #expect(data.count > 10_000)
    }
}
