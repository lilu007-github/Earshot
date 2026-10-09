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

    /// Downloads the installer and opens it in Apple's Installer.
    @MainActor static func install() async throws {
        let file = try await download()
        NSWorkspace.shared.open(file)
    }
}
