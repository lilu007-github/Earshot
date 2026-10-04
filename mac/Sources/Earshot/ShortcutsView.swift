import SwiftUI

/// Help → Keyboard Shortcuts: every shortcut, including the global ones as the user set them.
struct ShortcutsView: View {
    struct Row: Identifiable {
        var id: String { keys + title }
        let keys: String
        let title: String
    }

    static func rows(defaults: UserDefaults = .standard) -> [(section: String, rows: [Row])] {
        [
            (String(localized: "From Any App"), GlobalHotKey.Action.allCases.map {
                Row(keys: $0.shortcut(in: defaults).display, title: String(localized: $0.title))
            }),
            (String(localized: "In the Window"), [
                Row(keys: "Space", title: String(localized: "Start or Stop")),
                Row(keys: "⌘O", title: String(localized: "Import Audio or Video…")),
                Row(keys: "⇧⌘O", title: String(localized: "Transcribe from Link…")),
                Row(keys: "⇧⌘C", title: String(localized: "Copy Text")),
                Row(keys: "⌘Z / ⇧⌘Z", title: String(localized: "Undo / Redo an Edit")),
                Row(keys: "⌘G / ⇧⌘G", title: String(localized: "Next / Previous Match")),
                Row(keys: "⌥⌘V", title: String(localized: "Vocabulary Notebook")),
                Row(keys: "⌥⌘A", title: String(localized: "Ask All Transcripts")),
                Row(keys: "⌘,", title: String(localized: "Settings")),
            ]),
        ]
    }

    var body: some View {
        Form {
            ForEach(Self.rows(), id: \.section) { group in
                Section(group.section) {
                    ForEach(group.rows) { row in
                        LabeledContent(row.title) {
                            Text(verbatim: row.keys).monospaced().foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
