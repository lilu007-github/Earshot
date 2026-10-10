import Foundation
import FoundationModels

/// A question about a transcript and its answer, saved with the transcript.
struct ChatMessage: Identifiable, Codable, Equatable {
    var id = UUID()
    let question: String
    var answer: String
    var askedAt = Date.now
}

/// Answers questions about a transcript.
protocol TranscriptAnswering: Sendable {
    /// `lines` are "[m:ss] Speaker: text（translation）", in order. `history` is the chat so far, oldest first, so a
    /// follow-up ("and after that?") can be understood.
    func answer(_ question: String, lines: [String], history: [ChatMessage]) async throws -> String
}

/// The earlier questions and answers of an AI chat, as text for the next request.
enum ChatHistory {
    /// The last `limit` answered exchanges, each answer cut to `answerCharacters`; empty when there are none.
    static func text(_ history: [ChatMessage], limit: Int, answerCharacters: Int) -> String {
        let answered = history.filter { !$0.answer.isEmpty && !$0.answer.hasPrefix("⚠️") }.suffix(limit)
        guard !answered.isEmpty else { return "" }
        return answered.map { message in
            let answer = message.answer.count > answerCharacters ? message.answer.prefix(answerCharacters) + "…" : Substring(message.answer)
            return "Q: \(message.question)\nA: \(answer)"
        }.joined(separator: "\n\n")
    }
}

enum TranscriptContext {
    /// The transcript as numbered-by-time lines, with translations when there are any.
    static func lines(for session: TranscriptSession) -> [String] {
        SummaryInput.noteLines(for: session) + session.entries.compactMap { entry in
            let text = entry.displayText(clean: true)
            guard !text.isEmpty else { return nil }
            let time = formatDuration(entry.startedAt.timeIntervalSince(session.startedAt ?? entry.startedAt))
            var line = "[\(time)] \(session.speaker(for: entry.speaker).displayName): \(text)"
            if let translation = entry.translation, !translation.isEmpty { line += "（\(translation)）" }
            return line
        }
    }

    /// The lines said in the last `minutes` before the transcript's latest paragraph (so it works both
    /// while recording and afterwards), with the user's notes.
    static func recentLines(for session: TranscriptSession, minutes: Int) -> [String] {
        guard let end = session.entries.map(\.lastUpdate).max() else { return [] }
        let cutoff = end.addingTimeInterval(-Double(minutes) * 60)
        var recent = session
        recent.entries = session.entries.filter { $0.lastUpdate >= cutoff }
        recent.notes = nil
        return lines(for: recent)
    }

    /// The lines most relevant to `question` that fit in `budget` characters, kept in their original order.
    /// Relevance is how many of the question's character pairs a line contains, which works for Chinese,
    /// Japanese, and English alike. Short transcripts are returned whole.
    static func relevant(_ lines: [String], to question: String, budget: Int) -> [String] {
        let total = lines.reduce(0) { $0 + $1.count + 1 }
        guard total > budget else { return lines }

        let wanted = Set(pairs(question))
        let scored = lines.enumerated().map { index, line in
            (index: index, score: Set(pairs(line)).intersection(wanted).count)
        }
        var chosen: [Int] = []
        var used = 0
        // Highest score first; ties go to later lines, which tend to hold conclusions.
        for item in scored.sorted(by: { $0.score != $1.score ? $0.score > $1.score : $0.index > $1.index }) {
            let length = lines[item.index].count + 1
            guard used + length <= budget else { continue }
            chosen.append(item.index)
            used += length
        }
        return chosen.sorted().map { lines[$0] }
    }

    private static func pairs(_ text: String) -> [String] {
        let characters = text.lowercased().filter { $0.isLetter || $0.isNumber }.map { $0 }
        guard characters.count >= 2 else { return characters.map(String.init) }
        return (0..<(characters.count - 1)).map { String(characters[$0]) + String(characters[$0 + 1]) }
    }
}

/// Answers with Apple's on-device model from the relevant part of the transcript.
struct OnDeviceAnswerer: TranscriptAnswering {
    /// Characters of transcript per question, leaving room for instructions and the answer in a ~4k-token context.
    static let contextCharacters = 2_400

    private static let instructions = """
        你根据一段对话记录回答用户的问题。只依据记录内容，记录里没有的就直接说不知道，不要编造。\
        每行开头的 [分:秒] 是时间，接着是说话人的名字。括号里是翻译。以 [我的笔记] 开头的是用户自己记的笔记。\
        用和问题相同的语言回答，简洁，必要时注明时间，例如“（3:15）”。
        """

    func answer(_ question: String, lines: [String], history: [ChatMessage]) async throws -> String {
        if let reason = AppleIntelligenceUnavailable.current { throw SummarizerError.modelUnavailable(reason) }
        // The small context has room for only the last exchange, shortened; the rest goes to the transcript.
        let earlier = ChatHistory.text(history, limit: 1, answerCharacters: 200)
        let context = TranscriptContext.relevant(lines, to: question + " " + earlier, budget: Self.contextCharacters - earlier.count)
        let session = LanguageModelSession(instructions: Self.instructions)
        var prompt = "对话记录：\n\(context.joined(separator: "\n"))\n\n"
        if !earlier.isEmpty { prompt += "之前的问答：\n\(earlier)\n\n" }
        prompt += "问题：\(question)"
        let response = try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.2))
        return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
