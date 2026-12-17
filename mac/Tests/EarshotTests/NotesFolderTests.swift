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

/// The notes folder's Markdown starts with YAML properties that Obsidian can sort and filter by.
struct NotesFrontmatterTests {
    @Test func listsTheTranscriptsFacts() throws {
        var session = TranscriptSession()
        session.name = #"Q3 "plan": final"#
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        session.startedAt = start
        session.sourceLink = URL(string: "https://example.com/v?id=1")
        let alice = SpeakerKey(run: 1, source: .system, slot: 0), me = SpeakerKey(run: 1, source: .microphone, slot: 0)
        session.speakers = [alice: Speaker(number: 1, name: "Alice"), me: Speaker(number: 2)]
        session.entries = [
            TranscriptEntry(speaker: me, startedAt: start, text: "   ", lastUpdate: start),
            TranscriptEntry(speaker: alice, startedAt: start, text: "Hello.", lastUpdate: start.addingTimeInterval(100)),
            TranscriptEntry(speaker: me, startedAt: start, text: "こんにちは。", lastUpdate: start.addingTimeInterval(1500),
                            spokenLanguage: .japanese),
            TranscriptEntry(speaker: alice, startedAt: start, text: "Bye.", lastUpdate: start.addingTimeInterval(1510)),
        ]
        let yaml = NotesFolderSync.frontmatter(for: session)
        let lines = yaml.components(separatedBy: "\n")
        #expect(lines.first == "---")
        #expect(lines.contains(#"title: "Q3 \"plan\": final""#))
        #expect(lines.contains { $0.hasPrefix("date: 2026-09-21T") })
        #expect(lines.contains("duration: 25"))
        #expect(lines.contains(#"languages: ["en-US", "ja-JP"]"#))
        #expect(lines.contains(#"speakers: ["Alice", "Speaker 2"]"#))
        #expect(lines.contains(#"source: "https://example.com/v?id=1""#))
        #expect(lines.contains("tags: [earshot]"))
        #expect(lines.contains("earshot-id: " + session.id.uuidString))
        #expect(yaml.hasSuffix("---\n\n"))
    }

    @Test func anEmptyTranscriptHasOnlyItsTitleAndID() {
        let session = TranscriptSession()
        let lines = NotesFolderSync.frontmatter(for: session).components(separatedBy: "\n")
        #expect(!lines.contains { $0.hasPrefix("speakers:") || $0.hasPrefix("languages:") || $0.hasPrefix("duration:") })
        #expect(lines.contains("earshot-id: " + session.id.uuidString))
    }

    @MainActor @Test func theNoteFileStartsWithIt() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotNotes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var session = TranscriptSession()
        session.name = "Standup"
        let name = try NotesFolderSync.write(session, to: folder, clean: false, previous: nil)
        let text = try String(contentsOf: folder.appending(path: name), encoding: .utf8)
        #expect(text.hasPrefix("---\ntitle: \"Standup\"\n"))
        #expect(text.contains("---\n\n# Standup"))
    }
}
