import Foundation
import SwiftUI
import Testing
@testable import Earshot

struct TranscriptSearchTests {
    private let key = SpeakerKey(run: 1, source: .system, slot: 0)

    private func session(_ texts: [String], translations: [String?] = []) -> TranscriptSession {
        var session = TranscriptSession()
        session.startedAt = Date(timeIntervalSince1970: 1_790_000_000)
        session.speakers[key] = Speaker(number: 1, name: "Tanaka")
        session.entries = texts.map {
            TranscriptEntry(speaker: key, startedAt: .now, text: $0, lastUpdate: .now, spokenLanguage: .japanese)
        }
        for (index, translation) in translations.enumerated() {
            if let translation { session.applyTranslation(translation, of: session.entries[index].textToTranslate,
                                                          to: session.entries[index].id) }
        }
        return session
    }

    @Test func findsEveryOccurrenceIgnoringCaseAndWidth() {
        let text = "Zoom meeting, then ZOOM again, then ｚｏｏｍ."
        #expect(TranscriptSearch.ranges(of: "zoom", in: text).count == 3)
        #expect(TranscriptSearch.ranges(of: "  ", in: text).isEmpty)
        #expect(TranscriptSearch.ranges(of: "café", in: "Cafe and CAFÉ").count == 2)
    }

    @Test func countsMatchesInTextAndTranslationsAndPointsAtTheFirstParagraph() throws {
        let session = session(["今日は晴れ。", "会議は水曜日です。会議室で。"], translations: [nil, "会议在周三。在会议室。"])
        let japanese = try #require(TranscriptSearch.search(session, for: "会議"))
        #expect(japanese.matchCount == 2)
        #expect(japanese.firstEntryID == session.entries[1].id)

        let chinese = try #require(TranscriptSearch.search(session, for: "周三"))
        #expect(chinese.matchCount == 1)
        #expect(chinese.snippet.contains("周三"))
    }

    @Test func searchesTheSummary() throws {
        var session = session(["はい。"])
        session.summary = TranscriptSummary(overview: "讨论预算。", keyPoints: ["预算增加"], vocabulary: [],
                                            createdAt: .now, entryCount: 1)
        let result = try #require(TranscriptSearch.search(session, for: "预算"))
        #expect(result.matchCount == 2)
        #expect(result.firstEntryID == nil)
    }

    @Test func aSpeakerNameFindsTheSessionWithoutCountingMatches() throws {
        let result = try #require(TranscriptSearch.search(session(["はい。"]), for: "tanaka"))
        #expect(result.matchCount == 0)
        #expect(result.snippet == "Tanaka")
    }

    @Test func noMatchOrAnEmptyQueryFindsNothing() {
        #expect(TranscriptSearch.search(session(["はい。"]), for: "会議") == nil)
        #expect(TranscriptSearch.search(session(["はい。"]), for: "  ") == nil)
    }

    @Test func excerptsCutLongTextAroundTheMatch() {
        let text = String(repeating: "a", count: 50) + "TARGET" + String(repeating: "b", count: 50)
        let range = try! #require(text.range(of: "TARGET"))
        let excerpt = TranscriptSearch.excerpt(of: text, around: range, radius: 5)
        #expect(excerpt == "…aaaaaTARGETbbbbb…")
        #expect(TranscriptSearch.excerpt(of: "short TARGET", around: "short TARGET".range(of: "TARGET")!, radius: 20) == "short TARGET")
    }

    @Test func highlightsEachMatch() {
        let attributed = TranscriptSearch.highlighted("会議と会議", query: "会議")
        let highlighted = attributed.runs.filter { $0.backgroundColor != nil }.map { String(attributed[$0.range].characters) }
        #expect(highlighted == ["会議", "会議"])
        #expect(TranscriptSearch.highlighted("abc", query: "").runs.allSatisfy { $0.backgroundColor == nil })
    }
}

struct SearchNavigationTests {
    @Test func listsMatchingParagraphsInOrder() {
        var session = TranscriptSession()
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.speakers[key] = Speaker(number: 1)
        let texts = ["The budget is tight.", "Hello.", "No more budget talk.", "OK."]
        session.entries = texts.enumerated().map { index, text in
            TranscriptEntry(speaker: key, startedAt: Date(timeIntervalSince1970: Double(index)), text: text,
                            lastUpdate: Date(timeIntervalSince1970: Double(index)))
        }
        session.entries[3].translation = "预算没问题"
        #expect(TranscriptSearch.matchingEntryIDs(in: session, for: "BUDGET") == [session.entries[0].id, session.entries[2].id])
        #expect(TranscriptSearch.matchingEntryIDs(in: session, for: "预算") == [session.entries[3].id])
        #expect(TranscriptSearch.matchingEntryIDs(in: session, for: "  ").isEmpty)
    }
}

struct ShareTests {
    @Test func writesMarkdownNamedAfterTheTranscript() throws {
        var session = TranscriptSession()
        session.name = "Q3 plan: v2/final"
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.speakers[key] = Speaker(number: 1)
        session.entries = [TranscriptEntry(speaker: key, startedAt: .now, text: "Ship it.", lastUpdate: .now)]
        let url = try TranscriptExporter.temporaryMarkdownFile(for: session, clean: false)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(url.lastPathComponent == "Q3 plan. v2-final.md")
        #expect(try String(contentsOf: url, encoding: .utf8) == TranscriptExporter.markdown(session, clean: false))
    }
}
