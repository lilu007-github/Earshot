import Foundation
@testable import Earshot

/// How far recognized text is from what was said: word error rate for English, character error rate for Chinese,
/// Japanese, Korean and Cantonese (no word boundaries to count by). Punctuation, spaces and case don't count, since
/// the two recognizers punctuate differently and that isn't what is being measured.
struct ErrorRate: Equatable {
    /// Substitutions, insertions and deletions needed to turn the recognized units into the reference.
    var edits: Int
    /// Units (words or characters) in the reference.
    var units: Int

    var rate: Double { units == 0 ? 0 : Double(edits) / Double(units) }

    static func + (a: ErrorRate, b: ErrorRate) -> ErrorRate { ErrorRate(edits: a.edits + b.edits, units: a.units + b.units) }

    static func of(_ recognized: String, against reference: String, language: TranscriptionLanguage) -> ErrorRate {
        let said = units(reference, language: language)
        return ErrorRate(edits: distance(units(recognized, language: language), said), units: said.count)
    }

    /// What is compared: lower-case words for English, characters otherwise, after `normalized`.
    static func units(_ text: String, language: TranscriptionLanguage) -> [String] {
        let text = normalized(text, language: language)
        if language == .english {
            return text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
        }
        return text.filter { $0.isLetter || $0.isNumber }.map(String.init)
    }

    /// Writing differences that aren't recognition errors: traditional and simplified characters (SenseVoice writes
    /// Cantonese in traditional), digits and the numerals of the scripts ("3点" and "三点"), curly apostrophes.
    static func normalized(_ text: String, language: TranscriptionLanguage) -> String {
        var text = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        switch language {
        case .chinese, .cantonese:
            text = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
            text = replacingDigits(text, with: chineseDigits)
        case .japanese:
            text = replacingDigits(text, with: chineseDigits)
        case .korean:
            // Hours are counted with native numbers: 세 시 is written 3시 as often. Spaces don't count for Korean.
            text = text.replacingOccurrences(of: " ", with: "")
            for (digit, word) in koreanHours { text = text.replacingOccurrences(of: digit + "시", with: word + "시") }
        case .english:
            break
        }
        return text
    }

    private static let chineseDigits = ["0": "零", "1": "一", "2": "二", "3": "三", "4": "四",
                                        "5": "五", "6": "六", "7": "七", "8": "八", "9": "九"]
    private static let koreanHours = [("1", "한"), ("2", "두"), ("3", "세"), ("4", "네"), ("5", "다섯")]

    private static func replacingDigits(_ text: String, with numerals: [String: String]) -> String {
        String(text.flatMap { numerals[String($0)] ?? String($0) })
    }

    /// Levenshtein distance between two sequences.
    static func distance(_ a: [String], _ b: [String]) -> Int {
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var previous = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var current = [i + 1] + Array(repeating: 0, count: b.count)
            for (j, y) in b.enumerated() {
                current[j + 1] = min(previous[j + 1] + 1, current[j] + 1, previous[j] + (x == y ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }
}
