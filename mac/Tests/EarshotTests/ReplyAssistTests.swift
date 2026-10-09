import Foundation
import Testing
@testable import Earshot

/// Suggests whatever it is told, recording what it was asked.
actor FakeReplyAssistant: ReplyAssisting {
    private(set) var requests: [(lines: [String], language: TranscriptionLanguage, gloss: TranscriptionLanguage?)] = []
    func suggest(lines: [String], language: TranscriptionLanguage, gloss: TranscriptionLanguage?) async throws -> ReplySuggestion {
        requests.append((lines, language, gloss))
        return ReplySuggestion(reply: "It's Canberra.", meaning: "是堪培拉。")
    }
}

struct ReplyPromptTests {
    @Test func readsTheReplyAndItsMeaning() {
        #expect(ReplyPrompt.parse("REPLY: It's Canberra.\nMEANING: 是堪培拉。") == ReplySuggestion(reply: "It's Canberra.", meaning: "是堪培拉。"))
        #expect(ReplyPrompt.parse("reply:  Sure.  ") == ReplySuggestion(reply: "Sure.", meaning: nil))
        #expect(ReplyPrompt.parse("Just say yes.") == ReplySuggestion(reply: "Just say yes.", meaning: nil))
        #expect(ReplyPrompt.parse("  \n ") == nil)
    }

    @Test func asksInTheConversationsLanguageWithTheMeaning() {
        let both = ReplyPrompt.instructions(language: .english, gloss: .chinese)
        #expect(both.contains("in spoken English") && both.contains("MEANING:") && both.contains("Chinese"))
        #expect(!ReplyPrompt.instructions(language: .chinese, gloss: nil).contains("MEANING:"))
        #expect(both.contains("Never invent facts about Me"))
    }

    @Test func labelsTheUserAndTheOtherSide() {
        let me = SpeakerKey(run: 1, source: .microphone, slot: 0), them = SpeakerKey(run: 1, source: .microphone, slot: 1)
        let entries = (0..<25).map { index in
            TranscriptEntry(speaker: index.isMultiple(of: 2) ? me : them, startedAt: .now, text: "Line \(index).", lastUpdate: .now)
        }
        let lines = ReplyPrompt.lines(for: entries, me: [me])
        #expect(lines.count == ReplyPrompt.maxLines)
        #expect(lines.last == "Me: Line 24.")
        #expect(lines[lines.count - 2] == "Them: Line 23.")
    }
}

@MainActor
struct ReplyAssistStoreTests {
    private func makeStore() -> (TranscriptStore, FakeReplyAssistant) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.translationTarget = .chinese
        let assistant = FakeReplyAssistant()
        store.replyAssistant = assistant
        store.replyAssist = true
        return (store, assistant)
    }

    @Test func courtesiesNeedNoSuggestion() {
        #expect(!TranscriptStore.worthAReply("OK."))
        #expect(!TranscriptStore.worthAReply("Thank you."))
        #expect(TranscriptStore.worthAReply("Why?"))
        #expect(TranscriptStore.worthAReply("What is the capital of Australia"))
        #expect(!TranscriptStore.worthAReply("嗯。"))
        #expect(TranscriptStore.worthAReply("你什么时候方便？"))
    }

    /// "This Is Me" makes one speaker the user and no one else; without it, with both sources, the microphone is.
    @Test func knowsWhoTheUserIs() {
        let (store, _) = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "Hello, how can I help you today?", start: 0)]), from: .microphone)
        store.handle(.committed([.init(speaker: 1, text: "I can't log in.", start: 3)]), from: .microphone)
        #expect(store.meSpeakers.isEmpty && store.replyAssistNeedsMe)
        let me = SpeakerKey(run: store.run, source: .microphone, slot: 1)
        store.markAsMe(me)
        #expect(store.meSpeakers == [me])
        store.markAsMe(SpeakerKey(run: store.run, source: .microphone, slot: 0))
        #expect(store.meSpeakers == [SpeakerKey(run: store.run, source: .microphone, slot: 0)])
    }

    /// When the other side finishes a question, the user gets a suggestion in the conversation's language with
    /// its meaning; their own turns and courtesies ask nothing.
    @Test func suggestsAfterTheOtherSideFinishes() async throws {
        let (store, assistant) = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "Thanks for calling, how can I help?", start: 0)]), from: .system)
        store.handle(.committed([.init(speaker: 0, text: "I have a question about my account.", start: 3)]), from: .microphone)
        try await Task.sleep(for: .milliseconds(1600))
        #expect(await assistant.requests.isEmpty)   // the user spoke last

        store.handle(.committed([.init(speaker: 0, text: "Sure. What is the capital of Australia?", start: 8)]), from: .system)
        for _ in 0..<40 where store.replySuggestion == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(store.replySuggestion == ReplySuggestion(reply: "It's Canberra.", meaning: "是堪培拉。"))
        let request = try #require(await assistant.requests.last)
        #expect(request.language == .english && request.gloss == .chinese)
        #expect(request.lines.last == "Them: Sure. What is the capital of Australia?")
        #expect(request.lines.contains("Me: I have a question about my account."))

        store.handle(.committed([.init(speaker: 0, text: "OK.", start: 15)]), from: .system)
        try await Task.sleep(for: .milliseconds(1600))
        #expect(await assistant.requests.count == 1)
    }

    @Test func turningItOffClearsTheSuggestion() {
        let (store, _) = makeStore()
        store.replySuggestion = ReplySuggestion(reply: "x", meaning: nil)
        store.replyAssist = false
        #expect(store.replySuggestion == nil)
    }
}

/// Real models answer a knowledge question in the call: the user's Claude subscription and Apple's model.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct ReplyAssistIntegrationTests {
    let lines = ["Them: Thanks for calling the travel desk.", "Me: Hi, I'm planning a trip to Australia.",
                 "Them: Great. Quick question before we book: what is the capital city of Australia?"]

    @Test(.timeLimit(.minutes(3)))
    func claudeCodeSuggestsACorrectReply() async throws {
        guard let tool = CommandLineCompleter.find("claude") else { return }
        let assistant = AIReplyAssistant(client: CommandLineCompleter(tool: .claudeCode(model: "haiku"), executable: tool))
        let suggestion = try await assistant.suggest(lines: lines, language: .english, gloss: .chinese)
        #expect(suggestion.reply.lowercased().contains("canberra"), "\(suggestion)")
        #expect(suggestion.meaning?.contains("堪培拉") == true, "\(suggestion)")
    }

    /// The quick Codex model the reply suggestions use by default works with the user's ChatGPT account.
    @Test(.timeLimit(.minutes(3)))
    func codexQuickModelSuggestsACorrectReply() async throws {
        guard let tool = CommandLineCompleter.find("codex") else { return }
        let client = CommandLineCompleter(tool: .codex(model: CodexModels.fastReplyModel, effort: "low"), executable: tool)
        let suggestion = try await AIReplyAssistant(client: client).suggest(lines: lines, language: .english, gloss: .chinese)
        #expect(suggestion.reply.lowercased().contains("canberra"), "\(suggestion)")
    }

    @Test(.timeLimit(.minutes(2)))
    func appleIntelligenceSuggestsAReply() async throws {
        guard AppleIntelligenceUnavailable.current == nil else { return }
        let suggestion = try await OnDeviceReplyAssistant().suggest(lines: lines, language: .english, gloss: .chinese)
        #expect(suggestion.reply.lowercased().contains("canberra"), "\(suggestion)")
    }
}
