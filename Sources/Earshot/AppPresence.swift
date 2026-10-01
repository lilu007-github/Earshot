import AppKit
import ServiceManagement

/// Launching at login and showing in the Dock.
@MainActor
enum AppPresence {
    /// Whether Earshot opens when the user logs in, so meeting prompts work without opening it first.
    static var launchesAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Returns an error message if macOS refused (for example, the app is not in an Applications folder).
    @discardableResult
    static func setLaunchesAtLogin(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            Log.storage.error("Launch at login: \(error.localizedDescription, privacy: .public)")
            return error.localizedDescription
        }
    }
}
