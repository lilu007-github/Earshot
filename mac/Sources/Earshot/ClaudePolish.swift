import Foundation
import Security

/// Calls Anthropic's Messages API with the user's own API key.
struct ClaudeClient: Sendable {
    enum Model: String, CaseIterable, Identifiable, Sendable {
        case sonnet = "claude-sonnet-5-5"
        case haiku = "claude-haiku-4-5-20251001"
        case opus = "claude-opus-5-5"

        var id: Self { self }
        var title: String {
            switch self {
            case .sonnet: "Claude Sonnet 5.5"
            case .haiku: "Claude Haiku 4.5"
            case .opus: "Claude Opus 5.5"
            }
        }
    }

    struct APIError: LocalizedError {
        let status: Int
        let message: String
        var errorDescription: String? { String(localized: "Claude: \(message) (\(status))") }
    }

    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    let apiKey: String
    let model: Model
    var session: URLSession = .shared

    func complete(system: String, prompt: String, maxTokens: Int = 4_096) async throws -> String {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model.rawValue,
            "max_tokens": maxTokens,
            "system": system,
            "messages": [["role": "user", "content": prompt]],
        ])
        request.timeoutInterval = 120
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200 else {
            let message = (json?["error"] as? [String: Any])?["message"] as? String ?? HTTPURLResponse.localizedString(forStatusCode: status)
            throw APIError(status: status, message: message)
        }
        let blocks = json?["content"] as? [[String: Any]] ?? []
        return blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
    }
}

/// The Anthropic API key, kept in the login keychain.
enum ClaudeKeychain {
    static let service = "com.luli.Earshot.anthropic"

    static func load() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves the key, or removes it when `key` is empty; returns false if the keychain refused.
    @discardableResult
    static func save(_ key: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(base as CFDictionary)
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        var item = base
        item[kSecValueData as String] = Data(trimmed.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess { Log.storage.error("Keychain refused the API key: \(status)") }
        return status == errSecSuccess
    }
}

/// One paragraph to polish, or to give as context.
struct PolishItem: Equatable, Sendable {
    let id: Int
    let speaker: String
    let original: String
    let draft: String
}

/// Improves machine translations with the conversation as context.
protocol TranslationPolishing: Sendable {
    /// Returns better translations by item id; items it could not improve may be missing.
    func polish(_ items: [PolishItem], context: [PolishItem], into target: TranscriptionLanguage) async throws -> [Int: String]
}

struct ClaudePolisher: TranslationPolishing {
    let client: any TextCompleting

    static func system(for target: TranscriptionLanguage) -> String {
        """
        You improve machine translations of a spoken conversation into \(target.englishName). \
        For each paragraph you get the speaker, the original words, and a draft translation. \
        Rewrite the draft so it is accurate and reads naturally, using the earlier paragraphs as context: \
        keep names and terms consistent, resolve what "it" or "that" refers to, and keep the speaker's tone. \
        Transcripts can contain recognition mistakes; translate what was most likely meant. \
        Answer with only a JSON array of objects with "id" and "translation", one per paragraph, nothing else.
        """
    }

    static func prompt(_ items: [PolishItem], context: [PolishItem]) -> String {
        func encode(_ items: [PolishItem], withDrafts: Bool) -> String {
            let objects: [[String: Any]] = items.map { item in
                var object: [String: Any] = ["id": item.id, "speaker": item.speaker, "original": item.original]
                if withDrafts { object["draft"] = item.draft }
                return object
            }
            let data = (try? JSONSerialization.data(withJSONObject: objects, options: [.withoutEscapingSlashes])) ?? Data()
            return String(data: data, encoding: .utf8) ?? "[]"
        }
        var prompt = ""
        if !context.isEmpty { prompt += "Earlier in the conversation (context only):\n" + encode(context, withDrafts: false) + "\n\n" }
        return prompt + "Paragraphs to translate:\n" + encode(items, withDrafts: true)
    }

    /// Reads the JSON array from the reply, tolerating text or code fences around it.
    static func parse(_ reply: String) -> [Int: String] {
        guard let start = reply.firstIndex(of: "["), let end = reply.lastIndex(of: "]"), start < end,
              let array = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [[String: Any]]
        else { return [:] }
        var result: [Int: String] = [:]
        for object in array {
            guard let id = (object["id"] as? Int) ?? (object["id"] as? String).flatMap(Int.init),
                  let text = (object["translation"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            result[id] = text
        }
        return result
    }

    func polish(_ items: [PolishItem], context: [PolishItem], into target: TranscriptionLanguage) async throws -> [Int: String] {
        let reply = try await client.complete(system: Self.system(for: target), prompt: Self.prompt(items, context: context), maxTokens: 4_096)
        return Self.parse(reply)
    }
}

/// Summaries from Claude: the whole transcript in one request, since Claude's context is large.
struct ClaudeSummarizer: Summarizing {
    let client: any TextCompleting

    static func system(in language: TranscriptionLanguage, style: SummaryStyle) -> String {
        var text = """
            You summarize a transcript of a spoken conversation for the user, writing in \(language.englishName). \
            Use only what the transcript says. Each line starts with the speaker's name; text in brackets is a \
            machine translation; lines marked [我的笔记] are the user's own notes. \
            Answer with only a JSON object: {"overview": two or three sentences on what it was about and what was \
            concluded, "keyPoints": [complete sentences], "actionItems": [who will do what, by when; empty if none], \
            "vocabulary": [{"term": a word worth learning exactly as it appears in the original, "meaning": its \
            meaning in \(language.englishName)}], at most 8 terms, none in \(language.englishName), no speaker names}.
            """
        if let focus = style.focus(in: language) { text += "\n" + focus }
        return text
    }

    static func parse(_ reply: String) -> SummaryDraft? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String: Any],
              let overview = object["overview"] as? String else { return nil }
        let terms = (object["vocabulary"] as? [[String: Any]] ?? []).compactMap { term -> TranscriptSummary.Term? in
            guard let word = term["term"] as? String, let meaning = term["meaning"] as? String else { return nil }
            return TranscriptSummary.Term(term: word, meaning: meaning)
        }
        return SummaryDraft(overview: overview, keyPoints: object["keyPoints"] as? [String] ?? [],
                            actionItems: object["actionItems"] as? [String] ?? [], vocabulary: terms)
    }

    func summarize(lines: [String], in language: TranscriptionLanguage, style: SummaryStyle,
                   progress: @escaping @Sendable (Int, Int) -> Void) async throws -> SummaryDraft {
        progress(0, 1)
        let reply = try await client.complete(system: Self.system(in: language, style: style),
                                              prompt: "Transcript:\n" + lines.joined(separator: "\n"), maxTokens: 4_096)
        guard let draft = Self.parse(reply) else { throw ClaudeClient.APIError(status: 200, message: String(localized: "unreadable answer")) }
        return draft
    }
}

/// Answers questions about a transcript with Claude, which can read all of it.
struct ClaudeAnswerer: TranscriptAnswering {
    let client: any TextCompleting

    static let system = """
        You are the AI chat beside a transcript of a spoken conversation, answering the user's questions about it. \
        Use only the transcript; if it doesn't say, say so. Each line starts with [minutes:seconds] and the speaker's \
        name; text in brackets is a machine translation; lines marked [我的笔记] are the user's own notes. Speech \
        recognition makes mistakes: where the transcript contradicts itself or is unclear, say so rather than pick one. \
        Answer in the language of the user's question, citing times like (3:15). Format with Markdown: short \
        paragraphs, bullet lists, **bold** for key facts, and a table when listing several dated or comparable items. \
        The user may follow up on earlier answers in this chat.
        """

    /// Earlier exchanges sent along with each question.
    static let historyLimit = 6

    func answer(_ question: String, lines: [String], history: [ChatMessage]) async throws -> String {
        var prompt = "Transcript:\n\(lines.joined(separator: "\n"))\n\n"
        let earlier = ChatHistory.text(history, limit: Self.historyLimit, answerCharacters: 1_500)
        if !earlier.isEmpty { prompt += "Earlier in this chat:\n\(earlier)\n\n" }
        prompt += "Question: \(question)"
        return try await client.complete(system: Self.system, prompt: prompt, maxTokens: 3_000)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
