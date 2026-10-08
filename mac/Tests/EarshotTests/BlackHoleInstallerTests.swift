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
