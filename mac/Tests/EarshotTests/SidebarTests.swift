import Foundation
import Testing
@testable import Earshot

struct SidebarGroupTests {
    private let calendar = Calendar.current
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 15))!

    private func session(daysAgo: Int, starred: Bool = false) -> TranscriptSession {
        var session = TranscriptSession()
        session.startedAt = calendar.date(byAdding: .day, value: -daysAgo, to: now)
        session.isStarred = starred ? true : nil
        return session
    }

    @Test func groupsByAgeWithStarredFirst() {
        let sessions = [session(daysAgo: 0), session(daysAgo: 1, starred: true), session(daysAgo: 1), session(daysAgo: 3),
                        session(daysAgo: 12), session(daysAgo: 45), session(daysAgo: 50)]
        let groups = SidebarGroups.group(sessions, now: now, calendar: calendar)
        let older = sessions[5].startedAt!.formatted(.dateTime.year().month(.wide))
        #expect(groups.map(\.title) == ["Starred", "Today", "Yesterday", "Previous 7 Days", "Previous 30 Days", older])
        #expect(groups[0].sessionIDs == [sessions[1].id])
        #expect(groups[2].sessionIDs == [sessions[2].id])
        #expect(groups.last?.sessionIDs == [sessions[5].id, sessions[6].id])
        #expect(groups.flatMap(\.sessionIDs).count == sessions.count)
    }

    @Test func usesCreationDateBeforeRecording() {
        var fresh = TranscriptSession()
        fresh.createdAt = now
        #expect(SidebarGroups.group([fresh], now: now, calendar: calendar).map(\.title) == ["Today"])
    }
}

@MainActor
struct StarTests {
    @Test func starsSavedAndOpenTranscripts() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let library = SessionLibrary(directory: directory)
        var saved = TranscriptSession()
        saved.entries = [TranscriptEntry(speaker: SpeakerKey(run: 1, source: .system, slot: 0), startedAt: .now,
                                         text: "Old.", lastUpdate: .now)]
        library.save(saved)
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.toggleStar(saved.id)
        #expect(store.library.sessions.first { $0.id == saved.id }?.isStarred == true)
        store.toggleStar(saved.id)
        #expect(store.library.sessions.first { $0.id == saved.id }?.isStarred == nil)

        store.open(saved.id)
        store.toggleStar(saved.id)
        #expect(store.session.isStarred == true)
        #expect(SessionLibrary(directory: directory).sessions.first?.isStarred == true)
    }
}
