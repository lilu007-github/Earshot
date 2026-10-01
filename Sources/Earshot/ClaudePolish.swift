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

    /// Saves the key, or removes it when `key` is empty.
    static func save(_ key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(base as CFDictionary)
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var item = base
        item[kSecValueData as String] = Data(trimmed.utf8)
        SecItemAdd(item as CFDictionary, nil)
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
    let client: ClaudeClient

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
        let reply = try await client.complete(system: Self.system(for: target), prompt: Self.prompt(items, context: context))
        return Self.parse(reply)
    }
}
