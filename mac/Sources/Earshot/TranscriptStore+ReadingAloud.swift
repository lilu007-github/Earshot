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
    func readAloud(_ piece: SourcePipeline.Piece) {
        guard readOtherSideAloud, let listener, piece.language != translationTarget else { return }
        let (target, previous) = (translationTarget, readingChain)
        readingChain = Task {
            let translation = try? await speechTranslator.translate(piece.text, from: piece.language, to: target)
            await previous?.value
            guard let translation, !translation.isEmpty, !Task.isCancelled else { return }
            // Noted now and again when it has finished playing: the echo window counts from the end of playback.
            readAloudRecently.queued(translation)
            listener.speak(translation, in: target) { [weak self] in
                Task { @MainActor in self?.readAloudRecently.played(translation) }
            }
        }
    }

    /// True when microphone text is only what was just read to the user, picked up from the speakers; it must
    /// not be translated and sent back to the other side.
    func isReadAloudEcho(_ text: String) -> Bool { readAloudRecently.isEcho(text) }
}
