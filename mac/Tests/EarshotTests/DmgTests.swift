import Foundation
import Testing
@testable import Earshot

/// `scripts/make-dmg.sh` packages the built apps into a disk image someone else can install from.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct DmgTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @discardableResult
    private func run(_ tool: String, _ arguments: [String], environment: [String: String] = [:]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }

    /// One image per app, each with only that app, so either can be sent on its own.
    @Test(.timeLimit(.minutes(3)))
    func eachAppGetsItsOwnImageWithTheApplicationsLinkAndTheInstallNotes() throws {
        let app = Self.root.appending(path: "build/Earshot.app")
        try #require(FileManager.default.fileExists(atPath: app.path), "run scripts/build.sh first")
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotDmg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }

        let made = try run(Self.root.appending(path: "scripts/make-dmg.sh").path, [], environment: ["EARSHOT_DMG_DIR": folder.path])
        try #require(made.status == 0, "\(made.output)")
        let version = try #require(NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String)
        // The update feed names this version and its DMG.
        let feed = try JSONDecoder().decode(UpdateInfo.self, from: Data(contentsOf: folder.appending(path: "latest.json")))
        #expect(feed.version == version)
        #expect(feed.url.lastPathComponent == "Earshot-\(version).dmg")

        for name in ["Earshot", "Hibiki"] {
            let dmg = folder.appending(path: "\(name)-\(version).dmg")
            let mount = folder.appending(path: "mount-\(name)")
            try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
            let attached = try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-mountpoint", mount.path])
            try #require(attached.status == 0, "\(name): \(attached.output)")
            defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }

            let contents = Set(try FileManager.default.contentsOfDirectory(atPath: mount.path)).filter { !$0.hasPrefix(".") }
            #expect(contents == ["\(name).app", "Applications", "安装说明.txt", "How to Install.txt", "Third-Party Notices.txt"],
                    "\(name): \(contents)")
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: mount.appending(path: "Applications").path) == "/Applications")
            // The copy keeps its signature: a broken signature is refused outright on other Macs.
            let verified = try run("/usr/bin/codesign", ["--verify", "--strict", mount.appending(path: "\(name).app").path])
            #expect(verified.status == 0, "\(name): \(verified.output)")
        }
    }
}

/// Signing for distribution (Developer ID, hardened runtime, notarization) is ready before there is a certificate.
struct DistributionSigningTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The hardened runtime blocks the microphone and the calendar unless the signature declares them.
    @Test func entitlementsDeclareTheMicrophoneAndTheCalendar() throws {
        let url = Self.root.appending(path: "Resources/Earshot.entitlements")
        let entitlements = try #require(NSDictionary(contentsOf: url) as? [String: Bool], "Earshot.entitlements does not parse")
        #expect(entitlements["com.apple.security.device.audio-input"] == true)
        #expect(entitlements["com.apple.security.personal-information.calendars"] == true)
    }

    @Test func developerIDSigningUsesTheHardenedRuntimeAndNotarizes() throws {
        let build = try String(contentsOf: Self.root.appending(path: "scripts/build.sh"), encoding: .utf8)
        #expect(build.contains("EARSHOT_DEVELOPER_ID"))
        #expect(build.contains("--options runtime --timestamp --entitlements Resources/Earshot.entitlements"))
        let dmg = try String(contentsOf: Self.root.appending(path: "scripts/make-dmg.sh"), encoding: .utf8)
        #expect(dmg.contains("xcrun notarytool submit"))
        #expect(dmg.contains("xcrun stapler staple"))
    }
}

/// `scripts/publish-release.sh` refuses to ship what isn't the current build. It is checked on a pretend build
/// folder, so no build is needed and GitHub is never reached.
struct PublishReleaseScriptTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// A build folder with both apps at `version`, their DMGs, and a feed for `feedVersion`.
    private func makeBuild(version: String, feedVersion: String? = nil) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotPublish-\(UUID().uuidString)")
        for name in ["Earshot", "Hibiki"] {
            let contents = folder.appending(path: "\(name).app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version], format: .xml, options: 0)
            try plist.write(to: contents.appending(path: "Info.plist"))
            try Data("dmg".utf8).write(to: folder.appending(path: "\(name)-\(version).dmg"))
        }
        try Data("{\"version\": \"\(feedVersion ?? version)\", \"url\": \"https://example.com/x.dmg\"}\n".utf8)
            .write(to: folder.appending(path: "latest.json"))
        return folder
    }

    private func publish(_ build: URL) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [Self.root.appending(path: "scripts/publish-release.sh").path]
        process.environment = ProcessInfo.processInfo.environment.merging(["EARSHOT_BUILD_DIR": build.path]) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }

    /// build.sh after make-dmg.sh (a fix with the version unchanged) must not ship the DMG of the earlier build.
    @Test func refusesADMGMadeBeforeTheCurrentBuild() throws {
        let build = try makeBuild(version: "0.6")
        defer { try? FileManager.default.removeItem(at: build) }
        let old = Date.now.addingTimeInterval(-600)
        for name in ["Earshot", "Hibiki"] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: build.appending(path: "\(name)-0.6.dmg").path)
        }
        let result = try publish(build)
        #expect(result.status != 0)
        #expect(result.output.contains("newer than"), "\(result.output)")
        #expect(!result.output.contains("Published"))
    }

    @Test func refusesAFeedForAnotherVersion() throws {
        let build = try makeBuild(version: "0.6", feedVersion: "0.5")
        defer { try? FileManager.default.removeItem(at: build) }
        let result = try publish(build)
        #expect(result.status != 0)
        #expect(result.output.contains("another version"), "\(result.output)")
    }
}
