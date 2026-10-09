import Foundation
import Testing
@testable import Earshot

@MainActor
struct NotesFolderTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotNotes-\(UUID().uuidString)")

    private func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).sorted()
    }

    private func read(_ name: String) -> String {
        (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? ""
    }

    @Test func namesFilesByDateAndTitle() {
        var session = TranscriptSession()
        session.startedAt = Date(timeIntervalSince1970: 1_790_000_000)
        let unnamed = NotesFolderSync.fileName(for: session)
        #expect(unnamed.hasPrefix("Earshot ") && unnamed.hasSuffix(".md"))
        session.name = "Q3: plan/final"
        let id = " (\(session.id.uuidString.prefix(6))).md"
        #expect(unnamed.hasSuffix(id))
        #expect(NotesFolderSync.fileName(for: session) == unnamed.replacingOccurrences(of: id, with: " Q3. plan-final" + id))
    }

    /// Two transcripts with the same minute and title (two files imported together) used to share one file,
    /// and deleting one removed the other's copy.
    @Test func transcriptsFromTheSameMinuteKeepTheirOwnFiles() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let library = SessionLibrary(directory: directory)
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var first = TranscriptSession(), second = TranscriptSession()
        for index in [0, 1] {
            var session = index == 0 ? first : second
            session.name = "Standup"
            session.startedAt = start
            session.entries = [TranscriptEntry(speaker: SpeakerKey(run: 1, source: .system, slot: 0), startedAt: .now,
                                               text: index == 0 ? "First." : "Second.", lastUpdate: .now)]
            library.save(session)
            if index == 0 { first = session } else { second = session }
        }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.showTranslation = false
        store.notesFolder = folder.path(percentEncoded: false)
        #expect(files().count == 2)
        #expect(NotesFolderSync.fileName(for: first) != NotesFolderSync.fileName(for: second))
        store.delete(first.id)
        #expect(files() == [NotesFolderSync.fileName(for: second)])
        #expect(read(NotesFolderSync.fileName(for: second)).contains("Second."))
    }

    /// A name from before IDs were part of names, shared by two transcripts, is not deleted for one of them.
    @Test func aSharedOldNameIsLeftForTheOtherTranscript() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "theirs".write(to: folder.appending(path: "Earshot old.md"), atomically: true, encoding: .utf8)
        var session = TranscriptSession()
        session.entries = [TranscriptEntry(speaker: SpeakerKey(run: 1, source: .system, slot: 0), startedAt: .now,
                                           text: "Mine.", lastUpdate: .now)]
        let name = try NotesFolderSync.write(session, to: folder, clean: false, previous: "Earshot old.md",
                                             claimedByOthers: ["Earshot old.md"])
        #expect(files() == ["Earshot old.md", name].sorted())
    }

    @Test func keepsTheFolderInStepWithTheTranscripts() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let library = SessionLibrary(directory: directory)
        var old = TranscriptSession()
        old.name = "Old meeting"
        old.startedAt = Date(timeIntervalSince1970: 1_790_000_000)
        old.entries = [TranscriptEntry(speaker: SpeakerKey(run: 1, source: .system, slot: 0), startedAt: .now,
                                       text: "From before.", lastUpdate: .now)]
        library.save(old)
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.showTranslation = false

        // Choosing a folder writes what is already there.
        store.notesFolder = folder.path(percentEncoded: false)
        #expect(files() == [NotesFolderSync.fileName(for: old)])

        // A new transcript appears once saved, and edits rewrite it.
        store.newSession()
        store.handle(.committed([.init(speaker: 0, text: "First version.", start: 0)]), from: .system)
        store.flush()
        let name = try #require(store.session.notesFileName)
        #expect(read(name).contains("First version."))
        store.updateText(of: store.session.entries[0].id, to: "Second version.")
        store.flush()
        #expect(read(name).contains("Second version.") && !read(name).contains("First version."))

        // Renaming moves the file; deleting removes it.
        store.renameSession(store.session.id, to: "Kickoff")
        let renamed = try #require(store.session.notesFileName)
        #expect(renamed.hasSuffix(" Kickoff (\(store.session.id.uuidString.prefix(6))).md"))
        #expect(!files().contains(name) && files().contains(renamed))
        store.delete(store.session.id)
        #expect(files() == [NotesFolderSync.fileName(for: old)])

        // Turning it off leaves the files alone and stops writing.
        store.notesFolder = nil
        store.handle(.committed([.init(speaker: 0, text: "Not synced.", start: 0)]), from: .system)
        store.flush()
        #expect(files().count == 1)
    }
}
