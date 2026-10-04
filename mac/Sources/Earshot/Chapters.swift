import Foundation
import FoundationModels

/// A titled stretch of a long transcript, starting at a paragraph.
struct Chapter: Codable, Equatable {
    let entryID: TranscriptEntry.ID
    let title: String
}

enum ChapterSplitter {
    /// Transcripts shorter than this get no chapters.
    static let minimumDuration: TimeInterval = 10 * 60

    /// Splits a long transcript into stretches of roughly equal time (at least three minutes, at most
    /// about eight stretches), each starting at a paragraph. Returns the paragraphs of each stretch.
    static func sections(of session: TranscriptSession) -> [[TranscriptEntry]] {
        let entries = session.entries.filter { !$0.text.isEmpty }
        guard let first = entries.first, let last = entries.last else { return [] }
        let duration = last.lastUpdate.timeIntervalSince(first.startedAt)
        guard duration >= minimumDuration else { return [] }
        let length = max(3 * 60, duration / 8)
        var sections: [[TranscriptEntry]] = []
        var current: [TranscriptEntry] = []
        var sectionStart = first.startedAt
        for entry in entries {
            if !current.isEmpty, entry.startedAt.timeIntervalSince(sectionStart) >= length {
                sections.append(current)
                current = []
                sectionStart = entry.startedAt
            }
            current.append(entry)
        }
        if !current.isEmpty {
            // A short tail joins the stretch before it rather than becoming a tiny chapter.
            if let lastSection = sections.last, let tailEnd = current.last?.lastUpdate,
               tailEnd.timeIntervalSince(sectionStart) < length / 3 {
                sections[sections.count - 1] = lastSection + current
            } else {
                sections.append(current)
            }
        }
        return sections.count >= 2 ? sections : []
    }

    /// The text a title is made from: speaker lines with translations, cut to `budget` characters.
    static func text(of section: [TranscriptEntry], in session: TranscriptSession, budget: Int = 1_800) -> String {
        var lines: [String] = []
        var used = 0
        for entry in section {
            var line = "\(session.speaker(for: entry.speaker).displayName): \(entry.displayText(clean: true))"
            if let translation = entry.translation, !translation.isEmpty { line += "（\(translation)）" }
            guard used + line.count <= budget else { break }
            lines.append(line)
            used += line.count + 1
        }
        return lines.joined(separator: "\n")
    }
}

/// Gives each stretch of a conversation a short title.
protocol ChapterTitling: Sendable {
    func titles(for sections: [String], in language: TranscriptionLanguage) async throws -> [String]
}

/// Titles from Apple's on-device model, one stretch at a time (its context is small).
struct OnDeviceChapterTitler: ChapterTitling {
    static func instructions(in language: TranscriptionLanguage) -> String {
        switch language {
        case .chinese, .korean, .cantonese: "用一个不超过十二个字的简体中文短语概括这段对话的主题。只输出这个短语，不要标点。"
        case .english: "Give the topic of this part of a conversation as a short English title of at most six words. Output only the title."
        case .japanese: "この会話の部分の話題を、十二文字以内の日本語の短いタイトルで表してください。タイトルだけを出力してください。"
        }
    }

    func titles(for sections: [String], in language: TranscriptionLanguage) async throws -> [String] {
        switch SystemLanguageModel.default.availability {
        case .available: break
        case .unavailable(let reason): throw SummarizerError.modelUnavailable(String(describing: reason))
        }
        var titles: [String] = []
        for section in sections {
            let session = LanguageModelSession(instructions: Self.instructions(in: language))
            let response = try await session.respond(to: section, options: GenerationOptions(temperature: 0.2))
            titles.append(ChapterTitles.tidy(response.content))
        }
        return titles
    }
}

/// Titles from Claude, all stretches in one request.
struct ClaudeChapterTitler: ChapterTitling {
    let client: any TextCompleting

    func titles(for sections: [String], in language: TranscriptionLanguage) async throws -> [String] {
        let system = """
            You title the parts of a conversation transcript like chapters of a video. For each numbered part, \
            give its topic as a short \(language.englishName) title (at most six words, or twelve characters for \
            Chinese and Japanese). Answer with only a JSON array of the titles, in order.
            """
        let prompt = sections.enumerated().map { "Part \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n")
        let reply = try await client.complete(system: system, prompt: prompt, maxTokens: 800)
        guard let start = reply.firstIndex(of: "["), let end = reply.lastIndex(of: "]"), start < end,
              let titles = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String]
        else { return [] }
        return titles.map(ChapterTitles.tidy)
    }
}

enum ChapterTitles {
    /// Trims quotes, trailing punctuation, and a "Title:" prefix models sometimes add.
    static func tidy(_ raw: String) -> String {
        var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = title.firstIndex(where: { $0 == ":" || $0 == "：" }), title.distance(from: title.startIndex, to: colon) <= 8 {
            let prefix = title[..<colon].lowercased()
            if ["title", "标题", "主题", "タイトル"].contains(prefix) { title = String(title[title.index(after: colon)...]) }
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”「」『』《》。．.!！"))
        return String(title.prefix(40))
    }
}
