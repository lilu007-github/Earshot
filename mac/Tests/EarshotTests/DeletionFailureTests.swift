import Foundation
import Testing
@testable import Earshot

/// Deleting that fails is reported and leaves things as they were (Codex review): before, a transcript
/// vanished from the list and came back at the next launch, and old recordings were forgotten while their
/// audio stayed on disk.
@MainActor
struct DeletionFailureTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    private func session(_ text: String, recordedDaysAgo days: Double? = nil) -> TranscriptSession {
        var session = TranscriptSession()
        session.entries = [TranscriptEntry(speaker: SpeakerKey(run: 1, source: .system, slot: 0), startedAt: .now, text: text, lastUpdate: .now)]
        if let days {
            session.recordings = [Recording(run: 1, source: .system, fileName: "run1-system.m4a",
                                            startedAt: .now.addingTimeInterval(-days * 86_400))]
        }
        return session
    }

    /// Makes `folder` read-only for the duration of `body`, so nothing inside can be removed.
    private func readOnly(_ folder: URL, _ body: () -> Void) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path(percentEncoded: false))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path(percentEncoded: false)) }
        body()
    }

    @Test func aTranscriptThatCantBeDeletedStays() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let kept = session("Still here.")
        library.save(kept)
        try readOnly(directory) {
            #expect(!library.delete(kept.id))
        }
        #expect(library.sessions.map(\.id) == [kept.id])
        #expect(library.lastError?.contains("Could not delete transcript") == true)
        #expect(SessionLibrary(directory: directory).sessions.map(\.id) == [kept.id])
        #expect(library.delete(kept.id))
        #expect(library.sessions.isEmpty && library.lastError == nil)
    }

    @Test func theStoreKeepsATranscriptItCouldntDelete() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.showTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "Open transcript.", start: 0)]), from: .system)
        store.flush()
        let id = store.session.id
        try readOnly(directory) { store.delete(id) }
        #expect(store.session.id == id)
        #expect(store.session.entries.first?.text == "Open transcript.")
    }

    @Test func oldRecordingsThatCantBeDeletedAreStillListed() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let old = session("Old.", recordedDaysAgo: 60)
        library.save(old)
        let audio = library.audioDirectory(for: old.id)
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
        try Data([1]).write(to: audio.appending(path: "run1-system.m4a"))
        var deleted = -1
        try readOnly(audio.deletingLastPathComponent()) {
            deleted = library.deleteRecordings(recordedBefore: .now.addingTimeInterval(-30 * 86_400))
        }
        #expect(deleted == 0)
        #expect(library.sessions.first?.recordings?.isEmpty == false)
        #expect(library.lastError?.contains("Could not delete old recordings") == true)
        #expect(library.deleteRecordings(recordedBefore: .now.addingTimeInterval(-30 * 86_400)) == 1)
        #expect(!FileManager.default.fileExists(atPath: audio.path(percentEncoded: false)))
    }
}
