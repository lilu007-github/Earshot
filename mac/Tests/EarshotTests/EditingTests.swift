import Foundation
import Testing
@testable import Earshot

struct TranscriptEditingTests {
    private let a = SpeakerKey(run: 1, source: .system, slot: 0)
    private let b = SpeakerKey(run: 1, source: .system, slot: 1)

    private func session() -> TranscriptSession {
        var session = TranscriptSession()
        session.speakers = [a: Speaker(number: 1, name: "Host"), b: Speaker(number: 2)]
        session.entries = ["一。", "二。", "三。"].enumerated().map { index, text in
            TranscriptEntry(speaker: index == 1 ? b : a, startedAt: .now, text: text, lastUpdate: .now, spokenLanguage: .japanese)
        }
        return session
    }

    @Test func editingTextInvalidatesTheTranslation() {
        var session = session()
        let id = session.entries[0].id
        session.applyTranslation("一。", of: "一。", to: id)
        #expect(!session.entries[0].needsTranslation())
        session.updateText(of: id, to: "  一番。 ")
        #expect(session.entries[0].text == "一番。")
        #expect(session.entries[0].needsTranslation())
    }

    @Test func clearingTheTextDeletesTheParagraph() {
        var session = session()
        session.updateText(of: session.entries[1].id, to: "  ")
        #expect(session.entries.map(\.text) == ["一。", "三。"])
    }

    @Test func reassignsAParagraph() {
        var session = session()
        session.assign(session.entries[2].id, to: b)
        #expect(session.entries.map(\.speaker) == [a, b, b])
        session.assign(session.entries[2].id, to: SpeakerKey(run: 9, source: .system, slot: 9))   // unknown: ignored
        #expect(session.entries[2].speaker == b)
    }

    @Test func addsANewSpeakerForMistakes() {
        var session = session()
        let key = session.addSpeaker(like: a)
        #expect(key.run == a.run && key.source == a.source && key != a && key != b)
        #expect(session.speakers[key]?.displayName == "Speaker 3")
        #expect(session.orderedSpeakers.map(\.speaker.number) == [1, 2, 3])
    }

    @Test func mergesOneSpeakerIntoAnother() {
        var session = session()
        session.merge(b, into: a)
        #expect(session.entries.allSatisfy { $0.speaker == a })
        #expect(session.speakers[b] == nil)
        session.merge(a, into: a)   // merging into itself does nothing
        #expect(session.speakers[a] != nil)
    }

    /// A number freed by a merge is not handed out again, neither to a speaker added by hand nor to one that
    /// diarization finds later while recording (that one used to count speakers, so two people got "Speaker 3").
    @Test @MainActor func newSpeakersNeverReuseAMergedNumber() {
        var session = session()
        let c = session.addSpeaker(like: a)
        #expect(session.speakers[c]?.number == 3)
        session.merge(b, into: a)
        #expect(session.nextSpeakerNumber == 4)
        #expect(session.speakers[session.addSpeaker(like: a)]?.number == 4)

        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "One.", start: 0), .init(speaker: 1, text: "Two.", start: 1),
                                 .init(speaker: 2, text: "Three.", start: 2)]), from: .system)
        let keys = store.session.orderedSpeakers.map(\.key)
        #expect(store.session.orderedSpeakers.map(\.speaker.number) == [1, 2, 3])
        store.merge(keys[1], into: keys[0])
        store.handle(.committed([.init(speaker: 3, text: "Four.", start: 3)]), from: .system)
        #expect(store.session.orderedSpeakers.map(\.speaker.number) == [1, 3, 4])
    }

    @Test func deletesAParagraph() {
        var session = session()
        session.deleteEntry(session.entries[0].id)
        #expect(session.entries.map(\.text) == ["二。", "三。"])
    }
}

@MainActor
struct StoreEditingTests {
    @Test func editsAreSavedAndTranslatedAgain() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        var saved = TranscriptSession()
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        saved.speakers[key] = Speaker(number: 1)
        saved.entries = [TranscriptEntry(speaker: key, startedAt: .now, text: "会議。", lastUpdate: .now, spokenLanguage: .japanese)]
        library.save(saved)

        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.showTranslation = true
        store.open(saved.id)
        store.updateText(of: saved.entries[0].id, to: "会議室。")
        for _ in 0..<100 where store.session.entries[0].translation != "[ja→zh] 会議室。" {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.session.entries[0].translation == "[ja→zh] 会議室。")

        store.renameSession(saved.id, to: "Planning call")
        #expect(store.session.title == "Planning call")
        #expect(SessionLibrary(directory: directory).sessions.first?.name == "Planning call")
        store.renameSession(saved.id, to: " ")
        #expect(store.session.name == nil)
    }
}

@MainActor
struct ParagraphLengthTests {
    private func store() -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.removeSpeakerEcho = false
        return store
    }

    @Test func aLongMonologueIsSplitIntoParagraphs() {
        let store = store()
        let sentence = String(repeating: "word ", count: 30) + "end."   // about 150 characters
        for index in 0..<10 {
            store.handle(.committed([.init(speaker: 0, text: sentence, start: Double(index) * 2)]), from: .system)
        }
        #expect(store.session.entries.count > 1)
        #expect(store.session.entries.allSatisfy { $0.text.count < TranscriptStore.maxParagraphCharacters + 200 })
    }

    @Test func aParagraphEndsAfterNinetySeconds() {
        let store = store()
        for index in 0..<12 {
            store.handle(.committed([.init(speaker: 0, text: "Short.", start: Double(index) * 9)]), from: .system)
        }
        #expect(store.session.entries.count == 2)   // 0–90 s, then the rest
    }
}

struct HighlightTests {
    private let key = SpeakerKey(run: 1, source: .system, slot: 0)

    private func session() -> TranscriptSession {
        var session = TranscriptSession()
        session.speakers[key] = Speaker(number: 1)
        session.startedAt = Date(timeIntervalSince1970: 1_000)
        session.entries = ["一。", "二。"].map {
            TranscriptEntry(speaker: key, startedAt: Date(timeIntervalSince1970: 1_000), text: $0,
                            lastUpdate: Date(timeIntervalSince1970: 1_000), spokenLanguage: .japanese)
        }
        return session
    }

    @Test func togglesAHighlight() {
        var session = session()
        session.toggleHighlight(session.entries[0].id)
        #expect(session.entries.map { $0.isHighlighted == true } == [true, false])
        session.toggleHighlight(session.entries[0].id)
        #expect(session.entries[0].isHighlighted == nil)
    }

    @Test func theShortcutHighlightsTheLatestParagraph() {
        var session = session()
        let highlighted = session.highlightLatest()
        #expect(highlighted)
        #expect(session.entries.map { $0.isHighlighted == true } == [false, true])
        var empty = TranscriptSession()
        let none = empty.highlightLatest()
        #expect(!none)
    }

    @Test func highlightsAreStarredInMarkdown() {
        var session = session()
        session.toggleHighlight(session.entries[1].id)
        let markdown = TranscriptExporter.markdown(session, clean: false)
        #expect(markdown.contains("⭐ **Speaker 1** · 0:00\n\n二。"))
        #expect(markdown.contains("\n**Speaker 1** · 0:00\n\n一。"))
    }
}

@MainActor
struct UndoTests {
    private let a = SpeakerKey(run: 1, source: .system, slot: 0)
    private let b = SpeakerKey(run: 1, source: .system, slot: 1)

    private func makeStore() -> (TranscriptStore, UndoManager) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.handle(.committed([.init(speaker: 0, text: "One.", start: 0)]), from: .system)
        store.handle(.committed([.init(speaker: 1, text: "Two.", start: 1)]), from: .system)
        store.handle(.committed([.init(speaker: 0, text: "Three.", start: 2)]), from: .system)
        let undo = UndoManager()
        undo.groupsByEvent = false
        store.undoManager = undo
        return (store, undo)
    }

    private func undoable(_ undo: UndoManager, _ action: () -> Void) {
        undo.beginUndoGrouping()
        action()
        undo.endUndoGrouping()
    }

    @Test func undoesAndRedoesADelete() {
        let (store, undo) = makeStore()
        let id = store.session.entries[1].id
        undoable(undo) { store.deleteEntry(id) }
        #expect(store.session.entries.map(\.text) == ["One.", "Three."])
        #expect(undo.undoActionName == "Delete Paragraph")
        undo.undo()
        #expect(store.session.entries.map(\.text) == ["One.", "Two.", "Three."])
        undo.redo()
        #expect(store.session.entries.map(\.text) == ["One.", "Three."])
    }

    @Test func undoKeepsParagraphsThatArrivedSince() {
        let (store, undo) = makeStore()
        undoable(undo) { store.updateText(of: store.session.entries[0].id, to: "Uno.") }
        store.handle(.committed([.init(speaker: 1, text: "Four.", start: 30)]), from: .system)   // still recording
        undo.undo()
        #expect(store.session.entries.map(\.text) == ["One.", "Two.", "Three.", "Four."])
    }

    @Test func undoesAMergeAndANewSpeaker() {
        let (store, undo) = makeStore()
        let keys = store.session.orderedSpeakers.map(\.key)
        undoable(undo) { store.merge(keys[1], into: keys[0]) }
        #expect(store.session.speakers.count == 1)
        undo.undo()
        #expect(store.session.speakers.count == 2)
        #expect(store.session.entries[1].speaker == keys[1])

        let id = store.session.entries[2].id
        undoable(undo) { store.assignToNewSpeaker(id) }
        #expect(store.session.speakers.count == 3)
        undo.undo()
        #expect(store.session.speakers.count == 2)
        #expect(store.session.entries[2].speaker == keys[0])
    }

    @Test func undoesARenameAndAHighlight() {
        let (store, undo) = makeStore()
        let key = store.session.entries[0].speaker
        undoable(undo) { store.rename(key, to: "Host") }
        undoable(undo) { store.toggleHighlight(store.session.entries[0].id) }
        undo.undo()
        #expect(store.session.entries[0].isHighlighted == nil)
        undo.undo()
        #expect(store.session.speaker(for: key).name == nil)
    }
}

struct WordReplacementTests {
    private func fix(_ text: String, _ pairs: [(String, String)]) -> String {
        WordReplacements.apply(pairs.map { WordReplacement(find: $0.0, replace: $0.1) }, to: text)
    }

    @Test func replacesWholeEnglishWordsIgnoringCase() {
        #expect(fix("I met lou lee and Lou Lee's sister.", [("Lou Lee", "Lu Li")]) == "I met Lu Li and Lu Li's sister.")
        #expect(fix("Ann and Anna", [("ann", "Anne")]) == "Anne and Anna")
    }

    @Test func replacesChineseAndJapaneseAnywhere() {
        #expect(fix("我们用奥特软件开会", [("奥特", "Otter")]) == "我们用Otter软件开会")
        #expect(fix("これはイヤーショットです", [("イヤーショット", "Earshot")]) == "これはEarshotです")
    }

    @Test func preferLongerPhrasesAndKeepSpecialCharacters() {
        #expect(fix("new york city", [("york", "X"), ("new york", "New York")]) == "New York city")
        #expect(fix("price is cost", [("cost", "$1 (approx.)")]) == "price is $1 (approx.)")
        #expect(fix("a.b and axb", [("a.b", "A.B")]) == "A.B and axb")
        #expect(fix("unchanged", [("  ", "x")]) == "unchanged")
    }

    @Test func savesAndLoads() {
        let defaults = UserDefaults(suiteName: "EarshotTests-\(UUID().uuidString)")!
        let list = [WordReplacement(find: "a", replace: "b")]
        WordReplacements.save(list, to: defaults)
        #expect(WordReplacements.load(from: defaults) == list)
    }
}

@MainActor
struct CorrectionCandidateTests {
    /// The English words of a paragraph, once each, longest first; Chinese is typed by hand.
    @Test func offersTheParagraphsEnglishWords() {
        #expect(WordReplacements.candidates(in: "Hey Bing, Kukam China and kukam's site. Hey!") == ["kukam's", "Kukam", "China", "Bing", "site", "Hey", "and"])
        #expect(WordReplacements.candidates(in: "我们改到周三。").isEmpty)
    }
}

@MainActor
struct WordReplacementStoreTests {
    private func makeStore() -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.removeSpeakerEcho = false
        return store
    }

    @Test func correctsNewSentencesAndPreviews() {
        let store = makeStore()
        defer { store.wordReplacements = [] }
        store.wordReplacements = [WordReplacement(find: "ear shot", replace: "Earshot")]
        store.handle(.preview("try ear shot"), from: .system)
        store.handle(.committed([.init(speaker: 0, text: "I like ear shot.", start: 0)]), from: .system)
        #expect(store.previews[.system] == "try Earshot")
        #expect(store.session.entries.map(\.text) == ["I like Earshot."])
    }

    /// From a paragraph: "Kukam" is always "Qualcomm", in this transcript now and in sentences that follow.
    @Test func correctsAMisheardWordFromAParagraph() {
        let store = makeStore()
        defer { store.wordReplacements = [] }
        store.handle(.committed([.init(speaker: 0, text: "Welcome to Kukam China.", start: 0)]), from: .system)
        store.handle(.committed([.init(speaker: 1, text: "The kukam website.", start: 12)]), from: .system)
        #expect(store.addCorrection(heard: "Kukam", correct: "Qualcomm") == 2)
        #expect(store.session.entries.map(\.text) == ["Welcome to Qualcomm China.", "The Qualcomm website."])
        store.handle(.committed([.init(speaker: 0, text: "Kukam again.", start: 30)]), from: .system)
        #expect(store.session.entries.last?.text == "Qualcomm again.")
        // The same words again change the existing correction instead of adding another.
        store.addCorrection(heard: "kukam", correct: "QUALCOMM")
        #expect(store.wordReplacements.count == 1)
        #expect(store.addCorrection(heard: " ", correct: "x") == 0)
    }

    @Test func appliesToAnExistingTranscriptUndoably() {
        let store = makeStore()
        defer { store.wordReplacements = [] }
        store.handle(.committed([.init(speaker: 0, text: "Call lou lee.", start: 0)]), from: .system)
        store.handle(.committed([.init(speaker: 1, text: "OK.", start: 5)]), from: .system)
        let undo = UndoManager()
        undo.groupsByEvent = false
        store.undoManager = undo
        store.wordReplacements = [WordReplacement(find: "lou lee", replace: "Lu Li")]
        undo.beginUndoGrouping()
        let changed = store.applyWordReplacementsToTranscript()
        undo.endUndoGrouping()
        #expect(changed == 1)
        #expect(store.session.entries.map(\.text) == ["Call Lu Li.", "OK."])
        undo.undo()
        #expect(store.session.entries.map(\.text) == ["Call lou lee.", "OK."])
    }
}

@MainActor
struct NotesTests {
    private func session(notes: String?) -> TranscriptSession {
        var session = TranscriptSession()
        session.startedAt = Date(timeIntervalSince1970: 0)
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.speakers[key] = Speaker(number: 1)
        session.entries = [TranscriptEntry(speaker: key, startedAt: Date(timeIntervalSince1970: 5), text: "Ship on Friday.",
                                           lastUpdate: Date(timeIntervalSince1970: 5))]
        session.notes = notes
        return session
    }

    @Test func notesGoIntoSummariesQuestionsSearchAndExport() {
        let withNotes = session(notes: "  Ask about budget\n\nfollow up with Kim \n")
        #expect(SummaryInput.lines(for: withNotes).prefix(2) == ["[我的笔记] Ask about budget", "[我的笔记] follow up with Kim"])
        #expect(TranscriptContext.lines(for: withNotes).first == "[我的笔记] Ask about budget")
        #expect(TranscriptSearch.search(withNotes, for: "budget")?.matchCount == 1)
        let markdown = TranscriptExporter.markdown(withNotes, clean: false)
        #expect(markdown.contains("## My Notes\n\nAsk about budget\n\nfollow up with Kim\n"))
        #expect(markdown.range(of: "My Notes")!.lowerBound < markdown.range(of: "## Transcript")!.lowerBound)
    }

    @Test func blankNotesAreIgnored() {
        let blank = session(notes: " \n ")
        #expect(blank.trimmedNotes == nil)
        #expect(SummaryInput.lines(for: blank) == ["Speaker 1: Ship on Friday."])
        #expect(!TranscriptExporter.markdown(blank, clean: false).contains("My Notes"))
    }

    @Test func notesAreSavedEvenBeforeAnythingIsTranscribed() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.updateNotes("Agenda: hiring")
        store.flush()
        let reloaded = SessionLibrary(directory: directory)
        #expect(reloaded.sessions.first?.notes == "Agenda: hiring")
        store.updateNotes("")
        #expect(store.session.notes == nil)
        store.flush()
        #expect(SessionLibrary(directory: directory).sessions.first?.notes == nil)
    }

    @Test func deletingTheLastParagraphIsSaved() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "Only sentence.", start: 0)]), from: .system)
        store.flush()
        #expect(SessionLibrary(directory: directory).sessions.first?.entries.count == 1)

        store.deleteEntry(try #require(store.session.entries.first?.id))
        store.flush()
        #expect(store.library.sessions.first?.entries.isEmpty == true)
        let reloaded = SessionLibrary(directory: directory)
        #expect(reloaded.sessions.count == 1)
        #expect(reloaded.sessions.first?.entries.isEmpty == true)
    }

    @Test func aTranscriptThatNeverHadAnythingIsNotSaved() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.flush()
        #expect(SessionLibrary(directory: directory).sessions.isEmpty)
    }
}

@MainActor
struct SplitMergeTests {
    private func makeStore() -> (TranscriptStore, UndoManager) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.handle(.committed([.init(speaker: 0, text: "First part. Second part.", start: 0)]), from: .system)
        store.handle(.committed([.init(speaker: 1, text: "Reply.", start: 10)]), from: .system)
        let undo = UndoManager()
        undo.groupsByEvent = false
        store.undoManager = undo
        return (store, undo)
    }

    @Test func aBlankLineSplitsAParagraphAndUndoJoinsIt() {
        let (store, undo) = makeStore()
        let first = store.session.entries[0]
        undo.beginUndoGrouping()
        store.updateText(of: first.id, to: "First part.\n\n  \nSecond part.")
        undo.endUndoGrouping()
        #expect(store.session.entries.map(\.text) == ["First part.", "Second part.", "Reply."])
        #expect(store.session.entries[1].speaker == first.speaker)
        let splitAt = store.session.entries[1].startedAt.timeIntervalSince(first.startedAt)
        #expect(splitAt > 4 && splitAt < 6)   // halfway to the next paragraph, which starts 10 s later
        #expect(store.session.entries[0].lastUpdate == store.session.entries[1].startedAt)
        undo.undo()
        #expect(store.session.entries.map(\.text) == ["First part. Second part.", "Reply."])
    }

    @Test func singleLineBreaksStayInsideTheParagraph() {
        let (store, undo) = makeStore()
        undo.beginUndoGrouping()
        store.updateText(of: store.session.entries[0].id, to: "Line one\nline two")
        undo.endUndoGrouping()
        #expect(store.session.entries.map(\.text) == ["Line one\nline two", "Reply."])
    }

    @Test func mergesWithThePreviousParagraphUndoably() {
        let (store, undo) = makeStore()
        let reply = store.session.entries[1].id
        undo.beginUndoGrouping()
        store.mergeWithPrevious(reply)
        undo.endUndoGrouping()
        #expect(store.session.entries.map(\.text) == ["First part. Second part. Reply."])
        undo.undo()
        #expect(store.session.entries.map(\.text) == ["First part. Second part.", "Reply."])
        store.mergeWithPrevious(store.session.entries[0].id)   // the first paragraph has nothing before it
        #expect(store.session.entries.count == 2)
    }
}
