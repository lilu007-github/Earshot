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
