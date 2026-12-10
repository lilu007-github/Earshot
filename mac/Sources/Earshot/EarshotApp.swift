import SwiftUI

/// The full Earshot app; `AppLauncher` starts it unless this bundle is the subtitles app.
struct EarshotApp: App {
    static let mainWindowID = "main"
    static let vocabularyWindowID = "vocabulary"
    static let shortcutsWindowID = "shortcuts"
    static let libraryChatWindowID = "library-chat"

    @State private var store: TranscriptStore
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow

    init() {
        let store = TranscriptStore(library: SessionLibrary())
        store.claudeAPIKey = ClaudeKeychain.load()
        _store = State(initialValue: store)
        AppDelegate.store = store
        store.recordingBar = RecordingBarController.shared
        HotKeys.register(for: store)
        // Windows can only be created once the app has finished launching.
        DispatchQueue.main.async {
            AppPresence.applyDockPreference()
            store.applySubtitleVisibility()
            store.watchForMeetings()
            store.deleteOldRecordings()
            store.startPrewarming()
            URLCommandHandler.shared.install(for: store)
        }
    }

    var body: some Scene {
        // One main window: `openWindow` on a window group always made another, so Open Earshot on the recording
        // bar gave the user a second window over the first (LESSONS #53). A `Window` is brought forward instead.
        Window("Earshot", id: Self.mainWindowID) {
            ContentView(store: store)
        }
        .defaultSize(width: 560, height: 640)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Import Audio or Video…") {
                    let urls = MediaPicker.chooseFiles()
                    if !urls.isEmpty { Task { await store.importFiles(urls) } }
                }
                .keyboardShortcut("o")
                .disabled(!store.isIdle)
                Button("Transcribe from Link…") { store.showLinkPrompt = true }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(!store.isIdle)
            }
            CommandGroup(replacing: .help) {
                Button("Welcome to Earshot") { store.showWelcome = true }
                Button("Setup Assistant…") { store.showSetup = true }
                Button("What's New in Earshot") { store.showWhatsNew = true }
                    .disabled(WhatsNew.items(for: WhatsNew.currentVersion ?? "").isEmpty)
                Button("Check for Updates…") { Task { await store.checkForUpdate(userAsked: true) } }
                Button("Keyboard Shortcuts") { openWindow(id: Self.shortcutsWindowID) }
                Button("Export Diagnostics…") { exportDiagnostics() }
                Button("Third-Party Notices") { ThirdPartyNotices.open() }
                Button("Earshot on GitHub") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/lilu007-github/Earshot")!)
                }
            }
        }

        Settings {
            SettingsView(store: store)
        }

        Window("Vocabulary Notebook", id: Self.vocabularyWindowID) {
            VocabularyView(store: store)
        }
        .defaultSize(width: 720, height: 480)
        .keyboardShortcut("v", modifiers: [.command, .option])

        Window("Ask All Transcripts", id: Self.libraryChatWindowID) {
            LibraryChatView(store: store)
        }
        .defaultSize(width: 560, height: 560)
        .keyboardShortcut("a", modifiers: [.command, .option])

        Window("Keyboard Shortcuts", id: Self.shortcutsWindowID) {
            ShortcutsView()
        }
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarMenu(store: store)
        } label: {
            MenuBarLabel(store: store)
        }
    }
}

extension EarshotApp {
    /// Saves a troubleshooting report; it contains settings, devices, and logs, but no transcript text.
    @MainActor
    private func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Earshot Diagnostics.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? Diagnostics.report(store: store).write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Quitting (⌘Q, the menu bar's Quit, a logout) first stops a recording in progress and saves, through
/// `TranscriptStore.prepareToQuit`. Both apps use it; the store is set when the app is made.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var store: TranscriptStore?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store = Self.store else { return .terminateNow }
        guard store.isRunning else {
            store.flush()
            return .terminateNow
        }
        Task { @MainActor in
            await store.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// Keeps the global shortcuts registered for the life of the app.
@MainActor
enum HotKeys {
    private static var registered: [GlobalHotKey] = []
    private static weak var store: TranscriptStore?
    /// Actions whose shortcut another app already owns, so registration failed; Settings says so next to them.
    private(set) static var unregistered: Set<GlobalHotKey.Action> = []

    static func register(for store: TranscriptStore) {
        self.store = store
        reload()
    }

    /// Turns the global shortcuts off, so Settings can record a key combination that one of them uses.
    static func suspend() {
        registered.forEach { $0.unregister() }
        registered = []
    }

    /// Registers the current shortcuts again, after one was changed in Settings.
    static func reload() {
        registered.forEach { $0.unregister() }
        registered = []
        unregistered = []
        guard let store else { return }
        for action in GlobalHotKey.Action.allCases {
            let hotKey = GlobalHotKey(action.shortcut()) {
                switch action {
                case .toggleRecording: Task { await store.toggleRecording() }
                case .toggleSubtitles: store.showSubtitles.toggle()
                case .highlight: store.highlightLatest()
                }
            }
            if let hotKey {
                registered.append(hotKey)
            } else {
                unregistered.insert(action)
                Log.recording.error("Shortcut \(action.shortcut().display, privacy: .public) is taken by another app")
            }
        }
    }
}
