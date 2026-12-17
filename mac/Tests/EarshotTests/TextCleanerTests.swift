import Foundation
import Testing
@testable import Earshot

struct TextCleanerTests {
    @Test(arguments: [
        ("Um what's your name?", "What's your name?"),
        ("So mm uh I just want to practice.", "So I just want to practice."),
        ("Well, um, I see.", "Well, I see."),
        ("I think we should go, uh.", "I think we should go."),
        ("Mm. Okay.", "Okay."),
        ("\"Uh, really?\" she said.", "\"Really?\" she said."),
    ])
    func removesFillers(input: String, expected: String) {
        #expect(TextCleaner.clean(input) == expected)
    }

    @Test(arguments: [
        ("So you what model you you you are using?", "So you what model you are using?"),
        ("I'm not sure it's it's a good way.", "I'm not sure it's a good way."),
        ("I think I think we should go.", "I think we should go."),
        ("It was very, very good and the the the plan worked.", "It was very good and the plan worked."),
    ])
    func collapsesRepeats(input: String, expected: String) {
        #expect(TextCleaner.clean(input) == expected)
    }

    @Test(arguments: [
        "Hello? Hello? Can you hear me?",
        "I had had enough. Bye bye!",
        "He said that that was fine.",
        "Nothing to change here.",
    ])
    func keepsDeliberateRepeats(input: String) {
        #expect(TextCleaner.clean(input) == input)
    }

    @Test func fillerOnlyTextBecomesEmpty() {
        #expect(TextCleaner.clean("Um.") == "")
        #expect(TextCleaner.clean("uh, um") == "")
    }
}

struct JapaneseTextCleanerTests {
    @Test(arguments: [
        ("えーと、来週の会議ですが。", "来週の会議ですが。"),
        ("あのー、すみません。", "すみません。"),
        ("それは、うーん、難しいですね。", "それは、難しいですね。"),
        ("えっと水曜日はどうですか。", "水曜日はどうですか。"),
        ("あの、ちょっといいですか。", "ちょっといいですか。"),
    ])
    func removesJapaneseFillers(input: String, expected: String) {
        #expect(TextCleaner.clean(input, language: .japanese) == expected)
    }

    @Test(arguments: ["あの本を読みました。", "まあまあです。", "その話は本当ですか？"])
    func keepsRealWordsThatLookLikeFillers(input: String) {
        #expect(TextCleaner.clean(input, language: .japanese) == input)
    }

    @Test func englishRulesDoNotTouchJapanese() {
        #expect(TextCleaner.clean("はいはい、わかりました。", language: .japanese) == "はいはい、わかりました。")
    }
}

struct ChineseTextCleanerTests {
    @Test(arguments: [
        ("呃，我想改一下时间。", "我想改一下时间。"),
        ("嗯，好的。", "好的。"),
        ("那个，下周三可以吗？", "下周三可以吗？"),
        ("就是说，我们改到周三。", "我们改到周三。"),
    ])
    func removesChineseFillers(input: String, expected: String) {
        #expect(TextCleaner.clean(input, language: .chinese) == expected)
    }

    @Test(arguments: ["那个会议改到周三。", "好啊。", "然后我们去吃饭。"])
    func keepsRealWords(input: String) {
        #expect(TextCleaner.clean(input, language: .chinese) == input)
    }
}

struct LanguageTests {
    @Test func mapsSenseVoiceLanguageCodes() {
        #expect(TranscriptionLanguage.detected("zh") == .chinese)
        #expect(TranscriptionLanguage.detected("yue") == .cantonese)
        #expect(TranscriptionLanguage.detected("EN") == .english)
        #expect(TranscriptionLanguage.detected("ja") == .japanese)
        #expect(TranscriptionLanguage.detected("ko") == .korean)
        #expect(TranscriptionLanguage.detected("fr") == nil)
        #expect(TranscriptionLanguage.detected(nil) == nil)
    }

    @Test func chineseUsesSenseVoice() {
        #expect(TranscriptionLanguage.chinese.parakeetModel == nil)
        #expect(TranscriptionLanguage.japanese.parakeetModel != nil)
        #expect(!TranscriptionLanguage.chinese.usesWordSpacing)
    }

    @Test func chineseParagraphsNeedNoTranslation() {
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        let entry = TranscriptEntry(speaker: key, startedAt: .now, text: "我们改到周三。", lastUpdate: .now, spokenLanguage: .chinese)
        #expect(!entry.needsTranslation())
    }

    @Test func tidiesSenseVoiceSpacing() {
        #expect(SentenceAligner.tidy("来週 の 会議 です。", language: .japanese) == "来週の会議です。")
        #expect(SentenceAligner.tidy("我们 改到 周三?", language: .chinese) == "我们改到周三？")
    }

    /// English heard with the language fixed to Chinese stays English, so it keeps its spaces and is translated.
    @Test func englishInAChineseRecordingIsEnglish() {
        #expect(SenseVoiceRecognizer.language(fixed: .chinese, detected: .english, text: "So your phone isn't going anywhere.") == .english)
        // SenseVoice's guess alone isn't enough: Chinese text it calls English stays Chinese.
        #expect(SenseVoiceRecognizer.language(fixed: .chinese, detected: .english, text: "我们改到周三。") == .chinese)
        #expect(SenseVoiceRecognizer.language(fixed: .chinese, detected: .japanese, text: "そうですね。") == .chinese)
        #expect(SenseVoiceRecognizer.language(fixed: nil, detected: .korean, text: "네") == .korean)
        #expect(SenseVoiceRecognizer.language(fixed: .korean, detected: .english, text: "OK, see you then.") == .english)
    }

    /// With a fixed language, a sentence SenseVoice took for another language is read again bound to the fixed one
    /// (Korean came out as Japanese kana in the accuracy benchmark); English that stays English, and Mandarin and
    /// Cantonese taken for each other, are not.
    @Test func aSentenceHeardInAnotherLanguageIsReadAgain() {
        let reread = SenseVoiceRecognizer.needsReread
        #expect(reread(.korean, .japanese, .korean))
        #expect(reread(.chinese, .japanese, .chinese))
        #expect(reread(.korean, nil, .korean))
        #expect(reread(.chinese, .english, .chinese))   // called English, but not Latin text: reported Chinese
        #expect(!reread(.chinese, .english, .english))  // code switching: stays English
        #expect(!reread(.korean, .korean, .korean))
        #expect(!reread(.chinese, .cantonese, .chinese))
        #expect(!reread(.cantonese, .chinese, .cantonese))
        #expect(!reread(nil, .japanese, .japanese))
    }

    /// Automatic: a short "uh" or "yeah" keeps the language before it instead of SenseVoice's guess (a real
    /// English meeting had 34 of 239 sentences turned into Japanese or Cantonese); longer sentences switch.
    @Test func shortWindowsKeepThePreviousLanguage() {
        let language = AutomaticRecognizer.language
        #expect(language(.japanese, "うん。", 0.6, .english) == .english)
        #expect(language(.cantonese, "哎呀。", 2.0, .english) == .english)   // short text, even in a longer window
        #expect(language(.chinese, "Yeah。", 0.8, .english) == .english)
        #expect(language(.japanese, "来週の会議は水曜日に変更できますか？", 3.0, .english) == .japanese)
        #expect(language(.english, "Can we move the review to Wednesday?", 2.5, .chinese) == .english)
        #expect(language(nil, "…", 2.0, .korean) == .korean)
        #expect(language(.english, "OK.", 0.5, .english) == .english)
    }

    /// Automatic chooses among the user's languages: a guess outside them (a friend's "哈喽哈喽" as Japanese) is no
    /// guess, so the sentence keeps the language before it and is read again in it.
    @Test func guessesOutsideTheUsersLanguagesAreIgnored() {
        #expect(AutomaticRecognizer.allowedGuess(.japanese, among: [.chinese, .english]) == nil)
        #expect(AutomaticRecognizer.allowedGuess(.english, among: [.chinese, .english]) == .english)
        #expect(AutomaticRecognizer.allowedGuess(nil, among: [.chinese]) == nil)
        let language = AutomaticRecognizer.language(detected: AutomaticRecognizer.allowedGuess(.japanese, among: [.chinese, .english]),
                                                    text: "ハのーハの。", duration: 2.5, last: .chinese)
        #expect(language == .chinese)
    }

    /// By default Automatic chooses between the system language and English; other systems keep every language.
    @Test func defaultAutomaticLanguagesFollowTheSystem() {
        #expect(TranscriptionLanguage.defaultAutomaticLanguages(preferred: ["zh-Hans-CN"]) == [.chinese, .english])
        #expect(TranscriptionLanguage.defaultAutomaticLanguages(preferred: ["zh-HK"]) == [.cantonese, .chinese, .english])
        #expect(TranscriptionLanguage.defaultAutomaticLanguages(preferred: ["ja-JP"]) == [.japanese, .english])
        #expect(TranscriptionLanguage.defaultAutomaticLanguages(preferred: ["ko-KR"]) == [.korean, .english])
        #expect(TranscriptionLanguage.defaultAutomaticLanguages(preferred: ["en-US"]) == TranscriptionLanguage.allCases)
        #expect(TranscriptionLanguage.defaultAutomaticLanguages(preferred: []) == TranscriptionLanguage.allCases)
    }

    @Test(arguments: [("Yeah.", true), ("I'm", true), ("Thank you.", false), ("うん。", true), ("そうです。", false), ("好的", true)])
    func shortText(_ text: String, short: Bool) {
        #expect(AutomaticRecognizer.isShort(text) == short)
    }

    @Test func senseVoiceTextIsOneUnitStartingWithTheWindowAndMatchedAtItsMiddle() {
        let recognition = SenseVoiceRecognizer.recognition(text: "你好。", language: .chinese, offset: 10, duration: 4)
        #expect(recognition.words == [SentenceAligner.Word(text: "你好。", time: 12, start: 10)])
        #expect(recognition.language == .chinese)
        // The paragraph is stamped where the window began, not 2 s into it.
        let labelled = SentenceAligner.label(recognition.words, turns: [SpeakerTurn(speaker: 1, start: 10, end: 14)], fallback: 0)
        let pieces = SentenceAligner.group(labelled, defaultSpeaker: 0, language: .chinese)
        #expect(pieces.map(\.start) == [10])
        #expect(pieces.map(\.speaker) == [1])
    }
}

@MainActor
struct MixedLanguageStoreTests {
    @Test func paragraphsDoNotMixLanguages() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "Hello there.", start: 0, language: .english)]), from: .system)
        store.handle(.committed([.init(speaker: 0, text: "もしもし。", start: 1, language: .japanese)]), from: .system)
        store.handle(.committed([.init(speaker: 0, text: "はい。", start: 2, language: .japanese)]), from: .system)
        #expect(store.session.entries.map(\.text) == ["Hello there.", "もしもし。はい。"])
        #expect(store.session.entries.map(\.language) == [.english, .japanese])
    }

    @Test func automaticFollowsTheDetectedLanguage() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.languageChoice = nil
        store.handle(.languageDetected(.chinese), from: .system)
        #expect(store.language == .chinese)
        store.languageChoice = .japanese
        #expect(store.language == .japanese)
    }
}

struct KoreanAndCantoneseCleaningTests {
    @Test func removesKoreanHesitations() {
        #expect(TextCleaner.clean("음, 그러니까 어 수요일 어때요?", language: .korean) == "그러니까 수요일 어때요?")
        #expect(TextCleaner.fillerCount(in: "음, 그러니까 어 수요일", language: .korean) == 2)
    }

    @Test func removesCantoneseFillers() {
        #expect(TextCleaner.clean("呃，即係，我想改時間", language: .cantonese) == "我想改時間")
        #expect(TextCleaner.fillerCount(in: "呃，即係，我想改時間", language: .cantonese) == 2)
    }
}
