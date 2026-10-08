import Foundation

/// Keeps a Markdown copy of every transcript in a folder the user chose (an Obsidian vault, an iCloud
/// Drive folder…). Earshot owns these files: they are rewritten when the transcript changes.
enum NotesFolderSync {
    /// "Earshot 2026-10-01 14.30 Design review.md", or without the title for unnamed transcripts.
    static func fileName(for session: TranscriptSession) -> String {
        var name = TranscriptExporter.fileName(for: session)
        if let title = session.name?.trimmingCharacters(in: .whitespaces), !title.isEmpty {
            name += " " + title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        }
        return String(name.prefix(150)) + ".md"
    }

    /// Writes the transcript's Markdown into `folder` and returns the file name. If an earlier copy had a
    /// different name (the transcript was renamed), that file is removed.
    static func write(_ session: TranscriptSession, to folder: URL, clean: Bool, target: TranscriptionLanguage = .chinese,
                      previous: String?) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = fileName(for: session)
        try TranscriptExporter.markdown(session, clean: clean, target: target)
            .write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        if let previous, previous != name { remove(previous, from: folder) }
        return name
    }

    static func remove(_ name: String, from folder: URL) {
        try? FileManager.default.removeItem(at: folder.appending(path: name))
    }
}
