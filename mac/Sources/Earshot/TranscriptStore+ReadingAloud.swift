import Foundation

/// Reading the other side's words, translated, to the user: the other half of a translated call.
extension TranscriptStore {
    /// How long something read to the user counts as recent when checking the microphone for its echo.
    static let readAloudEchoWindow: TimeInterval = 15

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
            // Noted now, since the microphone hears it while it plays, and again when it has finished playing:
            // the window counts from the end of playback. With several sentences queued, the last one played
            // well after the window measured from queueing had closed, and its echo went back to the other side.
            readAloudRecently.append((translation, .now))
            listener.speak(translation, in: target) { [weak self] in
                Task { @MainActor in self?.readAloudFinished(translation) }
            }
        }
    }

    /// Restarts the echo window for `text`, which has just finished playing.
    func readAloudFinished(_ text: String) {
        readAloudRecently.removeAll { $0.text == text }
        readAloudRecently.append((text, .now))
    }

    /// True when microphone text is only what was just read to the user, picked up from the speakers; it must
    /// not be translated and sent back to the other side.
    func isReadAloudEcho(_ text: String) -> Bool {
        let cutoff = Date.now.addingTimeInterval(-Self.readAloudEchoWindow)
        readAloudRecently.removeAll { $0.time < cutoff }
        guard !readAloudRecently.isEmpty else { return false }
        return EchoFilter.isEcho(text, of: readAloudRecently.map(\.text).joined(separator: " "))
    }
}
