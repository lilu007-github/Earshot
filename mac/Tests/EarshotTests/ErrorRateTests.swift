import Testing
@testable import Earshot

/// The scoring behind the accuracy benchmark (`AccuracyBenchmarkTests`).
struct ErrorRateTests {
    @Test func countsEnglishWordsIgnoringCaseAndPunctuation() {
        let score = ErrorRate.of("sure, small dog. You know", against: "Sure, small talk. You know,", language: .english)
        #expect(score == ErrorRate(edits: 1, units: 5))
        #expect(ErrorRate.of("What’s up?", against: "what's up", language: .english).edits == 0)
    }

    @Test func countsMissingAndExtraWords() {
        #expect(ErrorRate.of("hey up", against: "hey what's up", language: .english).edits == 1)
        #expect(ErrorRate.of("hey hey what's up", against: "hey what's up", language: .english).edits == 1)
        #expect(ErrorRate.of("", against: "hey what's up", language: .english) == ErrorRate(edits: 3, units: 3))
    }

    @Test func countsCharactersInChineseAndJapanese() {
        #expect(ErrorRate.of("星期三下午3点我有空。", against: "星期三下午三点我有空。", language: .chinese).edits == 0)
        #expect(ErrorRate.of("星期三下五三点", against: "星期三下午三点", language: .chinese) == ErrorRate(edits: 1, units: 7))
        #expect(ErrorRate.of("水曜日の午後3時", against: "水曜日の午後三時", language: .japanese).edits == 0)
    }

    @Test func traditionalAndSimplifiedAreTheSame() {
        #expect(ErrorRate.of("我想改下聽日開會嘅時間", against: "我想改下听日开会嘅时间", language: .cantonese).edits == 0)
    }

    @Test func koreanHoursMayBeDigits() {
        #expect(ErrorRate.of("수요일 오후 3시면 좋아요", against: "수요일 오후 세 시면 좋아요.", language: .korean).edits == 0)
    }

    @Test func ratesAddUp() {
        let total = ErrorRate(edits: 1, units: 10) + ErrorRate(edits: 2, units: 30)
        #expect(total == ErrorRate(edits: 3, units: 40))
        #expect(total.rate == 0.075)
    }
}
