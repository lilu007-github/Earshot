import Foundation
import Testing
@testable import Earshot

private struct FakeCalendar: MeetingCalendar {
    let list: [CalendarMeeting]
    func meetings(around date: Date) async -> [CalendarMeeting] { list }
}

struct CalendarMatcherTests {
    private let now = Date(timeIntervalSince1970: 100_000)
    private func meeting(_ title: String, from start: Double, to end: Double) -> CalendarMeeting {
        CalendarMeeting(title: title, start: now.addingTimeInterval(start * 60), end: now.addingTimeInterval(end * 60))
    }

    @Test func picksTheMeetingGoingOnNow() {
        let list = [meeting("Earlier", from: -120, to: -60), meeting("Standup", from: -5, to: 25), meeting("Later", from: 60, to: 90)]
        #expect(CalendarMatcher.meeting(at: now, in: list)?.title == "Standup")
    }

    @Test func allowsStartingAFewMinutesEarly() {
        #expect(CalendarMatcher.meeting(at: now, in: [meeting("Soon", from: 8, to: 38)])?.title == "Soon")
        #expect(CalendarMatcher.meeting(at: now, in: [meeting("Too far", from: 15, to: 45)]) == nil)
        #expect(CalendarMatcher.meeting(at: now, in: [meeting("Just ended", from: -30, to: 0)]) == nil)
    }

    @Test func prefersTheNewestOfOverlappingMeetingsAndSkipsLongBlocks() {
        let list = [meeting("Workshop", from: -90, to: 90), meeting("1:1", from: -2, to: 28), meeting("Offsite", from: -600, to: 600)]
        #expect(CalendarMatcher.meeting(at: now, in: list)?.title == "1:1")
        #expect(CalendarMatcher.meeting(at: now, in: [meeting("Offsite", from: -600, to: 600)]) == nil)
        #expect(CalendarMatcher.meeting(at: now, in: [meeting(" ", from: -5, to: 25)]) == nil)
    }
}

@MainActor
struct CalendarNamingTests {
    private func makeStore(_ meetings: [CalendarMeeting], enabled: Bool = true) -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer(), calendar: FakeCalendar(list: meetings))
        store.nameFromCalendar = enabled
        return store
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func namesTheTranscriptAndSuggestsAttendees() async {
        let now = Date.now
        let store = makeStore([CalendarMeeting(title: "Design review", start: now.addingTimeInterval(-60),
                                               end: now.addingTimeInterval(1800), attendees: ["Kim", "Ravi"])])
        defer { store.nameFromCalendar = false }
        store.nameAfterCalendarMeeting(at: now)
        await waitUntil { store.session.name != nil }
        #expect(store.session.title == "Design review")
        #expect(store.suggestedSpeakerNames == ["Kim", "Ravi"])

        store.handle(.committed([.init(speaker: 0, text: "Hi.", start: 0)]), from: .system)
        store.rename(store.session.entries[0].speaker, to: "Kim")
        #expect(store.suggestedSpeakerNames == ["Ravi"])
    }

    @Test func leavesTheNameAloneWhenOffOrAlreadyNamed() async {
        let now = Date.now
        let meetings = [CalendarMeeting(title: "Sync", start: now, end: now.addingTimeInterval(600))]
        let off = makeStore(meetings, enabled: false)
        off.nameAfterCalendarMeeting(at: now)
        let named = makeStore(meetings)
        defer { named.nameFromCalendar = false }
        named.renameSession(named.session.id, to: "Mine")
        named.nameAfterCalendarMeeting(at: now)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(off.session.name == nil)
        #expect(named.session.name == "Mine")
    }
}
