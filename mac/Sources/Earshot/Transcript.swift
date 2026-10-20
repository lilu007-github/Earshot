import SwiftUI

enum AudioSource: String, CaseIterable, Codable {
    case microphone
    case system

    var label: String {
        switch self {
        case .microphone: String(localized: "Microphone")
        case .system: String(localized: "System Audio")
        }
    }

    var systemImage: String {
        switch self {
        case .microphone: "mic"
        case .system: "speaker.wave.2"
        }
    }
}

/// A voice found by diarization. Diarization starts over on every Start and slots are per source,
/// so the same slot in another run or on the other source is a different speaker.
struct SpeakerKey: Hashable, Codable {
    let run: Int
    let source: AudioSource
    let slot: Int
}

struct Speaker: Codable {
    let number: Int
    var name: String?
    /// Recognized from the user's voice profile.
    var isMe: Bool?

    var displayName: String { name ?? String(localized: "Speaker \(number)") }

    var color: Color {
        let palette: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown, .indigo]
        return palette[max(number - 1, 0) % palette.count]
    }
}

struct TranscriptEntry: Identifiable, Codable {
    var id = UUID()
    var speaker: SpeakerKey
    let startedAt: Date
    var text: String
    var lastUpdate: Date
    /// Optional so transcripts saved before languages existed still load (as English).
    var spokenLanguage: TranscriptionLanguage?
    /// Marked as important by the user.
    var isHighlighted: Bool?
    /// What was said aloud for this paragraph by spoken translation, in the spoken language.
    var spokenTranslation: String?
    /// Translation of `translationSource` (the clean text at the time it was translated) into
    /// `translationLanguage`; nil means Chinese, for transcripts saved before the target could change.
    var translation: String?
    var translationSource: String?
    var translationLanguage: TranscriptionLanguage?
    /// True when Claude has polished `translation` (optional so older transcripts still load).
    var translationPolished: Bool?

    var language: TranscriptionLanguage { spokenLanguage ?? .english }

    func displayText(clean: Bool) -> String {
        clean ? TextCleaner.clean(text, language: language) : text
    }

    /// What gets translated: the clean text, since fillers and stutters only confuse translation.
    var textToTranslate: String { displayText(clean: true) }

    /// The translation, if it is in `target` (an older one in another language is not shown).
    func translation(in target: TranscriptionLanguage) -> String? {
        (translationLanguage ?? .chinese) == target ? translation : nil
    }

    /// True when the current text has not been translated into `target` yet. Text already in the target
    /// language needs no translation.
    func needsTranslation(into target: TranscriptionLanguage = .chinese) -> Bool {
        language != target && !textToTranslate.isEmpty
            && (translationSource != textToTranslate || (translationLanguage ?? .chinese) != target)
    }
}

/// The audio of one source during one Start/Stop run, saved for playback.
struct Recording: Codable, Equatable {
    let run: Int
    let source: AudioSource
    /// File name inside the transcript's audio folder.
    let fileName: String
    /// When the file's second zero was recorded.
    let startedAt: Date
}

/// One recording, possibly spanning several Start/Stop runs. Saved as one JSON file.
struct TranscriptSession: Identifiable, Codable {
    var id = UUID()
    var createdAt = Date.now
    /// When audio first started; transcript timestamps count from here.
    var startedAt: Date?
    var entries: [TranscriptEntry] = []
    var speakers: [SpeakerKey: Speaker] = [:]
    var runs = 0
    var summary: TranscriptSummary?
    /// Questions asked about this transcript (optional so older transcripts still load).
    var chat: [ChatMessage]?
    /// A custom title, such as the name of an imported file.
    var name: String?
    /// The imported audio or video file this transcript came from.
    var sourceFile: URL?
    /// The web page of a video transcribed from a link.
    var sourceLink: URL?
    /// The name of this transcript's Markdown copy in the notes folder, if one was written.
    var notesFileName: String?
    /// Saved audio of each run and source (optional so older transcripts still load).
    var recordings: [Recording]?
    /// Kept at the top of the transcript list.
    var isStarred: Bool?
    /// People invited to the calendar meeting this was recorded in, offered as speaker names.
    var attendees: [String]?
    /// Speaking-coach feedback for one speaker (optional so older transcripts still load).
    var coaching: SpeakingFeedback?
    /// What the user typed during the conversation; summaries and answers take it into account.
    var notes: String?
    /// The file format this was written in (`SessionLibrary.formatVersion`); nil in files from before it existed.
    var formatVersion: Int?

    /// The notes without surrounding blank space, or nil when there are none.
    var trimmedNotes: String? {
        let trimmed = notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The summary's chapters with their start times, skipping chapters whose paragraph was deleted.
    func chapterList() -> [(id: TranscriptEntry.ID, time: String, title: String)] {
        (summary?.chapters ?? []).compactMap { chapter in
            guard let entry = entries.first(where: { $0.id == chapter.entryID }) else { return nil }
            return (chapter.entryID, formatDuration(entry.startedAt.timeIntervalSince(startedAt ?? entry.startedAt)), chapter.title)
        }
    }

    /// True when paragraphs were added after the summary was made.
    var summaryIsOutdated: Bool {
        guard let summary else { return false }
        return summary.entryCount != entries.count
    }

    var title: String {
        name ?? (startedAt ?? createdAt).formatted(date: .abbreviated, time: .shortened)
    }

    var preview: String {
        entries.first?.text ?? "Empty transcript"
    }

    var duration: TimeInterval {
        guard let start = startedAt, let end = entries.map(\.lastUpdate).max() else { return 0 }
        return end.timeIntervalSince(start)
    }

    func speaker(for key: SpeakerKey) -> Speaker {
        speakers[key] ?? Speaker(number: 0)
    }

    func plainText(clean: Bool, withTranslation: Bool = false, in target: TranscriptionLanguage = .chinese) -> String {
        entries
            .compactMap { entry -> String? in
                let text = entry.displayText(clean: clean)
                guard !text.isEmpty else { return nil }
                var block = "\(speaker(for: entry.speaker).displayName): \(text)"
                if withTranslation, let translation = entry.translation(in: target) { block += "\n\(translation)" }
                return block
            }
            .joined(separator: "\n\n")
    }

    // MARK: Talk time

    /// Each speaker's share of the talking, estimated from how long their text takes to say in its language,
    /// largest first. Empty with fewer than two speakers.
    func talkShares() -> [(key: SpeakerKey, speaker: Speaker, share: Double)] {
        var seconds: [SpeakerKey: Double] = [:]
        for entry in entries {
            seconds[entry.speaker, default: 0] += Double(entry.text.count) / entry.language.charactersPerSecond
        }
        let total = seconds.values.reduce(0, +)
        guard seconds.count >= 2, total > 0 else { return [] }
        return seconds
            .map { (key: $0.key, speaker: speaker(for: $0.key), share: $0.value / total) }
            .sorted { $0.share > $1.share }
    }

    // MARK: Editing

    /// Speakers in order of their numbers, for menus.
    var orderedSpeakers: [(key: SpeakerKey, speaker: Speaker)] {
        speakers.map { ($0.key, $0.value) }.sorted { $0.speaker.number < $1.speaker.number }
    }

    /// Replaces a paragraph's text; its translation is redone because the text no longer matches.
    /// A blank line in the new text splits the paragraph: the later parts become new paragraphs by the
    /// same speaker, timed by their share of the text.
    mutating func updateText(of id: TranscriptEntry.ID, to text: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let parts = text.components(separatedBy: "\n")
            .split { $0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let first = parts.first else {
            entries.remove(at: index)
            return
        }
        let original = entries[index]
        entries[index].text = first
        guard parts.count > 1 else { return }

        let end = index + 1 < entries.count ? entries[index + 1].startedAt : original.lastUpdate
        let span = max(0, end.timeIntervalSince(original.startedAt))
        let total = Double(parts.reduce(0) { $0 + $1.count })
        var offset = Double(first.count)
        var added: [TranscriptEntry] = []
        for part in parts.dropFirst() {
            let start = original.startedAt.addingTimeInterval(span * offset / total)
            added.append(TranscriptEntry(speaker: original.speaker, startedAt: start, text: part,
                                         lastUpdate: max(start, part == parts.last ? original.lastUpdate : start),
                                         spokenLanguage: original.spokenLanguage))
            offset += Double(part.count)
        }
        // The first part runs until the second begins.
        entries[index].lastUpdate = added.first?.startedAt ?? original.lastUpdate
        entries.insert(contentsOf: added, at: index + 1)
    }

    /// Joins a paragraph onto the one before it, which keeps its speaker and start time.
    mutating func mergeWithPrevious(_ id: TranscriptEntry.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }), index > 0 else { return }
        let entry = entries.remove(at: index)
        let separator = entries[index - 1].language.usesWordSpacing ? " " : ""
        entries[index - 1].text += separator + entry.text
        entries[index - 1].lastUpdate = max(entries[index - 1].lastUpdate, entry.lastUpdate)
        if entry.isHighlighted == true { entries[index - 1].isHighlighted = true }
    }

    mutating func assign(_ id: TranscriptEntry.ID, to speaker: SpeakerKey) {
        guard let index = entries.firstIndex(where: { $0.id == id }), speakers[speaker] != nil else { return }
        entries[index].speaker = speaker
    }

    /// The same speaker continues one paragraph unless they pause longer than this…
    static let paragraphGap: TimeInterval = 10
    /// …or the paragraph gets this long. Long paragraphs are hard to read, and every new sentence makes the
    /// whole paragraph be translated again.
    static let maxParagraphCharacters = 600
    static let maxParagraphDuration: TimeInterval = 90

    /// Adds a committed piece of speech said at `time`: a speaker heard for the first time gets the next number
    /// (named after the user when `me` says it is them), and the piece continues that speaker's last paragraph
    /// when it is the newest one, in the same language, and neither the pause nor the paragraph is too long.
    /// Returns the paragraph it went into.
    @discardableResult
    mutating func append(_ text: String, language: TranscriptionLanguage, at time: Date, from key: SpeakerKey,
                         me: (isMe: Bool, name: String?) = (false, nil)) -> TranscriptEntry.ID {
        if speakers[key] == nil {
            speakers[key] = Speaker(number: nextSpeakerNumber, name: me.isMe ? me.name : nil, isMe: me.isMe ? true : nil)
        }
        if let last = entries.indices.last, entries[last].speaker == key, entries[last].language == language,
           time.timeIntervalSince(entries[last].lastUpdate) < Self.paragraphGap,
           entries[last].text.count < Self.maxParagraphCharacters,
           time.timeIntervalSince(entries[last].startedAt) < Self.maxParagraphDuration {
            let separator = language.usesWordSpacing ? " " : ""
            entries[last].text += separator + SentenceAligner.continuing(entries[last].text, with: text)
            entries[last].lastUpdate = max(time, entries[last].lastUpdate)
            return entries[last].id
        }
        let entry = TranscriptEntry(speaker: key, startedAt: time, text: text, lastUpdate: time, spokenLanguage: language)
        entries.append(entry)
        return entry.id
    }

    /// The number for the next new speaker: one past the highest in use, so a number freed by merging two
    /// speakers is never handed out again (counting speakers did, and two people shared a number and colour).
    var nextSpeakerNumber: Int {
        (speakers.values.map(\.number).max() ?? 0) + 1
    }

    /// A new speaker for paragraphs that diarization gave to the wrong person.
    mutating func addSpeaker(like key: SpeakerKey) -> SpeakerKey {
        let slot = (speakers.keys.filter { $0.run == key.run && $0.source == key.source }.map(\.slot).max() ?? 0) + 100
        let newKey = SpeakerKey(run: key.run, source: key.source, slot: slot)
        speakers[newKey] = Speaker(number: nextSpeakerNumber)
        return newKey
    }

    /// Gives all of one speaker's paragraphs to another and removes the first.
    mutating func merge(_ source: SpeakerKey, into target: SpeakerKey) {
        guard source != target, speakers[target] != nil else { return }
        for index in entries.indices where entries[index].speaker == source {
            entries[index].speaker = target
        }
        speakers[source] = nil
    }

    mutating func toggleHighlight(_ id: TranscriptEntry.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isHighlighted = entries[index].isHighlighted == true ? nil : true
    }

    /// Highlights the paragraph being spoken now: the last one (the shortcut is pressed during the moment).
    mutating func highlightLatest() -> Bool {
        guard let index = entries.indices.last else { return false }
        entries[index].isHighlighted = true
        return true
    }

    mutating func deleteEntry(_ id: TranscriptEntry.ID) {
        entries.removeAll { $0.id == id }
    }

    /// Stores a translation, unless the entry changed while it was being translated.
    @discardableResult
    mutating func applyTranslation(_ translation: String, of source: String, to id: TranscriptEntry.ID,
                                   in target: TranscriptionLanguage = .chinese) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].textToTranslate == source else { return false }
        entries[index].translation = translation
        entries[index].translationSource = source
        entries[index].translationLanguage = target
        entries[index].translationPolished = nil
        return true
    }
}

/// One element of a list that is skipped, not fatal, when it doesn't decode.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        do {
            value = try decoder.singleValueContainer().decode(Value.self)
        } catch {
            (decoder.userInfo[LoadReport.key] as? LoadReport)?.dropped.append("\(Value.self): \(error)")
            value = nil
        }
    }
}

/// Reads a transcript as fully as it can. Only its identity is essential; a part added later (summary, coaching,
/// chat…) that no longer decodes, or a damaged paragraph, is left out and noted, rather than the whole file
/// disappearing from the list (LESSONS #50).
extension TranscriptSession {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let report = decoder.userInfo[LoadReport.key] as? LoadReport
        func optional<T: Decodable>(_ key: CodingKeys) -> T? {
            do {
                return try container.decodeIfPresent(T.self, forKey: key)
            } catch {
                report?.dropped.append("\(key.stringValue): \(error)")
                return nil
            }
        }
        self.init()
        id = try container.decode(UUID.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        startedAt = optional(.startedAt)
        entries = (optional(.entries) as [Lenient<TranscriptEntry>]?)?.compactMap(\.value) ?? []
        speakers = optional(.speakers) ?? [:]
        runs = optional(.runs) ?? 0
        summary = optional(.summary)
        chat = optional(.chat)
        name = optional(.name)
        sourceFile = optional(.sourceFile)
        sourceLink = optional(.sourceLink)
        notesFileName = optional(.notesFileName)
        recordings = optional(.recordings)
        isStarred = optional(.isStarred)
        attendees = optional(.attendees)
        coaching = optional(.coaching)
        notes = optional(.notes)
        formatVersion = optional(.formatVersion)
    }
}
