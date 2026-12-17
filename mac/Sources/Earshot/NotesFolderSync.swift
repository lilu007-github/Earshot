import Foundation

/// Keeps a Markdown copy of every transcript in a folder the user chose (an Obsidian vault, an iCloud
/// Drive folder…). Earshot owns these files: they are rewritten when the transcript changes.
enum NotesFolderSync {
    /// "Earshot 2026-10-01 14.30 Design review (3F2A1C).md", or without the title for unnamed transcripts. The
    /// date and title alone repeat (two imports in the same minute, two unnamed transcripts), and two transcripts
    /// then wrote one file, and deleting one removed the other's copy; the start of the transcript's ID keeps
    /// every name its own.
    static func fileName(for session: TranscriptSession) -> String {
        var name = TranscriptExporter.fileName(for: session)
        if let title = session.name?.trimmingCharacters(in: .whitespaces), !title.isEmpty {
            name += " " + title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        }
        return String(name.prefix(140)) + " (\(session.id.uuidString.prefix(6)))" + ".md"
    }

    /// Writes the transcript's Markdown into `folder` and returns the file name. If an earlier copy had a
    /// different name (the transcript was renamed, or named before IDs were part of names), that file is
    /// removed, unless another transcript's copy has that name (`claimedByOthers`).
    static func write(_ session: TranscriptSession, to folder: URL, clean: Bool, target: TranscriptionLanguage = .chinese,
                      previous: String?, claimedByOthers: Set<String> = []) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = fileName(for: session)
        try (frontmatter(for: session) + TranscriptExporter.markdown(session, clean: clean, target: target))
            .write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        if let previous, previous != name, !claimedByOthers.contains(previous) { remove(previous, from: folder) }
        return name
    }

    /// YAML properties at the top of the note, for Obsidian and similar apps to sort and filter by: title, start
    /// time, length in minutes, languages, the speakers in order of first speaking, the source link, and the
    /// transcript's ID. Strings are double-quoted (JSON escaping is valid YAML), so a title with a colon or a
    /// quote can't break it. Only in the notes folder: exported Markdown stays plain.
    static func frontmatter(for session: TranscriptSession) -> String {
        func quoted(_ text: String) -> String {
            let data = (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8)
            return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
        }
        func list(_ items: [String]) -> String { "[" + items.map(quoted).joined(separator: ", ") + "]" }
        let spoken = session.entries.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var speakers: [String] = [], languages: [String] = []
        for entry in spoken {
            let name = session.speaker(for: entry.speaker).displayName
            if !speakers.contains(name) { speakers.append(name) }
            if !languages.contains(entry.language.appleLocaleID) { languages.append(entry.language.appleLocaleID) }
        }
        var lines = ["---", "title: " + quoted(session.title)]
        if let start = session.startedAt {
            lines.append("date: " + start.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)
                .timeZone(separator: .colon).dateTimeSeparator(.standard)))
        }
        if session.duration > 0 { lines.append("duration: \(Int((session.duration / 60).rounded()))") }
        if !languages.isEmpty { lines.append("languages: " + list(languages)) }
        if !speakers.isEmpty { lines.append("speakers: " + list(speakers)) }
        if let link = session.sourceLink { lines.append("source: " + quoted(link.absoluteString)) }
        lines += ["tags: [earshot]", "earshot-id: " + session.id.uuidString, "---", "", ""]
        return lines.joined(separator: "\n")
    }

    static func remove(_ name: String, from folder: URL) {
        try? FileManager.default.removeItem(at: folder.appending(path: name))
    }
}
