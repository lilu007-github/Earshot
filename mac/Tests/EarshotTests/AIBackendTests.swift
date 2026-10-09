import Foundation
import Testing
@testable import Earshot

/// Fake command-line tools: small shell scripts that behave like claude and codex.
struct CommandLineCompleterTests {
    private func script(_ body: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "tool")
        try ("#!/bin/sh\n" + body).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path())
        return url
    }

    @Test func claudeCodeGetsTheSystemPromptAsAnOptionAndThePromptOnStandardInput() async throws {
        // Prints its arguments, then what it read.
        let tool = try script(#"for a in "$@"; do printf '[%s]' "$a"; done; echo; cat"#)
        let completer = CommandLineCompleter(tool: .claudeCode(model: "haiku"), executable: tool)
        let reply = try await completer.complete(system: "Be brief.", prompt: "Hello there", maxTokens: 10)
        #expect(reply.contains("[-p][--system-prompt][Be brief.][--model][haiku][--tools][]"))
        #expect(reply.contains("[--setting-sources][]"))
        #expect(reply.hasSuffix("Hello there"))
    }

    @Test func codexAnswersInAFileAndGetsTheInstructionsInThePrompt() async throws {
        // Finds the --output-last-message path and writes what it read there; prints noise on stdout.
        let tool = try script(#"""
            out=""; prev=""
            for a in "$@"; do [ "$prev" = "--output-last-message" ] && out="$a"; prev="$a"; done
            cat > "$out"; echo "tokens used 15,000"
            """#)
        let completer = CommandLineCompleter(tool: .codex(model: nil, effort: nil), executable: tool)
        let reply = try await completer.complete(system: "Translate.", prompt: "Hi", maxTokens: 10)
        #expect(reply == "Instructions:\nTranslate.\n\nHi")
    }

    @Test func reportsFailuresWithTheToolsMessage() async throws {
        let tool = try script("echo 'Not logged in. Run claude login.' >&2; exit 1")
        let completer = CommandLineCompleter(tool: .claudeCode(model: "sonnet"), executable: tool)
        do {
            _ = try await completer.complete(system: "", prompt: "x", maxTokens: 10)
            Issue.record("expected a failure")
        } catch {
            #expect(error.localizedDescription.contains("Not logged in"))
            #expect(error.localizedDescription.hasPrefix("claude"))
        }
    }

    /// A tool that exits without reading its input (not signed in, crashed) used to end Earshot with SIGPIPE.
    /// A prompt larger than the pipe's buffer makes the write certain to hit the closed pipe.
    @Test func survivesAToolThatExitsWithoutReading() async throws {
        let tool = try script("echo 'Not logged in.' >&2; exit 1")
        let completer = CommandLineCompleter(tool: .claudeCode(model: "sonnet"), executable: tool)
        let longPrompt = String(repeating: "Transcript line. ", count: 100_000)
        await #expect(throws: CommandLineCompleter.Failure.self) {
            _ = try await completer.complete(system: "", prompt: longPrompt, maxTokens: 10)
        }
    }

    @Test func stopsAToolThatHangs() async throws {
        let tool = try script("sleep 30")
        let completer = CommandLineCompleter(tool: .claudeCode(model: "sonnet"), executable: tool, timeout: .milliseconds(300))
        let start = Date.now
        await #expect(throws: CommandLineCompleter.Failure.self) {
            _ = try await completer.complete(system: "", prompt: "x", maxTokens: 10)
        }
        #expect(Date.now.timeIntervalSince(start) < 10)
    }

    @Test func findsToolsInTheUsualPlaces() throws {
        let tool = try script("exit 0")
        let folder = tool.deletingLastPathComponent()
        #expect(CommandLineCompleter.find("tool", in: [URL(fileURLWithPath: "/nonexistent"), folder]) == tool)
        #expect(CommandLineCompleter.find("nope", in: [folder]) == nil)
    }
}

@MainActor
struct AIBackendChoiceTests {
    @Test func theChosenBackendDecidesWhoAnswers() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.findTool = { $0 == .claudeCode ? URL(fileURLWithPath: "/tmp/claude") : nil }
        #expect(store.aiBackend == .apiKey)
        #expect(store.aiClient == nil)                       // no key yet
        store.claudeAPIKey = "sk-test"
        #expect(store.aiClient is ClaudeClient)
        store.aiBackend = .claudeCode
        store.claudeModel = .haiku
        let completer = store.aiClient as? CommandLineCompleter
        #expect(completer?.executable.path() == "/tmp/claude")
        if case .claudeCode(let model)? = completer?.tool { #expect(model == "haiku") } else { Issue.record("not Claude Code") }
        store.aiBackend = .codex
        #expect(store.aiClient == nil)                       // codex isn't installed in this test
    }

    /// A key entered for polishing alone must not send transcripts anywhere else: summaries, questions, Ask All
    /// Transcripts, and the speaking coach all stay on-device until "Summaries and Questions" is turned on.
    @Test func onlyTheSummariesSwitchSendsTranscriptsToTheAI() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.claudeAPIKey = "sk-test"
        #expect(store.aiClient is ClaudeClient)
        #expect(!store.useClaudeForAI)
        #expect(store.aiClientForAnswers == nil)
        #expect(store.activeCoach is OnDeviceSpeakingCoach)
        #expect(store.activeLibraryAnswerer is OnDeviceLibraryAnswerer)
        #expect(store.activeChapterTitler is OnDeviceChapterTitler)

        store.useClaudeForAI = true
        #expect(store.activeCoach is AISpeakingCoach)
        #expect(store.activeLibraryAnswerer is AILibraryAnswerer)
        #expect(store.activeSummarizer is ClaudeSummarizer)
        #expect(store.activeAnswerer is ClaudeAnswerer)
    }
}

/// The real tools on this Mac, signed in with the user's subscriptions.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct SubscriptionToolIntegrationTests {
    @Test(.timeLimit(.minutes(3)))
    func claudeCodeAnswers() async throws {
        guard let tool = CommandLineCompleter.find("claude") else { return }
        let reply = try await CommandLineCompleter(tool: .claudeCode(model: "haiku"), executable: tool)
            .complete(system: "Translate into Simplified Chinese. Output only the translation.",
                      prompt: "Let's move the review to Wednesday.", maxTokens: 100)
        #expect(reply.contains("周三") || reply.contains("星期三"), "reply: \(reply)")
    }

    @MainActor
    @Test(.timeLimit(.minutes(3)))
    func summariesAndPolishingWorkThroughClaudeCode() async throws {
        guard CommandLineCompleter.find("claude") != nil else { return }
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.showTranslation = false
        store.aiBackend = .claudeCode
        store.claudeModel = .haiku
        store.useClaudeForAI = true
        store.handle(.committed([.init(speaker: 0, text: "Can we move the design review to Wednesday afternoon?", start: 0)]), from: .system)
        store.handle(.committed([.init(speaker: 1, text: "Sure, three o'clock works. I'll book the big room.", start: 5)]), from: .system)
        await store.summarize()
        #expect(store.summaryError == nil, "\(store.summaryError ?? "")")
        let summary = try #require(store.session.summary)
        #expect(!summary.overview.isEmpty)
        print("Claude Code summary:", summary.overview, summary.actionItems ?? [])

        let polisher = ClaudePolisher(client: try #require(store.aiClient))
        let polished = try await polisher.polish([PolishItem(id: 7, speaker: "Kim", original: "I'll book the big room.",
                                                             draft: "我会预订大房间。")], context: [], into: .chinese)
        #expect(polished[7]?.isEmpty == false)
        print("Claude Code polish:", polished)
    }

    @Test(.timeLimit(.minutes(3)))
    func codexAnswers() async throws {
        guard let tool = CommandLineCompleter.find("codex") else { return }
        let reply = try await CommandLineCompleter(tool: .codex(model: nil, effort: nil), executable: tool)
            .complete(system: "Translate into Simplified Chinese. Output only the translation.",
                      prompt: "Let's move the review to Wednesday.", maxTokens: 100)
        #expect(reply.contains("周三") || reply.contains("星期三"), "reply: \(reply)")
    }
}

/// Before sending, the Ask and coach panels say where the request is processed.
@MainActor
struct AIPlaceTests {
    @Test func saysWhereRequestsGo() {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: FileManager.default.temporaryDirectory
                                        .appending(path: "EarshotTests-\(UUID().uuidString)")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.findTool = { _ in URL(fileURLWithPath: "/usr/bin/true") }
        store.aiBackend = .codex
        store.useClaudeForAI = false
        #expect(store.aiPlace == .onDevice)   // a backend that's set up isn't used without the switch
        store.useClaudeForAI = true
        #expect(store.aiPlace == .cloud(.codex))
        #expect(store.aiPlace.note.contains("ChatGPT") && store.aiPlace.note.contains("leave this Mac"))
        #expect(AIPlace.onDevice.note.contains("nothing is sent"))
    }
}

/// Codex's model and effort can be chosen; nothing chosen leaves the user's own Codex settings in charge.
struct CodexModelTests {
    private let folder = URL(fileURLWithPath: "/tmp/w"), out = URL(fileURLWithPath: "/tmp/o.txt")

    @Test func passesTheModelAndEffortOnlyWhenChosen() {
        let plain = CommandLineCompleter(tool: .codex(model: nil, effort: nil), executable: URL(fileURLWithPath: "/x"))
            .arguments(system: "", workingDirectory: folder, outputFile: out)
        #expect(!plain.contains("-m") && !plain.contains("-c"))
        let quick = CommandLineCompleter(tool: .codex(model: "gpt-5.6-luna", effort: "low"), executable: URL(fileURLWithPath: "/x"))
            .arguments(system: "", workingDirectory: folder, outputFile: out)
        #expect(quick.contains("-m") && quick.contains("gpt-5.6-luna"))
        #expect(quick.contains("model_reasoning_effort=\"low\""))
        #expect(quick.last == "-")
    }

    @Test func readsTheModelsCodexLists() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "codex-models-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try #"{"models": [{"slug": "gpt-a", "visibility": "list"}, {"slug": "hidden", "visibility": "hide"}, {"slug": "gpt-b"}]}"#
            .write(to: file, atomically: true, encoding: .utf8)
        #expect(CodexModels.available(from: file) == ["gpt-a", "gpt-b"])
        #expect(CodexModels.available(from: URL(fileURLWithPath: "/nonexistent.json")).isEmpty)
    }
}

/// Reply suggestions use their own quick model, behind the same consent switch as other answers.
@MainActor
struct ReplyModelTests {
    private func makeStore() -> TranscriptStore {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: FileManager.default.temporaryDirectory
                                        .appending(path: "EarshotTests-\(UUID().uuidString)")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.findTool = { _ in URL(fileURLWithPath: "/usr/bin/true") }
        store.codexModelList = { [CodexModels.fastReplyModel, "gpt-6-astra"] }
        return store
    }

    private func tool(_ client: (any TextCompleting)?) -> CommandLineCompleter.Tool? {
        (client as? CommandLineCompleter)?.tool
    }

    @Test func defaultsToTheQuickModels() {
        let store = makeStore()
        store.useClaudeForAI = true
        store.aiBackend = .codex
        if case .codex(let model, let effort)? = tool(store.aiClientForReplies) {
            #expect(model == CodexModels.fastReplyModel && effort == "low")
        } else { Issue.record("expected Codex") }
        if case .codex(let model, let effort)? = tool(store.aiClient) {
            #expect(model == nil && effort == nil)   // everything else follows the user's Codex settings
        } else { Issue.record("expected Codex") }
        store.aiBackend = .claudeCode
        if case .claudeCode(let model)? = tool(store.aiClientForReplies) {
            #expect(model == ClaudeClient.Model.haiku.claudeCodeAlias)
        } else { Issue.record("expected Claude Code") }
    }

    @Test func sameAsAboveFollowsTheMainChoice() {
        let store = makeStore()
        store.useClaudeForAI = true
        store.aiBackend = .codex
        store.codexModel = "gpt-6-astra"
        store.replyCodexModel = ""
        if case .codex(let model, let effort)? = tool(store.aiClientForReplies) {
            #expect(model == "gpt-6-astra" && effort == nil)
        } else { Issue.record("expected Codex") }
        store.aiBackend = .claudeCode
        store.claudeModel = .opus
        store.replyClaudeModel = nil
        if case .claudeCode(let model)? = tool(store.aiClientForReplies) {
            #expect(model == ClaudeClient.Model.opus.claudeCodeAlias)
        } else { Issue.record("expected Claude Code") }
    }

    /// A quick model Codex no longer lists falls back to the model above rather than failing every suggestion;
    /// an unreadable list keeps the choice.
    @Test func aRetiredQuickModelFallsBack() {
        let store = makeStore()
        store.useClaudeForAI = true
        store.aiBackend = .codex
        store.codexModelList = { ["gpt-7"] }
        if case .codex(let model, let effort)? = tool(store.aiClientForReplies) {
            #expect(model == nil && effort == nil)
        } else { Issue.record("expected Codex") }
        store.codexModelList = { [] }
        if case .codex(let model, _)? = tool(store.aiClientForReplies) {
            #expect(model == CodexModels.fastReplyModel)
        } else { Issue.record("expected Codex") }
    }

    @Test func needsTheConsentSwitch() {
        let store = makeStore()
        store.aiBackend = .codex
        store.useClaudeForAI = false
        #expect(store.aiClientForReplies == nil)
    }
}

/// Tool failures read as a sentence the user can act on, never as the raw error output with the prompt in it.
struct ToolFailureMessageTests {
    @Test func explainsAModelTheChatGPTAccountCantUse() {
        let codex = """
        user
        Them: my account number is 12345
        warning: Model metadata for `gpt-6.1-sol` not found. Defaulting to fallback metadata; this can degrade performance and cause issues.
        ERROR: {"type":"error","status":400,"error":{"type":"invalid_request_error","message":"The 'gpt-6.1-sol' model is not supported when using Codex with a ChatGPT account."}}
        """
        let message = CommandLineCompleter.failureMessage(tool: "codex", errors: codex)
        #expect(message.contains("ChatGPT account") && message.contains("Settings → AI"))
        #expect(!message.contains("12345") && !message.contains("{"))
    }

    @Test func showsTheServersMessageOnly() {
        let message = CommandLineCompleter.failureMessage(tool: "codex", errors: """
        user
        Them: secret transcript line
        ERROR: {"type":"error","status":429,"error":{"message":"Rate limit reached, try again later."}}
        """)
        #expect(message == "codex failed: Rate limit reached, try again later.")
    }

    @Test func otherwiseOnlyTheLastLine() {
        let message = CommandLineCompleter.failureMessage(tool: "claude", errors: "Them: secret transcript line\nNot logged in. Run claude login.\n")
        #expect(message == "claude failed: Not logged in. Run claude login.")
        #expect(CommandLineCompleter.failureMessage(tool: "claude", errors: "").contains("no details"))
    }
}

/// A chosen main Codex model the account can no longer use falls back to Codex's own setting.
@MainActor
struct UnavailableCodexModelTests {
    @Test func theMainModelFallsBackToCodexsOwnSetting() {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: FileManager.default.temporaryDirectory
                                        .appending(path: "EarshotTests-\(UUID().uuidString)")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.findTool = { _ in URL(fileURLWithPath: "/usr/bin/true") }
        store.codexModelList = { ["gpt-6-astra", "gpt-5.6-luna"] }
        store.aiBackend = .codex
        store.useClaudeForAI = true
        store.codexModel = "gpt-6.1-sol"
        store.replyCodexModel = "gpt-6.1-sol"
        #expect(!store.isCodexModelUsable("gpt-6.1-sol") && store.usableCodexModel == nil)
        if case .codex(let model, _)? = (store.aiClient as? CommandLineCompleter)?.tool { #expect(model == nil) } else { Issue.record("expected Codex") }
        if case .codex(let model, let effort)? = (store.aiClientForReplies as? CommandLineCompleter)?.tool {
            #expect(model == nil && effort == nil)
        } else { Issue.record("expected Codex") }
        store.codexModel = "gpt-6-astra"
        #expect(store.usableCodexModel == "gpt-6-astra")
    }
}
