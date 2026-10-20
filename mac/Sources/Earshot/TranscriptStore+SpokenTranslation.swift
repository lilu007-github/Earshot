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

    /// Shows the floating recording bar while recording, when wanted.
    func applyRecordingBarVisibility() {
        guard let recordingBar else { return }
        if showRecordingBar && isRunning {
            recordingBar.show(store: self)
        } else {
            recordingBar.hide()
        }
    }

    // MARK: - Spoken translation

    func startSpeechOutput() {
        speechError = nil
        guard speakTranslation, speechOutput == nil else { return }
        guard let device = AudioOutputDevices.current(preferredUID: speechOutputUID) else {
            speechError = SpeechOutputError.noMeetingDevice.localizedDescription
            Log.audio.error("Spoken translation: no virtual output device")
            return
        }
        do {
            passingOwnVoice = speaksSpokenLanguageOnly
            let output = try SpeechOutput(deviceID: device.id, originalVolume: originalVoiceLevel)
            output.useSystemVoice = useSystemVoice
            output.naturalVoice = naturalVoice
            speechOutput = output
            passThroughSlot.set(output)
            speaker = output
            if !useSystemVoice, KokoroSynthesizer.supports(spokenLanguage) {
                output.prepareNaturalVoice(for: spokenLanguage)
            }
            if switchSystemMicrophone { engageSystemMicrophone() }
            Log.audio.info("Spoken translation into \(device.name, privacy: .public)")
        } catch {
            speechError = error.localizedDescription
        }
    }

    /// The voice picker's choice: a natural voice (woman's or man's) or the system voice.
    var spokenVoice: SpokenVoice {
        get { useSystemVoice ? .system : .natural(naturalVoice) }
        set {
            switch newValue {
            case .natural(let voice):
                useSystemVoice = false
                naturalVoice = voice
            case .system:
                useSystemVoice = true
            }
        }
    }

    /// Whether the natural voice can speak `spokenLanguage` right now: while the output runs, whether Kokoro has
    /// loaded it; otherwise whether the model is on disk at all. The picker says so next to the natural voices.
    var naturalVoiceReady: Bool {
        guard KokoroSynthesizer.supports(spokenLanguage) else { return false }
        if let speechOutput { return speechOutput.naturalVoiceIsReady(for: spokenLanguage) }
        return Storage.hasKokoro()
    }

    /// Downloads and installs BlackHole (`BlackHoleInstaller`): one click and the password; one at a time.
    func installBlackHole() async {
        // Installing restarts the system audio service, which would cut off a recording in progress.
        guard blackHoleInstall != .downloading, !isRunning else { return }
        blackHoleInstall = .downloading
        do {
            switch try await blackHoleInstaller() {
            case .installed(appeared: true): blackHoleInstall = .installed
            case .installed(appeared: false): blackHoleInstall = .needsRestart
            case .openedInstaller: blackHoleInstall = .opened
            case .cancelled: blackHoleInstall = .idle
            }
        } catch {
            Log.audio.error("BlackHole install: \(error.localizedDescription, privacy: .public)")
            blackHoleInstall = .failed(error.localizedDescription)
        }
    }

    /// Makes the meeting device the system microphone (see `switchSystemMicrophone`).
    func engageSystemMicrophone() {
        guard let device = AudioOutputDevices.current(preferredUID: speechOutputUID) else { return }
        if !systemInput.engage(meetingUID: device.uid) {
            Log.audio.error("Spoken translation: \(device.name, privacy: .public) can't be the system microphone")
        }
    }

    func stopSpeechOutput() {
        systemInput.release()
        utteranceWatch?.cancel()
        utteranceWatch = nil
        utterance = UtteranceCollector()
        earlyTranslation = nil
        // What is still being translated must not be said once the user has turned this off (or stopped).
        speakingChain?.cancel()
        speakingChain = nil
        speechOutput?.stop()
        speechOutput = nil
        passThroughSlot.set(nil)
        speaker = nil
        spokenRecently.removeAll()
        passingOwnVoice = false
    }

    /// How loud the user's own voice goes to the other side: in full while it is all they need to hear
    /// (`passingOwnVoice`), quietly under the translation with Also Send My Own Voice, otherwise not at all.
    var originalVoiceLevel: Float {
        passingOwnVoice ? Self.ownVoiceVolume : sendOriginalVoice ? Self.originalVoiceVolume : 0
    }

    func applyOriginalVoiceLevel() {
        speechOutput?.originalVolume = originalVoiceLevel
    }

    /// The recognition language is fixed to the one the other side hears, and Polish is off: the user's voice goes
    /// through from the start, rather than after their first sentence is recognized.
    var speaksSpokenLanguageOnly: Bool {
        !polishSpeech && languageChoice == spokenLanguage
    }

    /// Says `text` to the other side, noting it (when queued and again when it has played) so the microphone
    /// picking it back up is recognized as an echo. Their side adds network delay, and their speaker may play it
    /// late, so the window counts from when it finished playing.
    func say(_ text: String, in language: TranscriptionLanguage, with speaker: any Speaking) {
        spokenRecently.queued(text)
        speaker.speak(text, in: language) { [weak self] in
            Task { @MainActor in self?.spokenRecently.played(text) }
        }
    }

    /// True when microphone text is only Earshot's own voice coming back: the other side's phone or computer in
    /// the same room plays the translation aloud and the microphone hears it. It is neither transcribed nor
    /// translated, which used to start a loop: the echo, misheard, joined the user's next sentence and was said
    /// to the other side as well (LESSONS #46).
    func isSpokenEcho(_ text: String) -> Bool { spokenRecently.isEcho(text) }

    /// Tells the other side, in their language, that a real person is speaking through a live translator, so the
    /// silence while the user speaks and the wait after each sentence don't sound like a dropped line or a robot,
    /// and that the call is transcribed (and recorded, when audio is being saved): in all-party-consent places such
    /// as Washington and California everyone must know. Does nothing unless Speak to Meeting is running.
    func sayIntroduction() {
        guard let speaker else { return }
        say(Self.introduction(in: spokenLanguage, recording: isSavingAudio), in: spokenLanguage, with: speaker)
    }

    /// The introduction in the language the other side hears; `recording` adds that audio is recorded too.
    static func introduction(in language: TranscriptionLanguage, recording: Bool) -> String {
        switch language {
        case .chinese, .cantonese:
            "你好，我是真人，在用实时翻译和你说话，所以我每说一句，你要过几秒才能听到。"
                + (recording ? "本次通话会被录音并转写成文字。" : "本次通话会被转写成文字。") + "谢谢你的耐心。"
        case .japanese:
            "こんにちは。リアルタイム翻訳を使って話しているので、私の言葉は数秒遅れて聞こえます。"
                + (recording ? "この通話は録音され、文字に起こされます。" : "この通話は文字に起こされます。") + "少々お待ちください。"
        case .english, .korean:
            "Hi, I'm a real person using a live translator, so you'll hear me a few seconds after I speak. "
                + (recording ? "This call is being recorded and transcribed. " : "This call is being transcribed. ")
                + "Thanks for your patience."
        }
    }

    /// Collects the user's own words into whole utterances, then translates each into `spokenLanguage` (or
    /// polishes it, if already in that language and `polishSpeech` is on) and says it. With a voice profile,
    /// only the recognized user is spoken; without one, everything the microphone hears.
    func speakTranslation(of piece: SourcePipeline.Piece, in entryID: TranscriptEntry.ID) {
        guard speakTranslation, speaker != nil else { return }
        if voiceProfile != nil, piece.speaker != microphoneMeSlot { return }
        if isReadAloudEcho(piece.text) { return }
        if piece.language == spokenLanguage, !polishSpeech {
            passOwnVoice(starting: piece.text)
            return
        }
        if passingOwnVoice {
            // Back to a language that needs translating: their voice would be heard under its translation.
            passingOwnVoice = false
            Log.audio.info("Spoken translation: translating again; own voice off")
        }
        if let earlier = utterance.add(piece.text, language: piece.language, entryID: entryID, speaker: piece.speaker, at: .now) {
            speak(earlier.text, from: earlier.language, noting: earlier.entryID)
        }
        translateEarly()
        watchUtterance()
    }

    /// The user switched to the other side's language: from now on their own voice goes through. The words that
    /// told us so were spoken before it did, so they are said once in the speaking voice, in turn with any
    /// translation still on its way (unless Also Send My Own Voice already let them through).
    private func passOwnVoice(starting text: String) {
        guard !passingOwnVoice, let speaker else { return }
        passingOwnVoice = true
        Log.audio.info("Spoken translation: the user speaks \(self.spokenLanguage.rawValue, privacy: .public); own voice on")
        guard !sendOriginalVoice else { return }
        let (language, previous) = (spokenLanguage, speakingChain)
        speakingChain = Task {
            await previous?.value
            guard !Task.isCancelled, self.speaker === speaker else { return }
            say(text, in: language, with: speaker)
        }
    }

    /// Starts translating the utterance as it stands, during the short wait to be sure the user has finished.
    /// If they go on, the next piece starts a new translation and this one is not used.
    private func translateEarly() {
        guard let language = utterance.language, !utterance.isEmpty else { return }
        let key = EarlyTranslation.Key(text: utterance.text, source: language, target: spokenLanguage)
        guard earlyTranslation?.key != key else { return }
        earlyTranslation = EarlyTranslation(key: key, task: Task { [weak self] in
            await self?.spokenVersion(of: key.text, from: key.source, to: key.target)
        })
    }

    /// What the other side hears for `text`: its translation, or when it is already in their language, the same
    /// thing corrected. If polishing fails (Apple Intelligence off), the words are said as recognized.
    func spokenVersion(of text: String, from source: TranscriptionLanguage, to target: TranscriptionLanguage) async -> String? {
        guard source == target else { return try? await speechTranslator.translate(text, from: source, to: target) }
        do {
            return try await speechPolisher.polish(text, in: target)
        } catch {
            Log.audio.error("Spoken translation: couldn't polish (\(error.localizedDescription, privacy: .public))")
            return text
        }
    }

    /// Whether the user is still talking, for the utterance waiting to be spoken: only the speaker it came from
    /// (the recognized user, with a voice profile) counts. Anyone on the microphone used to: without headphones
    /// the other side's voice from the speakers, or Earshot reading their words aloud, kept the user's sentence
    /// waiting until it reached `maxCharacters` or the room went quiet.
    func userIsSpeaking(on pipeline: SourcePipeline) -> Bool {
        let speakers = Self.speakersToWaitFor(utterance: utterance.speakers, me: voiceProfile == nil ? nil : microphoneMeSlot)
        let speaking = pipeline.isSpeaking(by: speakers)
        if !speaking, !utterance.notedOthers, pipeline.isSpeaking {
            utterance.notedOthers = true
            Log.audio.info("Spoken translation: not waiting for someone else heard on the microphone")
        }
        return speaking
    }

    /// The speakers whose talking holds an utterance back: the recognized user, or else whoever said it.
    static func speakersToWaitFor(utterance: Set<Int>, me: Int?) -> Set<Int> {
        me.map { [$0] } ?? utterance
    }

    /// Checks a few times a second whether the user has finished the utterance.
    private func watchUtterance() {
        guard utteranceWatch == nil else { return }
        utteranceWatch = Task { [weak self] in
            while let self, !Task.isCancelled, !self.utterance.isEmpty {
                // Diarization says whether the user is still talking. Without a pipeline (tests), words in the
                // live text do; a punctuation mark Apple left behind doesn't (LESSONS #37).
                let stillSpeaking = self.pipelines[.microphone].map(self.userIsSpeaking)
                    ?? (self.previews[.microphone] ?? "").contains { $0.isLetter || $0.isNumber }
                if self.utterance.isReady(at: .now, stillSpeaking: stillSpeaking), let ready = self.utterance.take() {
                    self.speak(ready.text, from: ready.language, noting: ready.entryID)
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
            self?.utteranceWatch = nil
        }
    }

    /// Translates `text` and queues it to be spoken, in order, noting it under the paragraph.
    private func speak(_ text: String, from source: TranscriptionLanguage, noting entryID: TranscriptEntry.ID) {
        guard let speaker else { return }
        let (target, previous) = (spokenLanguage, speakingChain)
        let early = earlyTranslation?.key == EarlyTranslation.Key(text: text, source: source, target: target) ? earlyTranslation : nil
        earlyTranslation = nil
        speakingChain = Task {
            let translation = if let early { await early.task.value } else { await spokenVersion(of: text, from: source, to: target) }
            await previous?.value
            // Turned off (or stopped) while this was being translated: the output is gone, or a new one has
            // taken its place; either way the other side must not hear it now.
            guard !Task.isCancelled, self.speaker === speaker else { return }
            guard let translation, !translation.isEmpty else { return }
            say(translation, in: target, with: speaker)
            if let index = session.entries.firstIndex(where: { $0.id == entryID }) {
                let existing = session.entries[index].spokenTranslation
                session.entries[index].spokenTranslation = existing.map { $0 + (target.usesWordSpacing ? " " : "") + translation }
                    ?? translation
                scheduleSave()
            }
        }
    }
}

/// What speaks the translation: the natural voice, or a system voice by identifier.
/// What the picker offers: a natural voice (woman's or man's) or the best installed system voice. It used to list
/// every system voice for the language, forty-odd in English including novelty ones; a friend whose Kokoro
/// download hadn't finished heard the same compact voice whatever they picked, and saw a list promising forty.
enum SpokenVoice: Hashable {
    case natural(NaturalVoice)
    case system
}

/// A translation started before the utterance was known to be finished.
struct EarlyTranslation {
    struct Key: Equatable {
        let text: String
        let source: TranscriptionLanguage
        let target: TranscriptionLanguage
    }

    let key: Key
    let task: Task<String?, Never>
}
