import Foundation

/// Pure helpers that turn Parakeet tokens and diarization turns into speaker-labelled text.
/// Kept free of audio and model state so they can be unit tested.
enum SentenceAligner {
    struct Word: Equatable {
        let text: String
        /// The middle of the word: the moment it is matched against the speaker intervals.
        let time: Double
        /// Where the word begins; a piece starts where its first word begins. A SenseVoice window is one word
        /// that spans the window, so its start is the window's start, not its middle.
        let start: Double
        var speaker: Int?

        init(text: String, time: Double, start: Double? = nil, speaker: Int? = nil) {
            self.text = text
            self.time = time
            self.start = start ?? time
            self.speaker = speaker
        }
    }

    struct Token {
        let text: String
        let start: Double
        let end: Double
    }

    /// A stretch of Apple's live text with the audio time it covers.
    struct TimedText: Equatable {
        let text: String
        let start: Double
        let end: Double
    }

    /// Where the next sentence should end: cut at the quietest moment between `searchFrom` and `searchTo`.
    struct CutPlan: Equatable {
        let searchFrom: Double
        let searchTo: Double
        /// False when the window is silence that only needs skipping, not transcribing.
        let hasSpeech: Bool
    }

    // MARK: - Segmenting

    /// Decides where the sentence that starts at `start` ends, using only speaker turns up to
    /// `confirmedUntil` (diarization is final there). A sentence ends at a pause of at least `minPause`,
    /// where a different speaker starts, or after `maxLength` seconds of continuous speech.
    /// Returns nil while the sentence may still be going on.
    static func nextCut(turns: [SpeakerTurn], after start: Double, confirmedUntil: Double,
                        minPause: Double = 0.3, maxLength: Double = 12, minTurn: Double = 0.25) -> CutPlan? {
        // Very short turns are usually diarization noise and should not split a sentence.
        let turns = turns
            .filter { $0.end - $0.start >= minTurn && $0.end > start && $0.start < confirmedUntil }
            .sorted { $0.start < $1.start }

        guard let first = turns.first else {
            // Nothing said yet: skip confirmed silence, keeping a margin in case speech is starting.
            let skipTo = confirmedUntil - 1
            return skipTo - start >= 1 ? CutPlan(searchFrom: skipTo, searchTo: skipTo, hasSpeech: false) : nil
        }

        // A change of speaker is cut this close to where the new turn begins.
        let changeMargin = 0.2
        var speechEnd = min(first.end, confirmedUntil)
        var speaker = first.speaker   // whoever's turn ends last so far
        for turn in turns.dropFirst() {
            let turnStart = max(turn.start, start)
            if turnStart - speechEnd >= minPause {
                return CutPlan(searchFrom: speechEnd, searchTo: turnStart, hasSpeech: true)
            }
            // Only a turn that begins after the last cut (and its search window) is a change of speaker. One
            // already going on at the cut, such as an "mm-hm" said over the sentence, was cut for once; cutting
            // at its start again would never move past it, and the words said over it would be lost.
            if turn.speaker != speaker, turn.start - start > changeMargin {
                return CutPlan(searchFrom: max(start, turn.start - changeMargin),
                               searchTo: min(confirmedUntil, turn.start + changeMargin), hasSpeech: true)
            }
            let turnEnd = min(turn.end, confirmedUntil)
            if turnEnd > speechEnd {
                speechEnd = turnEnd
                speaker = turn.speaker
            }
        }
        if confirmedUntil - speechEnd >= minPause {
            return CutPlan(searchFrom: speechEnd, searchTo: confirmedUntil, hasSpeech: true)
        }
        if speechEnd - start >= maxLength {
            return CutPlan(searchFrom: start + maxLength - 2, searchTo: start + maxLength, hasSpeech: true)
        }
        return nil
    }

    /// Apple's final words whose middle falls in a window, as words to label with speakers: each run of a final
    /// result is a word with its own times, spaces included (they are joined as they are). By the middle, so a word
    /// straddling a cut goes to one window, not to neither. Nil when there are none.
    static func appleWords(_ finals: [TimedText], from start: Double, to cut: Double) -> [Word]? {
        let words = finals
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { Word(text: $0.text, time: ($0.start + $0.end) / 2, start: $0.start) }
            .filter { $0.time >= start && $0.time < cut }
        return words.isEmpty ? nil : words
    }

    /// Whether Apple has finalized everything up to `cut`: no live (volatile) text still begins before it.
    static func appleFinished(through cut: Double, volatile: [TimedText]) -> Bool {
        !volatile.contains { $0.start < cut - 0.1 && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Apple's live text that has not been finalized yet, i.e. everything after `cut`. Final results carry
    /// per-word times; volatile ones only a start and end, so a run that straddles the cut is trimmed in
    /// proportion to the time already committed.
    static func previewText(_ runs: [TimedText], after cut: Double) -> String {
        runs.map { run -> String in
            if run.start >= cut { return run.text }
            if run.end <= cut { return "" }
            let characters = Array(run.text)
            let dropped = Int((cut - run.start) / (run.end - run.start) * Double(characters.count))
            return String(characters.dropFirst(dropped))
        }
        .joined()
        .trimmingCharacters(in: .whitespaces)
    }

    /// Apple's text for the words whose midpoint falls between two times.
    static func text(of runs: [TimedText], from start: Double, to end: Double) -> String {
        runs.filter { run in
            let middle = (run.start + run.end) / 2
            return middle >= start && middle < end
        }
        .map(\.text)
        .joined()
        .trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Words

    /// In spaced languages, tokens that start with a space (or SentencePiece's ▁) begin a new word.
    /// Japanese has no spaces, so every token is its own unit. Punctuation always attaches to the
    /// preceding unit. `offset` converts token times (relative to the clip) into session time.
    static func words(from tokens: [Token], offset: Double, language: TranscriptionLanguage = .english) -> [Word] {
        var words: [(text: String, start: Double, end: Double)] = []
        for token in tokens {
            var text = token.text.replacingOccurrences(of: "▁", with: " ")
            if !language.usesWordSpacing {
                // Japanese has no spaces, but English inside it does ("iPhone 16 Pro"): keep the marker that a
                // token began a word, and let `tidyUnspaced` keep a space only between two English words.
                // Trimming every space here ran such English together ("iPhone16Pro").
                let beganWord = text.hasPrefix(" ")
                text = text.trimmingCharacters(in: .whitespaces)
                if beganWord, !text.isEmpty { text = " " + text }
            }
            let startsWord = language.usesWordSpacing ? text.hasPrefix(" ") : !text.allSatisfy(\.isPunctuation)
            if startsWord || words.isEmpty {
                words.append((text, token.start, token.end))
            } else {
                words[words.count - 1].text += text
                words[words.count - 1].end = token.end
            }
        }
        return words
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { Word(text: $0.text, time: offset + ($0.start + $0.end) / 2, start: offset + $0.start) }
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
    static func group(_ words: [Word], defaultSpeaker: Int,
                      language: TranscriptionLanguage = .english) -> [SourcePipeline.Piece] {
        var pieces: [SourcePipeline.Piece] = []
        var text = ""
        var speaker = words.first?.speaker ?? defaultSpeaker
        var start = words.first?.start ?? 0
        for word in words {
            let wordSpeaker = word.speaker ?? speaker
            if wordSpeaker != speaker, !text.isEmpty {
                pieces.append(SourcePipeline.Piece(speaker: speaker, text: tidy(text, language: language), start: start,
                                                   language: language))
                text = ""
                start = word.start
            }
            speaker = wordSpeaker
            text += word.text
        }
        if !text.isEmpty {
            pieces.append(SourcePipeline.Piece(speaker: speaker, text: tidy(text, language: language), start: start,
                                               language: language))
        }
        return pieces
    }

    // MARK: - Text

    /// Parakeet often drops the final punctuation on short clips; borrow Apple's when both end on the same word.
    static func borrowFinalPunctuation(_ pieces: [SourcePipeline.Piece], from appleText: String,
                                       language: TranscriptionLanguage = .english) -> [SourcePipeline.Piece] {
        let appleText = appleText.trimmingCharacters(in: .whitespaces)
        guard let last = pieces.indices.last, let mark = appleText.last, language.sentenceEndings.contains(mark),
              let end = pieces[last].text.last, !end.isPunctuation,
              lastWord(of: pieces[last].text, language: language) == lastWord(of: appleText, language: language)
        else { return pieces }
        var pieces = pieces
        pieces[last] = SourcePipeline.Piece(speaker: pieces[last].speaker, text: pieces[last].text + String(mark),
                                            start: pieces[last].start, language: pieces[last].language)
        return pieces
    }

    /// Fixes recognizers' small habits: a lowercase pronoun "i" in English; spaces between words
    /// (SenseVoice) and half-width or doubled sentence punctuation ("?。") in Japanese and Chinese.
    static func tidy(_ text: String, language: TranscriptionLanguage = .english) -> String {
        switch language {
        case .english: tidyEnglish(text)
        case .korean: tidyKorean(text)
        case .japanese, .chinese, .cantonese: tidyUnspaced(text)
        }
    }

    /// Particles and endings that never stand alone in Korean. SenseVoice sometimes splits them off
    /// ("시간 을", "괜찮 아요"); they belong to the word before.
    private static let koreanSuffixes: Set<String> = ["을", "를", "은", "는", "이", "가", "의", "에", "도", "고", "요",
                                                        "아요", "어요", "에요", "이에요", "예요", "습니다", "니다", "서", "면"]

    /// Korean: single spaces, with split-off particles and endings joined back to their word.
    static func tidyKorean(_ text: String) -> String {
        var words: [String] = []
        for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            let core = word.trimmingCharacters(in: .punctuationCharacters)
            if let last = words.last, koreanSuffixes.contains(core), !last.hasSuffix(","), !last.hasSuffix(".") {
                words[words.count - 1] = last + word
            } else {
                words.append(word)
            }
        }
        return words.joined(separator: " ")
    }

    /// Japanese and Chinese: no spaces between words, full-width sentence punctuation. English inside (said with
    /// the language set to Chinese, or a name such as "iPhone 16") keeps its spaces and half-width marks: removing
    /// every space ran English sentences together ("howarewegoing").
    private static func tidyUnspaced(_ text: String) -> String {
        let characters = Array(text)
        var result = ""
        for (index, character) in characters.enumerated() {
            if character == " " {
                // Keep one space between two English words (or after English punctuation before a word).
                let next = characters[(index + 1)...].first { $0 != " " }
                if let previous = result.last, previous != " ", previous.isASCII, let next, next.isASCII,
                   next.isLetter || next.isNumber {
                    result.append(" ")
                }
                continue
            }
            let afterEnglish = result.last.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false
            switch character {
            case "?" where !afterEnglish: result.append("？")
            case "!" where !afterEnglish: result.append("！")
            default: result.append(character)
            }
        }
        for mark in ["？", "！", "?", "!"] {
            result = result.replacingOccurrences(of: mark + "。", with: mark)
        }
        return result
    }

    private static func tidyEnglish(_ text: String) -> String {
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

    /// Loudness (RMS) above which a 100 ms frame may hold speech: room noise sits well below it, soft speech above.
    static let soundThreshold: Float = 0.005

    /// True when a window holds less than 0.2 s that could be speech. SenseVoice invents a word for silence
    /// ("그."), which was then spoken to the meeting; such windows are skipped (LESSONS #36).
    static func isSilent(_ audio: [Float]) -> Bool {
        VoiceProfile.speechSeconds(in: audio, threshold: soundThreshold) < 0.2
    }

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

    private static func lastWord(of text: String, language: TranscriptionLanguage) -> String {
        guard language.usesWordSpacing else {
            // No word boundaries: compare the last character that is not punctuation.
            return text.last(where: { $0.isLetter || $0.isNumber }).map(String.init) ?? ""
        }
        return text.split(separator: " ").last.map { $0.lowercased().filter(\.isLetter) } ?? ""
    }

    private static func distance(_ t: Double, _ turn: SpeakerTurn) -> Double {
        t < turn.start ? turn.start - t : max(0, t - turn.end)
    }
}
