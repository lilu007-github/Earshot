import Foundation
import Testing
@testable import Earshot

struct TranslationModelTests {
    private let key = SpeakerKey(run: 1, source: .system, slot: 0)

    private func entry(_ text: String, _ language: TranscriptionLanguage = .japanese) -> TranscriptEntry {
        TranscriptEntry(speaker: key, startedAt: .now, text: text, lastUpdate: .now, spokenLanguage: language)
    }

    @Test func translatesTheCleanText() {
        #expect(entry("えーと、はい。").textToTranslate == "はい。")
        #expect(entry("Um, you you know.", .english).textToTranslate == "You know.")
    }

    @Test func needsTranslationUntilTheCurrentTextIsTranslated() {
        var session = TranscriptSession()
        session.entries = [entry("はい。")]
        let id = session.entries[0].id
        #expect(session.entries[0].needsTranslation)

        let applied = session.applyTranslation("是的。", of: "はい。", to: id)
        #expect(applied)
        #expect(!session.entries[0].needsTranslation)
        #expect(session.entries[0].translation == "是的。")

        session.entries[0].text += "わかりました。"
        #expect(session.entries[0].needsTranslation)
    }

    @Test func rejectsATranslationOfOutdatedText() {
        var session = TranscriptSession()
        session.entries = [entry("はい。わかりました。")]
        let applied = session.applyTranslation("是的。", of: "はい。", to: session.entries[0].id)
        #expect(!applied)
        #expect(session.entries[0].translation == nil)
    }

    @Test func fillerOnlyEntriesNeedNoTranslation() {
        #expect(!entry("Um.", .english).needsTranslation)
        #expect(!entry("えーと、", .japanese).needsTranslation)
    }

    @Test func plainTextCanIncludeTranslations() {
        var session = TranscriptSession()
        session.entries = [entry("はい。")]
        session.speakers[key] = Speaker(number: 1)
        session.applyTranslation("是的。", of: "はい。", to: session.entries[0].id)
        #expect(session.plainText(clean: false, withTranslation: true) == "Speaker 1: はい。\n是的。")
        #expect(session.plainText(clean: false) == "Speaker 1: はい。")
    }
}

/// Records calls and answers with a tagged echo, so tests can tell which text was translated.
actor FakeTranslator: Translating {
    private(set) var calls: [String] = []
    var failure: (any Error)?

    func setFailure(_ error: any Error) { failure = error }

    func translate(_ text: String, from language: TranscriptionLanguage) async throws -> String {
        calls.append(text)
        if let failure { throw failure }
        return "[\(language.translationCode)→zh] \(text)"
    }
}

@MainActor
struct TranscriptStoreTranslationTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    private func savedSession(in library: SessionLibrary) -> TranscriptSession {
        var session = TranscriptSession()
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.speakers[key] = Speaker(number: 1)
        session.entries = [
            TranscriptEntry(speaker: key, startedAt: .now, text: "えーと、会議です。", lastUpdate: .now, spokenLanguage: .japanese),
            TranscriptEntry(speaker: key, startedAt: .now, text: "Hello there.", lastUpdate: .now, spokenLanguage: .english),
        ]
        library.save(session)
        return session
    }

    /// Waits for the store's background translation tasks.
    private func settle(until condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func translatesEveryParagraphWhenTurnedOn() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let saved = savedSession(in: library)
        let translator = FakeTranslator()
        let store = TranscriptStore(library: library, translator: translator)
        store.translateToChinese = false
        store.open(saved.id)

        store.translateToChinese = true
        try await settle { store.session.entries.allSatisfy { $0.translation != nil } }

        #expect(store.session.entries.map(\.translation) == ["[ja→zh] 会議です。", "[en→zh] Hello there."])
        #expect(await translator.calls.sorted() == ["Hello there.", "会議です。"])
    }

    @Test func doesNotTranslateWhenOff() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let saved = savedSession(in: library)
        let translator = FakeTranslator()
        let store = TranscriptStore(library: library, translator: translator)
        store.translateToChinese = false
        store.open(saved.id)
        try await Task.sleep(for: .milliseconds(50))

        #expect(await translator.calls.isEmpty)
        #expect(store.session.entries.allSatisfy { $0.translation == nil })
    }

    @Test func reportsTranslationErrors() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let saved = savedSession(in: library)
        let translator = FakeTranslator()
        await translator.setFailure(TranslatorError.languagePackMissing(.japanese))
        let store = TranscriptStore(library: library, translator: translator)
        store.translateToChinese = false
        store.open(saved.id)

        store.translateToChinese = true
        try await settle { store.translationError != nil }
        #expect(store.translationError?.contains("Translation Languages") == true)
    }
}

/// Uses Apple's real on-device translation; needs the Japanese and English → Chinese language packs.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct AppleTranslatorIntegrationTests {
    @Test func translatesJapaneseAndEnglishToChinese() async throws {
        let translator = AppleTranslator()
        let japanese = try await translator.translate("最近、仕事が忙しくて疲れています。", from: .japanese)
        #expect(japanese.contains("工作"), "\(japanese)")
        let english = try await translator.translate("Do you have any habits that change with the seasons?", from: .english)
        #expect(english.contains("季节"), "\(english)")
    }
}
