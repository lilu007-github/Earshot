import AppKit
import CryptoKit
import Foundation

/// Installs BlackHole, the free virtual audio device Speak to Meeting speaks into, without the user going to
/// Terminal or a website: downloads the official installer from Existential Audio (pinned version, checked
/// against its SHA-256) and opens it in Apple's Installer, where the user confirms with their password.
/// Earshot doesn't ship BlackHole itself (it is GPL-3.0), it fetches the developer's own package.
enum BlackHoleInstaller {
    static let version = "0.7.1"
    static let url = URL(string: "https://existential.audio/downloads/BlackHole2ch-\(version).pkg")!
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

    /// Downloads and checks the installer, returning where it was saved.
    static func download(session: URLSession = .shared) async throws -> URL {
        let data: Data
        do {
            let (body, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw Failure.download(String(localized: "the server didn't send it"))
            }
            data = body
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.download(error.localizedDescription)
        }
        guard hexDigest(of: data) == sha256 else { throw Failure.checksum }
        let file = FileManager.default.temporaryDirectory.appending(path: "BlackHole2ch-\(version).pkg")
        try data.write(to: file, options: .atomic)
        return file
    }

    /// Downloads the installer and opens it in Apple's Installer.
    @MainActor static func install() async throws {
        let file = try await download()
        NSWorkspace.shared.open(file)
    }
}
