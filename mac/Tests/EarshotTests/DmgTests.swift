import Foundation
import Testing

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

    @Test(.timeLimit(.minutes(3)))
    func imageHoldsBothAppsTheApplicationsLinkAndTheInstallNotes() throws {
        let app = Self.root.appending(path: "build/Earshot.app")
        try #require(FileManager.default.fileExists(atPath: app.path), "run scripts/build.sh first")
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotDmg-\(UUID().uuidString)")
        let mount = folder.appending(path: "mount")
        defer { try? FileManager.default.removeItem(at: folder) }

        let made = try run(Self.root.appending(path: "scripts/make-dmg.sh").path, [], environment: ["EARSHOT_DMG_DIR": folder.path])
        try #require(made.status == 0, "\(made.output)")
        let version = try #require(NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String)
        let dmg = folder.appending(path: "Earshot-\(version).dmg")
        #expect(FileManager.default.fileExists(atPath: dmg.path))

        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        let attached = try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-mountpoint", mount.path])
        try #require(attached.status == 0, "\(attached.output)")
        defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }

        let contents = Set(try FileManager.default.contentsOfDirectory(atPath: mount.path))
        #expect(contents.isSuperset(of: ["Earshot.app", "Hibiki.app", "Applications", "安装说明.txt", "How to Install.txt"]), "\(contents)")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: mount.appending(path: "Applications").path) == "/Applications")
        // The copies keep their signatures: a broken signature is refused outright on other Macs.
        for name in ["Earshot.app", "Hibiki.app"] {
            let verified = try run("/usr/bin/codesign", ["--verify", "--strict", mount.appending(path: name).path])
            #expect(verified.status == 0, "\(name): \(verified.output)")
        }
    }
}
