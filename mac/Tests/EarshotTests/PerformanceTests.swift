import Foundation
import Testing
@testable import Earshot

/// A three-hour recording: everyday operations must stay fast as transcripts grow.
@MainActor
struct LongTranscriptPerformanceTests {
    private static func bigSession() -> TranscriptSession {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var session = TranscriptSession()
        session.startedAt = start
        let speakers = (0..<4).map { SpeakerKey(run: 1, source: .system, slot: $0) }
        for (index, key) in speakers.enumerated() { session.speakers[key] = Speaker(number: index + 1) }
        session.entries = (0..<3_000).map { index in
            let time = start.addingTimeInterval(Double(index) * 3.6)
            var entry = TranscriptEntry(speaker: speakers[index % 4], startedAt: time,
                                        text: "えーと、来週の会議の時間を変更したいんです。水曜日の午後はどうでしょう。番号\(index)。",
                                        lastUpdate: time.addingTimeInterval(3), spokenLanguage: .japanese)
            entry.translation = "我想变更下周会议的时间。周三下午怎么样？编号\(index)。"
            entry.translationSource = entry.textToTranslate
            return entry
        }
        return session
    }

    /// The fastest of three runs: tests run in parallel, and a busy machine shouldn't fail a timing check.
    private func seconds(_ work: () -> Void) -> Double {
        (0..<3).map { _ in
            let start = Date.now
            work()
            return Date.now.timeIntervalSince(start)
        }.min() ?? 0
    }

    @Test func newFeaturesStayFastOnLongTranscripts() {
        let session = Self.bigSession()
        _ = session.entries.map(\.textToTranslate)   // warm the cleaning cache, as while recording
        // Run on every redraw while searching or when the stats popover opens.
        #expect(seconds { _ = TranscriptSearch.matchingEntryIDs(in: session, for: "水曜日") } < 0.1)
        _ = SpeakerStats.compute(for: session)   // the first time counts fillers in every paragraph
        #expect(seconds { _ = SpeakerStats.compute(for: session) } < 0.1)
        #expect(seconds { _ = TranscriptContext.recentLines(for: session, minutes: 5) } < 0.1)
        #expect(seconds { _ = SpeakerTimeline.segments(for: session) } < 0.1)
        #expect(seconds { _ = WordReplacements.apply([WordReplacement(find: "会議", replace: "ミーティング")], to: session.entries[0].text) } < 0.01)

        // A thousand transcripts in the sidebar, grouped on every redraw.
        let sessions = (0..<1_000).map { index -> TranscriptSession in
            var item = TranscriptSession()
            item.startedAt = Date.now.addingTimeInterval(-Double(index) * 3_600 * 7)
            item.isStarred = index % 50 == 0 ? true : nil
            return item
        }
        #expect(seconds { _ = SidebarGroups.group(sessions) } < 0.1)
    }

    @Test func everydayOperationsStayFast() throws {
        let session = Self.bigSession()
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)

        // The first pass cleans every paragraph once; after that cleaning is remembered, which is the
        // situation while recording (each new sentence checks every paragraph for translation).
        _ = session.entries.map(\.textToTranslate)
        let timings: [(String, Double, Double)] = [
            ("save", seconds { library.save(session) }, 0.5),
            ("load", seconds { _ = SessionLibrary(directory: directory) }, 0.5),
            ("search", seconds { _ = TranscriptSearch.search(session, for: "水曜日") }, 0.3),
            ("plain text", seconds { _ = session.plainText(clean: true, withTranslation: true) }, 0.1),
            ("talk shares", seconds { _ = session.talkShares() }, 0.05),
            ("caption", seconds { _ = Caption.make(session: session, previews: [:], clean: true, translate: true, language: .japanese) }, 0.05),
            ("needs translation", seconds { _ = session.entries.filter { $0.needsTranslation() } }, 0.05),
            ("summary input", seconds { _ = SummaryInput.lines(for: session) }, 0.1),
            ("export markdown", seconds { _ = TranscriptExporter.markdown(session, clean: true) }, 0.1),
        ]
        for (name, elapsed, limit) in timings {
            #expect(elapsed < limit, "\(name) took \(String(format: "%.3f", elapsed)) s (limit \(limit) s)")
        }
        print(timings.map { "\($0.0): \(String(format: "%.3f", $0.1))s" }.joined(separator: ", "))
    }
}
