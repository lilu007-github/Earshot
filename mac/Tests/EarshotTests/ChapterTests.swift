import AppKit
import Foundation
import Testing
@testable import Earshot

struct ChapterSplitterTests {
    private func session(minutes: Double, every seconds: Double = 30) -> TranscriptSession {
        var session = TranscriptSession()
        let start = Date(timeIntervalSince1970: 0)
        session.startedAt = start
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.speakers[key] = Speaker(number: 1)
        session.entries = stride(from: 0.0, to: minutes * 60, by: seconds).map { time in
            TranscriptEntry(speaker: key, startedAt: start.addingTimeInterval(time), text: "At \(Int(time)).",
                            lastUpdate: start.addingTimeInterval(time + 20))
        }
        return session
    }

    @Test func splitsLongTranscriptsIntoAboutEightStretches() {
        let sections = ChapterSplitter.sections(of: session(minutes: 40))
        #expect((7...9).contains(sections.count))
        #expect(sections.flatMap { $0 }.count == 80)   // every paragraph in exactly one stretch
        #expect(sections.first?.first?.text == "At 0.")
    }

    @Test func shortTranscriptsHaveNoChapters() {
        #expect(ChapterSplitter.sections(of: session(minutes: 8)).isEmpty)
    }

    @Test func stretchesAreAtLeastThreeMinutes() {
        let sections = ChapterSplitter.sections(of: session(minutes: 12))   // 12/8 = 1.5 min would be too short
        #expect(sections.count == 4)
    }

    @Test func tidiesModelTitles() {
        #expect(ChapterTitles.tidy("Title: \"Budget review.\"\n") == "Budget review")
        #expect(ChapterTitles.tidy("标题：预算讨论。") == "预算讨论")
        #expect(ChapterTitles.tidy("「会議の日程」") == "会議の日程")
        #expect(ChapterTitles.tidy("Q3: plans") == "Q3: plans")
    }
}

private struct NumberedTitler: ChapterTitling {
    func titles(for sections: [String], in language: TranscriptionLanguage) async throws -> [String] {
        sections.indices.map { "Part \($0 + 1)" }
    }
}

@MainActor
struct ChapterStoreTests {
    @Test func summariesOfLongTranscriptsGetChapters() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.showTranslation = false
        store.chapterTitler = NumberedTitler()
        for minute in 0..<30 {
            store.handle(.committed([.init(speaker: minute % 2, text: "Minute \(minute).", start: Double(minute) * 60)]), from: .system)
        }
        await store.summarize()
        let chapters = store.session.chapterList()
        #expect(chapters.count >= 4)
        #expect(chapters.first?.title == "Part 1")
        #expect(chapters.first?.id == store.session.entries.first?.id)
        #expect(TranscriptExporter.markdown(store.session, clean: false).contains("### Chapters"))
        let word = try? NSAttributedString(data: TranscriptExporter.wordDocument(store.session, clean: false),
                                           options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                                           documentAttributes: nil)
        #expect(word?.string.contains("Part 2") == true)
    }
}

/// Apple's on-device model titles two stretches in Chinese.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct OnDeviceChapterIntegrationTests {
    @Test(.timeLimit(.minutes(3)))
    func titlesStretchesBriefly() async throws {
        let titles = try await OnDeviceChapterTitler().titles(for: [
            "Kim: We need to cut the marketing budget by ten percent.\nRavi: Then let's drop the trade show.",
            "Kim: The new office opens in March.\nRavi: Who moves first? Kim: The design team.",
        ], in: .chinese)
        #expect(titles.count == 2)
        for title in titles {
            #expect(!title.isEmpty && title.count <= 20, "title: \(title)")
        }
        print("Chapter titles:", titles)
    }
}
