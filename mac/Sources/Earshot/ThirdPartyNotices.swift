import AppKit

/// The licenses of the open-source software and models the apps use (`Resources/ThirdPartyNotices.txt`, copied
/// into each app by `scripts/build.sh` and into each DMG). Most of them require this attribution.
enum ThirdPartyNotices {
    static let fileName = "ThirdPartyNotices.txt"

    static var url: URL? { Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt") }

    /// Opens the notices in the default text editor.
    @MainActor static func open() {
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }
}
