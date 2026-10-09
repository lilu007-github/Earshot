import AppKit
import CryptoKit
import Foundation

/// Installs BlackHole, the free virtual audio device Speak to Meeting speaks into, without the user going to
/// Terminal or a website: downloads the developer's installer (pinned version, checked against its SHA-256)
/// and opens it in Apple's Installer, where the user confirms with their password.
///
/// The developer's site may be slow or unreachable from mainland China (a friend testing the app found it
/// needed a VPN), so an unmodified copy is mirrored in Earshot's public releases (`blackhole-0.7.1`, with the
/// GPL license and a link to the source) and tried first; the developer's site is the fallback. Either copy
/// must match the checksum, so the mirror can't hand over a different file.
enum BlackHoleInstaller {
    static let version = "0.7.1"
    static let mirrorURL = URL(string: "https://github.com/\(UpdateChecker.releasesRepository)/releases/download/blackhole-\(version)/BlackHole2ch-\(version).pkg")!
    static let officialURL = URL(string: "https://existential.audio/downloads/BlackHole2ch-\(version).pkg")!
    /// Where to download from, in order.
    static let sources = [mirrorURL, officialURL]
    /// Homebrew's checksum for the same package.
    static let sha256 = "57b540f27a3e29c37e310e01bee0fdfab76733087e47f997ef9dccf851400dcf"

    enum Failure: LocalizedError {
        case download(String)
        case checksum

        var errorDescription: String? {
            switch self {
            case .download(let reason):
                String(localized: "Couldn't download BlackHole (\(reason)). Check the internet connection, or install it from existential.audio.")
            case .checksum:
                String(localized: "The downloaded BlackHole installer isn't the expected file, so it wasn't opened. Install it from existential.audio instead.")
            }
        }
    }

    static var isInstalled: Bool {
        AudioOutputDevices.all().contains { $0.name.contains("BlackHole") }
    }

    static func hexDigest(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Fetches one URL: the body and the HTTP status.
    typealias Fetch = @Sendable (URL) async throws -> (Data, Int)

    static let urlSessionFetch: Fetch = { url in
        let (body, response) = try await URLSession.shared.data(from: url)
        return (body, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Downloads the installer from the first source that delivers the expected file, returning where it was
    /// saved. A source that fails, or sends anything else, is skipped for the next.
    static func download(from sources: [URL] = sources, fetch: Fetch = urlSessionFetch) async throws -> URL {
        var failure = Failure.download(String(localized: "the server didn't send it"))
        for source in sources {
            do {
                let (data, status) = try await fetch(source)
                guard status == 200 else {
                    Log.audio.error("BlackHole download from \(source.host() ?? "", privacy: .public): HTTP \(status, privacy: .public)")
                    continue
                }
                guard hexDigest(of: data) == sha256 else {
                    Log.audio.error("BlackHole download from \(source.host() ?? "", privacy: .public): wrong checksum")
                    failure = .checksum
                    continue
                }
                let file = FileManager.default.temporaryDirectory.appending(path: "BlackHole2ch-\(version).pkg")
                try data.write(to: file, options: .atomic)
                return file
            } catch {
                Log.audio.error("BlackHole download from \(source.host() ?? "", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                if case .download = failure { failure = .download(error.localizedDescription) }
            }
        }
        throw failure
    }

    /// How an install ended.
    enum Outcome: Equatable {
        /// Installed, and BlackHole is in the device list (`appeared`), or not yet (then a restart helps).
        case installed(appeared: Bool)
        /// Installing directly failed, so Apple's Installer window was opened to finish there.
        case openedInstaller
        /// The user closed the password prompt.
        case cancelled
    }

    /// Why the direct install didn't happen.
    enum AdminFailure: Error, Equatable {
        case cancelled
        case failed(String)
    }

    /// Runs a shell command as an administrator, after macOS's own password prompt.
    typealias RunAsAdmin = @Sendable (String) async throws -> Void

    /// `osascript`'s `with administrator privileges`, in a separate process so Earshot keeps drawing while the
    /// prompt is up. Closing the prompt is error -128.
    static let osascriptRunAsAdmin: RunAsAdmin = { command in
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "do shell script \"\(escaped)\" with administrator privileges"]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw message.contains("-128") ? AdminFailure.cancelled : AdminFailure.failed(message.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// The command that installs the package and restarts the audio service, so BlackHole shows up at once
    /// instead of after a restart. Audio pauses for a moment while the service restarts.
    ///
    /// The download sits in the user's temporary folder, where anything running as the user could swap it
    /// between Earshot's checksum and the install. So the administrator first copies it into a folder only root
    /// can write, checks that copy's SHA-256 again, installs exactly that copy, and removes it.
    static func installCommand(for package: URL, sha256: String = sha256) -> String {
        let path = package.path(percentEncoded: false).replacingOccurrences(of: "'", with: "'\\''")
        return [
            "D=$(/usr/bin/mktemp -d /private/tmp/earshot-blackhole.XXXXXX)",
            "/bin/cp '\(path)' \"$D/BlackHole.pkg\"",
            "/usr/bin/shasum -a 256 \"$D/BlackHole.pkg\" | /usr/bin/grep -q '^\(sha256) '",
            "/usr/sbin/installer -pkg \"$D/BlackHole.pkg\" -target /",
        ].joined(separator: " && ")
            + "; S=$?; /bin/rm -rf \"$D\"; if [ $S -eq 0 ]; then /usr/bin/killall coreaudiod || true; fi; exit $S"
    }

    /// Downloads the installer and installs it directly: the user only enters their password in macOS's prompt
    /// (installing a system audio driver always needs it; no app can skip that). If that doesn't work, Apple's
    /// Installer window opens instead, as before.
    @MainActor static func install(download: () async throws -> URL = { try await download() },
                                   runAsAdmin: RunAsAdmin = osascriptRunAsAdmin,
                                   isInstalled: @escaping @MainActor () -> Bool = { BlackHoleInstaller.isInstalled },
                                   openInstaller: (URL) -> Void = { NSWorkspace.shared.open($0) }) async throws -> Outcome {
        let file = try await download()
        do {
            try await runAsAdmin(installCommand(for: file))
        } catch AdminFailure.cancelled {
            return .cancelled
        } catch {
            Log.audio.error("BlackHole direct install failed: \(String(describing: error), privacy: .public); opening the Installer")
            openInstaller(file)
            return .openedInstaller
        }
        // The audio service takes a moment to come back with the new device.
        for _ in 0..<40 where !isInstalled() { try? await Task.sleep(for: .milliseconds(250)) }
        return .installed(appeared: isInstalled())
    }
}
