import Foundation
import Testing
@testable import Earshot

/// Answers requests to api.anthropic.com from the test instead of the network.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var lastBody: Data?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastRequest = request
        Self.lastBody = request.httpBody ?? request.httpBodyStream.map { stream in
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            return data
        }
        let (status, data) = Self.handler?(request) ?? (500, Data())
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }
}

@Suite(.serialized)
struct ClaudeClientTests {
    @Test func sendsAMessagesRequestAndReadsTheText() async throws {
        StubProtocol.handler = { _ in
            (200, Data(#"{"content":[{"type":"text","text":"你好"},{"type":"text","text":"！"}]}"#.utf8))
        }
        let client = ClaudeClient(apiKey: "sk-test", model: .haiku, session: StubProtocol.session)
        let reply = try await client.complete(system: "Be brief.", prompt: "Hello", maxTokens: 100)
        #expect(reply == "你好！")
        let request = try #require(StubProtocol.lastRequest)
        #expect(request.url == ClaudeClient.endpoint)
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-test")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        let data = try #require(StubProtocol.lastBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["model"] as? String == "claude-haiku-4-5-20251001")
        #expect(body["system"] as? String == "Be brief.")
        #expect(body["max_tokens"] as? Int == 100)
        #expect((body["messages"] as? [[String: String]])?.first == ["role": "user", "content": "Hello"])
    }

    @MainActor
    @Test func summariesAndAnswersCanComeFromClaude() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.showTranslation = false
        store.claudeSession = StubProtocol.session
        store.handle(.committed([.init(speaker: 0, text: "Let's ship on Friday.", start: 0)]), from: .system)
        StubProtocol.handler = { _ in
            let summary = #"{"overview":"决定周五发布。","keyPoints":["周五发布"],"actionItems":[],"vocabulary":[{"term":"ship","meaning":"发布"}]}"#
            let reply = ["content": [["type": "text", "text": summary]]]
            return (200, try! JSONSerialization.data(withJSONObject: reply))
        }

        await store.summarize()   // no key yet: the on-device (fake) summarizer
        #expect(store.session.summary?.overview.hasPrefix("共") == true)
        store.claudeAPIKey = "sk-test"
        store.useClaudeForAI = true
        await store.summarize()
        #expect(store.session.summary?.overview == "决定周五发布。")
        #expect(store.session.summary?.vocabulary.map(\.term) == ["ship"])

        StubProtocol.handler = { _ in (200, Data(#"{"content":[{"type":"text","text":" Friday (0:00). "}]}"#.utf8)) }
        await store.ask("When do we ship?")
        #expect(store.session.chat?.last?.answer == "Friday (0:00).")
        let body = try #require(StubProtocol.lastBody.flatMap { String(data: $0, encoding: .utf8) })
        #expect(body.contains("When do we ship?") && body.contains("ship on Friday"))
    }

    @Test func reportsAPIErrors() async {
        StubProtocol.handler = { _ in
            (401, Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8))
        }
        let client = ClaudeClient(apiKey: "bad", model: .sonnet, session: StubProtocol.session)
        await #expect(throws: ClaudeClient.APIError.self) { _ = try await client.complete(system: "", prompt: "x") }
        do { _ = try await client.complete(system: "", prompt: "x") } catch {
            #expect(error.localizedDescription.contains("invalid x-api-key"))
        }
    }
}

struct ClaudeSummaryTests {
    @Test func parsesASummaryAndAddsTheStyle() {
        let draft = ClaudeSummarizer.parse("""
            ```json
            {"overview": "A sync.", "keyPoints": ["One"], "actionItems": ["Kim ships"], "vocabulary": [{"term": "会議", "meaning": "meeting"}, {"term": 3}]}
            ```
            """)
        #expect(draft == SummaryDraft(overview: "A sync.", keyPoints: ["One"], actionItems: ["Kim ships"],
                                      vocabulary: [.init(term: "会議", meaning: "meeting")]))
        #expect(ClaudeSummarizer.parse("no json") == nil)
        #expect(ClaudeSummarizer.system(in: .english, style: .lecture).hasSuffix(SummaryStyle.lecture.focus(in: .english)!))
    }
}

struct ClaudePolisherTests {
    @Test func parsesTheReplyEvenWithFences() {
        let reply = """
        Here you go:
        ```json
        [{"id": 3, "translation": " 我们周三开会。 "}, {"id": "4", "translation": "好的"}, {"id": 5, "translation": ""}]
        ```
        """
        #expect(ClaudePolisher.parse(reply) == [3: "我们周三开会。", 4: "好的"])
        #expect(ClaudePolisher.parse("sorry") == [:])
    }

    @Test func thePromptGivesContextWithoutDrafts() throws {
        let context = [PolishItem(id: 0, speaker: "Kim", original: "About the review…", draft: "关于评审……")]
        let items = [PolishItem(id: 1, speaker: "Ravi", original: "Move it to Wednesday.", draft: "把它移到星期三。")]
        let prompt = ClaudePolisher.prompt(items, context: context)
        #expect(prompt.contains("About the review"))
        #expect(!prompt.contains("关于评审"))
        #expect(prompt.contains("把它移到星期三"))
        #expect(ClaudePolisher.system(for: .chinese).contains("Simplified Chinese"))
    }
}

private struct EmptyPolisher: TranslationPolishing {
    func polish(_ items: [PolishItem], context: [PolishItem], into target: TranscriptionLanguage) async throws -> [Int: String] { [:] }
}

private actor FakePolisher: TranslationPolishing {
    var batches: [[PolishItem]] = []
    func polish(_ items: [PolishItem], context: [PolishItem], into target: TranscriptionLanguage) async throws -> [Int: String] {
        batches.append(items)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.id, "✨" + $0.draft) })
    }
}

@MainActor
struct PolishStoreTests {
    private func makeStore(_ polisher: FakePolisher) -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.makePolisher = { polisher }
        store.showTranslation = true
        store.removeSpeakerEcho = false
        return store
    }

    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func polishesFinishedParagraphsAndRedoesEditedOnes() async {
        let polisher = FakePolisher()
        let store = makeStore(polisher)
        store.polishWithClaude = true
        store.handle(.committed([.init(speaker: 0, text: "Hello there.", start: 0)]), from: .system)
        store.handle(.committed([.init(speaker: 1, text: "Hi.", start: 5)]), from: .system)
        await wait { store.session.entries.allSatisfy { $0.translationPolished == true } }
        #expect(store.session.entries.map(\.translation) == ["✨[en→zh] Hello there.", "✨[en→zh] Hi."])

        store.updateText(of: store.session.entries[1].id, to: "Hi, Kim.")
        await wait { store.session.entries[1].translation == "✨[en→zh] Hi, Kim." }
        #expect(store.session.entries[1].translationPolished == true)
        #expect(store.session.entries[0].translation == "✨[en→zh] Hello there.")   // not sent again
    }

    @Test func anUnreadableAnswerLeavesParagraphsUnpolished() async throws {
        let store = makeStore(FakePolisher())
        store.makePolisher = { EmptyPolisher() }
        store.polishWithClaude = true
        store.handle(.committed([.init(speaker: 0, text: "Hello there.", start: 0)]), from: .system)
        await wait { store.translationError != nil }
        #expect(store.session.entries[0].translationPolished == nil)
        #expect(store.session.entries[0].translation == "[en→zh] Hello there.")
    }

    @Test func staysLocalWhenOff() async throws {
        let polisher = FakePolisher()
        let store = makeStore(polisher)
        store.handle(.committed([.init(speaker: 0, text: "Hello there.", start: 0)]), from: .system)
        await wait { store.session.entries[0].translation != nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(await polisher.batches.isEmpty)
        #expect(store.session.entries[0].translationPolished == nil)
    }
}

/// Uses the real keychain entry (and puts back whatever was there), so it only runs on request.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct ClaudeKeychainTests {
    @Test func savesLoadsAndRemovesTheKey() {
        let previous = ClaudeKeychain.load()
        defer { ClaudeKeychain.save(previous ?? "") }
        #expect(ClaudeKeychain.save("sk-ant-test-123"))
        #expect(ClaudeKeychain.load() == "sk-ant-test-123")
        #expect(ClaudeKeychain.save(""))
        #expect(ClaudeKeychain.load() == nil)
    }
}
