import Foundation
import FoundationModels

/// Feedback on how one person spoke, for language learners. Saved with the transcript.
struct SpeakingFeedback: Codable, Equatable {
    struct Correction: Codable, Equatable {
        /// What was said, as transcribed.
        let original: String
        let better: String
        let explanation: String
    }
    struct Phrase: Codable, Equatable {
        let phrase: String
        let meaning: String
    }
    /// A word the recognizer probably got wrong because of how it was pronounced.
    struct Pronunciation: Codable, Equatable {
        let heard: String
        let meant: String
        let tip: String
    }

    var speakerName: String
    /// The language they spoke, for reading phrases aloud.
    var spokenLanguage: TranscriptionLanguage?
    var overview: String
    var corrections: [Correction]
    var phrases: [Phrase]
    var pronunciation: [Pronunciation]
    var createdAt = Date.now
    /// How many of the speaker's paragraphs there were, to tell when new ones arrived.
    var paragraphCount: Int

    static let maxItems = 10

    /// Reads the model's JSON answer, keeping only well-formed items and at most `maxItems` of each.
    static func parse(_ reply: String, speakerName: String, paragraphCount: Int) -> SpeakingFeedback? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String: Any]
        else { return nil }
        func items(_ key: String) -> [[String: String]] {
            (object[key] as? [[String: Any]] ?? []).map { item in
                item.compactMapValues { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }
        let corrections = items("corrections").compactMap { item -> Correction? in
            guard let original = item["original"], let better = item["better"], !original.isEmpty, !better.isEmpty,
                  original != better else { return nil }
            return Correction(original: original, better: better, explanation: item["explanation"] ?? "")
        }
        let phrases = items("phrases").compactMap { item -> Phrase? in
            guard let phrase = item["phrase"], !phrase.isEmpty else { return nil }
            return Phrase(phrase: phrase, meaning: item["meaning"] ?? "")
        }
        let pronunciation = items("pronunciation").compactMap { item -> Pronunciation? in
            guard let heard = item["heard"], let meant = item["meant"], !heard.isEmpty, !meant.isEmpty, heard != meant
            else { return nil }
            return Pronunciation(heard: heard, meant: meant, tip: item["tip"] ?? "")
        }
        let overview = (object["overview"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !overview.isEmpty || !corrections.isEmpty || !phrases.isEmpty || !pronunciation.isEmpty else { return nil }
        return SpeakingFeedback(speakerName: speakerName, overview: overview,
                                corrections: Array(corrections.prefix(maxItems)), phrases: Array(phrases.prefix(maxItems)),
                                pronunciation: Array(pronunciation.prefix(maxItems)), paragraphCount: paragraphCount)
    }
}

enum SpeakingCoachPrompt {
    static func system(spoken: TranscriptionLanguage, feedback: TranscriptionLanguage) -> String {
        """
        You are a friendly \(spoken.englishName) speaking coach. You get what one learner said in a conversation, \
        as transcribed by speech recognition. Help them speak better. Write every explanation, meaning, tip, and the \
        overview in \(feedback.englishName); quote their words and your improved versions in \(spoken.englishName). \
        Answer with only a JSON object: {"overview": two or three encouraging sentences on what went well and the \
        most useful thing to work on, "corrections": [{"original": a sentence they said with a grammar or word-choice \
        mistake, exactly as transcribed, "better": how a native speaker would say it, "explanation": why}], \
        "phrases": [{"phrase": a more natural expression they could use next time, "meaning": what it means and when \
        to use it}], "pronunciation": [{"heard": a transcribed word or phrase that doesn't fit the context, probably \
        misheard because of pronunciation, "meant": what they most likely said, "tip": how to pronounce it so it is \
        understood}]}. At most 8 items in each list; leave a list empty rather than inventing problems. Ignore \
        filler words and small recognition glitches that aren't the speaker's fault.
        """
    }

    static func prompt(speaker: String, lines: [String]) -> String {
        "What \(speaker) said, in order:\n" + lines.joined(separator: "\n")
    }
}

/// Reviews one speaker's paragraphs.
protocol SpeakingCoaching: Sendable {
    func review(_ lines: [String], speaker: String, spoken: TranscriptionLanguage,
                feedback: TranscriptionLanguage) async throws -> String
}

/// The AI backend chosen in Settings (Claude through the API, Claude Code, or Codex).
struct AISpeakingCoach: SpeakingCoaching {
    let client: any TextCompleting

    func review(_ lines: [String], speaker: String, spoken: TranscriptionLanguage,
                feedback: TranscriptionLanguage) async throws -> String {
        try await client.complete(system: SpeakingCoachPrompt.system(spoken: spoken, feedback: feedback),
                                  prompt: SpeakingCoachPrompt.prompt(speaker: speaker, lines: lines), maxTokens: 3_000)
    }
}

/// Apple's on-device model; its context is small, so only the last part of what was said is reviewed.
struct OnDeviceSpeakingCoach: SpeakingCoaching {
    static let budget = 1_800

    func review(_ lines: [String], speaker: String, spoken: TranscriptionLanguage,
                feedback: TranscriptionLanguage) async throws -> String {
        if let reason = AppleIntelligenceUnavailable.current { throw SummarizerError.modelUnavailable(reason) }
        let session = LanguageModelSession(instructions: SpeakingCoachPrompt.system(spoken: spoken, feedback: feedback))
        let response = try await session.respond(to: SpeakingCoachPrompt.prompt(speaker: speaker, lines: Self.recent(lines, budget: Self.budget)),
                                                 options: GenerationOptions(temperature: 0.3))
        return response.content
    }

    /// The last lines that fit the budget, unbroken: once a line doesn't fit, nothing older is taken either
    /// (skipping a long line and keeping older short ones left gaps in "the last part of what was said").
    static func recent(_ lines: [String], budget: Int) -> [String] {
        var recent: [String] = []
        var used = 0
        for line in lines.reversed() {
            guard used + line.count <= budget else { break }
            recent.insert(line, at: 0)
            used += line.count + 1
        }
        return recent
    }
}
