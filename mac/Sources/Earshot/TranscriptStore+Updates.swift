import Foundation

extension TranscriptStore {
    /// Looks for a newer version: automatically at most once a day (when turned on), or right away when
    /// the user asks, in which case "up to date" is reported too.
    func checkForUpdate(userAsked: Bool = false) async {
        guard let current = appVersion else { return }
        if !userAsked {
            guard checkForUpdates, UpdateChecker.isDue(lastCheck: defaults.object(forKey: UpdateChecker.lastCheckKey) as? Date)
            else { return }
        }
        defaults.set(Date.now, forKey: UpdateChecker.lastCheckKey)
        availableUpdate = await UpdateChecker.check(current: current, fetch: updateFeed)
        if userAsked, availableUpdate == nil {
            let message = String(localized: "Earshot \(current) is the latest version.")
            updateCheckMessage = message
            // An answer, not a state: it used to stay in the status bar for the rest of the session.
            Task {
                try? await Task.sleep(for: updateMessageLifetime)
                if updateCheckMessage == message { updateCheckMessage = nil }
            }
        }
    }
}
