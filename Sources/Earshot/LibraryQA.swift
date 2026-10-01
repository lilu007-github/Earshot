import Foundation
import FoundationModels

/// A question asked across every transcript, with the transcripts the answer drew on.
struct LibraryChatMessage: Identifiable, Codable, Equatable {
    var id = UUID()
    let question: String
    var answer: String
    /// Transcripts quoted in the context, to open from the answer.
    var sources: [UUID] = []
    var askedAt = Date.now
}

/// Picks what to show the model when asking across all transcripts.
enum LibraryContext {
    struct Result: Equatable {
        let text: String
        /// Transcripts whose lines are in `text`, most relevant first.
        let sources: [UUID]
    }

    /// Common words that say nothing about what a question is after.
    static let stopWords: Set<String> = ["the", "and", "was", "were", "what", "which", "who", "when", "where", "why", "how",
        "did", "does", "about", "said", "say", "says", "that", "this", "with", "for", "from", "are", "is", "you", "your",
        "our", "any", "all", "have", "has", "had", "there", "their", "they", "them", "will", "would", "can", "could"]

    /// What a text is about, for matching: English and Korean words (three letters or more, minus common words),
    /// and pairs of neighbouring characters for Chinese and Japanese, which have no spaces.
    static func terms(_ text: String) -> Set<String> {
        var terms = Set<String>()
        var word = ""
        var previousCJK: Character?
        func endWord() {
            if word.count >= 3, !stopWords.contains(word) { terms.insert(word) }
            word = ""
        }
        for character in text.lowercased() {
            let isCJK = character.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
            if isCJK {
                endWord()
                if let previous = previousCJK { terms.insert(String([previous, character])) }
                previousCJK = character
            } else {
                previousCJK = nil
                if character.isLetter || character.isNumber { word.append(character) } else { endWord() }
            }
        }
        endWord()
        return terms
    }

    /// A list of every transcript (title and date, newest first, as many as fit in a fifth of the budget), then
    /// the most relevant lines from all of them grouped under their transcript's title, until `budget`
    /// characters. Relevance is the number of terms shared with the question (see `terms`). Summaries count as
    /// lines too. If nothing matches, the newest transcripts' summaries are used.
    static func build(for question: String, sessions: [TranscriptSession], budget: Int) -> Result {
        let sessions = sessions.filter { !$0.entries.isEmpty }
            .sorted { ($0.startedAt ?? $0.createdAt) > ($1.startedAt ?? $1.createdAt) }
        guard !sessions.isEmpty else { return Result(text: "", sources: []) }

        func heading(_ session: TranscriptSession) -> String {
            "\(session.title) — \((session.startedAt ?? session.createdAt).formatted(date: .abbreviated, time: .shortened))"
        }
        var catalog = ["Transcripts (newest first):"]
        var used = catalog[0].count
        for session in sessions {
            let line = "- " + heading(session)
            guard used + line.count < budget / 5 else { break }
            catalog.append(line)
            used += line.count + 1
        }

        let wanted = terms(question)
        var candidates: [(session: Int, line: Int, score: Int)] = []
        let linesBySession = sessions.map { session -> [String] in
            var lines = TranscriptContext.lines(for: session)
            if let overview = session.summary?.overview, !overview.isEmpty { lines.insert("[Summary] \(overview)", at: 0) }
            return lines
        }
        for (sessionIndex, lines) in linesBySession.enumerated() {
            for (lineIndex, line) in lines.enumerated() {
                let score = terms(line).intersection(wanted).count
                if score > 0 { candidates.append((sessionIndex, lineIndex, score)) }
            }
        }
        if candidates.isEmpty {
            // Nothing in common with the question ("what did I do last week?"): give the newest summaries.
            for (sessionIndex, lines) in linesBySession.enumerated() where lines.first?.hasPrefix("[Summary]") == true {
                candidates.append((sessionIndex, 0, 1))
            }
        }

        var chosen: [Int: [Int]] = [:]
        var order: [Int] = []
        for candidate in candidates.sorted(by: { $0.score != $1.score ? $0.score > $1.score : $0.session < $1.session }) {
            let line = linesBySession[candidate.session][candidate.line]
            let extra = (chosen[candidate.session] == nil ? heading(sessions[candidate.session]).count + 6 : 0) + line.count + 1
            guard used + extra <= budget else { continue }
            if chosen[candidate.session] == nil { order.append(candidate.session) }
            chosen[candidate.session, default: []].append(candidate.line)
            used += extra
        }

        var blocks = [catalog.joined(separator: "\n")]
        for sessionIndex in order {
            let lines = (chosen[sessionIndex] ?? []).sorted().map { linesBySession[sessionIndex][$0] }
            blocks.append("### " + heading(sessions[sessionIndex]) + "\n" + lines.joined(separator: "\n"))
        }
        return Result(text: blocks.joined(separator: "\n\n"), sources: order.map { sessions[$0].id })
    }
}

/// Answers a question from excerpts of many transcripts.
protocol LibraryAnswering: Sendable {
    /// How much context the answerer can read, in characters.
    var budget: Int { get }
    func answer(_ question: String, context: String) async throws -> String
}

enum LibraryPrompt {
    static let system = """
        You answer the user's question from excerpts of their saved conversation transcripts. Each transcript \
        starts with "### title — date"; lines start with [minutes:seconds] and the speaker's name; text in \
        brackets is a machine translation; lines marked [我的笔记] are the user's notes; [Summary] lines are \
        summaries. Use only these excerpts; if they don't say, say you don't know. Answer briefly in the language \
        of the question, and name the transcript and time for each fact, like (Design review, 3:15).
        """

    static func prompt(_ question: String, context: String) -> String {
        "Excerpts:\n\(context)\n\nQuestion: \(question)"
    }
}

/// The AI backend from Settings, which can read much more.
struct AILibraryAnswerer: LibraryAnswering {
    let client: any TextCompleting
    var budget: Int { 30_000 }

    func answer(_ question: String, context: String) async throws -> String {
        try await client.complete(system: LibraryPrompt.system, prompt: LibraryPrompt.prompt(question, context: context),
                                  maxTokens: 1_500).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Apple's on-device model, with a small context.
struct OnDeviceLibraryAnswerer: LibraryAnswering {
    var budget: Int { 2_400 }

    func answer(_ question: String, context: String) async throws -> String {
        switch SystemLanguageModel.default.availability {
        case .available: break
        case .unavailable(let reason): throw SummarizerError.modelUnavailable(String(describing: reason))
        }
        let session = LanguageModelSession(instructions: LibraryPrompt.system)
        let response = try await session.respond(to: LibraryPrompt.prompt(question, context: context),
                                                 options: GenerationOptions(temperature: 0.2))
        return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Keeps the questions asked across all transcripts, in a folder beside the transcripts.
struct LibraryChatStore {
    let url: URL

    init(libraryDirectory: URL) {
        url = libraryDirectory.appending(path: "Library Chat", directoryHint: .isDirectory).appending(path: "chat.json")
    }

    func load() -> [LibraryChatMessage] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([LibraryChatMessage].self, from: data)) ?? []
    }

    func save(_ messages: [LibraryChatMessage]) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(messages).write(to: url, options: .atomic)
        } catch {
            Log.storage.error("Could not save library questions: \(error.localizedDescription, privacy: .public)")
        }
    }
}
