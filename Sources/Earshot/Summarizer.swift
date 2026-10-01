import Foundation
import FoundationModels

/// A Chinese summary of a transcript, saved with it.
struct TranscriptSummary: Codable, Equatable {
    struct Term: Codable, Equatable {
        let term: String
        let meaning: String
    }

    var overview: String
    var keyPoints: [String]
    /// Follow-ups ("who does what"); optional so summaries saved before this field still load.
    var actionItems: [String]?
    var vocabulary: [Term]
    var createdAt: Date
    /// How many paragraphs the transcript had when summarized; more means the summary is out of date.
    var entryCount: Int

    static let maxVocabulary = 8
    static let maxActionItems = 8

    /// Tidies what the model produced: trims, drops empty or repeated items, and keeps only vocabulary
    /// that really appears in the transcript (the model sometimes offers related words that were never said).
    static func make(from draft: SummaryDraft, source: String, entryCount: Int, createdAt: Date = .now) -> TranscriptSummary {
        let trim = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var seenPoints = Set<String>()
        let keyPoints = draft.keyPoints.map(trim).filter { !$0.isEmpty && seenPoints.insert($0).inserted }
        var seenActions = Set<String>()
        let actionItems = draft.actionItems.map(trim).filter { !$0.isEmpty && seenActions.insert($0).inserted }
            .prefix(maxActionItems)

        var seenTerms = Set<String>()
        let vocabulary = draft.vocabulary
            .map { Term(term: trim($0.term), meaning: trim($0.meaning)) }
            .filter { !$0.term.isEmpty && !$0.meaning.isEmpty && $0.term != $0.meaning }
            .filter { source.localizedCaseInsensitiveContains($0.term) }
            .filter { seenTerms.insert($0.term.lowercased()).inserted }
            .prefix(maxVocabulary)

        return TranscriptSummary(overview: trim(draft.overview), keyPoints: keyPoints, actionItems: Array(actionItems),
                                 vocabulary: Array(vocabulary), createdAt: createdAt, entryCount: entryCount)
    }
}

/// What a summarizer returns before it is tidied.
struct SummaryDraft: Equatable {
    var overview: String
    var keyPoints: [String]
    var actionItems: [String] = []
    var vocabulary: [TranscriptSummary.Term]
}

protocol Summarizing: Sendable {
    /// `lines` are "Speaker: original（Chinese translation）". `progress` reports (done, total) steps.
    func summarize(lines: [String], progress: @escaping @Sendable (Int, Int) -> Void) async throws -> SummaryDraft
}

enum SummaryInput {
    /// One line per paragraph, with the Chinese translation in brackets when there is one. The model
    /// understands the conversation from the Chinese and picks vocabulary from the original.
    static func lines(for session: TranscriptSession) -> [String] {
        session.entries.compactMap { entry in
            let text = entry.displayText(clean: true)
            guard !text.isEmpty else { return nil }
            var line = "\(session.speaker(for: entry.speaker).displayName): \(text)"
            if let translation = entry.translation, !translation.isEmpty {
                line += "（\(translation)）"
            }
            return line
        }
    }

    /// Splits lines into chunks of at most `maxCharacters`, never splitting a line unless it alone is too long.
    static func chunks(_ lines: [String], maxCharacters: Int) -> [[String]] {
        var chunks: [[String]] = []
        var current: [String] = []
        var size = 0
        for line in lines.flatMap({ split($0, maxCharacters: maxCharacters) }) {
            if size + line.count > maxCharacters, !current.isEmpty {
                chunks.append(current)
                current = []
                size = 0
            }
            current.append(line)
            size += line.count + 1
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    private static func split(_ line: String, maxCharacters: Int) -> [String] {
        guard line.count > maxCharacters else { return [line] }
        let characters = Array(line)
        return stride(from: 0, to: characters.count, by: maxCharacters).map {
            String(characters[$0..<min($0 + maxCharacters, characters.count)])
        }
    }
}

enum SummarizerError: LocalizedError {
    case modelUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .modelUnavailable(let reason): String(localized: "Summaries use Apple's on-device model, which is not available: \(reason).")
        }
    }
}

/// Summarizes with Apple's on-device language model (Foundation Models). Its context is small (about
/// 4,000 tokens), so long transcripts are summarized in chunks and the chunk summaries are then combined.
struct OnDeviceSummarizer: Summarizing {
    /// Characters per chunk. Japanese and Chinese are roughly a token per character; this leaves room
    /// for the instructions, the schema, and the answer.
    static let chunkCharacters = 2_000

    private static let instructions = """
        你帮助只懂中文的用户理解一段外语对话。根据对话记录写简体中文摘要。只依据记录内容，不要编造。\
        每行开头是说话人的名字（如 Speaker 1），不是对话内容。\
        有括号里的中文翻译时，以翻译理解内容；生词从原文里选。
        """

    func summarize(lines: [String], progress: @escaping @Sendable (Int, Int) -> Void) async throws -> SummaryDraft {
        switch SystemLanguageModel.default.availability {
        case .available: break
        case .unavailable(let reason): throw SummarizerError.modelUnavailable(String(describing: reason))
        }

        let chunks = SummaryInput.chunks(lines, maxCharacters: Self.chunkCharacters)
        var drafts: [SummaryDraft] = []
        for (index, chunk) in chunks.enumerated() {
            progress(index, chunks.count + (chunks.count > 1 ? 1 : 0))
            drafts.append(try await generate(prompt: "对话记录：\n" + chunk.joined(separator: "\n"), vocabulary: true))
        }
        guard drafts.count > 1 else { return drafts.first ?? SummaryDraft(overview: "", keyPoints: [], vocabulary: []) }

        // Combine the chunk summaries; vocabulary comes from the chunks, which saw the original words.
        progress(chunks.count, chunks.count + 1)
        let notes = drafts.enumerated().map { index, draft in
            "第\(index + 1)部分：\(draft.overview)\n" + draft.keyPoints.map { "- \($0)" }.joined(separator: "\n")
        }
        var combined = try await combine(notes)
        // Vocabulary and follow-ups come from the chunks, which saw the conversation itself.
        combined.vocabulary = drafts.flatMap(\.vocabulary)
        combined.actionItems = drafts.flatMap(\.actionItems)
        return combined
    }

    /// Reduces chunk notes to one summary, in several rounds if the notes themselves are too long.
    private func combine(_ notes: [String]) async throws -> SummaryDraft {
        let groups = SummaryInput.chunks(notes, maxCharacters: Self.chunkCharacters)
        if groups.count == 1 {
            return try await generate(prompt: "下面是一段长对话各部分的摘要，请合并成整段对话的摘要：\n" + notes.joined(separator: "\n"),
                                      vocabulary: false)
        }
        var reduced: [String] = []
        for group in groups {
            let draft = try await generate(prompt: "下面是一段长对话几个部分的摘要，请合并：\n" + group.joined(separator: "\n"),
                                           vocabulary: false)
            reduced.append(draft.overview + "\n" + draft.keyPoints.map { "- \($0)" }.joined(separator: "\n"))
        }
        return try await combine(reduced)
    }

    private func generate(prompt: String, vocabulary: Bool) async throws -> SummaryDraft {
        let session = LanguageModelSession(instructions: Self.instructions)
        let response = try await session.respond(to: prompt, schema: try Self.schema(vocabulary: vocabulary),
                                                 options: GenerationOptions(temperature: 0.2))
        let content = response.content
        let terms = vocabulary ? (try? content.value([GeneratedContent].self, forProperty: "vocabulary")) ?? [] : []
        return SummaryDraft(
            overview: try content.value(String.self, forProperty: "overview"),
            keyPoints: try content.value([String].self, forProperty: "keyPoints"),
            actionItems: vocabulary ? (try? content.value([String].self, forProperty: "actionItems")) ?? [] : [],
            vocabulary: terms.compactMap { term in
                guard let word = try? term.value(String.self, forProperty: "term"),
                      let meaning = try? term.value(String.self, forProperty: "meaning") else { return nil }
                return TranscriptSummary.Term(term: word, meaning: meaning)
            })
    }

    /// Built in code because the `@Generable` macro needs Xcode's macro plugins, which the Command Line
    /// Tools do not ship.
    private static func schema(vocabulary: Bool) throws -> GenerationSchema {
        let text = DynamicGenerationSchema(type: String.self)
        let term = DynamicGenerationSchema(name: "Term", properties: [
            .init(name: "term", description: "原文中出现的词语", schema: text),
            .init(name: "meaning", description: "这个词的中文意思", schema: text),
        ])
        var properties: [DynamicGenerationSchema.Property] = [
            .init(name: "overview", description: "两三句完整的简体中文句子：这段对话在讲什么，结论是什么", schema: text),
            .init(name: "keyPoints", description: "要点，每条是一句完整的简体中文，日期、星期、时间都译成中文",
                  schema: DynamicGenerationSchema(arrayOf: text, minimumElements: 1, maximumElements: 6)),
        ]
        if vocabulary {
            properties.append(.init(name: "actionItems",
                                    description: "需要跟进的事项：谁要做什么、什么时候，每条一句简体中文；对话里没有就返回空列表",
                                    schema: DynamicGenerationSchema(arrayOf: text, minimumElements: 0, maximumElements: 6)))
            properties.append(.init(name: "vocabulary", description: "对话内容里值得学习的外语词语，不包括说话人名字",
                                    schema: DynamicGenerationSchema(arrayOf: term, minimumElements: 0, maximumElements: 8)))
        }
        return try GenerationSchema(root: DynamicGenerationSchema(name: "Summary", properties: properties),
                                    dependencies: vocabulary ? [term] : [])
    }
}
