import SwiftUI

/// Every vocabulary term from every summary, with the sentence it was heard in.
enum VocabularyNotebook {
    struct Item: Identifiable, Equatable {
        var id: String { term.lowercased() }
        let term: String
        let meaning: String
        /// The paragraph the term was heard in, if it is still in the transcript.
        let example: String?
        let sessionID: UUID
        let sessionTitle: String
        let date: Date
    }

    /// Newest first; a term learned in several transcripts appears once, from the newest.
    static func collect(_ sessions: [TranscriptSession]) -> [Item] {
        var seen = Set<String>()
        var items: [Item] = []
        for session in sessions.sorted(by: { ($0.startedAt ?? $0.createdAt) > ($1.startedAt ?? $1.createdAt) }) {
            for term in session.summary?.vocabulary ?? [] where seen.insert(term.term.lowercased()).inserted {
                let example = session.entries.first { $0.text.localizedCaseInsensitiveContains(term.term) }?.text
                items.append(Item(term: term.term, meaning: term.meaning, example: example, sessionID: session.id,
                                  sessionTitle: session.title, date: session.startedAt ?? session.createdAt))
            }
        }
        return items
    }

    /// Items whose term, meaning, or example contains `query`.
    static func filter(_ items: [Item], by query: String) -> [Item] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return items }
        return items.filter {
            $0.term.localizedCaseInsensitiveContains(query) || $0.meaning.localizedCaseInsensitiveContains(query)
                || ($0.example?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    /// Comma-separated values with a header, which Anki, Numbers, and Excel import: term, meaning, example, source.
    static func csv(_ items: [Item]) -> String {
        func field(_ text: String) -> String {
            let needsQuotes = text.contains { ",\"\n\r".contains($0) }
            return needsQuotes ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
        }
        let header = [String(localized: "Term"), String(localized: "Meaning"), String(localized: "Example"),
                      String(localized: "Transcript")]
        let rows = items.map { [$0.term, $0.meaning, $0.example ?? "", $0.sessionTitle] }
        return ([header] + rows).map { $0.map(field).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
}

/// The Vocabulary window.
struct VocabularyView: View {
    let store: TranscriptStore
    @State private var query = ""
    @Environment(\.openWindow) private var openWindow

    private var items: [VocabularyNotebook.Item] {
        let sessions = store.library.sessions.map { $0.id == store.session.id ? store.session : $0 }
        return VocabularyNotebook.filter(VocabularyNotebook.collect(sessions), by: query)
    }

    var body: some View {
        let items = items
        Table(items) {
            TableColumn("Term") { Text($0.term).fontWeight(.medium).textSelection(.enabled) }
                .width(min: 80, ideal: 120)
            TableColumn("Meaning") { Text($0.meaning).textSelection(.enabled) }
                .width(min: 80, ideal: 140)
            TableColumn("Example") { item in
                Text(item.example ?? "").foregroundStyle(.secondary).lineLimit(2).help(item.example ?? "")
            }
            TableColumn("Transcript") { item in
                Button(item.sessionTitle) {
                    store.open(item.sessionID)
                    openWindow(id: EarshotApp.mainWindowID)
                }
                .buttonStyle(.link)
                .disabled(!store.isIdle)
            }
            .width(min: 80, ideal: 140)
        }
        .overlay {
            if items.isEmpty {
                ContentUnavailableView(query.isEmpty ? "No vocabulary yet" : "No matches",
                                       systemImage: "character.book.closed",
                                       description: Text("Summaries list words worth learning from each transcript; they are collected here."))
            }
        }
        .searchable(text: $query, prompt: "Search vocabulary")
        .toolbar {
            Button("Export for Flashcards…", systemImage: "square.and.arrow.up") { export(items) }
                .help("Save as a CSV file that Anki, Numbers, or Excel can import")
                .disabled(items.isEmpty)
        }
        .navigationTitle("Vocabulary Notebook")
        .frame(minWidth: 560, minHeight: 320)
    }

    private func export(_ items: [VocabularyNotebook.Item]) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Earshot Vocabulary.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try VocabularyNotebook.csv(items).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
