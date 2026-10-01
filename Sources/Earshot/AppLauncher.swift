import Foundation

/// One program, two apps: the same binary is packaged as Earshot and as Earshot Subtitles (a simple app for
/// watching Japanese video with Chinese subtitles). Which one runs depends on the bundle it was launched from.
@main
enum AppLauncher {
    static let subtitlesBundleID = "com.luli.EarshotSubtitles"

    /// True in the subtitles app (or when EARSHOT_APP=subtitles is set, for running from the build folder).
    static var isSubtitlesApp: Bool {
        Bundle.main.bundleIdentifier == subtitlesBundleID || ProcessInfo.processInfo.environment["EARSHOT_APP"] == "subtitles"
    }

    static func main() {
        if isSubtitlesApp {
            SubtitlesApp.main()
        } else {
            EarshotApp.main()
        }
    }
}
