import Foundation
import Testing
@testable import Earshot

private func session(_ title: String, daysAgo: Double, lines: [String], summary: String? = nil) -> TranscriptSession {
    var session = TranscriptSession()
    session.name = title
    let start = Date(timeIntervalSince1970: 1_790_000_000 - daysAgo * 86_400)
    session.startedAt = start
    let key = SpeakerKey(run: 1, source: .system, slot: 0)
    session.speakers[key] = Speaker(number: 1, name: "Kim")
    session.entries = lines.enumerated().map { index, text in
        TranscriptEntry(speaker: key, startedAt: start.addingTimeInterval(Double(index) * 60), text: text,
                        lastUpdate: start.addingTimeInterval(Double(index) * 60))
    }
    if let summary {
        session.summary = TranscriptSummary(overview: summary, keyPoints: [], vocabulary: [], createdAt: .now, entryCount: lines.count)
    }
    return session
}

struct LibraryContextTests {
    private let sessions = [
        session("Design review", daysAgo: 1, lines: ["Let's look at the mockups.", "The budget for the redesign is fifty thousand."]),
        session("Standup", daysAgo: 2, lines: ["I fixed the login bug.", "Nothing blocking me today."]),
        session("Planning", daysAgo: 8, lines: ["We need more budget for marketing.", "Ship on Friday."], summary: "Plans for Q3."),
    ]

    @Test func picksTheRelevantLinesUnderTheirTranscripts() {
        let result = LibraryContext.build(for: "What was said about the budget?", sessions: sessions, budget: 5_000)
        #expect(Set(result.sources) == Set([sessions[0].id, sessions[2].id]))
        #expect(result.text.contains("### Design review"))
        #expect(result.text.contains("[1:00] Kim: The budget for the redesign is fifty thousand."))
        #expect(!result.text.contains("login bug"))
        #expect(result.text.hasPrefix("Transcripts (newest first):\n- Design review"))   // the catalog lists every one
        #expect(result.text.contains("- Standup"))
    }

    @Test func staysWithinTheBudget() {
        let many = (0..<40).map { session("Meeting \($0)", daysAgo: Double($0), lines: ["The budget was discussed again in detail today."]) }
        let result = LibraryContext.build(for: "budget", sessions: many, budget: 1_200)
        #expect(result.text.count <= 1_200)
        #expect(!result.sources.isEmpty && result.sources.count < 40)
    }

    @Test func fallsBackToSummariesWhenNothingMatches() {
        let result = LibraryContext.build(for: "嗯？", sessions: sessions, budget: 5_000)
        #expect(result.sources == [sessions[2].id])
        #expect(result.text.contains("[Summary] Plans for Q3."))
        #expect(LibraryContext.build(for: "x", sessions: [], budget: 100).text.isEmpty)
    }
}

private actor EchoLibraryAnswerer: LibraryAnswering {
    nonisolated var budget: Int { 5_000 }
    var lastContext = ""
    func answer(_ question: String, context: String) async throws -> String {
        lastContext = context
        return "Answer to \(question)"
    }
}

@MainActor
struct LibraryChatStoreTests {
    @Test func answersSavesAndClears() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let library = SessionLibrary(directory: directory)
        let saved = session("Planning", daysAgo: 1, lines: ["We need more budget for marketing."])
        library.save(saved)
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: FakeTranslator(), summarizer: FakeSummarizer())
        let answerer = EchoLibraryAnswerer()
        store.libraryAnswerer = answerer
        await store.askLibrary("Who needs budget?")
        #expect(store.libraryChat.map(\.answer) == ["Answer to Who needs budget?"])
        #expect(store.libraryChat.first?.sources == [saved.id])
        #expect(await answerer.lastContext.contains("We need more budget"))

        let reopened = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                       translator: FakeTranslator(), summarizer: FakeSummarizer())
        #expect(reopened.libraryChat.count == 1)   // kept across launches
        #expect(reopened.library.sessions.count == 1)   // the chat file isn't mistaken for a transcript
        reopened.clearLibraryChat()
        #expect(TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                translator: FakeTranslator(), summarizer: FakeSummarizer()).libraryChat.isEmpty)
    }
}

/// The real Claude Code tool answering across two transcripts.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct LibraryQAIntegrationTests {
    @Test(.timeLimit(.minutes(3)))
    func claudeCodeNamesTheRightTranscript() async throws {
        guard let tool = CommandLineCompleter.find("claude") else { return }
        let sessions = [session("Design review", daysAgo: 1, lines: ["We agreed to ship the redesign on Friday."]),
                        session("Standup", daysAgo: 2, lines: ["I fixed the login bug yesterday."])]
        let answerer = AILibraryAnswerer(client: CommandLineCompleter(tool: .claudeCode(model: "haiku"), executable: tool))
        let context = LibraryContext.build(for: "When will the redesign ship?", sessions: sessions, budget: answerer.budget)
        let answer = try await answerer.answer("When will the redesign ship?", context: context.text)
        #expect(answer.contains("Friday") && answer.contains("Design review"), "\(answer)")
        print("Library answer:", answer)
    }
}

struct LibraryTermsTests {
    @Test func usesWordsForEnglishAndCharacterPairsForChineseAndJapanese() {
        #expect(LibraryContext.terms("What was said about the budget?") == ["budget"])
        #expect(LibraryContext.terms("预算会议") == ["预算", "算会", "会议"])
        #expect(LibraryContext.terms("水曜日 OK") == ["水曜", "曜日"])
    }
}
