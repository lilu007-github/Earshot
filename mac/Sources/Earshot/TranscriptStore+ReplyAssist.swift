import Foundation

/// AI reply suggestions: when the other side of a call finishes speaking, suggest what the user could say next.
extension TranscriptStore {
    /// How long the other side must be quiet before asking (and how long a turn may run before asking anyway).
    static let replyQuiet: Duration = .milliseconds(1200)
    static let replyMaxWait: Duration = .seconds(10)

    /// The speakers who are the user: marked "This Is Me" or recognized by voice. Without one, when the
    /// recording has both sources, the microphone is the user and this Mac's audio the other side.
    var meSpeakers: Set<SpeakerKey> {
        let marked = Set(session.speakers.filter { $0.value.isMe == true }.map(\.key))
        if !marked.isEmpty { return marked }
        let sources = Set(session.entries.map(\.speaker.source))
        guard sources.count > 1 else { return [] }
        return Set(session.entries.map(\.speaker).filter { $0.source == .microphone })
    }

    /// Without a known "me", there is no telling whose turn needs a reply.
    var replyAssistNeedsMe: Bool { replyAssist && meSpeakers.isEmpty && !session.entries.isEmpty }

    /// What answers: the user's AI backend when "Summaries and Questions" may use it, otherwise Apple's model.
    var activeReplyAssistant: any ReplyAssisting {
        if let replyAssistant { return replyAssistant }
        if let client = aiClientForAnswers { return AIReplyAssistant(client: client) }
        return OnDeviceReplyAssistant()
    }

    /// "This Is Me" on a speaker: they become the user, and no one else is (the same flag the voice profile sets).
    func markAsMe(_ key: SpeakerKey) {
        for other in session.speakers.keys { session.speakers[other]?.isMe = other == key ? true : nil }
        scheduleSave()
    }

    /// Called for each committed piece: a piece from someone other than the user starts (or restarts) the wait for
    /// the end of their turn.
    func noteTurn(by speaker: SpeakerKey, entry: TranscriptEntry.ID) {
        guard replyAssist else { return }
        let me = meSpeakers
        guard !me.isEmpty, !me.contains(speaker) else {
            replyWait?.cancel()   // the user is speaking: the last suggestion was taken or isn't needed
            return
        }
        replyWait?.cancel()
        replyWait = Task { [weak self] in
            let start = ContinuousClock.now
            try? await Task.sleep(for: Self.replyQuiet)
            // Wait while that source still hears speech, but not forever.
            while let self, !Task.isCancelled, self.pipelines[speaker.source]?.isSpeaking == true,
                  ContinuousClock.now - start < Self.replyMaxWait {
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard let self, !Task.isCancelled else { return }
            await self.suggestReply(after: entry)
        }
    }

    /// Asks for a suggestion now, after the other side's paragraph `entry` (the last one when nil).
    func suggestReply(after entry: TranscriptEntry.ID? = nil) async {
        let me = meSpeakers
        guard let last = session.entries.last(where: { !me.contains($0.speaker) }),
              entry == nil || last.id == entry,
              session.entries.last?.speaker == last.speaker || entry == nil   // the user hasn't answered already
        else { return }
        // A turn often continues the paragraph already answered ("…the capital of Australia?" then "OK."): only what
        // was added since the last suggestion decides whether to ask again.
        if entry != nil {
            let added = repliedTo?.id == last.id && last.text.hasPrefix(repliedTo?.text ?? "")
                ? String(last.text.dropFirst(repliedTo?.text.count ?? 0)) : last.text
            guard Self.worthAReply(added) else { return }
        }
        repliedTo = (last.id, last.text)
        let lines = ReplyPrompt.lines(for: session.entries, me: me)
        let language = last.language
        let gloss = translationTarget == language ? nil : translationTarget
        let sessionID = session.id
        isSuggestingReply = true
        replyAssistError = nil
        defer { isSuggestingReply = false }
        do {
            let suggestion = try await activeReplyAssistant.suggest(lines: lines, language: language, gloss: gloss)
            guard session.id == sessionID else { return }
            replySuggestion = suggestion
        } catch {
            Log.recording.error("Reply suggestion failed: \(error.localizedDescription, privacy: .public)")
            replyAssistError = error.localizedDescription
        }
    }

    /// Courtesies and one-word turns ("OK.", "Thank you.", "嗯") need no suggestion; skipping them saves the
    /// user's AI quota.
    static func worthAReply(_ text: String) -> Bool {
        let letters = text.filter { $0.isLetter || $0.isNumber }
        if letters.allSatisfy(\.isASCII) {
            let words = text.split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            return words.count >= 3 || text.contains("?")
        }
        return letters.count >= 5 || text.contains("？") || text.contains("?")
    }
}
