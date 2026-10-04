import Foundation

/// Splits the transcript list into sections like Finder and Notes do: starred first, then by age.
enum SidebarGroups {
    struct Group: Equatable {
        let title: String
        let sessionIDs: [UUID]
    }

    /// `sessions` are newest first; each group keeps that order.
    static func group(_ sessions: [TranscriptSession], now: Date = .now, calendar: Calendar = .current) -> [Group] {
        var titles: [String] = []
        var members: [String: [UUID]] = [:]
        func add(_ id: UUID, to title: String) {
            if members[title] == nil { titles.append(title) }
            members[title, default: []].append(id)
        }

        let starred = sessions.filter { $0.isStarred == true }
        for session in starred { add(session.id, to: String(localized: "Starred")) }

        let today = calendar.startOfDay(for: now)
        for session in sessions where session.isStarred != true {
            let date = session.startedAt ?? session.createdAt
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0
            let title = switch days {
            case ...0: String(localized: "Today")
            case 1: String(localized: "Yesterday")
            case 2..<7: String(localized: "Previous 7 Days")
            case 7..<30: String(localized: "Previous 30 Days")
            default: date.formatted(.dateTime.year().month(.wide))
            }
            add(session.id, to: title)
        }
        return titles.map { Group(title: $0, sessionIDs: members[$0] ?? []) }
    }
}
