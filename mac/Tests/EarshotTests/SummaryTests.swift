import Foundation
import Testing
@testable import Earshot

struct SummaryInputTests {
    @Test func linesCarrySpeakerCleanTextAndTranslation() {
        var session = TranscriptSession()
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.speakers[key] = Speaker(number: 1, name: "Host")
        session.entries = [
            TranscriptEntry(speaker: key, startedAt: .now, text: "えーと、会議です。", lastUpdate: .now, spokenLanguage: .japanese),
            TranscriptEntry(speaker: key, startedAt: .now, text: "Um.", lastUpdate: .now, spokenLanguage: .english),
        ]
        session.applyTranslation("是会议。", of: "会議です。", to: session.entries[0].id)
        #expect(SummaryInput.lines(for: session) == ["Host: 会議です。（是会议。）"])
    }

    @Test func chunksStayUnderTheLimitWithoutSplittingLines() {
        let lines = (1...10).map { "line \($0) " + String(repeating: "x", count: 40) }   // about 48 characters each
        let chunks = SummaryInput.chunks(lines, maxCharacters: 120)
        #expect(chunks.flatMap { $0 } == lines)
        #expect(chunks.allSatisfy { $0.joined(separator: "\n").count <= 120 })
        #expect(chunks.count == 5)
    }

    @Test func splitsALineThatIsTooLongOnItsOwn() {
        let chunks = SummaryInput.chunks([String(repeating: "あ", count: 250)], maxCharacters: 100)
        #expect(chunks.map { $0.map(\.count) } == [[100], [100], [50]])
    }

    @Test func emptyInputHasNoChunks() {
        #expect(SummaryInput.chunks([], maxCharacters: 100).isEmpty)
    }
}

struct TranscriptSummaryTests {
    @Test func keepsOnlyVocabularyThatWasSaid() {
        let draft = SummaryDraft(
            overview: "  讨论改会议时间。 ",
            keyPoints: ["改到周三下午", "", "改到周三下午", " 三点有空 "],
            vocabulary: [.init(term: "会議", meaning: "会议"), .init(term: "都合", meaning: "方便"),
                         .init(term: "会議", meaning: "会议"), .init(term: "午後", meaning: ""),
                         .init(term: "空いています", meaning: "有空")])
        let summary = TranscriptSummary.make(from: draft, source: "会議の時間。午後3時なら空いています。", entryCount: 6)
        #expect(summary.overview == "讨论改会议时间。")
        #expect(summary.keyPoints == ["改到周三下午", "三点有空"])
        #expect(summary.vocabulary.map(\.term) == ["会議", "空いています"])   // 都合 was never said; 午後 has no meaning
        #expect(summary.entryCount == 6)
    }

    @Test func tidiesActionItems() {
        let draft = SummaryDraft(overview: "x", keyPoints: [], actionItems: [" 小李周五前发报告 ", "", "小李周五前发报告", "我预订会议室"],
                                 vocabulary: [])
        let summary = TranscriptSummary.make(from: draft, source: "", entryCount: 1)
        #expect(summary.actionItems == ["小李周五前发报告", "我预订会议室"])
    }

    @Test func summariesSavedBeforeActionItemsStillLoad() throws {
        let json = #"{"overview":"o","keyPoints":[],"vocabulary":[],"createdAt":"2026-09-30T12:00:00Z","entryCount":1}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let summary = try decoder.decode(TranscriptSummary.self, from: Data(json.utf8))
        #expect(summary.actionItems == nil)
    }

    @Test func capsTheVocabulary() {
        let words = (1...20).map { "word\($0)" }
        let draft = SummaryDraft(overview: "x", keyPoints: [], vocabulary: words.map { .init(term: $0, meaning: "词") })
        let summary = TranscriptSummary.make(from: draft, source: words.joined(separator: " "), entryCount: 1)
        #expect(summary.vocabulary.count == TranscriptSummary.maxVocabulary)
    }

    @Test func outdatedOnceParagraphsAreAdded() {
        var session = TranscriptSession()
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.entries = [TranscriptEntry(speaker: key, startedAt: .now, text: "a", lastUpdate: .now)]
        #expect(!session.summaryIsOutdated)
        session.summary = TranscriptSummary(overview: "o", keyPoints: [], vocabulary: [], createdAt: .now, entryCount: 1)
        #expect(!session.summaryIsOutdated)
        session.entries.append(TranscriptEntry(speaker: key, startedAt: .now, text: "b", lastUpdate: .now))
        #expect(session.summaryIsOutdated)
    }
}

/// Returns a fixed draft, or fails.
struct FakeSummarizer: Summarizing {
    var failure: TranslatorError?

    func summarize(lines: [String], in language: TranscriptionLanguage, style: SummaryStyle,
                   progress: @escaping @Sendable (Int, Int) -> Void) async throws -> SummaryDraft {
        progress(0, 1)
        if let failure { throw failure }
        let styleNote = style == .general ? "" : "[\(style.rawValue)]"
        return SummaryDraft(overview: "共 \(lines.count) 行（\(language.rawValue)）。" + styleNote, keyPoints: ["要点"],
                            vocabulary: [.init(term: "会議", meaning: "会议")])
    }
}

@MainActor
struct TranscriptStoreSummaryTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    private func store(_ summarizer: FakeSummarizer) -> TranscriptStore {
        let library = SessionLibrary(directory: directory)
        var session = TranscriptSession()
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.entries = [
            TranscriptEntry(speaker: key, startedAt: .now, text: "会議です。", lastUpdate: .now, spokenLanguage: .japanese),
            TranscriptEntry(speaker: key, startedAt: .now, text: "はい。", lastUpdate: .now, spokenLanguage: .japanese),
        ]
        library.save(session)
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: FakeTranslator(), summarizer: summarizer)
        store.showTranslation = false
        store.open(session.id)
        return store
    }

    @Test func summarizesAndSavesTheSummary() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = store(FakeSummarizer())
        await store.summarize()

        #expect(store.session.summary?.overview == "共 2 行（chinese）。")
        #expect(store.session.summary?.vocabulary.map(\.term) == ["会議"])
        #expect(store.session.summary?.entryCount == 2)
        #expect(!store.isSummarizing)
        #expect(SessionLibrary(directory: directory).sessions.first?.summary?.overview == "共 2 行（chinese）。")
    }

    @Test func reportsSummaryErrors() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = store(FakeSummarizer(failure: .unsupported(.japanese, .chinese)))
        await store.summarize()
        #expect(store.session.summary == nil)
        #expect(store.summaryError != nil)
        #expect(!store.isSummarizing)
    }
}

/// Uses Apple's real on-device model; needs Apple Intelligence.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"), .serialized)
struct OnDeviceSummarizerIntegrationTests {
    private let lines = [
        "Speaker 1: もしもし、今ちょっと話せますか。（打扰一下，现在可以聊一会儿吗？）",
        "Speaker 2: はい、大丈夫ですよ。どうしましたか？（好的，没关系哦，怎么了？）",
        "Speaker 1: 来週の会議の時間を変更したいんです。（我想变更下周会议的时间。）",
        "Speaker 2: わかりました。何曜日がいいですか？（知道了，你方便哪一天？）",
        "Speaker 1: 水曜日の午後はどうでしょう。（周三下午怎么样呢？）",
        "Speaker 2: 水曜日の午後3時なら空いています。（周三下午3点的话有空。）",
    ]

    @Test(.timeLimit(.minutes(2)))
    func summarizesAShortConversationInChinese() async throws {
        // The model words it differently each time and once in a while leaves the day out; one more try tells a
        // bad prompt (fails every time) from that (BACKLOG 10).
        var attempt: TranscriptSummary?
        var all = ""
        for _ in 0..<2 {
            let draft = try await OnDeviceSummarizer().summarize(lines: lines, in: .chinese) { _, _ in }
            let made = TranscriptSummary.make(from: draft, source: lines.joined(), entryCount: lines.count)
            attempt = made
            all = ([made.overview] + made.keyPoints).joined()
            if all.contains("会议") && (all.contains("周三") || all.contains("星期三")) { break }
        }
        let summary = try #require(attempt)
        #expect(all.contains("会议"), "\(all)")
        #expect(all.contains("周三") || all.contains("星期三"), "\(all)")
        #expect(!summary.keyPoints.isEmpty)
    }

    @Test(.timeLimit(.minutes(2)))
    func findsActionItems() async throws {
        let lines = [
            "Speaker 1: Can you send me the budget report by Friday?（你能在周五之前把预算报告发给我吗？）",
            "Speaker 2: Sure, I'll send it on Friday morning.（好的，我周五上午发给你。）",
            "Speaker 1: And please book the meeting room for Monday.（另外请预订周一的会议室。）",
        ]
        let draft = try await OnDeviceSummarizer().summarize(lines: lines, in: .chinese) { _, _ in }
        #expect(!draft.actionItems.isEmpty, "no action items: \(draft)")
    }

    @Test(.timeLimit(.minutes(2)))
    func writesTheSummaryInTheTargetLanguage() async throws {
        let draft = try await OnDeviceSummarizer().summarize(lines: lines, in: .english) { _, _ in }
        let text = ([draft.overview] + draft.keyPoints).joined(separator: " ")
        #expect(text.lowercased().contains("meeting"), "\(text)")
        #expect(!text.contains { ("\u{4E00}"..."\u{9FFF}").contains($0) }, "Chinese characters in an English summary: \(text)")
    }

    @Test(.timeLimit(.minutes(5)))
    func combinesChunksOfALongConversation() async throws {
        let long = Array(repeating: lines, count: 8).flatMap { $0 }   // about 3x the chunk size
        #expect(SummaryInput.chunks(long, maxCharacters: OnDeviceSummarizer.chunkCharacters).count > 1)
        let steps = StepCounter()
        let draft = try await OnDeviceSummarizer().summarize(lines: long, in: .chinese) { done, total in steps.record(done, total) }
        #expect(!draft.overview.isEmpty)
        #expect(steps.last.map { $0.done == $0.total - 1 } == true)   // the combine step ran
    }
}

final class StepCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [(done: Int, total: Int)] = []
    func record(_ done: Int, _ total: Int) { lock.withLock { steps.append((done, total)) } }
    var last: (done: Int, total: Int)? { lock.withLock { steps.last } }
}

@MainActor
struct AutomaticSummaryTests {
    private func makeStore(_ summarizer: FakeSummarizer = FakeSummarizer(),
                           pieces: [SourcePipeline.Piece] = []) -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: summarizer, fileTranscriber: FakeFileTranscriber(pieces: pieces))
        store.showTranslation = false
        store.removeSpeakerEcho = false
        return store
    }

    private let longSentence = String(repeating: "We agreed to ship the new onboarding flow next week. ", count: 5)

    private func waitForSummary(_ store: TranscriptStore) async {
        for _ in 0..<200 where store.session.summary == nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func summarizesALongTranscriptQuietly() async {
        let store = makeStore()
        store.handle(.committed([.init(speaker: 0, text: longSentence, start: 0)]), from: .system)
        store.summarizeIfWanted()
        await waitForSummary(store)
        #expect(store.session.summary != nil)
    }

    @Test func skipsShortTranscriptsAndWhenTurnedOff() async throws {
        let short = makeStore()
        short.handle(.committed([.init(speaker: 0, text: "Hi there.", start: 0)]), from: .system)
        short.summarizeIfWanted()

        let off = makeStore()
        off.summarizeWhenDone = false
        defer { off.summarizeWhenDone = true }
        off.handle(.committed([.init(speaker: 0, text: longSentence, start: 0)]), from: .system)
        off.summarizeIfWanted()
        try await Task.sleep(for: .milliseconds(150))
        #expect(short.session.summary == nil)
        #expect(off.session.summary == nil)
    }

    @Test func failuresStayQuiet() async throws {
        let store = makeStore(FakeSummarizer(failure: .unsupported(.english, .chinese)))
        store.handle(.committed([.init(speaker: 0, text: longSentence, start: 0)]), from: .system)
        store.summarizeIfWanted()
        try await Task.sleep(for: .milliseconds(150))
        #expect(store.session.summary == nil)
        #expect(store.summaryError == nil)
    }

    /// With Apple Intelligence unavailable and no Claude or ChatGPT, no automatic summary is attempted, and
    /// Settings has the reason to show; when it is available, the summary goes ahead.
    @Test func doesNotTryWithoutAppleIntelligence() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: OnDeviceSummarizer())
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.handle(.committed([.init(speaker: 0, text: longSentence, start: 0)]), from: .system)

        store.appleIntelligence = { .deviceNotEligible }
        #expect(store.summaryUnavailable == .deviceNotEligible)
        #expect(store.summarizeIfWanted() == nil)

        store.appleIntelligence = { nil }
        #expect(store.summaryUnavailable == nil)
        let task = store.summarizeIfWanted()
        #expect(task != nil)
        task?.cancel()
    }

    /// A summarizer that isn't Apple's (Claude, or a test's) never depends on Apple Intelligence.
    @Test func otherSummarizersDontNeedAppleIntelligence() {
        let store = makeStore()
        store.appleIntelligence = { .deviceNotEligible }
        #expect(store.summaryUnavailable == nil)
    }

    @Test func importingALongFileSummarizesIt() async {
        let store = makeStore(pieces: [.init(speaker: 0, text: longSentence, start: 0)])
        await store.importFile(URL(fileURLWithPath: "/tmp/Lecture.m4a"))
        await waitForSummary(store)
        #expect(store.session.summary != nil)
    }
}

@MainActor
struct SummaryStyleTests {
    @Test func everyStyleHasAFocusInEveryLanguageExceptGeneral() {
        for language in TranscriptionLanguage.allCases {
            #expect(SummaryStyle.general.focus(in: language) == nil)
            #expect(SummaryPrompts.for(language, style: .general).instructions == SummaryPrompts.for(language).instructions)
            for style in SummaryStyle.allCases where style != .general {
                let focus = style.focus(in: language)
                #expect(focus != nil)
                #expect(SummaryPrompts.for(language, style: style).instructions.hasSuffix(focus ?? "-"))
            }
        }
    }

    @Test func theStoreUsesTheChosenStyle() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "Let's decide.", start: 0)]), from: .system)
        let previous = store.summaryStyle
        defer { store.summaryStyle = previous }
        store.summaryStyle = .meeting
        await store.summarize()
        #expect(store.session.summary?.overview.hasSuffix("[meeting]") == true)
    }
}

@MainActor
struct SummaryStyleChoiceTests {
    @Test func choosingAStyleWhileSummarizingRewritesItAfterwards() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let gate = GatedSummarizer()
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: gate)
        store.showTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "Let's decide.", start: 0)]), from: .system)
        let first = Task { await store.summarize() }
        for _ in 0..<200 where !store.isSummarizing { try? await Task.sleep(for: .milliseconds(5)) }
        await store.chooseSummaryStyle(.interview)   // arrives mid-summary
        await gate.open()
        await first.value
        for _ in 0..<200 where store.session.summary?.overview != "interview" { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(store.session.summary?.overview == "interview")
    }
}

/// Blocks summaries until opened, then reports the style it was asked for.
private actor GatedSummarizer: Summarizing {
    private var isOpen = false
    func open() { isOpen = true }
    func summarize(lines: [String], in language: TranscriptionLanguage, style: SummaryStyle,
                   progress: @escaping @Sendable (Int, Int) -> Void) async throws -> SummaryDraft {
        while !isOpen { try await Task.sleep(for: .milliseconds(5)) }
        return SummaryDraft(overview: style.rawValue, keyPoints: [], vocabulary: [])
    }
}
