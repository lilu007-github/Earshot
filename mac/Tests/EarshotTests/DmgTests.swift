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
            defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }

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
