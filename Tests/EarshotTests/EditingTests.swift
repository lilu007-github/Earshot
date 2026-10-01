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
        #expect(!session.entries[0].needsTranslation)
        session.updateText(of: id, to: "  一番。 ")
        #expect(session.entries[0].text == "一番。")
        #expect(session.entries[0].needsTranslation)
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

        let store = TranscriptStore(library: library, translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.translateToChinese = true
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
