import FluidAudio
import Foundation

/// Translating paragraphs and live text, and polishing translations with AI.
extension TranscriptStore {

    // MARK: - Translation

    /// Translates every paragraph whose current text has no translation yet. Paragraphs that grow while
    /// being translated are picked up again when that translation finishes.
    func translatePending() {
        guard showTranslation, Date.now >= translationPausedUntil else { return }
        let target = translationTarget
        for entry in session.entries where entry.needsTranslation(into: target) && !translating.contains(entry.id) {
            translating.insert(entry.id)
            let (id, source, language, sessionID) = (entry.id, entry.textToTranslate, entry.language, session.id)
            let (audioSource, requested) = (entry.speaker.source, Date.now)
            Task {
                do {
                    let translation = try await translator.translate(source, from: language, to: target)
                    // Clear the mark before looking again, or a paragraph that changed meanwhile is skipped.
                    translating.remove(id)
                    if translationNeedsLanguagePacks {   // downloaded meanwhile
                        translationNeedsLanguagePacks = false
                        translationError = nil
                    }
                    guard session.id == sessionID, target == translationTarget else { translatePending(); return }
                    if session.applyTranslation(translation, of: source, to: id, in: target) {
                        releaseHeldTranslation(of: audioSource, translatedFrom: requested)
                        scheduleSave()
                    }
                    translatePending()
                    polishPending()
                } catch {
                    translating.remove(id)
                    Log.translation.error("Translation failed: \(error.localizedDescription, privacy: .public)")
                    translationError = error.localizedDescription
                    translationPausedUntil = .now.addingTimeInterval(Self.translationRetryPause)
                    if case TranslatorError.languagePackMissing = error { translationNeedsLanguagePacks = true }
                }
            }
        }
    }

    /// Sends finished paragraphs whose translation hasn't been polished to Claude, a few at a time with
    /// the paragraphs before them as context. A paragraph is finished once another follows it, or when
    /// not recording. Results are dropped if the paragraph changed meanwhile.
    func polishPending() {
        // One request at a time: the command-line backends take seconds each, and the next batch is sent
        // as soon as this one finishes.
        guard polishWithClaude, showTranslation, polishing.isEmpty, Date.now >= polishPausedUntil,
              let polisher = makePolisher() else { return }
        let target = translationTarget
        let lastIndex = session.entries.indices.last
        let ready = session.entries.indices.filter { index in
            let entry = session.entries[index]
            return (index != lastIndex || !isRunning) && entry.translationPolished != true
                && !polishing.contains(entry.id) && entry.translation(in: target) != nil
                && entry.translationSource == entry.textToTranslate && entry.language != target
        }
        guard let first = ready.first else { return }
        let batch = Array(ready.prefix(Self.polishBatch))
        let item = { (index: Int) -> PolishItem in
            let entry = self.session.entries[index]
            return PolishItem(id: index, speaker: self.session.speaker(for: entry.speaker).displayName,
                              original: entry.textToTranslate, draft: entry.translation ?? "")
        }
        let items = batch.map(item)
        let context = (max(0, first - Self.polishContext)..<first).map(item)
        let sent = Dictionary(uniqueKeysWithValues: batch.map { (session.entries[$0].id, session.entries[$0].textToTranslate) })
        let ids = Dictionary(uniqueKeysWithValues: batch.map { ($0, session.entries[$0].id) })
        polishing.formUnion(sent.keys)
        let sessionID = session.id
        Task {
            defer { polishing.subtract(sent.keys) }
            do {
                let polished = try await polisher.polish(items, context: context, into: target)
                // An answer with nothing usable (cut off, or not JSON) is a failure, not "nothing to improve".
                guard !polished.isEmpty else { throw ClaudeClient.APIError(status: 200, message: String(localized: "unreadable answer")) }
                guard session.id == sessionID, target == translationTarget else { return }
                for (position, text) in polished {
                    guard let id = ids[position], let index = session.entries.firstIndex(where: { $0.id == id }),
                          session.entries[index].textToTranslate == sent[id] else { continue }
                    session.entries[index].translation = text
                    session.entries[index].translationPolished = true
                }
                // Paragraphs Claude skipped count as done, so they aren't sent again and again.
                for id in sent.keys {
                    if let index = session.entries.firstIndex(where: { $0.id == id }),
                       session.entries[index].textToTranslate == sent[id] {
                        session.entries[index].translationPolished = true
                    }
                }
                scheduleSave()
                polishing.subtract(sent.keys)   // before asking for the next batch, which waits for this one
                polishPending()
            } catch {
                Log.translation.error("Polishing failed: \(error.localizedDescription, privacy: .public)")
                polishPausedUntil = .now.addingTimeInterval(60)
                translationError = error.localizedDescription
            }
        }
    }

    /// How long a committed sentence's rough translation may stand in for its paragraph's (a failed translation
    /// pauses retries for `translationRetryPause`, and a stale line shouldn't sit there that long).
    static let heldTranslationLimit: Duration = .seconds(8)

    /// Called as `source`'s live text is committed: its rough translation moves from the live line to the stand-in.
    func holdPreviewTranslation(of source: AudioSource) {
        guard let translation = previewTranslations[source], showTranslation, language != translationTarget else { return }
        previewTranslations[source] = nil
        let held = HeldTranslation(text: translation, since: .now)
        heldTranslations[source] = held
        Task { [weak self] in
            try? await Task.sleep(for: Self.heldTranslationLimit)
            if self?.heldTranslations[source] == held { self?.heldTranslations[source] = nil }
        }
    }

    /// A paragraph translation requested after the sentence was committed includes it: the stand-in can go. One
    /// requested earlier doesn't (and is rejected anyway, the paragraph having grown since).
    func releaseHeldTranslation(of source: AudioSource, translatedFrom requested: Date) {
        if let held = heldTranslations[source], requested >= held.since { heldTranslations[source] = nil }
    }

    /// Translates the live text of each source. While one translation is running, newer text waits and is
    /// translated as soon as it finishes, so requests never pile up behind fast-changing previews.
    func translatePreviews() {
        for source in AudioSource.allCases {
            let text = TextCleaner.clean(previews[source] ?? "", language: language)
            guard showTranslation, language != translationTarget, !text.isEmpty else {
                if previewTranslations[source] != nil { previewTranslations[source] = nil }
                if !showTranslation || language == translationTarget { heldTranslations.removeAll() }
                continue
            }
            guard !previewsTranslating.contains(source) else { continue }
            previewsTranslating.insert(source)
            let (language, target, started) = (language, translationTarget, Date.now)
            Task {
                let translation = try? await translator.translate(text, from: language, to: target)
                previewsTranslating.remove(source)
                let current = TextCleaner.clean(previews[source] ?? "", language: language)
                // Text committed meanwhile is the stand-in's now; the live line waits for the rest's translation.
                let committedSince = heldTranslations[source].map { $0.since > started } ?? false
                if let translation, showTranslation, target == translationTarget, !current.isEmpty, !committedSince {
                    previewTranslations[source] = translation
                }
                if current != text { translatePreviews() }
            }
        }
    }
}
