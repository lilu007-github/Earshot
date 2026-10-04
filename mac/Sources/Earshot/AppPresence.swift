import AppKit
import ServiceManagement

/// Launching at login and showing in the Dock.
@MainActor
enum AppPresence {
    /// Whether Earshot opens when the user logs in, so meeting prompts work without opening it first.
    static var launchesAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static let showInDockKey = "showInDock"

    /// Menu-bar-only mode hides the Dock icon; windows still open from the menu bar.
    static func activationPolicy(showInDock: Bool) -> NSApplication.ActivationPolicy {
        showInDock ? .regular : .accessory
    }

    static func applyDockPreference(_ defaults: UserDefaults = .standard) {
        let show = defaults.object(forKey: showInDockKey) as? Bool ?? true
        NSApp.setActivationPolicy(activationPolicy(showInDock: show))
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
