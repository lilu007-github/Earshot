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
        try TranscriptExporter.markdown(session, clean: clean, target: target)
            .write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        if let previous, previous != name, !claimedByOthers.contains(previous) { remove(previous, from: folder) }
        return name
    }

    static func remove(_ name: String, from folder: URL) {
        try? FileManager.default.removeItem(at: folder.appending(path: name))
    }
}
