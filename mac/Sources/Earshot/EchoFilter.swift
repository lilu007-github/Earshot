import Foundation

/// Recognizes the microphone picking up what the speakers are playing. Without headphones, system audio
/// reaches the transcript twice: once captured directly and once through the room into the microphone.
/// The microphone's copy is noisier and often cut into fragments, so it is matched approximately: it is an
/// echo if some stretch of what system audio said around the same time is nearly the same text.
enum EchoFilter {
    /// Minimum similarity (1 − edits / length) to the best-matching stretch of system text.
    static let threshold = 0.7
    /// Fragments shorter than this must match exactly; a few letters match loosely far too easily.
    static let shortLength = 6
    /// How far apart in time the two copies may be.
    static let window: TimeInterval = 8

    /// True when `text` from the microphone closely matches part of `systemText`.
    static func isEcho(_ text: String, of systemText: String) -> Bool {
        let microphone = normalized(text)
        guard microphone.count >= 2 else { return false }
        let distance = bestSubstringDistance(of: microphone, in: normalized(systemText))
        if microphone.count < shortLength { return distance == 0 }
        return 1 - Double(distance) / Double(microphone.count) >= threshold
    }

    /// Where in `systemText` (as a range of `normalized` characters) `text` matches, when it is an echo of it.
    static func echoRange(of text: String, in systemText: String) -> Range<Int>? {
        let microphone = normalized(text)
        guard microphone.count >= 2 else { return nil }
        let match = bestSubstringMatch(of: microphone, in: normalized(systemText))
        if microphone.count < shortLength { return match.distance == 0 ? match.range : nil }
        return 1 - Double(match.distance) / Double(microphone.count) >= threshold ? match.range : nil
    }

    /// Letters and digits only, lowercased: punctuation and spacing differ between the two copies.
    static func normalized(_ text: String) -> [Character] {
        text.lowercased().filter { $0.isLetter || $0.isNumber }.map { $0 }
    }

    /// The fewest single-character edits that turn `pattern` into some substring of `text`
    /// (approximate substring matching: the match may start and end anywhere in `text`).
    static func bestSubstringDistance(of pattern: [Character], in text: [Character]) -> Int {
        bestSubstringMatch(of: pattern, in: text).distance
    }

    /// The fewest edits, as above, and the substring of `text` they turn `pattern` into.
    static func bestSubstringMatch(of pattern: [Character], in text: [Character]) -> (distance: Int, range: Range<Int>) {
        guard !pattern.isEmpty else { return (0, 0..<0) }
        guard !text.isEmpty else { return (pattern.count, 0..<0) }
        // previous[j]: edits to match pattern[..<i] ending at text[j - 1]; row 0 is free to start anywhere.
        // start[j]: where in `text` that match begins.
        var previous = [Int](repeating: 0, count: text.count + 1)
        var current = previous
        var previousStart = Array(0...text.count)
        var currentStart = previousStart
        for i in 1...pattern.count {
            current[0] = i
            currentStart[0] = 0
            for j in 1...text.count {
                let substitution = previous[j - 1] + (pattern[i - 1] == text[j - 1] ? 0 : 1)
                if substitution <= previous[j] + 1, substitution <= current[j - 1] + 1 {
                    (current[j], currentStart[j]) = (substitution, previousStart[j - 1])
                } else if previous[j] <= current[j - 1] {
                    (current[j], currentStart[j]) = (previous[j] + 1, previousStart[j])
                } else {
                    (current[j], currentStart[j]) = (current[j - 1] + 1, currentStart[j - 1])
                }
            }
            swap(&previous, &current)
            swap(&previousStart, &currentStart)
        }
        // Of equally good matches, the one ending last: the longest stretch, not one that drops its last letters.
        let end = previous.indices.min { previous[$0] < previous[$1] || (previous[$0] == previous[$1] && $0 > $1) } ?? 0
        return (previous[end], previousStart[end]..<end)
    }
}

/// When each committed piece of recent paragraphs began, so echo timing can use the sentence that matched
/// rather than the paragraph's `lastUpdate`, the start of its last one (BACKLOG 11b): when the other side sent
/// back an earlier sentence of a long paragraph, the delay came out too short and the copy stayed. Times are
/// `pipelineStart + piece.start`, the same clock as the pieces they are compared with.
struct SentenceStarts {
    /// Each paragraph's pieces, by where they begin in its `EchoFilter.normalized` text.
    private var starts: [TranscriptEntry.ID: [(offset: Int, time: Date)]] = [:]

    /// Notes a piece that went into `paragraph` (its text now ends with the piece) at `time`. Where the join
    /// drops words both sides repeat (`SentenceAligner.continuing`), the offset comes out a little early; the
    /// most-overlapping pick in `start(of:in:)` tolerates that.
    mutating func note(_ piece: String, in paragraph: TranscriptEntry, at time: Date) {
        let offset = max(EchoFilter.normalized(paragraph.text).count - EchoFilter.normalized(piece).count, 0)
        starts[paragraph.id, default: []].append((offset, time))
    }

    /// When the piece of `paragraph` that `text` matches began: the one the match overlaps most. Nil when
    /// `text` doesn't match it, or matches only pieces already forgotten.
    func start(of text: String, in paragraph: TranscriptEntry) -> Date? {
        guard let pieces = starts[paragraph.id], let match = EchoFilter.echoRange(of: text, in: paragraph.text) else { return nil }
        let overlaps = pieces.indices.map { index in
            let end = index + 1 < pieces.count ? pieces[index + 1].offset : Int.max
            return min(end, match.upperBound) - max(pieces[index].offset, match.lowerBound)
        }
        guard let best = overlaps.indices.max(by: { overlaps[$0] < overlaps[$1] }), overlaps[best] > 0 else { return nil }
        return pieces[best].time
    }

    /// Drops pieces that began before `time`: too old to be compared with anything.
    mutating func forget(before time: Date) {
        starts = starts.compactMapValues { pieces in
            let kept = pieces.filter { $0.time >= time }
            return kept.isEmpty ? nil : kept
        }
    }
}

/// What Earshot itself said aloud lately, read to the user or spoken to the other side, so the microphone hearing
/// it back is recognized as an echo. A text counts as recent for `window` after it **finished playing** (the
/// `played` callback of `Speaking.speak(_:in:played:)`); it is noted when queued too, since the microphone hears
/// it while it plays. Measured from queueing, the fifth of five queued sentences played long after its window
/// had closed, and its echo went back to the other side as the user's words.
struct RecentSpeech {
    static let window: TimeInterval = 15
    var items: [(text: String, time: Date)] = []

    /// Notes `text` as it is queued to play.
    mutating func queued(_ text: String, at now: Date = .now) {
        items.removeAll { $0.time < now.addingTimeInterval(-Self.window) }
        items.append((text, now))
    }

    /// Restarts the window for `text`, which has just finished playing.
    mutating func played(_ text: String, at now: Date = .now) {
        items.removeAll { $0.text == text }
        items.append((text, now))
    }

    mutating func removeAll() { items.removeAll() }

    /// True when microphone `text` approximately matches something said within the window (`EchoFilter.isEcho`).
    func isEcho(_ text: String, at now: Date = .now) -> Bool {
        let recent = items.filter { $0.time >= now.addingTimeInterval(-Self.window) }
        guard !recent.isEmpty else { return false }
        return EchoFilter.isEcho(text, of: recent.map(\.text).joined(separator: " "))
    }
}
