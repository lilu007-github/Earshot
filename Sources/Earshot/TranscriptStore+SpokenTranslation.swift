import FluidAudio
import Foundation

/// Speaking the user's words, translated, into a meeting.
extension TranscriptStore {

    // MARK: - Spoken translation settings

    /// Shows or hides the floating subtitles to match `showSubtitles`. Lives here rather than in a view
    /// because subtitles can be toggled from the menu bar or a shortcut while the main window is closed.
    func applySubtitleVisibility() {
        if showSubtitles {
            SubtitlePanelController.shared.show(store: self)
        } else {
            SubtitlePanelController.shared.hide()
        }
    }

    // MARK: - Spoken translation

    func startSpeechOutput() {
        speechError = nil
        guard speakTranslation else { return }
        guard let device = AudioOutputDevices.current(preferredUID: speechOutputUID) else {
            speechError = SpeechOutputError.noMeetingDevice.localizedDescription
            Log.audio.error("Spoken translation: no virtual output device")
            return
        }
        do {
            let output = try SpeechOutput(deviceID: device.id, originalVolume: sendOriginalVoice ? Self.originalVoiceVolume : 0)
            if let speechVoiceID { output.voiceIdentifiers[spokenLanguage] = speechVoiceID }
            speechOutput = output
            speaker = output
            Log.audio.info("Spoken translation into \(device.name, privacy: .public)")
        } catch {
            speechError = error.localizedDescription
        }
    }

    func stopSpeechOutput() {
        speechOutput?.stop()
        speechOutput = nil
        speaker = nil
    }

    /// Translates the user's own words into `spokenLanguage` and says them. With a voice profile, only the
    /// recognized user is spoken; without one, everything the microphone hears.
    func speakTranslation(of piece: SourcePipeline.Piece, in entryID: TranscriptEntry.ID) {
        guard speakTranslation, let speaker, piece.language != spokenLanguage else { return }
        if voiceProfile != nil, piece.speaker != microphoneMeSlot { return }
        let (text, source, target, previous) = (piece.text, piece.language, spokenLanguage, speakingChain)
        speakingChain = Task {
            let translation = try? await translator.translate(text, from: source, to: target)
            await previous?.value
            guard let translation, !translation.isEmpty else { return }
            speaker.speak(translation, in: target)
            if let index = session.entries.firstIndex(where: { $0.id == entryID }) {
                let existing = session.entries[index].spokenTranslation
                session.entries[index].spokenTranslation = existing.map { $0 + (target.usesWordSpacing ? " " : "") + translation }
                    ?? translation
                scheduleSave()
            }
        }
    }
}
