import Foundation
import Observation

/// Saved transcripts, one JSON file each in ~/Library/Application Support/Earshot/Transcripts.
@MainActor
@Observable
final class SessionLibrary {
    /// Newest first.
    private(set) var sessions: [TranscriptSession] = []
    private(set) var lastError: String?

    let directory: URL

    nonisolated static let defaultDirectory = URL.applicationSupportDirectory
        .appending(path: "Earshot", directoryHint: .isDirectory)
        .appending(path: "Transcripts", directoryHint: .isDirectory)

    init(directory: URL = SessionLibrary.defaultDirectory) {
        self.directory = directory
        load()
    }

    func fileURL(for id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString).json")
    }

    /// Where a transcript's recorded audio is kept.
    func audioDirectory(for id: UUID) -> URL {
        directory.appending(path: "Audio", directoryHint: .isDirectory)
            .appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    func save(_ session: TranscriptSession) {
        // A transcript with nothing in it is not saved, unless it is already on disk: then the file must follow,
        // or the paragraph the user just deleted (or the notes they cleared) would come back from the old copy.
        guard !session.entries.isEmpty || session.trimmedNotes != nil || sessions.contains(where: { $0.id == session.id })
        else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(session).write(to: fileURL(for: session.id), options: .atomic)
            lastError = nil
        } catch {
            lastError = String(localized: "Could not save transcript: \(error.localizedDescription)")
            Log.storage.error("Save failed: \(error.localizedDescription, privacy: .public)")
            return
        }

        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index] = session
        } else {
            sessions.append(session)
            sessions.sort { $0.createdAt > $1.createdAt }
        }
    }

    /// Deletes the saved audio of transcripts whose last recording started before `cutoff`, keeping the
    /// transcripts themselves. Returns how many transcripts lost their audio.
    @discardableResult
    func deleteRecordings(recordedBefore cutoff: Date, except keep: UUID? = nil) -> Int {
        var count = 0
        for var session in sessions where session.id != keep {
            guard let recordings = session.recordings, !recordings.isEmpty,
                  let latest = recordings.map(\.startedAt).max(), latest < cutoff else { continue }
            try? FileManager.default.removeItem(at: audioDirectory(for: session.id))
            session.recordings = nil
            save(session)
            count += 1
        }
        if count > 0 { Log.storage.info("Deleted the recordings of \(count) old transcripts") }
        return count
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(for: id))
        try? FileManager.default.removeItem(at: audioDirectory(for: id))
        sessions.removeAll { $0.id == id }
    }

    private func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        sessions = files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(TranscriptSession.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt > $1.createdAt }
    }
}
