import Foundation

/// Builds the "clean" reading of a transcript: drops filler words and collapses stutters
/// ("you you you" → "you", "I think I think" → "I think"). The saved text stays verbatim.
enum TextCleaner {
    private static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "er", "erm", "ah", "hmm", "hm", "mm", "mmm"]
    /// Words that are legitimately doubled ("had had", "that that", "bye bye").
    private static let allowedDoubles: Set<String> = ["had", "that", "bye", "ha"]
    private static let longestRepeat = 3

    private struct Token {
        var prefix: Substring   // opening punctuation such as quotes or brackets
        var core: Substring
        var suffix: Substring   // trailing punctuation

        var key: String { core.lowercased() }
        var endsSentence: Bool { suffix.contains { ".?!".contains($0) } }
        var text: String { String(prefix + core + suffix) }
    }

    /// Cleaning runs for every paragraph whenever the transcript is shown, copied, or checked for
    /// translation, so results are remembered; a changed paragraph is simply a new key. `NSCache` is thread-safe,
    /// though not marked `Sendable`.
    nonisolated(unsafe) private static let cache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 20_000
        return cache
    }()

    static func clean(_ text: String, language: TranscriptionLanguage = .english) -> String {
        let key = "\(language.rawValue)\u{1}\(text)" as NSString
        if let cached = cache.object(forKey: key) { return cached as String }
        let cleaned = uncachedClean(text, language: language)
        cache.setObject(cleaned as NSString, forKey: key)
        return cleaned
    }

    private static func uncachedClean(_ text: String, language: TranscriptionLanguage) -> String {
        let spacedFillers: Set<String>
        switch language {
        case .english: spacedFillers = fillers
        case .korean: spacedFillers = koreanFillers
        case .japanese: return cleanUnspaced(text, fillers: japaneseFillers, pauseFillers: japanesePauseFillers)
        case .chinese: return cleanUnspaced(text, fillers: chineseFillers, pauseFillers: chinesePauseFillers)
        case .cantonese: return cleanUnspaced(text, fillers: cantoneseFillers, pauseFillers: cantonesePauseFillers)
        }
        var tokens = text.split(separator: " ").map(token)
        tokens = removeFillers(tokens, fillers: spacedFillers)
        tokens = collapseRepeats(tokens)
        return capitalizeSentences(tokens).map(\.text).joined(separator: " ")
    }

    /// How many filler words ("um", "えーと", "呃") the text contains, counted the same way `clean` removes them.
    static func fillerCount(in text: String, language: TranscriptionLanguage) -> Int {
        let key = "\(language.rawValue)\u{1}\(text)" as NSString
        if let cached = fillerCache.object(forKey: key) { return cached.intValue }
        let count = uncachedFillerCount(in: text, language: language)
        fillerCache.setObject(NSNumber(value: count), forKey: key)
        return count
    }

    /// Like cleaning, counting runs over every paragraph each time the stats are shown.
    nonisolated(unsafe) private static let fillerCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 20_000
        return cache
    }()

    private static func uncachedFillerCount(in text: String, language: TranscriptionLanguage) -> Int {
        switch language {
        case .english:
            return text.split(separator: " ").filter { fillers.contains(token($0).key) }.count
        case .korean:
            return text.split(separator: " ").filter { koreanFillers.contains(token($0).key) }.count
        case .cantonese:
            return countUnspaced(text, fillers: cantoneseFillers, pauseFillers: cantonesePauseFillers)
        case .japanese:
            return countUnspaced(text, fillers: japaneseFillers, pauseFillers: japanesePauseFillers)
        case .chinese:
            return countUnspaced(text, fillers: chineseFillers, pauseFillers: chinesePauseFillers)
        }
    }

    private static func countUnspaced(_ text: String, fillers: [String], pauseFillers: [String]) -> Int {
        var text = text
        var count = 0
        // Longer fillers come first in each list, and each match is removed so "嗯嗯" is not also two "嗯".
        for filler in fillers {
            count += text.components(separatedBy: filler).count - 1
            text = text.replacingOccurrences(of: filler, with: "|")
        }
        for filler in pauseFillers {
            for pause in pauses { count += text.components(separatedBy: filler + String(pause)).count - 1 }
        }
        return count
    }

    // MARK: - Japanese

    /// Fillers that are never real words, removed wherever they appear.
    private static let japaneseFillers = ["えーっと", "えーと", "ええと", "えっと", "あのー", "うーん", "んー"]
    /// Fillers that can also be real words ("あの本" = "that book", "まあ" = "well"), removed only
    /// when a pause follows them.
    private static let japanesePauseFillers = ["えー", "あの", "まあ", "その"]

    // MARK: - Korean

    /// Hesitation sounds written as their own word ("음, 그러니까" → "그러니까").
    private static let koreanFillers: Set<String> = ["음", "으음", "음음", "어", "어어", "에", "흠", "아아"]

    // MARK: - Cantonese

    private static let cantoneseFillers = ["呃", "嗯嗯", "嗯"]
    /// "即係" ("that is") and "嗰個" ("that one") are fillers only when a pause follows.
    private static let cantonesePauseFillers = ["即係", "嗰個", "咁"]

    // MARK: - Chinese

    private static let chineseFillers = ["呃", "嗯嗯", "嗯"]
    /// "那个" ("that") and "啊" (a sentence particle) are fillers only when a pause follows.
    private static let chinesePauseFillers = ["那个", "就是说", "啊"]

    /// Pause marks in Japanese and Chinese text.
    private static let pauses: Set<Character> = ["、", "，", ",", "…"]

    /// Japanese and Chinese have no spaces to split on, so fillers are removed as substrings.
    private static func cleanUnspaced(_ text: String, fillers: [String], pauseFillers: [String]) -> String {
        var text = text
        for filler in fillers {
            // Take a trailing pause with it so "えーと、" does not leave a stray comma.
            for pause in pauses { text = text.replacingOccurrences(of: filler + String(pause), with: "") }
            text = text.replacingOccurrences(of: filler, with: "")
        }
        for filler in pauseFillers {
            for pause in pauses { text = text.replacingOccurrences(of: filler + String(pause), with: "") }
        }
        // A removed filler can leave a pause at the very start.
        while let first = text.first, pauses.contains(first) { text.removeFirst() }
        return text.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - English

    private static func token(_ word: Substring) -> Token {
        let isWordCharacter: (Character) -> Bool = { $0.isLetter || $0.isNumber }
        let start = word.firstIndex(where: isWordCharacter) ?? word.endIndex
        let end = word.lastIndex(where: isWordCharacter).map(word.index(after:)) ?? start
        return Token(prefix: word[..<start], core: word[start..<end], suffix: word[end...])
    }

    private static func removeFillers(_ tokens: [Token], fillers: Set<String>) -> [Token] {
        var kept: [Token] = []
        var carriedPrefix: Substring = ""
        for var token in tokens {
            guard fillers.contains(token.key) else {
                token.prefix = carriedPrefix + token.prefix
                carriedPrefix = ""
                kept.append(token)
                continue
            }
            // An opening quote or bracket on the filler moves to the next word.
            carriedPrefix += token.prefix
            // "small talk, uh." keeps its full stop: move the filler's sentence ending to the previous word.
            if token.endsSentence, let last = kept.indices.last, !kept[last].endsSentence {
                kept[last].suffix = token.suffix
            }
        }
        return kept
    }

    private static func collapseRepeats(_ tokens: [Token]) -> [Token] {
        var tokens = tokens
        var changed = true
        while changed {
            changed = false
            for length in stride(from: longestRepeat, through: 1, by: -1) {
                var i = 0
                while i + 2 * length <= tokens.count {
                    let first = tokens[i..<(i + length)]
                    let second = tokens[(i + length)..<(i + 2 * length)]
                    let isRepeat = first.map(\.key) == second.map(\.key)
                        && !first.contains(where: \.endsSentence)      // "Hello? Hello?" is deliberate
                        && !first.contains(where: { $0.core.isEmpty })
                        && !(length == 1 && allowedDoubles.contains(first.first!.key))
                    if isRepeat {
                        // Keep the second copy: it carries the punctuation that follows the phrase.
                        tokens.removeSubrange(i..<(i + length))
                        changed = true
                    } else {
                        i += 1
                    }
                }
            }
        }
        return tokens
    }

    private static func capitalizeSentences(_ tokens: [Token]) -> [Token] {
        var tokens = tokens
        var atSentenceStart = true
        for i in tokens.indices {
            if atSentenceStart, let first = tokens[i].core.first, first.isLowercase {
                tokens[i].core = Substring(first.uppercased()) + tokens[i].core.dropFirst()
            }
            atSentenceStart = tokens[i].suffix.last.map { ".?!".contains($0) } ?? false
        }
        return tokens
    }
}
