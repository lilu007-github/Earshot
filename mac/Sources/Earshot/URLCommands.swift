import AppKit
import Foundation

/// Commands other apps can send with an earshot:// link, for Shortcuts, Raycast, Alfred, or a Stream Deck:
/// earshot://start, earshot://stop, earshot://toggle, earshot://pause (or resume), earshot://highlight, earshot://subtitles,
/// and earshot://note?text=… to add a line to the open transcript's notes.
///
/// Any web page can open these links too, silently once the browser has been told to always allow them: a page
/// could turn on the microphone, cut off a meeting being transcribed, or write into the notes. So the commands that
/// do that need Allow Links to Control Recording (`TranscriptStore.allowLinkControl`, off by default).
enum URLCommand: Equatable {
    case start, stop, toggle, pause, highlight, subtitles
    case note(String)

    /// Longer note text is cut: a link is for a line, not for filling the notes.
    static let longestNote = 1000

    /// Whether the command needs `allowLinkControl`. Marking a highlight or showing subtitles changes nothing
    /// a page could use.
    var needsPermission: Bool {
        switch self {
        case .start, .stop, .toggle, .pause, .note: true
        case .highlight, .subtitles: false
        }
    }

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "earshot" else { return nil }
        // earshot://start puts the command in the host; earshot:start in the path.
        let name = (url.host() ?? url.path()).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        switch name {
        case "start": self = .start
        case "stop": self = .stop
        case "toggle": self = .toggle
        case "pause": self = .pause
        case "highlight": self = .highlight
        case "subtitles": self = .subtitles
        case "note":
            let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "text" }?.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return nil }
            self = .note(String(text.prefix(Self.longestNote)))
        default: return nil
        }
    }

    /// The command's name alone, for the log: `.note` carries the user's text, which must not be logged.
    var name: String {
        Mirror(reflecting: self).children.first?.label ?? String(describing: self)
    }
}

extension TranscriptStore {
    func perform(_ command: URLCommand) async {
        guard !command.needsPermission || allowLinkControl else {
            Log.recording.info("URL command blocked (links can't control recording): \(command.name, privacy: .public)")
            blockedLinkCommand = true
            return
        }
        Log.recording.info("URL command: \(command.name, privacy: .public)")
        switch command {
        case .start: if isIdle { await start() }
        case .stop: await stop()
        case .toggle: await toggleRecording()
        case .pause: togglePause()
        case .highlight: highlightLatest()
        case .subtitles: showSubtitles.toggle()
        case .note(let text):
            let existing = session.notes ?? ""
            updateNotes(existing.isEmpty ? text : existing + "\n" + text)
        }
    }
}

/// Receives earshot:// links from the system, even when no Earshot window is open.
@MainActor
final class URLCommandHandler: NSObject {
    static let shared = URLCommandHandler()
    private weak var store: TranscriptStore?

    func install(for store: TranscriptStore) {
        self.store = store
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handle(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass),
                                                     andEventID: AEEventID(kAEGetURL))
    }

    @objc private func handle(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let url = URL(string: text),
              let command = URLCommand(url), let store else { return }
        Task { await store.perform(command) }
    }
}
