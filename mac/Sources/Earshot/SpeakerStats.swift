import Foundation

/// How each person spoke: for meeting reviews and for practising a language.
struct SpeakerStats {
    let key: SpeakerKey
    let speaker: Speaker
    /// Estimated share of the talking time, 0–1.
    var share: Double = 0
    /// Times this person took the floor (consecutive paragraphs count once).
    var turns = 0
    /// Words, or characters for Chinese and Japanese.
    var words = 0
    var countsCharacters = false
    var questions = 0
    var fillers = 0
    /// The most words said in one turn.
    var longestTurn = 0

    /// Fillers per 100 words.
    var fillerRate: Double { words > 0 ? Double(fillers) * 100 / Double(words) : 0 }

    static func compute(for session: TranscriptSession) -> [SpeakerStats] {
        var stats: [SpeakerKey: SpeakerStats] = [:]
        var spacedWords: [SpeakerKey: Int] = [:]
        var unspacedCharacters: [SpeakerKey: Int] = [:]
        var previous: SpeakerKey?
        var currentTurn = 0

        for entry in session.entries where !entry.text.isEmpty {
            let key = entry.speaker
            var item = stats[key] ?? SpeakerStats(key: key, speaker: session.speaker(for: key))
            let count = wordCount(entry.text, language: entry.language)
            if entry.language.usesWordSpacing {
                spacedWords[key, default: 0] += count
            } else {
                unspacedCharacters[key, default: 0] += count
            }
            if key == previous {
                currentTurn += count
            } else {
                item.turns += 1
                currentTurn = count
            }
            previous = key
            item.words += count
            item.longestTurn = max(item.longestTurn, currentTurn)
            item.questions += entry.text.filter { $0 == "?" || $0 == "？" }.count
            item.fillers += TextCleaner.fillerCount(in: entry.text, language: entry.language)
            stats[key] = item
        }

        let shares = Dictionary(session.talkShares().map { ($0.key, $0.share) }, uniquingKeysWith: { first, _ in first })
        return stats.values.map { item in
            var item = item
            item.share = shares[item.key] ?? (stats.count == 1 ? 1 : 0)
            item.countsCharacters = unspacedCharacters[item.key, default: 0] > spacedWords[item.key, default: 0]
            return item
        }
        .sorted { $0.words > $1.words }
    }

    /// Words separated by spaces, or letters for languages written without spaces.
    static func wordCount(_ text: String, language: TranscriptionLanguage) -> Int {
        if language.usesWordSpacing {
            return text.split(whereSeparator: \.isWhitespace).filter { $0.contains(where: \.isLetter) }.count
        }
        return text.filter { $0.isLetter || $0.isNumber }.count
    }
}
