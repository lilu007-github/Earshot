import Foundation
import Testing
@testable import Earshot

struct UpdateCheckerTests {
    @Test(arguments: [("0.7", "0.6", true), ("0.10", "0.9", true), ("0.6", "0.6", false), ("0.6", "0.6.1", false),
                      ("1.0", "0.9.9", true), ("0.6.1", "0.6", true)])
    func comparesVersionsNumerically(_ a: String, _ b: String, newer: Bool) {
        #expect(UpdateChecker.isNewer(a, than: b) == newer)
    }

    @Test func checksAtMostOnceADay() {
        let now = Date.now
        #expect(UpdateChecker.isDue(lastCheck: nil, now: now))
        #expect(!UpdateChecker.isDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        #expect(UpdateChecker.isDue(lastCheck: now.addingTimeInterval(-25 * 3600), now: now))
    }

    /// The feed names a version and its DMG; only a newer one is offered, and an unreadable feed is no update.
    @Test func offersOnlyNewerVersions() async {
        let feed = Data(#"{"version": "0.7", "url": "https://github.com/x/y/releases/download/v0.7/Earshot-0.7.dmg"}"#.utf8)
        let update = await UpdateChecker.check(current: "0.6") { _ in feed }
        #expect(update?.version == "0.7")
        #expect(update?.url.lastPathComponent == "Earshot-0.7.dmg")
        #expect(await UpdateChecker.check(current: "0.7") { _ in feed } == nil)
        #expect(await UpdateChecker.check(current: "0.6") { _ in throw URLError(.notConnectedToInternet) } == nil)
        #expect(await UpdateChecker.check(current: "0.6") { _ in Data("<html>Not Found</html>".utf8) } == nil)
    }

    /// The feed is read from the public releases repository's latest release.
    @Test func readsTheLatestReleaseFeed() {
        #expect(UpdateChecker.feedURL.absoluteString.hasSuffix("/releases/latest/download/latest.json"))
        #expect(UpdateChecker.feedURL.absoluteString.contains(UpdateChecker.releasesRepository))
    }
}
