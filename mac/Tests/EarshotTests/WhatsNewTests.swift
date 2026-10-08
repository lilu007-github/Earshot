import Foundation
import Testing
@testable import Earshot

/// This version's notes appear once after an update, never on a first launch.
struct WhatsNewTests {
    @Test func showsOnceAfterAnUpdate() {
        let defaults = MemoryDefaults()
        #expect(WhatsNew.shouldShow(version: "0.6", isFirstLaunch: false, defaults: defaults))
        WhatsNew.markSeen(version: "0.6", defaults: defaults)
        #expect(!WhatsNew.shouldShow(version: "0.6", isFirstLaunch: false, defaults: defaults))
    }

    @Test func notOnAFirstLaunchOrWithoutNotes() {
        let defaults = MemoryDefaults()
        #expect(!WhatsNew.shouldShow(version: "0.6", isFirstLaunch: true, defaults: defaults))
        #expect(!WhatsNew.shouldShow(version: "0.1", isFirstLaunch: false, defaults: defaults))
        #expect(!WhatsNew.shouldShow(version: nil, isFirstLaunch: false, defaults: defaults))
    }

    /// The app's version has notes, so updating testers see what changed.
    @Test func theCurrentVersionHasNotes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let info = try #require(NSDictionary(contentsOf: root.appending(path: "Resources/Info.plist")))
        let version = try #require(info["CFBundleShortVersionString"] as? String)
        #expect(!WhatsNew.items(for: version).isEmpty, "add What's New items for \(version)")
    }
}
