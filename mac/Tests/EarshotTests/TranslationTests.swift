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
        #expect(session.entries[0].needsTranslation())

        let applied = session.applyTranslation("是的。", of: "はい。", to: id)
        #expect(applied)
        #expect(!session.entries[0].needsTranslation())
        #expect(session.entries[0].translation == "是的。")

        session.entries[0].text += "わかりました。"
        #expect(session.entries[0].needsTranslation())
    }

    @Test func rejectsATranslationOfOutdatedText() {
        var session = TranscriptSession()
        session.entries = [entry("はい。わかりました。")]
        let applied = session.applyTranslation("是的。", of: "はい。", to: session.entries[0].id)
        #expect(!applied)
        #expect(session.entries[0].translation == nil)
    }

    @Test func fillerOnlyEntriesNeedNoTranslation() {
        #expect(!entry("Um.", .english).needsTranslation())
        #expect(!entry("えーと、", .japanese).needsTranslation())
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
    func clearFailure() { failure = nil }

    func translate(_ text: String, from source: TranscriptionLanguage, to target: TranscriptionLanguage) async throws -> String {
        calls.append(text)
        if let failure { throw failure }
        return "[\(source.translationCode.prefix(2))→\(target.translationCode.prefix(2))] \(text)"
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
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: translator)
        store.showTranslation = false
        store.open(saved.id)

        store.showTranslation = true
        try await settle { store.session.entries.allSatisfy { $0.translation != nil } }

        #expect(store.session.entries.map(\.translation) == ["[ja→zh] 会議です。", "[en→zh] Hello there."])
        #expect(await translator.calls.sorted() == ["Hello there.", "会議です。"])
    }

    /// Missing language packs are flagged so the status bar can put them first, with a link to System Settings;
    /// once the packs are downloaded, the next translation clears it.
    @Test func flagsMissingLanguagePacksUntilTheyAreDownloaded() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let saved = savedSession(in: library)
        let translator = FakeTranslator()
        await translator.setFailure(TranslatorError.languagePackMissing(.english, .chinese))
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: translator)
        store.showTranslation = false
        store.open(saved.id)
        store.showTranslation = true
        try await settle { store.translationNeedsLanguagePacks }
        #expect(store.translationNeedsLanguagePacks)
        #expect(store.translationError?.contains("Translation Languages") == true)

        await translator.clearFailure()
        store.translationPausedUntil = .distantPast   // half a minute later
        store.translatePending()
        try await settle { !store.translationNeedsLanguagePacks }
        #expect(!store.translationNeedsLanguagePacks)
        #expect(store.translationError == nil)
    }

    @Test func otherTranslationFailuresAreNotLanguagePacks() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let saved = savedSession(in: library)
        let translator = FakeTranslator()
        await translator.setFailure(URLError(.timedOut))
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: translator)
        store.showTranslation = false
        store.open(saved.id)
        store.showTranslation = true
        try await settle { store.translationError != nil }
        #expect(store.translationError != nil)
        #expect(!store.translationNeedsLanguagePacks)
    }

    @Test func doesNotTranslateWhenOff() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let saved = savedSession(in: library)
        let translator = FakeTranslator()
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: translator)
        store.showTranslation = false
        store.open(saved.id)
        try await Task.sleep(for: .milliseconds(50))

        #expect(await translator.calls.isEmpty)
        #expect(store.session.entries.allSatisfy { $0.translation == nil })
    }

    /// After a failure, new sentences don't fire a failing request for every untranslated paragraph again; the
    /// retry comes after a pause, or when the user changes a translation setting.
    @Test func aFailureIsNotRetriedOnEveryNewSentence() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let saved = savedSession(in: library)
        let translator = FakeTranslator()
        await translator.setFailure(URLError(.timedOut))
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: translator)
        store.showTranslation = false
        store.open(saved.id)
        store.showTranslation = true
        try await settle { store.translationError != nil }
        let attempts = await translator.calls.count
        #expect(attempts == 2)

        store.handle(.committed([.init(speaker: 0, text: "Another one.", start: 9)]), from: .system)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await translator.calls.count == attempts)   // paused

        await translator.clearFailure()
        store.showTranslation = false
        store.showTranslation = true   // the user acting ends the pause
        try await settle { store.session.entries.allSatisfy { $0.translation != nil } }
        #expect(store.session.entries.allSatisfy { $0.translation != nil })
    }

    @Test func reportsTranslationErrors() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let saved = savedSession(in: library)
        let translator = FakeTranslator()
        await translator.setFailure(TranslatorError.languagePackMissing(.japanese, .chinese))
        let store = TranscriptStore(defaults: MemoryDefaults(), library: library, translator: translator)
        store.showTranslation = false
        store.open(saved.id)

        store.showTranslation = true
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
        let back = try await translator.translate("我想把下周的会议改到星期三下午。", from: .chinese, to: .english)
        #expect(back.lowercased().contains("wednesday"), "\(back)")
    }
}

/// A translator that waits until released, to check that requests do not pile up.
actor GatedTranslator: Translating {
    private(set) var calls: [String] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func translate(_ text: String, from source: TranscriptionLanguage, to target: TranscriptionLanguage) async throws -> String {
        calls.append(text)
        await withCheckedContinuation { waiting.append($0) }
        return "zh(\(text))"
    }

    func releaseAll() {
        waiting.forEach { $0.resume() }
        waiting.removeAll()
    }
}

@MainActor
struct PreviewTranslationTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    private func settle(until condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }

    private func makeStore(_ translator: any Translating) -> TranscriptStore {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: translator)
        store.languageChoice = .japanese
        store.showTranslation = true
        return store
    }

    @Test func translatesLiveTextAndClearsItWhenTheTextGoes() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore(FakeTranslator())
        store.previews[.system] = "えーと、水曜日の"
        try await settle { store.previewTranslations[.system] != nil }
        #expect(store.previewTranslations[.system] == "[ja→zh] 水曜日の")   // the clean text is translated

        store.previews[.system] = ""
        #expect(store.previewTranslations[.system] == nil)
    }

    @Test func translatesOnlyTheLatestTextWhenItChangesQuickly() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let translator = GatedTranslator()
        let store = makeStore(translator)
        store.previews[.system] = "水"
        try await settle { false }   // let the first request start
        store.previews[.system] = "水曜"
        store.previews[.system] = "水曜日"
        await translator.releaseAll()
        try await settle { false }
        await translator.releaseAll()
        try await settle { store.previewTranslations[.system] == "zh(水曜日)" }

        #expect(await translator.calls == ["水", "水曜日"])   // "水曜" was skipped
        #expect(store.previewTranslations[.system] == "zh(水曜日)")
    }

    /// On commit the live text's rough translation is held for the subtitles until the paragraph is translated.
    @Test func holdsTheRoughTranslationOfCommittedTextUntilTheParagraphIsTranslated() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let translator = GatedTranslator()
        let store = makeStore(translator)
        store.previews[.system] = "水曜日の"
        try await settle { false }
        await translator.releaseAll()
        try await settle { store.previewTranslations[.system] != nil }

        store.handle(.committed([.init(speaker: 0, text: "水曜日の会議です。", start: 0, language: .japanese)]), from: .system)
        store.handle(.preview(""), from: .system)
        #expect(store.heldTranslations[.system]?.text == "zh(水曜日の)")
        #expect(store.previewTranslations[.system] == nil)   // not shown twice

        try await settle { false }   // the paragraph translation is waiting in the translator
        #expect(store.heldTranslations[.system] != nil)
        await translator.releaseAll()
        try await settle { store.heldTranslations[.system] == nil }
        #expect(store.heldTranslations[.system] == nil)
        #expect(store.session.entries.first?.translation == "zh(水曜日の会議です。)")
    }

    /// A paragraph translation asked for before the commit lacks the new sentence: the stand-in stays.
    @Test func anOlderParagraphTranslationDoesNotReleaseTheHeldOne() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore(FakeTranslator())
        store.previews[.system] = "水曜日の"
        try await settle { store.previewTranslations[.system] != nil }
        let before = Date.now
        store.handle(.committed([.init(speaker: 0, text: "水曜日の会議です。", start: 0, language: .japanese)]), from: .system)
        store.releaseHeldTranslation(of: .system, translatedFrom: before.addingTimeInterval(-1))
        #expect(store.heldTranslations[.system] != nil)
        store.showTranslation = false
        #expect(store.heldTranslations.isEmpty)
    }

    @Test func doesNothingWhenTranslationIsOff() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let translator = FakeTranslator()
        let store = makeStore(translator)
        store.showTranslation = false
        store.previews[.system] = "水曜日"
        try await Task.sleep(for: .milliseconds(50))
        #expect(await translator.calls.isEmpty)
        #expect(store.previewTranslations.isEmpty)
    }
}

@MainActor
struct GrowingParagraphTranslationTests {
    /// A paragraph that grows while its translation is running must be translated again once it returns.
    @Test func retranslatesAParagraphThatGrewDuringTranslation() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let translator = GatedTranslator()
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: translator,
                                    summarizer: FakeSummarizer())
        store.showTranslation = true
        store.removeSpeakerEcho = false
        store.handle(.committed([.init(speaker: 0, text: "会議です。", start: 0, language: .japanese)]), from: .system)
        for _ in 0..<100 where await translator.calls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        // The same speaker keeps talking: the paragraph grows while its first translation is pending.
        store.handle(.committed([.init(speaker: 0, text: "水曜日です。", start: 1, language: .japanese)]), from: .system)
        await translator.releaseAll()
        for _ in 0..<100 where await translator.calls.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        await translator.releaseAll()
        for _ in 0..<100 where store.session.entries[0].translation == nil { try await Task.sleep(for: .milliseconds(10)) }

        #expect(await translator.calls == ["会議です。", "会議です。水曜日です。"])
        #expect(store.session.entries[0].translation == "zh(会議です。水曜日です。)")
    }
}

struct TranslationTargetTests {
    private let key = SpeakerKey(run: 1, source: .system, slot: 0)

    @Test func textAlreadyInTheTargetLanguageNeedsNoTranslation() {
        let chinese = TranscriptEntry(speaker: key, startedAt: .now, text: "我们改到周三。", lastUpdate: .now, spokenLanguage: .chinese)
        #expect(!chinese.needsTranslation(into: .chinese))
        #expect(chinese.needsTranslation(into: .english))
    }

    @Test func changingTheTargetMakesOldTranslationsStale() {
        var session = TranscriptSession()
        session.entries = [TranscriptEntry(speaker: key, startedAt: .now, text: "はい。", lastUpdate: .now, spokenLanguage: .japanese)]
        session.applyTranslation("是的。", of: "はい。", to: session.entries[0].id)          // legacy: Chinese
        #expect(!session.entries[0].needsTranslation(into: .chinese))
        #expect(session.entries[0].needsTranslation(into: .english))
        session.applyTranslation("Yes.", of: "はい。", to: session.entries[0].id, in: .english)
        #expect(!session.entries[0].needsTranslation(into: .english))
        #expect(session.entries[0].translationLanguage == .english)
    }
}

@MainActor
struct StoreTranslationTargetTests {
    @Test func retranslatesIntoTheNewTarget() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.removeSpeakerEcho = false
        store.translationTarget = .chinese
        store.showTranslation = true
        store.handle(.committed([.init(speaker: 0, text: "我们改到周三。", start: 0, language: .chinese)]), from: .system)
        store.handle(.committed([.init(speaker: 1, text: "OK.", start: 1, language: .english)]), from: .system)
        for _ in 0..<100 where store.session.entries[1].translation == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.session.entries.map(\.translation) == [nil, "[en→zh] OK."])   // Chinese needs no Chinese translation

        store.translationTarget = .english
        for _ in 0..<100 where store.session.entries[0].translation == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.session.entries[0].translation == "[zh→en] 我们改到周三。")
        store.translationTarget = .chinese
    }
}

@MainActor
struct ShownTranslationTests {
    @Test func onlyTranslationsInTheTargetAreShown() {
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        var session = TranscriptSession()
        session.speakers[key] = Speaker(number: 1)
        session.entries = [TranscriptEntry(speaker: key, startedAt: .now, text: "OK.", lastUpdate: .now, spokenLanguage: .english)]
        session.applyTranslation("好的。", of: "OK.", to: session.entries[0].id)   // Chinese
        #expect(session.entries[0].translation(in: .chinese) == "好的。")
        #expect(session.entries[0].translation(in: .japanese) == nil)
        #expect(session.plainText(clean: false, withTranslation: true, in: .japanese) == "Speaker 1: OK.")
        let caption = Caption.make(session: session, previews: [:], clean: false, translate: true, language: .english, target: .japanese)
        #expect(caption?.translation == nil)
    }
}

/// Apple's translation for the newer languages, including Cantonese → Chinese through English.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct KoreanCantoneseTranslationIntegrationTests {
    @Test(.timeLimit(.minutes(3)))
    func translatesKoreanAndCantoneseIntoChinese() async throws {
        let translator = AppleTranslator()
        let korean = try await translator.translate("수요일 오후 세 시면 좋아요.", from: .korean, to: .chinese)
        #expect(korean.contains("星期三") || korean.contains("周三"), "\(korean)")
        let cantonese = try await translator.translate("星期三下晝三點好唔好？", from: .cantonese, to: .chinese)
        #expect(cantonese.contains("三") && !cantonese.isEmpty, "\(cantonese)")
        print("Translations:", korean, "|", cantonese)
    }
}
