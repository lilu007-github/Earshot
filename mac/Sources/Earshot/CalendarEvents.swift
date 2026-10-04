import EventKit
import Foundation

/// A meeting from the user's calendar.
struct CalendarMeeting: Equatable, Sendable {
    let title: String
    let start: Date
    let end: Date
    /// Other people invited, by name.
    var attendees: [String] = []
}

/// Reads meetings around a time.
protocol MeetingCalendar: Sendable {
    func meetings(around date: Date) async -> [CalendarMeeting]
}

enum CalendarMatcher {
    /// How early you may start transcribing before a meeting begins.
    static let earlyStart: TimeInterval = 10 * 60

    /// The meeting going on at `date`: it must have begun (or begin within 10 minutes) and not ended.
    /// When meetings overlap, the one that starts closest to `date` wins, since you usually start
    /// transcribing when the newest meeting begins. Very long events (holidays, focus blocks) are skipped.
    static func meeting(at date: Date, in meetings: [CalendarMeeting]) -> CalendarMeeting? {
        meetings
            .filter { $0.start.addingTimeInterval(-earlyStart) <= date && date < $0.end }
            .filter { $0.end.timeIntervalSince($0.start) <= 8 * 3600 }
            .filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }
            .min { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
    }
}

/// The calendars in the Calendar app, read with EventKit once the user allows it.
struct EventKitCalendar: MeetingCalendar {
    static var hasAccess: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// Asks for calendar access; returns whether it was given.
    static func requestAccess() async -> Bool {
        (try? await EKEventStore().requestFullAccessToEvents()) ?? false
    }

    func meetings(around date: Date) async -> [CalendarMeeting] {
        guard Self.hasAccess else { return [] }
        let store = EKEventStore()
        let predicate = store.predicateForEvents(withStart: date.addingTimeInterval(-8 * 3600),
                                                 end: date.addingTimeInterval(CalendarMatcher.earlyStart), calendars: nil)
        return store.events(matching: predicate)
            .filter { !$0.isAllDay }
            .map { event in
                let attendees = (event.attendees ?? [])
                    .filter { !$0.isCurrentUser }
                    .compactMap { $0.name?.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && !$0.contains("@") }
                return CalendarMeeting(title: event.title ?? "", start: event.startDate, end: event.endDate,
                                       attendees: attendees)
            }
    }
}
