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
            try Self.encoder().encode(session).write(to: fileURL(for: session.id), options: .atomic)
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
        let decoder = Self.decoder()
        sessions = files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(TranscriptSession.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - Dates

    /// Dates are written as ISO 8601 with fractional seconds. Plain `.iso8601` kept whole seconds only, so every
    /// paragraph and recording start was rounded on reload, and playback of a reopened transcript could begin up
    /// to a second off. Files written before this have no fraction and still load.
    nonisolated private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    nonisolated private static let whole = ISO8601DateFormatter()

    nonisolated static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(fractional.string(from: date))
        }
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    nonisolated static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = fractional.date(from: text) ?? whole.date(from: text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not an ISO 8601 date: \(text)"))
            }
            return date
        }
        return decoder
    }
}
