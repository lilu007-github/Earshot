import Foundation

/// Reading the other side's words, translated, to the user: the other half of a translated call.
extension TranscriptStore {
    /// Opens the voice that reads to the user, on the system's default output (their headphones or speakers).
    func startReadingAloud() {
        guard readOtherSideAloud, listener == nil else { return }
        do {
            let output = try SpeechOutput(deviceID: nil)
            output.naturalVoice = naturalVoice
            if KokoroSynthesizer.supports(translationTarget) { output.prepareNaturalVoice(for: translationTarget) }
            listenerOutput = output
            listener = output
        } catch {
            Log.audio.error("Reading aloud: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stopReadingAloud() {
        readingChain?.cancel()
        readingChain = nil
        listenerOutput?.stop()
        listenerOutput = nil
        listener = nil
        readAloudRecently.removeAll()
    }

    /// Translates a piece of what the other side said into `translationTarget` on the speech channel and reads
    /// it to the user, in order. Words already in the user's language aren't read: they heard them.
    func readAloud(_ piece: SourcePipeline.Piece, in entryID: TranscriptEntry.ID) {
        guard readOtherSideAloud, let listener, piece.language != translationTarget else { return }
        if isUsersOwnWordsSentBack(piece) {
            Log.audio.info("Reading aloud: skipped the user's own words sent back by the other side")
            return
        }
        let (target, previous) = (translationTarget, readingChain)
        readingChain = Task {
            let translation = try? await speechTranslator.translate(piece.text, from: piece.language, to: target)
            await previous?.value
            guard let translation, !translation.isEmpty, !Task.isCancelled else { return }
            // Removed meanwhile, as the far-end copy of the user's words (`farEndCopy`) or by the user: not read.
            guard session.entries.contains(where: { $0.id == entryID }) else {
                Log.audio.info("Reading aloud: the paragraph was removed as an echo; not read")
                return
            }
            // Noted now and again when it has finished playing: the echo window counts from the end of playback.
            readAloudRecently.queued(translation)
            listener.speak(translation, in: target) { [weak self] in
                Task { @MainActor in self?.readAloudRecently.played(translation) }
            }
        }
    }

    /// True when system audio is the user's own words coming back from the other side while the microphone's
    /// copy is still held (`heldMicrophonePieces`): it started at least `farEndEchoDelay` before. Read aloud, the
    /// user would hear their own sentence translated back to them before echo removal dropped it (BACKLOG 11c).
    /// Started at the same moment it is the other way round: the microphone hearing the speakers.
    func isUsersOwnWordsSentBack(_ piece: SourcePipeline.Piece) -> Bool {
        guard isFilteringEcho else { return false }
        return heldMicrophonePieces.contains { held in
            isUser(held.piece.speaker) && piece.start - held.piece.start >= Self.farEndEchoDelay
                && piece.start - held.piece.start <= EchoFilter.window && EchoFilter.isEcho(piece.text, of: held.piece.text)
        }
    }

    /// True when microphone text is only what was just read to the user, picked up from the speakers; it must
    /// not be translated and sent back to the other side.
    func isReadAloudEcho(_ text: String) -> Bool { readAloudRecently.isEcho(text) }
}
