import FluidAudio
import Foundation

/// Editing transcripts, with undo.
extension TranscriptStore {

    // MARK: - Editing

    private func snapshot(entries ids: [TranscriptEntry.ID], speakers keys: [SpeakerKey]) -> EditSnapshot {
        var entries: [TranscriptEntry.ID: (index: Int, entry: TranscriptEntry)?] = [:]
        for id in ids {
            // updateValue keeps a nil ("did not exist"); assigning nil would drop the key.
            entries.updateValue(session.entries.firstIndex { $0.id == id }.map { ($0, session.entries[$0]) }, forKey: id)
        }
        var speakers: [SpeakerKey: Speaker?] = [:]
        for key in keys { speakers.updateValue(session.speakers[key], forKey: key) }
        return EditSnapshot(sessionID: session.id, entries: entries, speakers: speakers)
    }

    private func restore(_ snapshot: EditSnapshot) {
        for (id, saved) in snapshot.entries.sorted(by: { ($0.value?.index ?? 0) < ($1.value?.index ?? 0) }) {
            let current = session.entries.firstIndex { $0.id == id }
            switch (saved, current) {
            case (let saved?, let index?): session.entries[index] = saved.entry
            case (let saved?, nil): session.entries.insert(saved.entry, at: min(saved.index, session.entries.count))
            case (nil, let index?): session.entries.remove(at: index)
            case (nil, nil): break
            }
        }
        for (key, speaker) in snapshot.speakers { session.speakers[key] = speaker }
    }

    /// Makes a change undoable by remembering the paragraphs and speakers it may touch.
    private func performEdit(_ name: String, entries ids: [TranscriptEntry.ID], speakers keys: [SpeakerKey] = [],
                             _ change: () -> Void) {
        let before = snapshot(entries: ids, speakers: keys)
        let existing = Set(session.entries.map(\.id))
        change()
        // Paragraphs the change created (such as by splitting) did not exist before, so undo removes them.
        var entries = before.entries
        for entry in session.entries where !existing.contains(entry.id) {
            entries.updateValue(nil, forKey: entry.id)
        }
        scheduleSave()
        translatePending()
        registerUndo(EditSnapshot(sessionID: before.sessionID, entries: entries, speakers: before.speakers), name: name)
    }

    private func registerUndo(_ snapshot: EditSnapshot, name: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { store in
            guard store.session.id == snapshot.sessionID else { return }
            let redo = store.snapshot(entries: Array(snapshot.entries.keys), speakers: Array(snapshot.speakers.keys))
            store.restore(snapshot)
            store.scheduleSave()
            store.translatePending()
            store.registerUndo(redo, name: name)
        }
        undoManager.setActionName(name)
    }

    func updateText(of id: TranscriptEntry.ID, to text: String) {
        performEdit(String(localized: "Edit Text"), entries: [id]) { session.updateText(of: id, to: text) }
    }

    func assign(_ id: TranscriptEntry.ID, to speaker: SpeakerKey) {
        performEdit(String(localized: "Change Speaker"), entries: [id]) { session.assign(id, to: speaker) }
    }

    func assignToNewSpeaker(_ id: TranscriptEntry.ID) {
        guard let entry = session.entries.first(where: { $0.id == id }) else { return }
        let before = snapshot(entries: [id], speakers: [])
        let key = session.addSpeaker(like: entry.speaker)
        session.assign(id, to: key)
        scheduleSave()
        // The new speaker did not exist before, so undo removes it too.
        registerUndo(EditSnapshot(sessionID: before.sessionID, entries: before.entries, speakers: [key: Speaker?.none]),
                     name: String(localized: "New Speaker"))
    }

    func merge(_ source: SpeakerKey, into target: SpeakerKey) {
        let affected = session.entries.filter { $0.speaker == source }.map(\.id)
        performEdit(String(localized: "Merge Speakers"), entries: affected, speakers: [source, target]) {
            session.merge(source, into: target)
        }
    }

    func toggleHighlight(_ id: TranscriptEntry.ID) {
        performEdit(String(localized: "Highlight"), entries: [id]) { session.toggleHighlight(id) }
    }

    /// Marks the latest paragraph as important (⌃⌥H while recording).
    func highlightLatest() {
        if session.highlightLatest() { scheduleSave() }
    }

    /// From a paragraph's menu: always correct `heard` to `correct` (a custom word), here and in later
    /// transcripts. Returns how many paragraphs of the open transcript changed.
    @discardableResult
    func addCorrection(heard: String, correct: String) -> Int {
        let updated = WordReplacements.adding(heard, as: correct, to: wordReplacements)
        guard updated != wordReplacements else { return 0 }
        wordReplacements = updated
        return applyWordReplacementsToTranscript()
    }

    /// Applies the vocabulary corrections to paragraphs already in the open transcript; returns how many changed.
    @discardableResult
    func applyWordReplacementsToTranscript() -> Int {
        let changes = session.entries.compactMap { entry -> (TranscriptEntry.ID, String)? in
            let fixed = WordReplacements.apply(wordReplacements, to: entry.text)
            return fixed == entry.text ? nil : (entry.id, fixed)
        }
        guard !changes.isEmpty else { return 0 }
        performEdit(String(localized: "Apply Custom Words"), entries: changes.map(\.0)) {
            for (id, text) in changes { session.updateText(of: id, to: text) }
        }
        return changes.count
    }

    /// Replaces the open transcript's notes.
    func updateNotes(_ notes: String) {
        guard notes != (session.notes ?? "") else { return }
        session.notes = notes.isEmpty ? nil : notes
        scheduleSave()
    }

    /// Joins a paragraph onto the one before it.
    func mergeWithPrevious(_ id: TranscriptEntry.ID) {
        guard let index = session.entries.firstIndex(where: { $0.id == id }), index > 0 else { return }
        performEdit(String(localized: "Merge Paragraphs"), entries: [session.entries[index - 1].id, id]) {
            session.mergeWithPrevious(id)
        }
    }

    func deleteEntry(_ id: TranscriptEntry.ID) {
        performEdit(String(localized: "Delete Paragraph"), entries: [id]) { session.deleteEntry(id) }
    }

    /// Renames a transcript; an empty name goes back to the date.
    func renameSession(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if id == session.id {
            session.name = trimmed.isEmpty ? nil : trimmed
            saveNow()
        } else if var saved = library.sessions.first(where: { $0.id == id }) {
            saved.name = trimmed.isEmpty ? nil : trimmed
            syncNotes(&saved)
            library.save(saved)
        }
    }

    /// Stars or unstars a transcript, keeping it at the top of the list.
    func toggleStar(_ id: UUID) {
        if id == session.id {
            session.isStarred = session.isStarred == true ? nil : true
            saveNow()
        } else if var saved = library.sessions.first(where: { $0.id == id }) {
            saved.isStarred = saved.isStarred == true ? nil : true
            library.save(saved)
        }
    }

    func rename(_ key: SpeakerKey, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let previous = session.speakers[key]?.name
        let voicesBefore = voiceLibrary.voices
        performEdit(String(localized: "Rename Speaker"), entries: [], speakers: [key]) {
            session.speakers[key]?.name = trimmed.isEmpty ? nil : trimmed
        }
        guard !trimmed.isEmpty, trimmed != previous else { return }
        registerVoiceLibraryUndo(voicesBefore)
        // A corrected name keeps the voice learned under the old one instead of adding a near-copy.
        if let previous { voiceLibrary.rename(previous, to: trimmed) }
        Task { await rememberVoice(of: key, as: trimmed) }
    }

    /// Undoing a rename puts the voice library back too, in the same undo group as the transcript change: the
    /// rename moved the voice to the new name and learned a voiceprint under it, and after an undo the next
    /// recording would otherwise still label that voice with the undone name. Redo restores what undo removed.
    private func registerVoiceLibraryUndo(_ voices: [KnownVoice]) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { store in
            let current = store.voiceLibrary.voices
            store.voiceLibrary.restore(voices)
            store.registerVoiceLibraryUndo(current)
        }
    }
}

// MARK: - Updates

extension TranscriptStore {
    /// Looks for a newer version: automatically at most once a day (when turned on), or right away when
    /// the user asks, in which case "up to date" is reported too.
    func checkForUpdate(userAsked: Bool = false) async {
        guard let current = appVersion else { return }
        if !userAsked {
            guard checkForUpdates, UpdateChecker.isDue(lastCheck: defaults.object(forKey: UpdateChecker.lastCheckKey) as? Date)
            else { return }
        }
        defaults.set(Date.now, forKey: UpdateChecker.lastCheckKey)
        availableUpdate = await UpdateChecker.check(current: current, fetch: updateFeed)
        if userAsked, availableUpdate == nil {
            let message = String(localized: "Earshot \(current) is the latest version.")
            updateCheckMessage = message
            // An answer, not a state: it used to stay in the status bar for the rest of the session.
            Task {
                try? await Task.sleep(for: updateMessageLifetime)
                if updateCheckMessage == message { updateCheckMessage = nil }
            }
        }
    }
}
