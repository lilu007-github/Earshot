import Foundation
import Testing
@testable import Earshot

struct VocabularyNotebookTests {
    private func session(_ title: String, daysAgo: Double, terms: [(String, String)], text: String) -> TranscriptSession {
        var session = TranscriptSession()
        session.name = title
        session.startedAt = Date(timeIntervalSince1970: 1_000_000 - daysAgo * 86_400)
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.entries = [TranscriptEntry(speaker: key, startedAt: .now, text: text, lastUpdate: .now)]
        session.summary = TranscriptSummary(overview: "", keyPoints: [], vocabulary: terms.map { .init(term: $0.0, meaning: $0.1) },
                                            createdAt: .now, entryCount: 1)
        return session
    }

    @Test func collectsNewestFirstWithoutDuplicates() {
        let old = session("Old", daysAgo: 3, terms: [("会議", "会议（旧）"), ("予定", "安排")], text: "明日の予定です。")
        let new = session("New", daysAgo: 1, terms: [("会議", "会议")], text: "会議は三時からです。")
        let items = VocabularyNotebook.collect([old, new])
        #expect(items.map(\.term) == ["会議", "予定"])
        #expect(items[0].meaning == "会议")
        #expect(items[0].example == "会議は三時からです。")
        #expect(items[0].sessionTitle == "New")
        #expect(items[1].example == "明日の予定です。")
    }

    @Test func filtersByTermMeaningOrExample() {
        let items = VocabularyNotebook.collect([session("A", daysAgo: 1, terms: [("deadline", "截止日期"), ("budget", "预算")],
                                                        text: "The budget is tight before the deadline.")])
        #expect(VocabularyNotebook.filter(items, by: "截止").map(\.term) == ["deadline"])
        #expect(VocabularyNotebook.filter(items, by: "tight").count == 2)
        #expect(VocabularyNotebook.filter(items, by: " ").count == 2)
    }

    @Test func csvQuotesFieldsThatNeedIt() {
        let items = VocabularyNotebook.collect([session("Q3, final", daysAgo: 1, terms: [("say \"hi\"", "打招呼")],
                                                        text: "Say \"hi\" to them.")])
        let lines = VocabularyNotebook.csv(items).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[1] == #""say ""hi""",打招呼,"Say ""hi"" to them.","Q3, final""#)
    }
}
