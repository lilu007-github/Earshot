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

    /// Letters and digits only, lowercased: punctuation and spacing differ between the two copies.
    static func normalized(_ text: String) -> [Character] {
        text.lowercased().filter { $0.isLetter || $0.isNumber }.map { $0 }
    }

    /// The fewest single-character edits that turn `pattern` into some substring of `text`
    /// (approximate substring matching: the match may start and end anywhere in `text`).
    static func bestSubstringDistance(of pattern: [Character], in text: [Character]) -> Int {
        guard !pattern.isEmpty else { return 0 }
        guard !text.isEmpty else { return pattern.count }
        // previous[j]: edits to match pattern[..<i] ending at text[j - 1]; row 0 is free to start anywhere.
        var previous = [Int](repeating: 0, count: text.count + 1)
        var current = previous
        for i in 1...pattern.count {
            current[0] = i
            for j in 1...text.count {
                let substitution = previous[j - 1] + (pattern[i - 1] == text[j - 1] ? 0 : 1)
                current[j] = min(substitution, previous[j] + 1, current[j - 1] + 1)
            }
            swap(&previous, &current)
        }
        return previous.min() ?? pattern.count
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
