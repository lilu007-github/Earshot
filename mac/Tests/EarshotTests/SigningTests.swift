import Foundation
import Testing

/// Checks the app bundle from `scripts/build.sh`. macOS remembers permissions by the app's designated
/// requirement: an ad-hoc signature pins the exact binary (a cdhash), so every rebuild loses them, while
/// the local signing identity pins the certificate, which never changes.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct SigningTests {
    private static let app = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "build/Earshot.app")

    private func designatedRequirement() throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-d", "-r-", Self.app.path]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    @Test func bundleHasTheAppIcon() throws {
        try #require(FileManager.default.fileExists(atPath: Self.app.path), "run scripts/build.sh first")
        let info = try #require(NSDictionary(contentsOf: Self.app.appending(path: "Contents/Info.plist")))
        #expect(info["CFBundleIconFile"] as? String == "AppIcon")
        let icon = Self.app.appending(path: "Contents/Resources/AppIcon.icns")
        let size = try FileManager.default.attributesOfItem(atPath: icon.path)[.size] as? Int ?? 0
        #expect(size > 10_000, "AppIcon.icns is \(size) bytes")
    }

    @Test func buildIsSignedWithTheStableLocalIdentity() throws {
        try #require(FileManager.default.fileExists(atPath: Self.app.path), "run scripts/build.sh first")
        let requirement = try designatedRequirement()
        #expect(requirement.contains("identifier \"com.luli.Earshot\""), "\(requirement)")
        #expect(requirement.contains("certificate leaf"), "\(requirement)")
        #expect(!requirement.contains("cdhash"), "ad-hoc signed: run scripts/setup-signing.sh, then build again")
    }

    /// The shipped binary has no symbol table (function and type names would make it easy to reverse-engineer);
    /// build/Earshot.dSYM keeps them for crash reports.
    @Test func shippedBinaryIsStrippedWithADSYMKept() throws {
        try #require(FileManager.default.fileExists(atPath: Self.app.path), "run scripts/build.sh first")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nm")
        process.arguments = [Self.app.appending(path: "Contents/MacOS/Earshot").path]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let symbols = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let defined = symbols.split(separator: "\n").filter { !$0.contains(" U ") }
        #expect(defined.count < 100, "\(defined.count) symbols left in the binary")
        let dsym = Self.app.deletingLastPathComponent().appending(path: "Earshot.dSYM")
        #expect(FileManager.default.fileExists(atPath: dsym.path))
    }
}
