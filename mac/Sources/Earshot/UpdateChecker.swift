import Foundation

/// A newer version, as described by the release feed.
struct UpdateInfo: Decodable, Equatable {
    let version: String
    /// Where the new DMG downloads from.
    let url: URL
}

/// Tells testers when a new build is out, so it no longer has to be sent to each of them by hand. Reads a
/// small `latest.json` from the public releases repository (`scripts/publish-release.sh` uploads it with the
/// DMGs); when that isn't reachable or not published yet, there is simply no update.
enum UpdateChecker {
    static let releasesRepository = "lilu007-github/Earshot-releases"
    static let feedURL = URL(string: "https://github.com/\(releasesRepository)/releases/latest/download/latest.json")!
    static let lastCheckKey = "lastUpdateCheck"
    /// Automatic checks happen at most this often.
    static let interval: TimeInterval = 24 * 60 * 60

    /// Whether version `a` is newer than `b`, comparing numbers part by part ("0.10" is newer than "0.9").
    static func isNewer(_ a: String, than b: String) -> Bool {
        let left = a.split(separator: ".").map { Int($0) ?? 0 }, right = b.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(left.count, right.count) {
            let l = index < left.count ? left[index] : 0, r = index < right.count ? right[index] : 0
            if l != r { return l > r }
        }
        return false
    }

    /// Whether an automatic check is due.
    static func isDue(lastCheck: Date?, now: Date = .now) -> Bool {
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= interval
    }

    /// The update to offer, if the feed lists a version newer than `current`. Nil when there is none or the
    /// feed can't be read.
    static func check(current: String, fetch: @Sendable (URL) async throws -> Data = { try await URLSession.shared.data(from: $0).0 })
        async -> UpdateInfo? {
        guard let data = try? await fetch(feedURL),
              let info = try? JSONDecoder().decode(UpdateInfo.self, from: data),
              isNewer(info.version, than: current),
              // Only a download from the releases repository is offered: the Download button opens the link.
              info.url.scheme == "https", info.url.host() == "github.com" else { return nil }
        return info
    }
}
