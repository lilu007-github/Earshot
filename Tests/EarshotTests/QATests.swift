import Foundation
import Testing
@testable import Earshot

struct TranscriptContextTests {
    @Test func linesHaveTimesSpeakersAndTranslations() {
        let start = Date(timeIntervalSince1970: 1_000)
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        var session = TranscriptSession()
        session.startedAt = start
        session.speakers[key] = Speaker(number: 1, name: "Host")
        session.entries = [TranscriptEntry(speaker: key, startedAt: start.addingTimeInterval(75), text: "えーと、会議です。",
                                           lastUpdate: start, spokenLanguage: .japanese)]
        session.applyTranslation("是会议。", of: "会議です。", to: session.entries[0].id)
        #expect(TranscriptContext.lines(for: session) == ["[1:15] Host: 会議です。（是会议。）"])
    }

    @Test func shortTranscriptsAreKeptWhole() {
        let lines = ["a one", "b two"]
        #expect(TranscriptContext.relevant(lines, to: "anything", budget: 1_000) == lines)
    }

    @Test func longTranscriptsKeepTheRelevantLinesInOrder() {
        var lines = (0..<40).map { "[0:\($0)] Speaker 1: 今天天气不错，我们聊点别的事情。\($0)" }
        lines[7] = "[0:07] Speaker 2: 预算报告周五之前交给财务部。"
        lines[30] = "[0:30] Speaker 1: 预算还需要再增加一些。"
        let chosen = TranscriptContext.relevant(lines, to: "预算报告什么时候交？", budget: 80)
        #expect(chosen.first == lines[7])
        #expect(chosen.contains(lines[30]))
        #expect(chosen.reduce(0) { $0 + $1.count + 1 } <= 80)
        let positions = chosen.compactMap { lines.firstIndex(of: $0) }
        #expect(positions == positions.sorted())
    }
}

/// Answers with the number of lines it was given.
struct FakeAnswerer: TranscriptAnswering {
    func answer(_ question: String, lines: [String]) async throws -> String {
        "\(question) → \(lines.count) lines"
    }
}

@MainActor
struct AskStoreTests {
    @Test func savesQuestionsAndAnswers() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer(), answerer: FakeAnswerer())
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.handle(.committed([.init(speaker: 0, text: "Hello.", start: 0)]), from: .system)

        await store.ask("  What?  ")
        await store.ask("   ")   // ignored
        #expect(store.session.chat?.map(\.question) == ["What?"])
        #expect(store.session.chat?.first?.answer == "What? → 1 lines")
        #expect(!store.isAnswering)
        #expect(SessionLibrary(directory: directory).sessions.first?.chat?.count == 1)

        store.clearChat()
        #expect(store.session.chat == nil)
    }
}

/// Apple's real on-device model; needs Apple Intelligence.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct OnDeviceAnswererIntegrationTests {
    @Test(.timeLimit(.minutes(2)))
    func answersFromTheTranscript() async throws {
        let lines = [
            "[0:01] Speaker 1: もしもし、今ちょっと話せますか。（打扰一下，现在可以聊一会儿吗？）",
            "[0:03] Speaker 2: はい、大丈夫ですよ。（好的，没关系。）",
            "[0:06] Speaker 1: 来週の会議の時間を変更したいんです。（我想变更下周会议的时间。）",
            "[0:10] Speaker 2: 何曜日がいいですか？（你方便哪一天？）",
            "[0:13] Speaker 1: 水曜日の午後はどうでしょう。（周三下午怎么样？）",
            "[0:16] Speaker 2: 水曜日の午後3時なら空いています。（周三下午3点的话有空。）",
        ]
        let answer = try await OnDeviceAnswerer().answer("会议改到什么时候？", lines: lines)
        #expect(answer.contains("三") || answer.contains("3"), "\(answer)")
    }
}
