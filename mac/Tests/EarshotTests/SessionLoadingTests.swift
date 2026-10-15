import Foundation
import Testing
@testable import Earshot

/// A transcript file that no longer decodes used to vanish from the list without a word (`try?`). These keep
/// every transcript the user has, however old or damaged its file.
@MainActor
struct SessionLoadingTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    /// A transcript as the first versions wrote it: whole-second dates, none of the parts added since.
    private func oldFile(id: UUID = UUID(), entries: String? = nil, extra: String = "") -> String {
        let entry = """
            {"id":"\(UUID().uuidString)","speaker":{"run":1,"source":"system","slot":0},
             "startedAt":"2026-09-20T10:00:05Z","text":"Hello there.","lastUpdate":"2026-09-20T10:00:07Z"}
            """
        return """
            {"id":"\(id.uuidString)","createdAt":"2026-09-20T10:00:00Z","runs":1,
             "speakers":[{"run":1,"source":"system","slot":0},{"number":1}],
             "entries":[\(entries ?? entry)]\(extra)}
            """
    }

    private func write(_ text: String, as name: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func readsATranscriptFromTheFirstVersions() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = UUID()
        _ = try write(oldFile(id: id), as: "\(id.uuidString).json")
        let library = SessionLibrary(directory: directory)
        #expect(library.sessions.map(\.id) == [id])
        #expect(library.sessions.first?.entries.map(\.text) == ["Hello there."])
        #expect(library.sessions.first?.formatVersion == nil)
        #expect(library.unreadable.isEmpty)
    }

    /// A summary written by a version whose summary had other fields: the transcript opens without it, and the
    /// original is kept before the first save writes over the file.
    @Test func aPartThatNoLongerReadsIsLeftOutAndTheOriginalKept() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = UUID()
        let text = oldFile(id: id, extra: #","summary":{"overview":42}"#)
        let url = try write(text, as: "\(id.uuidString).json")
        let library = SessionLibrary(directory: directory)
        let session = try #require(library.sessions.first)
        #expect(session.summary == nil)
        #expect(session.entries.count == 1)
        // Nothing is copied just for reading it.
        #expect(!FileManager.default.fileExists(atPath: library.originalsDirectory.path))

        library.save(session)
        let original = library.originalsDirectory.appending(path: "\(id.uuidString).json")
        #expect(try String(contentsOf: original, encoding: .utf8) == text)
        #expect(try String(contentsOf: url, encoding: .utf8) != text)
        // A later save leaves the original alone.
        library.save(session)
        #expect(try String(contentsOf: original, encoding: .utf8) == text)
        // Deleting the transcript deletes the copy as well.
        #expect(library.delete(id))
        #expect(!FileManager.default.fileExists(atPath: original.path))
    }

    @Test func aDamagedParagraphIsLeftOutAndTheRestKept() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let good = """
            {"id":"\(UUID().uuidString)","speaker":{"run":1,"source":"system","slot":0},
             "startedAt":"2026-09-20T10:00:05Z","text":"Kept.","lastUpdate":"2026-09-20T10:00:07Z"}
            """
        let bad = #"{"text":"no speaker or times"}"#
        _ = try write(oldFile(entries: good + "," + bad), as: "a.json")
        let library = SessionLibrary(directory: directory)
        #expect(library.sessions.first?.entries.map(\.text) == ["Kept."])
    }

    /// Unreadable files stay where they are, untouched, and are listed for the status bar; the rest still load.
    @Test func anUnreadableFileIsKeptAndReported() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let broken = try write("{ not json", as: "broken.json")
        let noID = try write(#"{"createdAt":"2026-09-20T10:00:00Z"}"#, as: "noid.json")
        let id = UUID()
        _ = try write(oldFile(id: id), as: "\(id.uuidString).json")
        let library = SessionLibrary(directory: directory)
        #expect(library.sessions.map(\.id) == [id])
        #expect(Set(library.unreadable.map(\.lastPathComponent)) == [broken.lastPathComponent, noID.lastPathComponent])
        #expect(try String(contentsOf: broken, encoding: .utf8) == "{ not json")
    }

    /// A file from a newer Earshot is left alone rather than opened in part: saving it here would drop what this
    /// version doesn't know.
    @Test func aFileFromANewerVersionIsLeftAlone() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let newer = try write(oldFile(extra: #","formatVersion":\#(SessionLibrary.formatVersion + 1)"#), as: "newer.json")
        let library = SessionLibrary(directory: directory)
        #expect(library.sessions.isEmpty)
        #expect(library.unreadable.map(\.lastPathComponent) == [newer.lastPathComponent])
    }

    @Test func savedFilesCarryTheFormatVersion() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = TranscriptSession()
        session.notes = "kept"
        let library = SessionLibrary(directory: directory)
        library.save(session)
        #expect(SessionLibrary(directory: directory).sessions.first?.formatVersion == SessionLibrary.formatVersion)
    }
}
