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
    /// Titled stretches of a long transcript (optional so older summaries still load).
    var chapters: [Chapter]?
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
    /// `lines` are "Speaker: original（translation）"; the summary is written in `language` with the
    /// emphasis of `style`. `progress` reports (done, total) steps.
    func summarize(lines: [String], in language: TranscriptionLanguage, style: SummaryStyle,
                   progress: @escaping @Sendable (Int, Int) -> Void) async throws -> SummaryDraft
}

extension Summarizing {
    func summarize(lines: [String], in language: TranscriptionLanguage,
                   progress: @escaping @Sendable (Int, Int) -> Void) async throws -> SummaryDraft {
        try await summarize(lines: lines, in: language, style: .general, progress: progress)
    }
}

/// What kind of conversation a summary is for, which decides what it emphasizes.
enum SummaryStyle: String, CaseIterable, Identifiable, Codable {
    case general, meeting, lecture, interview

    var id: Self { self }

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .meeting: String(localized: "Meeting")
        case .lecture: String(localized: "Lecture or Class")
        case .interview: String(localized: "Interview")
        }
    }

    var systemImage: String {
        switch self {
        case .general: "text.alignleft"
        case .meeting: "person.3"
        case .lecture: "graduationcap"
        case .interview: "person.2.wave.2"
        }
    }

    /// An extra instruction, in the summary's language; nil for the general style.
    func focus(in language: TranscriptionLanguage) -> String? {
        // Summaries are only written in the translation targets; anything else gets the Chinese wording.
        let language = TranscriptionLanguage.translationTargets.contains(language) ? language : .chinese
        return switch (self, language) {
        case (.general, _), (_, .korean), (_, .cantonese): nil
        case (.meeting, .chinese): "这是一次会议。要点侧重做出的决定、仍有分歧或待定的问题；待办事项写明负责人和期限。"
        case (.meeting, .english): "This is a meeting. Focus the key points on decisions made and open or disputed questions; give each follow-up an owner and a deadline."
        case (.meeting, .japanese): "これは会議です。要点は決定事項と未解決・意見の分かれた問題を中心に。フォローアップには担当者と期限を書いてください。"
        case (.lecture, .chinese): "这是一堂课或讲座。要点侧重讲到的概念、定义、例子和结论，像复习笔记；待办事项写作业和需要复习的内容。"
        case (.lecture, .english): "This is a lecture or class. Focus the key points on the concepts, definitions, examples, and conclusions taught, like study notes; follow-ups are assignments and things to review."
        case (.lecture, .japanese): "これは講義・授業です。要点は説明された概念、定義、例、結論を中心に、復習ノートのように。フォローアップは課題と復習すべき内容です。"
        case (.interview, .chinese): "这是一次面试或访谈。要点侧重被访者对每个问题的回答、经历、优势和顾虑；待办事项写下一步安排。"
        case (.interview, .english): "This is an interview. Focus the key points on the interviewee's answers to each question, their experience, strengths, and concerns; follow-ups are next steps."
        case (.interview, .japanese): "これは面接・インタビューです。要点は各質問への回答、経験、強み、懸念を中心に。フォローアップは次のステップです。"
        }
    }
}

enum SummaryInput {
    /// One line per paragraph, with the Chinese translation in brackets when there is one. The model
    /// understands the conversation from the Chinese and picks vocabulary from the original.
    static func lines(for session: TranscriptSession) -> [String] {
        noteLines(for: session) + session.entries.compactMap { entry in
            let text = entry.displayText(clean: true)
            guard !text.isEmpty else { return nil }
            var line = "\(session.speaker(for: entry.speaker).displayName): \(text)"
            if let translation = entry.translation, !translation.isEmpty {
                line += "（\(translation)）"
            }
            return line
        }
    }

    /// The user's notes as lines marked so the model can tell them from what was said.
    static func noteLines(for session: TranscriptSession) -> [String] {
        guard let notes = session.trimmedNotes else { return [] }
        return notes.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { "[我的笔记] \($0)" }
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
    case modelUnavailable(AppleIntelligenceUnavailable)

    var errorDescription: String? {
        switch self {
        case .modelUnavailable(let reason): reason.message
        }
    }
}

/// Why Apple's on-device model can't be used, in words the user can act on. The raw reason
/// ("deviceNotEligible") meant nothing to a friend whose Mac had no Apple Intelligence.
enum AppleIntelligenceUnavailable: Equatable, Sendable {
    case deviceNotEligible
    case notEnabled
    case modelNotReady
    case other(String)

    /// nil when the model is available.
    static var current: AppleIntelligenceUnavailable? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(let reason): AppleIntelligenceUnavailable(reason)
        }
    }

    init(_ reason: SystemLanguageModel.Availability.UnavailableReason) {
        switch reason {
        case .deviceNotEligible: self = .deviceNotEligible
        case .appleIntelligenceNotEnabled: self = .notEnabled
        case .modelNotReady: self = .modelNotReady
        @unknown default: self = .other(String(describing: reason))
        }
    }

    var message: String {
        switch self {
        case .deviceNotEligible:
            String(localized: "Apple Intelligence isn't available on this Mac or in this region (for example, mainland China). Use Claude or ChatGPT instead in Settings → AI.")
        case .notEnabled:
            String(localized: "Apple Intelligence is turned off. Turn it on in System Settings → Apple Intelligence & Siri, or use Claude or ChatGPT in Settings → AI.")
        case .modelNotReady:
            String(localized: "Apple Intelligence is still downloading its model. Try again in a few minutes.")
        case .other(let reason):
            String(localized: "Apple's on-device model isn't available (\(reason)). You can use Claude or ChatGPT in Settings → AI.")
        }
    }
}

/// The wording of the summary request, in the language the summary is written in.
struct SummaryPrompts {
    let instructions: String
    let transcript: String
    let combineAll: String
    let combineSome: String
    let part: (Int) -> String
    let overview: String
    let keyPoints: String
    let actionItems: String
    let vocabulary: String
    let term: String
    let meaning: String

    /// The prompts for `language`, with the style's focus added to the instructions.
    static func `for`(_ language: TranscriptionLanguage, style: SummaryStyle) -> SummaryPrompts {
        var prompts = self.for(language)
        if let focus = style.focus(in: language) {
            prompts = SummaryPrompts(instructions: prompts.instructions + "\n" + focus, transcript: prompts.transcript,
                                     combineAll: prompts.combineAll, combineSome: prompts.combineSome, part: prompts.part,
                                     overview: prompts.overview, keyPoints: prompts.keyPoints,
                                     actionItems: prompts.actionItems, vocabulary: prompts.vocabulary,
                                     term: prompts.term, meaning: prompts.meaning)
        }
        return prompts
    }

    static func `for`(_ language: TranscriptionLanguage) -> SummaryPrompts {
        switch language {
        case .korean, .cantonese:
            // Summaries are only written in the translation targets.
            Self.for(.chinese)
        case .chinese:
            SummaryPrompts(
                instructions: """
                    你帮助用户理解一段对话。根据对话记录写简体中文摘要。只依据记录内容，不要编造。\
                    每行开头是说话人的名字（如 Speaker 1），不是对话内容。\
                    有括号里的翻译时，以翻译理解内容；生词从原文里选。
                    """,
                transcript: "对话记录：\n",
                combineAll: "下面是一段长对话各部分的摘要，请合并成整段对话的摘要：\n",
                combineSome: "下面是一段长对话几个部分的摘要，请合并：\n",
                part: { "第\($0)部分：" },
                overview: "两三句完整的简体中文句子：这段对话在讲什么，结论是什么",
                keyPoints: "要点，每条是一句完整的简体中文，日期、星期、时间都译成中文",
                actionItems: "需要跟进的事项：谁要做什么、什么时候，每条一句简体中文；对话里没有就返回空列表",
                vocabulary: "对话内容里值得学习的外语词语，不包括说话人名字",
                term: "原文中出现的词语",
                meaning: "这个词的中文意思")
        case .english:
            SummaryPrompts(
                instructions: """
                    You help the user understand a conversation. Write an English summary from the transcript. \
                    Use only what the transcript says; do not invent anything. \
                    Each line starts with the speaker's name (such as Speaker 1), which is not part of what was said. \
                    When a line has a translation in brackets, use it to understand the line; pick vocabulary from the original.
                    """,
                transcript: "Transcript:\n",
                combineAll: "These are summaries of the parts of a long conversation. Combine them into one summary:\n",
                combineSome: "These are summaries of some parts of a long conversation. Combine them:\n",
                part: { "Part \($0): " },
                overview: "Two or three complete English sentences: what the conversation is about and what was concluded",
                keyPoints: "Key points, each one complete English sentence",
                actionItems: "Follow-ups: who will do what, and when, one English sentence each; an empty list if there are none",
                vocabulary: "Words from the conversation worth learning, in languages other than English, not including speaker names",
                term: "A word as it appears in the original",
                meaning: "What the word means, in English")
        case .japanese:
            SummaryPrompts(
                instructions: """
                    あなたは会話の理解を手伝います。会話の記録から日本語の要約を書いてください。記録の内容だけに基づき、作り話をしないでください。\
                    各行の先頭は話者の名前（Speaker 1 など）で、発言の内容ではありません。\
                    括弧内に翻訳がある場合はそれを参考に理解し、単語は原文から選んでください。
                    """,
                transcript: "会話の記録：\n",
                combineAll: "長い会話の各部分の要約です。会話全体の要約にまとめてください：\n",
                combineSome: "長い会話のいくつかの部分の要約です。まとめてください：\n",
                part: { "第\($0)部：" },
                overview: "日本語の完全な文で二、三文：会話の内容と結論",
                keyPoints: "要点。それぞれ日本語の完全な一文",
                actionItems: "フォローアップ事項：誰が何をいつまでにするか、それぞれ日本語の一文。なければ空のリスト",
                vocabulary: "会話に出てきた日本語以外の覚える価値のある単語。話者の名前は含めない",
                term: "原文に出てくる単語",
                meaning: "その単語の日本語の意味")
        }
    }
}

/// Summarizes with Apple's on-device language model (Foundation Models). Its context is small (about
/// 4,000 tokens), so long transcripts are summarized in chunks and the chunk summaries are then combined.
struct OnDeviceSummarizer: Summarizing {
    /// Characters per chunk. Japanese and Chinese are roughly a token per character; this leaves room
    /// for the instructions, the schema, and the answer.
    static let chunkCharacters = 2_000

    func summarize(lines: [String], in language: TranscriptionLanguage, style: SummaryStyle,
                   progress: @escaping @Sendable (Int, Int) -> Void) async throws -> SummaryDraft {
        if let reason = AppleIntelligenceUnavailable.current { throw SummarizerError.modelUnavailable(reason) }
        let prompts = SummaryPrompts.for(language, style: style)

        let chunks = SummaryInput.chunks(lines, maxCharacters: Self.chunkCharacters)
        var drafts: [SummaryDraft] = []
        for (index, chunk) in chunks.enumerated() {
            progress(index, chunks.count + (chunks.count > 1 ? 1 : 0))
            drafts.append(try await generate(prompt: prompts.transcript + chunk.joined(separator: "\n"),
                                             prompts: prompts, vocabulary: true))
        }
        guard drafts.count > 1 else { return drafts.first ?? SummaryDraft(overview: "", keyPoints: [], vocabulary: []) }

        progress(chunks.count, chunks.count + 1)
        let notes = drafts.enumerated().map { index, draft in
            prompts.part(index + 1) + draft.overview + "\n" + draft.keyPoints.map { "- \($0)" }.joined(separator: "\n")
        }
        var combined = try await combine(notes, prompts: prompts)
        // Vocabulary and follow-ups come from the chunks, which saw the conversation itself.
        combined.vocabulary = drafts.flatMap(\.vocabulary)
        combined.actionItems = drafts.flatMap(\.actionItems)
        return combined
    }

    /// Reduces chunk notes to one summary, in several rounds if the notes themselves are too long.
    private func combine(_ notes: [String], prompts: SummaryPrompts) async throws -> SummaryDraft {
        let groups = SummaryInput.chunks(notes, maxCharacters: Self.chunkCharacters)
        if groups.count == 1 {
            return try await generate(prompt: prompts.combineAll + notes.joined(separator: "\n"), prompts: prompts, vocabulary: false)
        }
        var reduced: [String] = []
        for group in groups {
            let draft = try await generate(prompt: prompts.combineSome + group.joined(separator: "\n"), prompts: prompts, vocabulary: false)
            reduced.append(draft.overview + "\n" + draft.keyPoints.map { "- \($0)" }.joined(separator: "\n"))
        }
        return try await combine(reduced, prompts: prompts)
    }

    private func generate(prompt: String, prompts: SummaryPrompts, vocabulary: Bool) async throws -> SummaryDraft {
        let session = LanguageModelSession(instructions: prompts.instructions)
        let response = try await session.respond(to: prompt, schema: try Self.schema(prompts, vocabulary: vocabulary),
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
    private static func schema(_ prompts: SummaryPrompts, vocabulary: Bool) throws -> GenerationSchema {
        let text = DynamicGenerationSchema(type: String.self)
        let term = DynamicGenerationSchema(name: "Term", properties: [
            .init(name: "term", description: prompts.term, schema: text),
            .init(name: "meaning", description: prompts.meaning, schema: text),
        ])
        var properties: [DynamicGenerationSchema.Property] = [
            .init(name: "overview", description: prompts.overview, schema: text),
            .init(name: "keyPoints", description: prompts.keyPoints,
                  schema: DynamicGenerationSchema(arrayOf: text, minimumElements: 1, maximumElements: 6)),
        ]
        if vocabulary {
            properties.append(.init(name: "actionItems", description: prompts.actionItems,
                                    schema: DynamicGenerationSchema(arrayOf: text, minimumElements: 0, maximumElements: 6)))
            properties.append(.init(name: "vocabulary", description: prompts.vocabulary,
                                    schema: DynamicGenerationSchema(arrayOf: term, minimumElements: 0, maximumElements: 8)))
        }
        return try GenerationSchema(root: DynamicGenerationSchema(name: "Summary", properties: properties),
                                    dependencies: vocabulary ? [term] : [])
    }
}
