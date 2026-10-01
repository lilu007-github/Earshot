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
