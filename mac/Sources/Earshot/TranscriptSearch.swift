import SwiftUI

/// Finds text across transcripts: originals, translations, summaries, speaker names, and titles.
/// Matching ignores case, accents, and full-width/half-width differences ("ａｂｃ" finds "abc").
enum TranscriptSearch {
    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    struct Result: Equatable {
        /// Occurrences in the transcript text, translations, and summary.
        let matchCount: Int
        /// A short excerpt around the first match, for the sidebar.
        let snippet: String
        /// The first paragraph that matches, to scroll to.
        let firstEntryID: TranscriptEntry.ID?
    }

    static func ranges(of query: String, in text: String) -> [Range<String.Index>] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return [] }
        var ranges: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: query, options: options, range: searchStart..<text.endIndex) {
            ranges.append(range)
            searchStart = range.upperBound
        }
        return ranges
    }

    /// Nil when nothing in the session matches.
    static func search(_ session: TranscriptSession, for query: String) -> Result? {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        var count = 0
        var snippet: String?
        var firstEntryID: TranscriptEntry.ID?

        for entry in session.entries {
            for text in [entry.text, entry.translation ?? ""] {
                let found = ranges(of: query, in: text)
                guard let first = found.first else { continue }
                count += found.count
                if snippet == nil {
                    snippet = excerpt(of: text, around: first)
                    firstEntryID = entry.id
                }
            }
        }
        if let notes = session.trimmedNotes {
            let found = ranges(of: query, in: notes)
            if let first = found.first {
                count += found.count
                if snippet == nil { snippet = excerpt(of: notes, around: first) }
            }
        }
        if let summary = session.summary {
            let texts = [summary.overview] + summary.keyPoints + (summary.actionItems ?? [])
                + summary.vocabulary.map { "\($0.term)：\($0.meaning)" }
            for text in texts {
                let found = ranges(of: query, in: text)
                guard let first = found.first else { continue }
                count += found.count
                if snippet == nil { snippet = excerpt(of: text, around: first) }
            }
        }
        // A title or speaker name that matches still finds the session, even with no text matches.
        let names = [session.title] + session.speakers.values.map(\.displayName)
        if snippet == nil, let name = names.first(where: { !ranges(of: query, in: $0).isEmpty }) {
            snippet = name
        }
        return snippet.map { Result(matchCount: count, snippet: $0, firstEntryID: firstEntryID) }
    }

    /// The paragraphs whose text or translation contains `query`, in transcript order.
    static func matchingEntryIDs(in session: TranscriptSession, for query: String) -> [TranscriptEntry.ID] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return session.entries.filter { entry in
            !ranges(of: query, in: entry.text).isEmpty || !ranges(of: query, in: entry.translation ?? "").isEmpty
        }.map(\.id)
    }

    /// About `radius` characters either side of the match, with "…" where text was cut.
    static func excerpt(of text: String, around range: Range<String.Index>, radius: Int = 20) -> String {
        let start = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
        let body = text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        return (start > text.startIndex ? "…" : "") + body + (end < text.endIndex ? "…" : "")
    }

    /// The text with every match marked, for display.
    static func highlighted(_ text: String, query: String) -> AttributedString {
        var attributed = AttributedString(text)
        for range in ranges(of: query, in: text) {
            guard let lower = AttributedString.Index(range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(range.upperBound, within: attributed) else { continue }
            attributed[lower..<upper].backgroundColor = .yellow.opacity(0.45)
        }
        return attributed
    }
}
