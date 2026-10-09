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
            // Only forget recordings that are really gone, or their audio would stay on disk unlisted.
            if let error = Self.remove(audioDirectory(for: session.id)) {
                lastError = String(localized: "Could not delete old recordings: \(error.localizedDescription)")
                Log.storage.error("Deleting old recordings failed: \(error.localizedDescription, privacy: .public)")
                continue
            }
            session.recordings = nil
            save(session)
            count += 1
        }
        if count > 0 { Log.storage.info("Deleted the recordings of \(count) old transcripts") }
        return count
    }

    /// Deletes a transcript and its recordings. If its file can't be removed it stays in the list (and the
    /// status bar says why) instead of vanishing now and coming back at the next launch. Returns whether it
    /// was deleted.
    @discardableResult
    func delete(_ id: UUID) -> Bool {
        if let error = Self.remove(fileURL(for: id)) {
            lastError = String(localized: "Could not delete transcript: \(error.localizedDescription)")
            Log.storage.error("Delete failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        sessions.removeAll { $0.id == id }
        if let error = Self.remove(audioDirectory(for: id)) {
            lastError = String(localized: "The transcript was deleted, but not its recordings: \(error.localizedDescription)")
            Log.storage.error("Deleting recordings failed: \(error.localizedDescription, privacy: .public)")
        } else {
            lastError = nil
        }
        return true
    }

    /// Removes a file or folder; one that is already gone counts as removed. Returns the error otherwise.
    private static func remove(_ url: URL) -> Error? {
        do {
            try FileManager.default.removeItem(at: url)
            return nil
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return nil
        } catch {
            return error
        }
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
