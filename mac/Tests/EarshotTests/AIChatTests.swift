import Foundation
import Testing
@testable import Earshot

struct ChatMarkdownTests {
    @Test func splitsHeadingsParagraphsAndLists() {
        let text = """
        ## Timeline
        Here's what was **said**:

        - First item
          wrapped on
        - Second
        1. One
        2) Two
        """
        #expect(ChatMarkdown.blocks(text) == [
            .heading("Timeline"),
            .paragraph("Here's what was **said**:"),
            .bullets(["First item wrapped on", "Second"]),
            .numbered(["One", "Two"]),
        ])
    }

    /// Answers like Otter's timeline come as tables.
    @Test func readsTablesAndPadsShortRows() {
        let text = """
        | Date | What happened |
        |------|:-------------:|
        | September 15, 2025 | Refund sent by ACH |
        | January 2026 |
        Text after.
        """
        #expect(ChatMarkdown.blocks(text) == [
            .table(header: ["Date", "What happened"], rows: [["September 15, 2025", "Refund sent by ACH"], ["January 2026", ""]]),
            .paragraph("Text after."),
        ])
    }

    @Test func keepsCodeAndLoneBarsAsTheyAre() {
        #expect(ChatMarkdown.blocks("```\n| a |\n- b\n```") == [.code("| a |\n- b")])
        #expect(ChatMarkdown.blocks("| just one row |") == [.paragraph("just one row")])
        #expect(ChatMarkdown.blocks("#hashtag") == [.paragraph("#hashtag")])
    }

    @Test func inlineMarkdownFallsBackToPlainText() {
        #expect(String(ChatMarkdown.inline("**bold**").characters) == "bold")
        #expect(String(ChatMarkdown.inline("plain").characters) == "plain")
    }
}

struct ChatHistoryTests {
    @Test func keepsTheLastAnsweredExchangesShortened() {
        let history = [
            ChatMessage(question: "Q1", answer: "A1"),
            ChatMessage(question: "Q2", answer: "⚠️ failed"),   // errors aren't context
            ChatMessage(question: "Q3", answer: "a long answer"),
        ]
        #expect(ChatHistory.text(history, limit: 2, answerCharacters: 6) == "Q: Q1\nA: A1\n\nQ: Q3\nA: a long…")
        #expect(ChatHistory.text(history, limit: 1, answerCharacters: 100) == "Q: Q3\nA: a long answer")
        #expect(ChatHistory.text([], limit: 3, answerCharacters: 100).isEmpty)
    }

    /// The AI backend gets the earlier exchanges, so "and after that?" makes sense.
    @Test func theAIBackendSeesTheChatSoFar() async throws {
        let client = PromptRecorder()
        _ = try await ClaudeAnswerer(client: client).answer("And after that?", lines: ["[0:01] Speaker 1: Hi."],
                                                             history: [ChatMessage(question: "When was it sent?", answer: "On **May 2**.")])
        let prompt = try #require(await client.prompts.first)
        #expect(prompt.contains("Earlier in this chat:\nQ: When was it sent?\nA: On **May 2**."))
        #expect(prompt.hasSuffix("Question: And after that?"))
        #expect(await client.systems.first?.contains("Markdown") == true)
    }
}

private actor PromptRecorder: TextCompleting {
    var prompts: [String] = []
    var systems: [String] = []
    func complete(system: String, prompt: String, maxTokens: Int) async throws -> String {
        systems.append(system)
        prompts.append(prompt)
        return "ok"
    }
}

/// Remembers the history each question came with.
private actor HistoryAnswerer: TranscriptAnswering {
    var histories: [[String]] = []
    func answer(_ question: String, lines: [String], history: [ChatMessage]) async throws -> String {
        histories.append(history.map(\.question))
        return "answer to \(question)"
    }
}

@MainActor
struct AIChatStoreTests {
    private func makeStore(_ answerer: any TranscriptAnswering) -> TranscriptStore {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: FileManager.default.temporaryDirectory
                                        .appending(path: "EarshotTests-\(UUID().uuidString)")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(), answerer: answerer)
        store.showTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "Hello.", start: 0)]), from: .system)
        return store
    }

    @Test func followUpsCarryTheChatAndMessagesCanBeDeletedOrAskedAgain() async {
        let answerer = HistoryAnswerer()
        let store = makeStore(answerer)
        await store.ask("First?")
        await store.ask("Second?")
        #expect(await answerer.histories == [[], ["First?"]])

        await store.askAgain(store.session.chat![1].id)
        #expect(store.session.chat?.map(\.question) == ["First?", "Second?"])
        #expect(await answerer.histories.last == ["First?"])   // not its own earlier answer

        store.deleteChatMessage(store.session.chat![0].id)
        #expect(store.session.chat?.map(\.question) == ["Second?"])
        store.deleteChatMessage(store.session.chat![0].id)
        #expect(store.session.chat == nil)
    }

    /// The chat's model menu sets the same switch as Settings; backends not set up aren't offered as ready.
    @Test func choosingTheModel() {
        let store = makeStore(FakeAnswerer())
        store.findTool = { $0 == .codex ? URL(fileURLWithPath: "/usr/bin/true") : nil }
        #expect(store.isAIBackendReady(.codex) && !store.isAIBackendReady(.claudeCode) && !store.isAIBackendReady(.apiKey))
        store.chooseAI(.codex)
        #expect(store.useClaudeForAI && store.aiBackend == .codex && store.aiPlace == .cloud(.codex))
        store.chooseAI(nil)
        #expect(!store.useClaudeForAI && store.aiPlace == .onDevice)
    }
}
