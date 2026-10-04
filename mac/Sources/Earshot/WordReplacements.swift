import Foundation

/// A correction applied to every finished sentence, such as a name the recognizer keeps getting wrong.
struct WordReplacement: Codable, Identifiable, Equatable {
    var id = UUID()
    var find: String
    var replace: String
}

enum WordReplacements {
    static let key = "wordReplacements"

    static func load(from defaults: UserDefaults = .standard) -> [WordReplacement] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([WordReplacement].self, from: data)) ?? []
    }

    static func save(_ replacements: [WordReplacement], to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(replacements), forKey: key)
    }

    /// Replaces every match in one pass, ignoring case, so a replacement is never replaced again.
    /// Latin words only match whole ("Ann" leaves "Anna" alone); Chinese and Japanese have no spaces,
    /// so they match anywhere. Longer phrases win over shorter ones.
    static func apply(_ replacements: [WordReplacement], to text: String) -> String {
        let usable = replacements
            .filter { !$0.find.trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { $0.find.count > $1.find.count }
        guard !usable.isEmpty, !text.isEmpty,
              let regex = try? NSRegularExpression(pattern: usable.map { "(" + pattern(for: $0.find) + ")" }.joined(separator: "|"),
                                                   options: [.caseInsensitive])
        else { return text }

        var result = ""
        var position = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text),
                  let group = (1...usable.count).first(where: { match.range(at: $0).location != NSNotFound })
            else { continue }
            result += text[position..<range.lowerBound] + usable[group - 1].replace
            position = range.upperBound
        }
        return result + text[position...]
    }

    private static func pattern(for find: String) -> String {
        let trimmed = find.trimmingCharacters(in: .whitespaces)
        var pattern = NSRegularExpression.escapedPattern(for: trimmed)
        if let first = trimmed.unicodeScalars.first, isLatinWordCharacter(first) { pattern = "(?<![A-Za-z0-9])" + pattern }
        if let last = trimmed.unicodeScalars.last, isLatinWordCharacter(last) { pattern += "(?![A-Za-z0-9])" }
        return pattern
    }

    private static func isLatinWordCharacter(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar))
    }
}
