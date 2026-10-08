import AppKit
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A transcript to share as a Markdown file; the file is written only when the user picks a destination.
struct SharedTranscript: Transferable {
    let session: TranscriptSession
    let clean: Bool
    var target: TranscriptionLanguage = .chinese

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { shared in
            SentTransferredFile(try TranscriptExporter.temporaryMarkdownFile(for: shared.session, clean: shared.clean, target: shared.target))
        }
    }
}

/// Turns a transcript into files: Markdown notes and SRT subtitles.
enum TranscriptExporter {
    enum SubtitleText: String, CaseIterable, Identifiable {
        case original
        case chinese
        case bilingual

        var id: Self { self }

        var title: String {
            switch self {
            case .original: String(localized: "Original")
            case .chinese: String(localized: "Chinese")
            case .bilingual: String(localized: "Original + Chinese")
            }
        }
    }

    /// A paragraph's last piece may end this long after it started; used when nothing follows it.
    static let trailingSeconds: TimeInterval = 3

    // MARK: - Markdown

    static func markdown(_ session: TranscriptSession, clean: Bool, target: TranscriptionLanguage = .chinese) -> String {
        var lines = ["# \(session.title)", ""]
        var facts: [String] = []
        if let start = session.startedAt {
            facts.append(start.formatted(date: .long, time: .shortened))
        }
        if session.duration > 0 {
            facts.append(formatDuration(session.duration))
        }
        let languages = Set(session.entries.map(\.language)).map(\.displayName).sorted()
        if !languages.isEmpty { facts.append(languages.joined(separator: ", ")) }
        if !facts.isEmpty { lines += [facts.joined(separator: " · "), ""] }
        if let link = session.sourceLink { lines += ["<\(link.absoluteString)>", ""] }

        if let summary = session.summary {
            lines += ["## " + String(localized: "Summary"), "", summary.overview, ""]
            lines += summary.keyPoints.map { "- \($0)" }
            if !summary.keyPoints.isEmpty { lines.append("") }
            let chapters = session.chapterList()
            if !chapters.isEmpty {
                lines += ["### " + String(localized: "Chapters"), ""]
                lines += chapters.map { "- \($0.time) \($0.title)" }
                lines.append("")
            }
            if let actions = summary.actionItems, !actions.isEmpty {
                lines += ["### " + String(localized: "Action Items"), ""]
                lines += actions.map { "- [ ] \($0)" }
                lines.append("")
            }
            if !summary.vocabulary.isEmpty {
                lines += ["| \(String(localized: "Term")) | \(String(localized: "Meaning")) |", "| --- | --- |"]
                lines += summary.vocabulary.map { "| \($0.term) | \($0.meaning) |" }
                lines.append("")
            }
        }

        if let notes = session.trimmedNotes {
            lines += ["## " + String(localized: "My Notes"), "", notes, ""]
        }

        lines += ["## " + String(localized: "Transcript"), ""]
        for entry in session.entries {
            let text = entry.displayText(clean: clean)
            guard !text.isEmpty else { continue }
            let time = formatDuration(entry.startedAt.timeIntervalSince(session.startedAt ?? entry.startedAt))
            let star = entry.isHighlighted == true ? "⭐ " : ""
            lines.append("\(star)**\(session.speaker(for: entry.speaker).displayName)** · \(time)")
            lines.append("")
            lines.append(text)
            if let translation = entry.translation(in: target), !translation.isEmpty {
                lines.append("")
                lines.append("> \(translation)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Word

    /// The same notes as `markdown`, formatted as a Word document (.docx) that Pages and Google Docs also open.
    static func wordDocument(_ session: TranscriptSession, clean: Bool, target: TranscriptionLanguage = .chinese) throws -> Data {
        let document = formattedNotes(session, clean: clean, target: target)
        return try document.data(from: NSRange(location: 0, length: document.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
    }

    /// The same notes as a PDF on A4 pages.
    @MainActor
    static func pdf(_ session: TranscriptSession, clean: Bool, target: TranscriptionLanguage = .chinese) -> Data {
        let page = CGSize(width: 595, height: 842)
        let margin: CGFloat = 50
        let storage = NSTextStorage(attributedString: formattedNotes(session, clean: clean, target: target))
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: page)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        var pageIndex = 0
        while true {
            let container = NSTextContainer(size: CGSize(width: page.width - 2 * margin, height: page.height - 2 * margin))
            layout.addTextContainer(container)
            let glyphs = layout.glyphRange(for: container)
            if glyphs.length == 0 && pageIndex > 0 { break }
            context.beginPDFPage(nil)
            // AppKit draws top-down; flip the PDF page to match.
            context.translateBy(x: 0, y: page.height)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            layout.drawBackground(forGlyphRange: glyphs, at: CGPoint(x: margin, y: margin))
            layout.drawGlyphs(forGlyphRange: glyphs, at: CGPoint(x: margin, y: margin))
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
            pageIndex += 1
            if NSMaxRange(glyphs) >= layout.numberOfGlyphs { break }
        }
        context.closePDF()
        return data as Data
    }

    /// Title, summary, notes, and transcript as styled text, shared by the Word and PDF exports.
    static func formattedNotes(_ session: TranscriptSession, clean: Bool, target: TranscriptionLanguage = .chinese) -> NSAttributedString {
        let document = NSMutableAttributedString()
        func add(_ text: String, size: CGFloat = 13, bold: Bool = false, italic: Bool = false,
                 color: NSColor = .black, spacingAfter: CGFloat = 6) {
            var font = NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = spacingAfter
            document.append(NSAttributedString(string: text + "\n", attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
            ]))
        }
        let grey = NSColor(white: 0.4, alpha: 1)

        add(session.title, size: 22, bold: true)
        var facts: [String] = []
        if let start = session.startedAt { facts.append(start.formatted(date: .long, time: .shortened)) }
        if session.duration > 0 { facts.append(formatDuration(session.duration)) }
        if !facts.isEmpty { add(facts.joined(separator: " · "), color: grey, spacingAfter: 14) }

        if let summary = session.summary {
            add(String(localized: "Summary"), size: 16, bold: true)
            add(summary.overview)
            for point in summary.keyPoints { add("•  " + point, spacingAfter: 3) }
            let chapters = session.chapterList()
            if !chapters.isEmpty {
                add(String(localized: "Chapters"), size: 14, bold: true)
                for chapter in chapters { add("\(chapter.time)   \(chapter.title)", spacingAfter: 3) }
            }
            if let actions = summary.actionItems, !actions.isEmpty {
                add(String(localized: "Action Items"), size: 14, bold: true)
                for action in actions { add("☐  " + action, spacingAfter: 3) }
            }
            if !summary.vocabulary.isEmpty {
                add(String(localized: "Vocabulary"), size: 14, bold: true)
                for term in summary.vocabulary { add("\(term.term) — \(term.meaning)", spacingAfter: 3) }
            }
            add("", spacingAfter: 8)
        }
        if let notes = session.trimmedNotes {
            add(String(localized: "My Notes"), size: 16, bold: true)
            add(notes, spacingAfter: 14)
        }

        add(String(localized: "Transcript"), size: 16, bold: true)
        for entry in session.entries {
            let text = entry.displayText(clean: clean)
            guard !text.isEmpty else { continue }
            let time = formatDuration(entry.startedAt.timeIntervalSince(session.startedAt ?? entry.startedAt))
            let star = entry.isHighlighted == true ? "⭐ " : ""
            add("\(star)\(session.speaker(for: entry.speaker).displayName) · \(time)", size: 11, bold: true, color: grey,
                spacingAfter: 2)
            let translation = entry.translation(in: target)
            add(text, spacingAfter: translation?.isEmpty == false ? 2 : 10)
            if let translation, !translation.isEmpty {
                add(translation, italic: true, color: grey, spacingAfter: 10)
            }
        }
        return document
    }

    // MARK: - SRT

    struct Cue: Equatable {
        let start: TimeInterval
        let end: TimeInterval
        let text: String
    }

    static func srt(_ session: TranscriptSession, text: SubtitleText, clean: Bool, target: TranscriptionLanguage = .chinese) -> String {
        cues(session, text: text, clean: clean, target: target).enumerated().map { index, cue in
            "\(index + 1)\n\(srtTime(cue.start)) --> \(srtTime(cue.end))\n\(cue.text)\n"
        }
        .joined(separator: "\n")
    }

    /// Subtitle cues, times in seconds from the start of the recording. Each paragraph runs until the next
    /// one starts and is split into sentences, each given a share of that time by its length.
    static func cues(_ session: TranscriptSession, text kind: SubtitleText, clean: Bool, target: TranscriptionLanguage = .chinese) -> [Cue] {
        let origin = session.startedAt ?? session.entries.first?.startedAt ?? .now
        let entries = session.entries.filter { !$0.displayText(clean: clean).isEmpty }
        var cues: [Cue] = []
        for (index, entry) in entries.enumerated() {
            let start = entry.startedAt.timeIntervalSince(origin)
            let naturalEnd = entry.lastUpdate.timeIntervalSince(origin) + trailingSeconds
            let nextStart = index + 1 < entries.count ? entries[index + 1].startedAt.timeIntervalSince(origin) : .infinity
            let end = max(start + 1, min(naturalEnd, nextStart))

            let original = sentences(entry.displayText(clean: clean), language: entry.language)
            let chinese = sentences(entry.translation(in: target) ?? "", language: target)
            let lines: [String]
            switch kind {
            case .original:
                lines = original
            case .chinese:
                lines = chinese.isEmpty ? original : chinese
            case .bilingual:
                if chinese.isEmpty {
                    lines = original
                } else if chinese.count == original.count {
                    lines = zip(original, chinese).map { "\($0)\n\($1)" }
                } else {
                    // Sentences do not line up one to one; keep the paragraph together.
                    let join = entry.language.usesWordSpacing ? " " : ""
                    lines = [original.joined(separator: join) + "\n" + chinese.joined()]
                }
            }
            cues += spread(lines, from: start, to: end)
        }
        return cues
    }

    /// Splits text after sentence-ending punctuation. `language` nil means Chinese.
    static func sentences(_ text: String, language: TranscriptionLanguage?) -> [String] {
        let endings: Set<Character> = language?.sentenceEndings ?? ["。", "？", "！", "?", "!"]
        var sentences: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if endings.contains(character) {
                sentences.append(current)
                current = ""
            }
        }
        sentences.append(current)
        return sentences.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Gives each line a share of [start, end] proportional to its length.
    private static func spread(_ lines: [String], from start: TimeInterval, to end: TimeInterval) -> [Cue] {
        let total = Double(lines.reduce(0) { $0 + $1.count })
        guard total > 0 else { return [] }
        var time = start
        return lines.map { line in
            let length = (end - start) * Double(line.count) / total
            defer { time += length }
            return Cue(start: time, end: time + length, text: line)
        }
    }

    /// WebVTT: like SRT, with a header and a dot before the milliseconds.
    static func vtt(_ session: TranscriptSession, text: SubtitleText, clean: Bool, target: TranscriptionLanguage = .chinese) -> String {
        let cues = cues(session, text: text, clean: clean, target: target).map { cue in
            "\(vttTime(cue.start)) --> \(vttTime(cue.end))\n\(cue.text)\n"
        }
        return (["WEBVTT\n"] + cues).joined(separator: "\n")
    }

    /// "HH:MM:SS.mmm"
    static func vttTime(_ seconds: TimeInterval) -> String {
        srtTime(seconds).replacingOccurrences(of: ",", with: ".")
    }

    /// Plain text: "[m:ss] Speaker: text", with the translation on the next line.
    static func plainText(_ session: TranscriptSession, clean: Bool, target: TranscriptionLanguage) -> String {
        session.entries.compactMap { entry -> String? in
            let text = entry.displayText(clean: clean)
            guard !text.isEmpty else { return nil }
            let time = formatDuration(entry.startedAt.timeIntervalSince(session.startedAt ?? entry.startedAt))
            var block = "[\(time)] \(session.speaker(for: entry.speaker).displayName): \(text)"
            if let translation = entry.translation(in: target), !translation.isEmpty { block += "\n\(translation)" }
            return block
        }
        .joined(separator: "\n\n")
    }

    /// "HH:MM:SS,mmm"
    static func srtTime(_ seconds: TimeInterval) -> String {
        let milliseconds = Int((max(0, seconds) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", milliseconds / 3_600_000, milliseconds / 60_000 % 60,
                      milliseconds / 1000 % 60, milliseconds % 1000)
    }

    /// A file name such as "Earshot 2026-10-01 14.30".
    /// Writes the Markdown notes to a temporary file named after the transcript, for sharing.
    static func temporaryMarkdownFile(for session: TranscriptSession, clean: Bool, target: TranscriptionLanguage = .chinese) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "Earshot Share \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safeTitle = session.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        let url = directory.appending(path: safeTitle + ".md")
        try markdown(session, clean: clean, target: target).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Writes every transcript as Markdown into `folder`, one file each, named by date and title
    /// (numbered when two would share a name). Returns how many were written.
    @discardableResult
    static func exportAll(_ sessions: [TranscriptSession], to folder: URL, clean: Bool, target: TranscriptionLanguage = .chinese) throws -> Int {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var used = Set<String>()
        for session in sessions {
            let title = session.name.map { " " + $0.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".") } ?? ""
            let base = fileName(for: session) + title
            var name = base
            var number = 2
            while used.contains(name.lowercased()) {
                name = "\(base) \(number)"
                number += 1
            }
            used.insert(name.lowercased())
            try markdown(session, clean: clean, target: target).write(to: folder.appending(path: name + ".md"), atomically: true, encoding: .utf8)
        }
        return sessions.count
    }

    static func fileName(for session: TranscriptSession) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return "Earshot " + formatter.string(from: session.startedAt ?? session.createdAt)
    }
}
