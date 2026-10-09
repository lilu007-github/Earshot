import Foundation
import FoundationModels

/// What the user could say next in a live call, suggested by AI after the other side speaks: a line to say as is,
/// in the conversation's language, and its meaning in the user's language (so it can be understood first).
struct ReplySuggestion: Equatable {
    var reply: String
    var meaning: String?
}

/// Suggests the user's next line from the conversation so far.
protocol ReplyAssisting: Sendable {
    /// `lines` are "Me: …" and "Them: …", oldest first. `gloss` is the language for the meaning, nil for none.
    func suggest(lines: [String], language: TranscriptionLanguage, gloss: TranscriptionLanguage?) async throws -> ReplySuggestion
}

/// The request and the reading of the answer, shared by the AI backends and Apple's on-device model.
enum ReplyPrompt {
    /// How much of the conversation goes along: enough for context, little enough to stay quick.
    static let maxLines = 20

    static func instructions(language: TranscriptionLanguage, gloss: TranscriptionLanguage?) -> String {
        let name = language.englishName
        var text = """
        You quietly help the user during a live phone call or meeting. In the transcript, "Me" is the user and "Them" is \
        the other person. Them has just spoken. Suggest what Me could say next: a natural, helpful reply that answers \
        Them's question correctly and concretely, using real knowledge for factual questions. Keep it to one or two short \
        sentences Me can say aloud as is, in spoken \(name). Never invent facts about Me (names, numbers, dates, account \
        details): where Me must supply them, write a placeholder such as [your phone number]. If nothing needs answering, \
        suggest a short natural acknowledgement or follow-up question.
        Output exactly:
        REPLY: <what Me could say, in \(name)>
        """
        if let gloss {
            text += "\nMEANING: <the same reply in \(gloss.englishName)>"
        }
        return text
    }

    static func prompt(lines: [String]) -> String {
        "Transcript so far:\n" + lines.joined(separator: "\n") + "\n\nSuggest Me's next line."
    }

    /// Reads "REPLY: …" and "MEANING: …"; an answer without the markers is taken as the reply itself.
    static func parse(_ answer: String) -> ReplySuggestion? {
        var reply: String?, meaning: String?
        for line in answer.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            if let value = value(of: "REPLY:", in: text) { reply = value } else if let value = value(of: "MEANING:", in: text) { meaning = value }
        }
        if reply == nil {
            let plain = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !plain.isEmpty else { return nil }
            reply = plain
        }
        guard let reply, !reply.isEmpty else { return nil }
        return ReplySuggestion(reply: reply, meaning: meaning?.isEmpty == false ? meaning : nil)
    }

    private static func value(of marker: String, in line: String) -> String? {
        guard line.uppercased().hasPrefix(marker) else { return nil }
        return String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
    }

    /// The last lines of the conversation as "Me: …" / "Them: …".
    static func lines(for entries: [TranscriptEntry], me: Set<SpeakerKey>, limit: Int = maxLines) -> [String] {
        entries.suffix(limit).map { (me.contains($0.speaker) ? "Me: " : "Them: ") + $0.text }
    }
}

/// The user's AI backend (Anthropic API key, or their Claude or ChatGPT subscription).
struct AIReplyAssistant: ReplyAssisting {
    let client: any TextCompleting

    func suggest(lines: [String], language: TranscriptionLanguage, gloss: TranscriptionLanguage?) async throws -> ReplySuggestion {
        let answer = try await client.complete(system: ReplyPrompt.instructions(language: language, gloss: gloss),
                                               prompt: ReplyPrompt.prompt(lines: lines), maxTokens: 300)
        guard let suggestion = ReplyPrompt.parse(answer) else { throw ReplyAssistError.emptyAnswer }
        return suggestion
    }
}

/// Apple's on-device model, when no AI backend is set up: quick and private, but with less knowledge.
struct OnDeviceReplyAssistant: ReplyAssisting {
    func suggest(lines: [String], language: TranscriptionLanguage, gloss: TranscriptionLanguage?) async throws -> ReplySuggestion {
        if let reason = AppleIntelligenceUnavailable.current { throw SummarizerError.modelUnavailable(reason) }
        let session = LanguageModelSession(instructions: ReplyPrompt.instructions(language: language, gloss: gloss))
        let answer = try await session.respond(to: ReplyPrompt.prompt(lines: lines), options: GenerationOptions(temperature: 0.3))
        guard let suggestion = ReplyPrompt.parse(answer.content) else { throw ReplyAssistError.emptyAnswer }
        return suggestion
    }
}

enum ReplyAssistError: LocalizedError {
    case emptyAnswer

    var errorDescription: String? {
        switch self {
        case .emptyAnswer: String(localized: "The AI gave no suggestion.")
        }
    }
}
