import Foundation
import Testing
@testable import Earshot

struct SentenceAlignerTests {
    typealias Word = SentenceAligner.Word

    private func turn(_ speaker: Int, _ start: Double, _ end: Double) -> SpeakerTurn {
        SpeakerTurn(speaker: speaker, start: start, end: end)
    }

    // MARK: - Words

    @Test func joinsSubwordTokensIntoWords() {
        let tokens = [(" He", 0.0, 0.2), ("y", 0.2, 0.4), (",", 0.4, 0.5), (" what", 0.6, 0.8), ("▁up", 0.9, 1.1), ("?", 1.1, 1.2)]
            .map { SentenceAligner.Token(text: $0.0, start: $0.1, end: $0.2) }
        let words = SentenceAligner.words(from: tokens, offset: 10)
        #expect(words.map(\.text) == [" Hey,", " what", " up?"])
        #expect(words[0].time == 10.25)   // midpoint of 0.0–0.5, shifted by the offset
        #expect(words.map(\.start) == [10.0, 10.6, 10.9])
    }

    @Test func piecesStartWhereTheirFirstWordBegins() {
        let words = [Word(text: " Not", time: 1.2, start: 1, speaker: 0), Word(text: " much.", time: 2.2, start: 2, speaker: 0),
                     Word(text: " Sure.", time: 3.3, start: 3, speaker: 1)]
        #expect(SentenceAligner.group(words, defaultSpeaker: 0).map(\.start) == [1, 3])
    }

    // MARK: - Labelling

    @Test func labelsWordsByTheTurnTheyFallIn() {
        let words = [Word(text: " a", time: 0.5), Word(text: " b", time: 1.5)]
        let labelled = SentenceAligner.label(words, turns: [turn(0, 0, 1), turn(1, 1, 2)], fallback: 9)
        #expect(labelled.map(\.speaker) == [0, 1])
    }

    @Test func snapsToANearbyTurnAndInheritsAcrossGaps() {
        let words = [Word(text: " a", time: 0.5), Word(text: " b", time: 1.3), Word(text: " c", time: 5)]
        let labelled = SentenceAligner.label(words, turns: [turn(2, 0, 1)], fallback: 9)
        // b is 0.3 s from the turn; c is far away and inherits from b.
        #expect(labelled.map(\.speaker) == [2, 2, 2])
    }

    @Test func usesFallbackWhenNoTurnsExist() {
        let labelled = SentenceAligner.label([Word(text: " a", time: 0)], turns: [], fallback: 3)
        #expect(labelled.map(\.speaker) == [3])
    }

    @Test func smoothsASingleWordBlip() {
        let words = (0..<3).map { Word(text: " w\($0)", time: Double($0) + 0.5) }
        let turns = [turn(0, 0, 1), turn(1, 1, 2), turn(0, 2, 3)]
        #expect(SentenceAligner.label(words, turns: turns, fallback: 0).map(\.speaker) == [0, 0, 0])
    }

    // MARK: - Grouping

    @Test func splitsPiecesWhenTheSpeakerChanges() {
        let words = [Word(text: " Not", time: 1, speaker: 0), Word(text: " much.", time: 2, speaker: 0),
                     Word(text: " Sure,", time: 3, speaker: 1), Word(text: " i", time: 4, speaker: 1),
                     Word(text: " see.", time: 5, speaker: 1)]
        let pieces = SentenceAligner.group(words, defaultSpeaker: 0)
        #expect(pieces.map(\.speaker) == [0, 1])
        #expect(pieces.map(\.text) == ["Not much.", "Sure, I see."])
        #expect(pieces.map(\.start) == [1, 3])
    }

    // MARK: - Text

    @Test(arguments: [
        ("i it's good", "I it's good"),
        ("so i'm here, i.", "so I'm here, I."),
        ("(i think)", "(I think)"),
        ("hi there, it is fine", "hi there, it is fine"),
    ])
    func capitalizesThePronounI(input: String, expected: String) {
        #expect(SentenceAligner.tidy(input) == expected)
    }

    @Test func borrowsApplesFinalPunctuationOnlyForTheSameLastWord() {
        let pieces = [SourcePipeline.Piece(speaker: 0, text: "Not too much", start: 0)]
        #expect(SentenceAligner.borrowFinalPunctuation(pieces, from: "Not too much.").first?.text == "Not too much.")
        #expect(SentenceAligner.borrowFinalPunctuation(pieces, from: "Not too much?").first?.text == "Not too much?")
        #expect(SentenceAligner.borrowFinalPunctuation(pieces, from: "Not too.").first?.text == "Not too much")

        let punctuated = [SourcePipeline.Piece(speaker: 0, text: "Done!", start: 0)]
        #expect(SentenceAligner.borrowFinalPunctuation(punctuated, from: "Done.").first?.text == "Done!")
    }

    @Test(arguments: [
        ("Not too much, just", "Small talk.", "small talk."),
        ("Not too much.", "Small talk.", "Small talk."),
        ("and then", "I left.", "I left."),
        ("we met", "NASA engineers.", "NASA engineers."),
    ])
    func lowercasesTheJoinOfASplitSentence(previous: String, next: String, expected: String) {
        #expect(SentenceAligner.continuing(previous, with: next) == expected)
    }

    // MARK: - Timing

    @Test func findsTheQuietestMoment() {
        // 1 s of noise with a silent gap from 0.60 to 0.70 s, at 1 kHz.
        let rate = 1_000.0
        let audio = (0..<1_000).map { index -> Float in (600..<700).contains(index) ? 0 : (index.isMultiple(of: 2) ? 0.5 : -0.5) }
        let cut = SentenceAligner.quietestTime(in: audio, offset: 0, from: 0.4, to: 0.9, sampleRate: rate)
        #expect(cut >= 0.6 && cut <= 0.7)
    }

    @Test func quietestTimeHandlesTooLittleAudio() {
        let cut = SentenceAligner.quietestTime(in: [0.1, 0.2], offset: 5, from: 5, to: 6, sampleRate: 1_000)
        #expect(cut == 5.002)
    }

    @Test func dominantSpeakerIsWhoeverTalksMost() {
        let turns = [turn(0, 0, 1), turn(1, 1, 4), turn(0, 9, 10)]
        #expect(SentenceAligner.dominantSpeaker(in: turns, from: 0.5, to: 3) == 1)
        #expect(SentenceAligner.dominantSpeaker(in: turns, from: 5, to: 6) == nil)
    }
}

struct JapaneseAlignerTests {
    private func tokens(_ texts: [String]) -> [SentenceAligner.Token] {
        texts.enumerated().map { SentenceAligner.Token(text: $1, start: Double($0) * 0.1, end: Double($0) * 0.1 + 0.1) }
    }

    @Test func everyTokenIsAUnitAndPunctuationAttaches() {
        let words = SentenceAligner.words(from: tokens([" ", "も", "し", "、", "今", "。"]), offset: 0, language: .japanese)
        #expect(words.map(\.text) == ["も", "し、", "今。"])
    }

    /// Parakeet's Japanese tokens mark where English words begin; those spaces survive into the sentence.
    @Test func keepsSpacesInsideEnglishInJapanese() {
        let words = SentenceAligner.words(from: tokens(["▁iPhone", "▁16", "▁Pro", "を", "買", "った", "。"]), offset: 0, language: .japanese)
        #expect(SentenceAligner.group(words, defaultSpeaker: 0, language: .japanese).map(\.text) == ["iPhone 16 Proを買った。"])
        let plain = SentenceAligner.words(from: tokens(["▁は", "い", "、", "▁どう", "ぞ", "。"]), offset: 0, language: .japanese)
        #expect(SentenceAligner.group(plain, defaultSpeaker: 0, language: .japanese).map(\.text) == ["はい、どうぞ。"])
    }

    @Test func groupsWithoutSpaces() {
        let words = [SentenceAligner.Word(text: "はい、", time: 0, speaker: 0),
                     SentenceAligner.Word(text: "どう", time: 1, speaker: 0),
                     SentenceAligner.Word(text: "ぞ。", time: 2, speaker: 0),
                     SentenceAligner.Word(text: "ありがとう。", time: 3, speaker: 1)]
        let pieces = SentenceAligner.group(words, defaultSpeaker: 0, language: .japanese)
        #expect(pieces.map(\.text) == ["はい、どうぞ。", "ありがとう。"])
        #expect(pieces.map(\.speaker) == [0, 1])
    }

    @Test(arguments: [
        ("どうしましたか?。", "どうしましたか？"),
        ("本当!", "本当！"),
        ("水曜日 の 午後", "水曜日の午後"),
    ])
    func normalizesJapanesePunctuation(input: String, expected: String) {
        #expect(SentenceAligner.tidy(input, language: .japanese) == expected)
    }

    /// English heard with the language set to Chinese came out with no spaces at all ("howarewegoing", from a
    /// friend's testing); English keeps its spaces and half-width marks, Chinese loses SenseVoice's spaces.
    @Test(arguments: [
        ("Those new agent experiences, how are we going to have the coexistence?",
         "Those new agent experiences, how are we going to have the coexistence?"),
        ("You know the experience when you get a new phone!", "You know the experience when you get a new phone!"),
        ("我 用 iPhone 16 Pro 打 电话 吗?", "我用iPhone 16 Pro打电话吗？"),
        ("真的 吗?。", "真的吗？"),
        ("Really?。", "Really?"),
    ])
    func keepsEnglishSpacesInChineseText(input: String, expected: String) {
        #expect(SentenceAligner.tidy(input, language: .chinese) == expected)
    }

    @Test func borrowsJapanesePunctuation() {
        let pieces = [SourcePipeline.Piece(speaker: 0, text: "わかりました", start: 0)]
        #expect(SentenceAligner.borrowFinalPunctuation(pieces, from: "わかりました。", language: .japanese).first?.text
                == "わかりました。")
        #expect(SentenceAligner.borrowFinalPunctuation(pieces, from: "わかりませんか？", language: .japanese).first?.text
                == "わかりました")
    }
}

struct SegmentingTests {
    private func turn(_ speaker: Int, _ start: Double, _ end: Double) -> SpeakerTurn {
        SpeakerTurn(speaker: speaker, start: start, end: end)
    }

    @Test func waitsWhileTheSpeakerIsStillTalking() {
        #expect(SentenceAligner.nextCut(turns: [turn(0, 0.5, 3)], after: 0, confirmedUntil: 3.1) == nil)
    }

    @Test func cutsAtAConfirmedPause() {
        let plan = SentenceAligner.nextCut(turns: [turn(0, 0.5, 3)], after: 0, confirmedUntil: 3.5)
        #expect(plan == .init(searchFrom: 3, searchTo: 3.5, hasSpeech: true))
    }

    @Test func cutsInTheGapBeforeTheNextTurn() {
        let plan = SentenceAligner.nextCut(turns: [turn(0, 0, 2), turn(0, 2.6, 4)], after: 0, confirmedUntil: 4)
        #expect(plan == .init(searchFrom: 2, searchTo: 2.6, hasSpeech: true))
    }

    @Test func cutsWhereAnotherSpeakerTakesOver() throws {
        let plan = try #require(SentenceAligner.nextCut(turns: [turn(0, 0, 2), turn(1, 2.1, 4)], after: 0, confirmedUntil: 4))
        #expect(abs(plan.searchFrom - 1.9) < 1e-9 && abs(plan.searchTo - 2.3) < 1e-9 && plan.hasSpeech)
    }

    @Test func ignoresBlipsWhenSegmenting() {
        // A 0.1 s turn from someone else in the middle of a sentence is diarization noise.
        let turns = [turn(0, 0, 2), turn(1, 2.0, 2.1), turn(0, 2.1, 4)]
        #expect(SentenceAligner.nextCut(turns: turns, after: 0, confirmedUntil: 4.1) == nil)
    }

    /// An "mm-hm" from someone else inside a sentence: cut once where it starts, then move on past it. Cutting
    /// at its start again after every cut gave windows a few milliseconds long until it ended, and the words
    /// said over it were lost.
    @Test func movesOnPastSomeoneTalkingOverTheSentence() throws {
        let turns = [turn(0, 0, 5), turn(1, 1.0, 1.6)]
        let first = try #require(SentenceAligner.nextCut(turns: turns, after: 0, confirmedUntil: 6))
        #expect(abs(first.searchFrom - 0.8) < 1e-9 && abs(first.searchTo - 1.2) < 1e-9)
        // Wherever in that window the cut landed, the interjection is not cut for again.
        for cut in [0.8, 0.9, 1.0, 1.15] {
            #expect(SentenceAligner.nextCut(turns: turns, after: cut, confirmedUntil: 6) == .init(searchFrom: 5, searchTo: 6, hasSpeech: true))
        }
        #expect(SentenceAligner.nextCut(turns: turns, after: 1.0, confirmedUntil: 5.1) == nil)   // speaker 0 still talking
    }

    @Test func forcesACutInLongMonologues() {
        let plan = SentenceAligner.nextCut(turns: [turn(0, 0, 20)], after: 0, confirmedUntil: 20, maxLength: 12)
        #expect(plan == .init(searchFrom: 10, searchTo: 12, hasSpeech: true))
    }

    @Test func skipsConfirmedSilence() {
        #expect(SentenceAligner.nextCut(turns: [], after: 0, confirmedUntil: 1.5) == nil)
        #expect(SentenceAligner.nextCut(turns: [], after: 0, confirmedUntil: 5) == .init(searchFrom: 4, searchTo: 4, hasSpeech: false))
    }

    @Test func onlyLooksAfterTheLastCut() {
        let turns = [turn(0, 0, 2), turn(1, 2.1, 4)]
        let plan = SentenceAligner.nextCut(turns: turns, after: 2.2, confirmedUntil: 4.5)
        #expect(plan == .init(searchFrom: 4, searchTo: 4.5, hasSpeech: true))
    }

    // MARK: - Preview

    private func run(_ text: String, _ start: Double, _ end: Double) -> SentenceAligner.TimedText {
        .init(text: text, start: start, end: end)
    }

    @Test func previewDropsCommittedWords() {
        let runs = [run("Hey,", 0, 0.5), run(" what's", 0.5, 1), run(" up?", 1, 1.5)]
        #expect(SentenceAligner.previewText(runs, after: 1) == "up?")
        #expect(SentenceAligner.previewText(runs, after: 0) == "Hey, what's up?")
        #expect(SentenceAligner.previewText(runs, after: 2) == "")
    }

    @Test func previewTrimsAVolatileRunInProportion() {
        // One volatile run of 10 characters over 10 s; 4 s are committed.
        #expect(SentenceAligner.previewText([run("あいうえおかきくけこ", 0, 10)], after: 4) == "おかきくけこ")
    }

    @Test func appleTextInAWindowUsesWordMidpoints() {
        let runs = [run("Hey,", 0, 0.5), run(" what's", 0.5, 1), run(" up?", 1, 1.5)]
        #expect(SentenceAligner.text(of: runs, from: 0.6, to: 1.5) == "what's up?")
    }
}

struct KoreanTidyTests {
    @Test(arguments: [
        ("네, 괜찮 아요 무슨 일 에요?", "네, 괜찮아요 무슨 일에요?"),
        ("다음 주 회의 시간 을 바꾸 고 싶어요.", "다음 주 회의 시간을 바꾸고 싶어요."),
        ("수요일  오후는   어때요?", "수요일 오후는 어때요?"),
        ("이 책 이 좋아요", "이 책이 좋아요"),   // a particle at the start stays a word
    ])
    func joinsSplitParticles(input: String, expected: String) {
        #expect(SentenceAligner.tidy(input, language: .korean) == expected)
    }
}

/// Windows with no sound are not sent to the recognizer, which would invent a word for them (LESSONS #36).
struct SilentWindowTests {
    private func tone(amplitude: Float, seconds: Double) -> [Float] {
        let step = 2 * Float.pi * 220 / 16_000
        return (0..<Int(seconds * 16_000)).map { index in amplitude * Foundation.sin(Float(index) * step) }
    }

    @Test func digitalSilenceAndRoomNoiseAreSilent() {
        #expect(SentenceAligner.isSilent([Float](repeating: 0, count: 16_000 * 2)))
        let noise = (0..<32_000).map { _ in Float.random(in: -0.003...0.003) }
        #expect(SentenceAligner.isSilent(noise))
    }

    @Test func softAndNormalSpeechAreNot() {
        #expect(!SentenceAligner.isSilent(tone(amplitude: 0.02, seconds: 1)))   // soft: RMS about 0.014
        #expect(!SentenceAligner.isSilent(tone(amplitude: 0.15, seconds: 1)))
    }

    @Test func aBriefSoundInSilenceIsStillSilence() {
        let click = [Float](repeating: 0, count: 16_000) + tone(amplitude: 0.2, seconds: 0.1) + [Float](repeating: 0, count: 16_000)
        #expect(SentenceAligner.isSilent(click))
    }
}

/// Korean takes its final text from Apple's own final results (DESIGN "Accuracy measured").
struct AppleFinalWordsTests {
    private func run(_ text: String, _ start: Double, _ end: Double) -> SentenceAligner.TimedText {
        SentenceAligner.TimedText(text: text, start: start, end: end)
    }

    @Test func onlyKoreanTakesApplesText() {
        #expect(TranscriptionLanguage.korean.finalTextFromApple)
        #expect(TranscriptionLanguage.allCases.filter(\.finalTextFromApple) == [.korean])
    }

    @Test func takesTheWordsThatBeginInTheWindow() throws {
        let finals = [run("안녕하세요 ", 0.2, 0.9), run("이번 ", 1.0, 1.3), run("주 ", 1.3, 1.5), run(" ", 1.5, 1.6),
                      run("회의를 ", 3.6, 4.2), run("다음 ", 4.1, 4.4)]
        let words = try #require(SentenceAligner.appleWords(finals, from: 0, to: 3.8))
        #expect(words.map(\.text) == ["안녕하세요 ", "이번 ", "주 "])
        #expect(words[0].start == 0.2)
        #expect(words[0].time == 0.55)
        // A word straddling the cut belongs to the window its middle is in.
        #expect(try #require(SentenceAligner.appleWords(finals, from: 3.8, to: 6)).map(\.text) == ["회의를 ", "다음 "])
        #expect(SentenceAligner.appleWords(finals, from: 2, to: 3.5) == nil)
    }

    @Test func waitsUntilNothingBeforeTheCutIsStillLive() {
        #expect(SentenceAligner.appleFinished(through: 3, volatile: []))
        #expect(SentenceAligner.appleFinished(through: 3, volatile: [run("다음", 3.5, 4.2)]))
        #expect(!SentenceAligner.appleFinished(through: 3, volatile: [run("이번 주 회의", 1.0, 3.4)]))
        #expect(SentenceAligner.appleFinished(through: 3, volatile: [run(" ", 1.0, 3.4)]))
    }
}
