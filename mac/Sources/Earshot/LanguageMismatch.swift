import Foundation

/// Notices a fixed language that isn't what is being spoken, such as "中文" chosen for an English video
/// (BACKLOG, "向 AudioScript 借鉴的" 4). Only SenseVoice reports what it heard, so this covers the languages it
/// reads (Chinese, Korean, Cantonese); with English or Japanese fixed, Parakeet detects nothing. Several
/// sentences in a row must agree before anything is said: one short word or a name is misheard easily.
struct LanguageMismatch: Equatable {
    var required = 3
    private(set) var streak: (language: TranscriptionLanguage, count: Int)?

    init(required: Int = 3) { self.required = required }

    /// `heard`: the language the recognizer heard instead of the fixed one, or nil when it agreed. Returns the
    /// other language the moment `required` sentences in a row were heard as it; nil otherwise.
    mutating func note(heard: TranscriptionLanguage?) -> TranscriptionLanguage? {
        guard let heard else {
            streak = nil
            return nil
        }
        let count = streak?.language == heard ? streak!.count + 1 : 1
        streak = (heard, count)
        return count == required ? heard : nil
    }

    mutating func reset() { streak = nil }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.required == rhs.required && lhs.streak?.language == rhs.streak?.language && lhs.streak?.count == rhs.streak?.count
    }
}
