import Foundation

/// Pure helpers that turn Parakeet tokens and diarization turns into speaker-labelled text.
/// Kept free of audio and model state so they can be unit tested.
enum SentenceAligner {
    struct Word: Equatable {
        let text: String
        let time: Double
        var speaker: Int?
    }

    struct Token {
        let text: String
        let start: Double
        let end: Double
    }

    // MARK: - Words

    /// Tokens that start with a space (or SentencePiece's ▁) begin a new word; punctuation attaches.
    /// `offset` converts token times (relative to the clip) into session time.
    static func words(from tokens: [Token], offset: Double) -> [Word] {
        var words: [(text: String, start: Double, end: Double)] = []
        for token in tokens {
            let text = token.text.replacingOccurrences(of: "▁", with: " ")
            if text.hasPrefix(" ") || words.isEmpty {
                words.append((text, token.start, token.end))
            } else {
                words[words.count - 1].text += text
                words[words.count - 1].end = token.end
            }
        }
        return words
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { Word(text: $0.text, time: offset + ($0.start + $0.end) / 2) }
    }

    /// Gives each word the speaker talking at that moment, then smooths out one-word blips.
    static func label(_ words: [Word], turns: [SpeakerTurn], fallback: Int) -> [Word] {
        var words = words
        for i in words.indices {
            let t = words[i].time
            if let turn = turns.filter({ $0.start <= t && t <= $0.end }).max(by: { ($0.end - $0.start) < ($1.end - $1.start) }) {
                words[i].speaker = turn.speaker
            } else if let nearest = turns.min(by: { distance(t, $0) < distance(t, $1) }), distance(t, nearest) < 1 {
                words[i].speaker = nearest.speaker
            }
        }

        // Unlabelled words inherit from their neighbours.
        var previous: Int? = nil
        for i in words.indices {
            if let speaker = words[i].speaker { previous = speaker } else { words[i].speaker = previous }
        }
        var next: Int? = nil
        for i in words.indices.reversed() {
            if let speaker = words[i].speaker { next = speaker } else { words[i].speaker = next ?? fallback }
        }

        // A single word sandwiched between the same speaker is almost always a labelling error.
        if words.count >= 3 {
            for i in 1..<(words.count - 1)
            where words[i - 1].speaker == words[i + 1].speaker && words[i].speaker != words[i - 1].speaker {
                words[i].speaker = words[i - 1].speaker
            }
        }
        return words
    }

    /// Joins consecutive words from the same speaker into pieces.
    static func group(_ words: [Word], defaultSpeaker: Int) -> [SourcePipeline.Piece] {
        var pieces: [SourcePipeline.Piece] = []
        var text = ""
        var speaker = words.first?.speaker ?? defaultSpeaker
        var start = words.first?.time ?? 0
        for word in words {
            let wordSpeaker = word.speaker ?? speaker
            if wordSpeaker != speaker, !text.isEmpty {
                pieces.append(SourcePipeline.Piece(speaker: speaker, text: tidy(text), start: start))
                text = ""
                start = word.time
            }
            speaker = wordSpeaker
            text += word.text
        }
        if !text.isEmpty {
            pieces.append(SourcePipeline.Piece(speaker: speaker, text: tidy(text), start: start))
        }
        return pieces
    }

    // MARK: - Text

    /// Parakeet often drops the final punctuation on short clips; borrow Apple's when both end on the same word.
    static func borrowFinalPunctuation(_ pieces: [SourcePipeline.Piece], from appleText: String) -> [SourcePipeline.Piece] {
        guard let last = pieces.indices.last, let mark = appleText.last, ".?!".contains(mark),
              let end = pieces[last].text.last, !end.isPunctuation,
              lastWord(of: pieces[last].text) == lastWord(of: appleText) else { return pieces }
        var pieces = pieces
        pieces[last] = SourcePipeline.Piece(speaker: pieces[last].speaker, text: pieces[last].text + String(mark),
                                            start: pieces[last].start)
        return pieces
    }

    /// Parakeet sometimes writes the pronoun as a lowercase "i" ("i it's", "i'm").
    static func tidy(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
            .split(separator: " ", omittingEmptySubsequences: false)
            .map { word in
                let bare = word.trimmingCharacters(in: .punctuationCharacters)
                return bare == "i" || bare.hasPrefix("i'") ? word.replacingCharacters(in: word.range(of: "i")!, with: "I") : String(word)
            }
            .joined(separator: " ")
    }

    /// A sentence split across two clips comes back as "just" + "Small talk."; lowercase the join.
    static func continuing(_ previous: String, with next: String) -> String {
        guard let end = previous.last, !".?!".contains(end),
              let firstWord = next.split(separator: " ").first,
              !firstWord.hasPrefix("I'"), firstWord != "I",
              firstWord.dropFirst().allSatisfy({ !$0.isUppercase }) else { return next }
        return next.prefix(1).lowercased() + next.dropFirst()
    }

    // MARK: - Timing

    /// The centre of the quietest 20 ms frame between two times, where cutting cannot split a word.
    static func quietestTime(in audio: [Float], offset: Double, from lower: Double, to upper: Double,
                             sampleRate: Double = SpeakerTracker.sampleRate) -> Double {
        let frame = Int(0.02 * sampleRate)
        let first = max(0, Int((lower - offset) * sampleRate))
        let last = min(audio.count, Int((upper - offset) * sampleRate)) - frame
        guard first <= last else { return min(upper, offset + Double(audio.count) / sampleRate) }

        var best = (energy: Float.infinity, index: first)
        for index in stride(from: first, through: last, by: frame / 2) {
            var energy: Float = 0
            for sample in audio[index..<(index + frame)] { energy += sample * sample }
            if energy < best.energy { best = (energy, index) }
        }
        return offset + Double(best.index + frame / 2) / sampleRate
    }

    /// The speaker who talks the most between two times, or nil if nobody does.
    static func dominantSpeaker(in turns: [SpeakerTurn], from start: Double, to end: Double) -> Int? {
        var overlap: [Int: Double] = [:]
        for turn in turns {
            let shared = min(end, turn.end) - max(start, turn.start)
            if shared > 0 { overlap[turn.speaker, default: 0] += shared }
        }
        return overlap.max { $0.value < $1.value }?.key
    }

    private static func lastWord(of text: String) -> String {
        text.split(separator: " ").last.map { $0.lowercased().filter(\.isLetter) } ?? ""
    }

    private static func distance(_ t: Double, _ turn: SpeakerTurn) -> Double {
        t < turn.start ? turn.start - t : max(0, t - turn.end)
    }
}
