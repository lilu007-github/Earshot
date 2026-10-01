import SwiftUI

@main
struct EarshotApp: App {
    static let mainWindowID = "main"

    @State private var store: TranscriptStore

    init() {
        let store = TranscriptStore(library: SessionLibrary())
        _store = State(initialValue: store)
        HotKeys.register(for: store)
        // Windows can only be created once the app has finished launching.
        DispatchQueue.main.async {
            store.applySubtitleVisibility()
            store.watchForMeetings()
        }
    }

    var body: some Scene {
        WindowGroup("Earshot", id: Self.mainWindowID) {
            ContentView(store: store)
        }
        .defaultSize(width: 560, height: 640)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Import Audio or Video…") {
                    if let url = MediaPicker.chooseFile() { Task { await store.importFile(url) } }
                }
                .keyboardShortcut("o")
                .disabled(!store.isIdle)
            }
            CommandGroup(replacing: .help) {
                Button("Welcome to Earshot") { store.showWelcome = true }
                Button("Earshot on GitHub") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/lilu007-github/Earshot")!)
                }
            }
        }

        Settings {
            SettingsView(store: store)
        }

        MenuBarExtra("Earshot", systemImage: store.isRunning ? "waveform.circle.fill" : "waveform") {
            MenuBarMenu(store: store)
        }
    }
}

/// Keeps the global shortcuts registered for the life of the app.
@MainActor
private enum HotKeys {
    private static var registered: [GlobalHotKey] = []

    static func register(for store: TranscriptStore) {
        registered = [
            GlobalHotKey(.toggleRecording) { Task { await store.toggleRecording() } },
            GlobalHotKey(.toggleSubtitles) { store.showSubtitles.toggle() },
            GlobalHotKey(.highlight) { store.highlightLatest() },
        ].compactMap { $0 }
    }
}
