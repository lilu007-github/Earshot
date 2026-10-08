import Foundation
import Testing
@testable import Earshot

struct ExportTests {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)
    private let host = SpeakerKey(run: 1, source: .system, slot: 0)
    private let guest = SpeakerKey(run: 1, source: .system, slot: 1)

    private func session() -> TranscriptSession {
        var session = TranscriptSession()
        session.startedAt = start
        session.speakers = [host: Speaker(number: 1, name: "Host"), guest: Speaker(number: 2)]
        session.entries = [
            TranscriptEntry(speaker: host, startedAt: start.addingTimeInterval(1), text: "えーと、もしもし。会議の件です。",
                            lastUpdate: start.addingTimeInterval(3), spokenLanguage: .japanese),
            TranscriptEntry(speaker: guest, startedAt: start.addingTimeInterval(5), text: "はい。",
                            lastUpdate: start.addingTimeInterval(5), spokenLanguage: .japanese),
        ]
        session.applyTranslation("喂。是关于会议的事。", of: "もしもし。会議の件です。", to: session.entries[0].id)
        return session
    }

    // MARK: - Markdown

    @Test func markdownHasSpeakersTimesTextAndTranslations() {
        let markdown = TranscriptExporter.markdown(session(), clean: true)
        #expect(markdown.hasPrefix("# "))
        #expect(markdown.contains("**Host** · 0:01\n\nもしもし。会議の件です。\n\n> 喂。是关于会议的事。"))
        #expect(markdown.contains("**Speaker 2** · 0:05\n\nはい。"))
        #expect(!markdown.contains("えーと"))   // clean mode
        #expect(!markdown.contains("## Summary"))
    }

    /// Exports show translations in the chosen target only, like the window: after switching the target from
    /// Chinese to English, a paragraph still carrying its Chinese translation is exported without it until it
    /// is retranslated (the notes-folder copy used to mix the two).
    @Test func exportsOnlyTranslationsInTheTarget() {
        let session = session()
        #expect(TranscriptExporter.markdown(session, clean: true, target: .chinese).contains("> 喂。是关于会议的事。"))
        #expect(!TranscriptExporter.markdown(session, clean: true, target: .english).contains("喂。"))
        #expect(TranscriptExporter.formattedNotes(session, clean: true, target: .chinese).string.contains("喂。"))
        #expect(!TranscriptExporter.formattedNotes(session, clean: true, target: .english).string.contains("喂。"))
        let cues = TranscriptExporter.cues(session, text: .chinese, clean: true, target: .english)
        #expect(cues.map(\.text).joined() == "もしもし。会議の件です。はい。")   // no English translation yet: the original
    }

    @Test func markdownIncludesTheSummary() {
        var session = session()
        session.summary = TranscriptSummary(overview: "讨论会议。", keyPoints: ["改时间"], actionItems: ["发邮件"],
                                            vocabulary: [.init(term: "会議", meaning: "会议")], createdAt: start, entryCount: 2)
        let markdown = TranscriptExporter.markdown(session, clean: false)
        #expect(markdown.contains("## Summary\n\n讨论会议。\n\n- 改时间\n\n### Action Items\n\n- [ ] 发邮件\n\n| Term | Meaning |\n| --- | --- |\n| 会議 | 会议 |"))
        #expect(markdown.contains("えーと、もしもし"))   // verbatim when not clean
    }

    // MARK: - SRT

    @Test func formatsSRTTimes() {
        #expect(TranscriptExporter.srtTime(0) == "00:00:00,000")
        #expect(TranscriptExporter.srtTime(3_723.456) == "01:02:03,456")
        #expect(TranscriptExporter.srtTime(-1) == "00:00:00,000")
    }

    @Test func splitsSentences() {
        #expect(TranscriptExporter.sentences("Hi there. How are you? Fine", language: .english) == ["Hi there.", "How are you?", "Fine"])
        #expect(TranscriptExporter.sentences("もしもし。会議です。", language: .japanese) == ["もしもし。", "会議です。"])
        #expect(TranscriptExporter.sentences("喂。是的！", language: nil) == ["喂。", "是的！"])
    }

    @Test func originalCuesSplitParagraphsBySentenceAndStopAtTheNextParagraph() {
        let cues = TranscriptExporter.cues(session(), text: .original, clean: true)
        #expect(cues.map(\.text) == ["もしもし。", "会議の件です。", "はい。"])
        // The first paragraph runs from 1 s until 3 s + trailing 3 s, capped by the next paragraph at 5 s,
        // and is shared by sentence length (5 and 7 characters).
        #expect(cues[0].start == 1)
        #expect(abs(cues[0].end - (1 + 4.0 * 5 / 12)) < 1e-9)
        #expect(cues[1].end == 5)
        #expect(cues[2].start == 5 && cues[2].end == 8)
    }

    @Test func bilingualCuesPairSentencesWhenTheyLineUp() {
        let cues = TranscriptExporter.cues(session(), text: .bilingual, clean: true)
        #expect(cues.map(\.text) == ["もしもし。\n喂。", "会議の件です。\n是关于会议的事。", "はい。"])
    }

    @Test func bilingualKeepsAParagraphTogetherWhenSentencesDoNotLineUp() {
        var session = session()
        session.applyTranslation("喂，是关于会议的事。", of: "もしもし。会議の件です。", to: session.entries[0].id)
        let cues = TranscriptExporter.cues(session, text: .bilingual, clean: true)
        #expect(cues.first?.text == "もしもし。会議の件です。\n喂，是关于会议的事。")
    }

    @Test func chineseCuesFallBackToTheOriginalWithoutATranslation() {
        let cues = TranscriptExporter.cues(session(), text: .chinese, clean: true)
        #expect(cues.map(\.text) == ["喂。", "是关于会议的事。", "はい。"])
    }

    @Test func srtFileIsNumberedBlocks() {
        let srt = TranscriptExporter.srt(session(), text: .original, clean: true)
        #expect(srt.hasPrefix("1\n00:00:01,000 --> 00:00:02,667\nもしもし。\n\n2\n"))
        #expect(srt.components(separatedBy: " --> ").count == 4)
    }

    @Test func webVTTHasAHeaderAndDottedTimes() {
        let vtt = TranscriptExporter.vtt(session(), text: .original, clean: true)
        #expect(vtt.hasPrefix("WEBVTT\n\n00:00:01.000 --> 00:00:02.667\nもしもし。\n"))
        #expect(!vtt.contains(","))   // no SRT-style commas in times (the text has none either)
        #expect(TranscriptExporter.vttTime(3_723.456) == "01:02:03.456")
    }

    @Test func plainTextHasTimesSpeakersAndTranslations() {
        let text = TranscriptExporter.plainText(session(), clean: true, target: .chinese)
        #expect(text == "[0:01] Host: もしもし。会議の件です。\n喂。是关于会议的事。\n\n[0:05] Speaker 2: はい。")
        #expect(!TranscriptExporter.plainText(session(), clean: true, target: .english).contains("喂"))
    }

    @Test func fileNameUsesTheRecordingTime() {
        #expect(TranscriptExporter.fileName(for: session()).hasPrefix("Earshot 20"))
    }
}

struct WordExportTests {
    @Test func writesADocxThatReadsBack() throws {
        var session = TranscriptSession()
        session.name = "Weekly sync"
        session.startedAt = Date(timeIntervalSince1970: 0)
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.speakers[key] = Speaker(number: 1, name: "Kim")
        var entry = TranscriptEntry(speaker: key, startedAt: Date(timeIntervalSince1970: 65), text: "Ship on Friday.",
                                    lastUpdate: Date(timeIntervalSince1970: 65))
        entry.translation = "周五发布。"
        session.entries = [entry]
        session.notes = "Remember the demo"
        session.summary = TranscriptSummary(overview: "A short sync.", keyPoints: ["Ship Friday"], actionItems: ["Kim ships"],
                                            vocabulary: [], createdAt: .now, entryCount: 1)

        let data = try TranscriptExporter.wordDocument(session, clean: false)
        #expect(data.prefix(2) == Data("PK".utf8))   // a .docx is a zip archive
        let text = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                                          documentAttributes: nil).string
        for expected in ["Weekly sync", "A short sync.", "Ship Friday", "Kim ships", "Remember the demo",
                         "Kim · 1:05", "Ship on Friday.", "周五发布。"] {
            #expect(text.contains(expected), "missing \(expected)")
        }
    }
}

@MainActor
struct PDFExportTests {
    @Test func writesPagedPDFWithTheText() throws {
        var session = TranscriptSession()
        session.name = "Long lecture"
        session.startedAt = Date(timeIntervalSince1970: 0)
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.speakers[key] = Speaker(number: 1, name: "Professor")
        session.entries = (0..<120).map { index in
            TranscriptEntry(speaker: key, startedAt: Date(timeIntervalSince1970: Double(index * 30)),
                            text: "Paragraph \(index) about thermodynamics and entropy.", lastUpdate: Date(timeIntervalSince1970: Double(index * 30)))
        }
        let data = TranscriptExporter.pdf(session, clean: false)
        let document = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        #expect(document.numberOfPages > 3)
        if let folder = ProcessInfo.processInfo.environment["EARSHOT_SNAPSHOTS"] {
            try data.write(to: URL(fileURLWithPath: folder).appending(path: "export.pdf"))
        }
        let text = try #require(PDFText.string(from: data))
        #expect(text.contains("Long lecture") && text.contains("Paragraph 119"))
    }
}

import PDFKit

enum PDFText {
    static func string(from data: Data) -> String? { PDFDocument(data: data)?.string }
}

struct ExportAllTests {
    @Test func writesOneMarkdownFilePerTranscriptWithUniqueNames() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        func session(_ name: String?) -> TranscriptSession {
            var session = TranscriptSession()
            session.startedAt = start
            session.name = name
            return session
        }
        let count = try TranscriptExporter.exportAll([session("Q3: plan/final"), session(nil), session(nil)], to: folder, clean: false)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path()).sorted()
        #expect(count == 3)
        #expect(names.count == 3)
        #expect(names.contains { $0.hasSuffix(" Q3. plan-final.md") })
        #expect(names.contains { $0.hasSuffix(" 2.md") })
    }
}
