import FluidAudio
import Foundation

/// Starting and stopping, committed text, speaker echo, and the transcript library.
extension TranscriptStore {

    // MARK: - Transcripts

    func newSession() {
        guard isIdle else { return }
        saveNow()
        session = TranscriptSession()
        previews.removeAll()
        summaryError = nil
    }

    func open(_ id: UUID) {
        guard isIdle, id != session.id, let saved = library.sessions.first(where: { $0.id == id }) else { return }
        saveNow()
        session = saved
        previews.removeAll()
        summaryError = nil
        translationPausedUntil = .distantPast
        translatePending()
    }

    func delete(_ id: UUID) {
        guard isIdle else { return }
        let fileName = (id == session.id ? session : library.sessions.first { $0.id == id })?.notesFileName
        if id == session.id { pendingSave?.cancel() }
        // Nothing else changes unless the transcript's file is really gone (the status bar says why not).
        guard library.delete(id) else { return }
        // An older name may be shared with another transcript's copy; that copy stays.
        if let fileName, let notesFolder, !notesFileNames(except: id).contains(fileName) {
            NotesFolderSync.remove(fileName, from: URL(fileURLWithPath: notesFolder))
        }
        if id == session.id { session = TranscriptSession() }
    }

    func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task {
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    /// Saves now instead of after the usual short delay, e.g. before the app quits.
    func flush() {
        saveNow()
    }

    /// Before the app quits: a recording in progress is stopped first (its pipelines finish the last sentence and
    /// the recording files are closed), and what was waiting for the save delay is saved now. `AppDelegate` calls
    /// this; ⌘Q used to skip both, losing the last second of text and leaving the run's audio files unfinished.
    func prepareToQuit() async {
        if isRunning {
            await stop()
        } else {
            flush()
        }
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        // The notes copy is written when the transcript is at rest, not on every sentence while recording.
        if !isRunning { syncNotes(&session) }
        library.save(session)
    }

    /// Every transcript, with the open one as it is now (first, while it isn't saved because it has no text yet).
    /// The sidebar, the vocabulary notebook and Ask All Transcripts each used to build this themselves.
    var allSessions: [TranscriptSession] {
        var sessions = library.sessions.map { $0.id == session.id ? session : $0 }
        if !sessions.contains(where: { $0.id == session.id }) { sessions.insert(session, at: 0) }
        return sessions
    }

    // MARK: - Notes folder

    /// Writes `session`'s Markdown copy into the notes folder, if one is chosen, remembering its file name.
    func syncNotes(_ session: inout TranscriptSession) {
        guard let notesFolder, !session.entries.isEmpty else { return }
        do {
            session.notesFileName = try NotesFolderSync.write(session, to: URL(fileURLWithPath: notesFolder),
                                                              clean: defaults.bool(forKey: "cleanTranscript"),
                                                              target: translationTarget, previous: session.notesFileName,
                                                              claimedByOthers: notesFileNames(except: session.id))
            notesSyncError = nil
        } catch {
            Log.storage.error("Notes folder: \(error.localizedDescription, privacy: .public)")
            notesSyncError = error.localizedDescription
        }
    }

    /// The notes-folder file names other transcripts use.
    func notesFileNames(except id: UUID) -> Set<String> {
        Set(library.sessions.filter { $0.id != id }.compactMap(\.notesFileName))
    }

    /// Writes every transcript into a newly chosen notes folder.
    func syncAllNotes() {
        for var saved in library.sessions where saved.id != session.id {
            let before = saved.notesFileName
            syncNotes(&saved)
            if saved.notesFileName != before { library.save(saved) }
        }
        if !session.entries.isEmpty, !isRunning { saveNow() }
    }

    func start() async {
        guard !isRunning, !isBusy, captureMicrophone || captureSystemAudio else { return }

        do {
            let choice = languageChoice
            let previewLanguage = language
            let sources = AudioSource.allCases.filter { $0 == .microphone ? captureMicrophone : captureSystemAudio }
            status = .preparing(String(localized: "Loading Apple speech model for \(previewLanguage.displayName)…"))
            _ = try await LiveTranscriber.prepare(localeID: previewLanguage.appleLocaleID)

            let recognizers: [AudioSource: any SpeechRecognizing]
            if let choice {
                status = .preparing(Storage.hasModel(for: choice)
                    ? String(localized: "Loading \(choice.displayName) models…")
                    : String(localized: "Loading \(choice.displayName) models (the first run downloads about \(choice.modelSize))…"))
                let shared = try await ModelLibrary.shared.recognizer(for: choice, progress: modelProgress(choice.modelName))
                recognizers = Self.recognizers(for: sources) { shared }
            } else {
                // Language detection is SenseVoice, the Chinese model.
                status = .preparing(Storage.hasModel(for: .chinese)
                    ? String(localized: "Loading language detection…")
                    : String(localized: "Loading language detection (the first run downloads about \(SenseVoiceRecognizer.modelSize))…"))
                let senseVoice = try await ModelLibrary.shared.senseVoiceManager(progress: modelProgress(TranscriptionLanguage.chinese.modelName))
                let allowed = automaticLanguages
                recognizers = Self.recognizers(for: sources) {
                    AutomaticRecognizer(senseVoice: senseVoice, initialLanguage: previewLanguage, allowed: allowed)
                }
                detectedLanguage = previewLanguage
            }

            if captureMicrophone {
                status = .preparing(String(localized: "Waiting for microphone access…"))
                guard await MicrophoneCapture.requestPermission() else { throw MicrophoneError.permissionDenied }
            }

            status = .preparing(String(localized: "Starting…"))
            microphoneMeSlot = nil
            let nextRun = session.runs + 1
            var recordings: [Recording] = []
            for source in sources {
                let enrollment = source == .microphone ? voiceProfile?.samples : nil
                let models = try await ModelLibrary.shared.sortformerModels(progress: modelProgress(SpeakerTracker.modelName))
                let tracker = SpeakerTracker(models: models, enrollment: enrollment)
                if source == .microphone { microphoneMeSlot = tracker.enrolledSlot }
                var recorder: AudioFileRecorder?
                if savesAudioThisRun {
                    let fileName = "run\(nextRun)-\(source.rawValue).m4a"
                    recorder = try? AudioFileRecorder(url: library.audioDirectory(for: session.id).appending(path: fileName))
                    if recorder != nil {
                        recordings.append(Recording(run: nextRun, source: source, fileName: fileName, startedAt: .now))
                    }
                }
                guard let recognizer = recognizers[source] else { continue }
                let pipeline = SourcePipeline(previewLanguage: previewLanguage, automatic: choice == nil,
                                              recognizer: recognizer, tracker: tracker, recorder: recorder) { [weak self] event in
                    MainActor.assumeIsolated { self?.handle(event, from: source) }
                }
                try await pipeline.start()
                pipelines[source] = pipeline
            }

            session.runs += 1
            pipelineStart = .now
            recordingClock = RecordingClock(startedAt: pipelineStart)
            let origin = mach_absolute_time()
            // The files start with the first captured buffer, which is about now.
            session.recordings = (session.recordings ?? []) + recordings.map {
                Recording(run: $0.run, source: $0.source, fileName: $0.fileName, startedAt: pipelineStart)
            }
            isSavingAudio = !recordings.isEmpty
            startSpeechOutput()
            startReadingAloud()
            captureError = nil
            if let pipeline = pipelines[.microphone] {
                let capture = MicrophoneCapture()
                microphone = capture
                capture.onFailure = { [weak self] error in self?.captureFailed(.microphone, error) }
                let output = passThroughSlot
                let timeline = CaptureTimeline(origin: origin)
                try capture.start(device: { [weak self] in
                    AudioInputDevices.current(preferredUID: self?.microphoneUID)?.id
                }, onTimedBuffer: { [pauseFlag] buffer, time in
                    let buffers = timeline.buffers(for: buffer, at: time, paused: pauseFlag.isOn)
                    guard !buffers.isEmpty else { return }
                    buffers.forEach(pipeline.append)
                    output.passThrough(buffer)
                })
            }
            systemAudioActive = pipelines[.system] != nil
            if let pipeline = pipelines[.system] {
                let capture = SystemAudioCapture()
                systemAudio = capture
                capture.onFailure = { [weak self] error in self?.captureFailed(.system, error) }
                let timeline = CaptureTimeline(origin: origin)
                try capture.start(app: systemAudioApp, onTimedBuffer: { [pauseFlag] buffer, time in
                    timeline.buffers(for: buffer, at: time, paused: pauseFlag.isOn).forEach(pipeline.append)
                })
            }

            if session.startedAt == nil {
                session.startedAt = pipelineStart
                nameAfterCalendarMeeting()
            }
            status = .running
            lastActivity = .now
            stoppedForSilence = false
            watchLevels()
            // Speaker keys repeat across transcripts (each starts at run 1), so attempts start over.
            liveRecognitionAttempts.removeAll()
            watchForSilence()
            Log.recording.info("Started run \(self.run, privacy: .public): sources \(sources.map(\.rawValue), privacy: .public), language \(choice?.rawValue ?? "automatic", privacy: .public), voice profile \(self.voiceProfile != nil), me slot \(self.microphoneMeSlot ?? -1)")
        } catch {
            Log.recording.error("Could not start: \(error.localizedDescription, privacy: .public)")
            await teardown()
            status = .failed(error.localizedDescription)
        }
    }

    /// A source stopped delivering audio and couldn't be restarted: say so, rather than showing a recording that
    /// hears nothing. The other source (if any) carries on; stopping and starting again rebuilds both.
    func captureFailed(_ source: AudioSource, _ error: any Error) {
        guard isRunning else { return }
        Log.recording.error("\(source.rawValue, privacy: .public) capture stopped: \(error.localizedDescription, privacy: .public)")
        captureError = String(localized: "\(source.label) stopped: \(error.localizedDescription) Stop and start again to continue.")
    }

    /// The recognizer for each source, made once per source. A fixed language's recognizer has no state, so the
    /// same one can serve both; automatic detection remembers the previous sentence's language (short sentences
    /// keep it), so each source must have its own: shared, a "yeah" on the microphone took the language of what
    /// the computer had just said.
    static func recognizers(for sources: [AudioSource],
                            make: () -> any SpeechRecognizing) -> [AudioSource: any SpeechRecognizing] {
        Dictionary(uniqueKeysWithValues: sources.map { ($0, make()) })
    }

    /// Start if idle, stop if recording; ignored while starting or finishing.
    /// Shows the floating recording bar while recording, when wanted.
    func applyRecordingBarVisibility() {
        guard let recordingBar else { return }
        if showRecordingBar && isRunning {
            recordingBar.show(store: self)
        } else {
            recordingBar.hide()
        }
    }

    func toggleRecording() async {
        if isRunning {
            await stop()
        } else if isIdle {
            await start()
        }
    }

    func stop() async {
        guard isRunning else { return }
        status = .preparing(String(localized: "Finishing…"))
        await teardown()
        saveNow()
        status = .idle
        polishPending()
        Task {
            await recognizeKnownVoices()
            summarizeIfWanted()
        }
        Log.recording.info("Stopped run \(self.run, privacy: .public); transcript has \(self.session.entries.count) paragraphs")
    }

    private func teardown() async {
        defer {
            stopSpeechOutput()
            stopReadingAloud()
            isSavingAudio = false
        }
        silenceWatch?.cancel()
        silenceWatch = nil
        isPaused = false
        pauseFlag.isOn = false
        levelWatch?.cancel()
        levelWatch = nil
        levels.removeAll()
        elapsedSeconds = 0
        microphone?.stop()
        systemAudio?.stop()
        microphone = nil
        systemAudio = nil
        for pipeline in pipelines.values {
            await pipeline.finish()
        }
        pipelines.removeAll()

        // Let events already queued on the main thread land before clearing the previews.
        await Task.yield()
        flushHeldMicrophonePieces(all: true)
        systemAudioActive = false
        previews.removeAll()
    }

    /// Audio is saved unless turned off, or turned off for calls while Speak to Meeting is on.
    var savesAudioThisRun: Bool { saveAudio && (!speakTranslation || saveAudioWhenSpeaking) }

    func handle(_ event: SourcePipeline.Event, from source: AudioSource) {
        switch event {
        case .preview(let text):
            previews[source] = WordReplacements.apply(wordReplacements, to: text)
            if !text.isEmpty { lastActivity = .now }
        case .languageDetected(let detected):
            detectedLanguage = detected
        case .committed(let pieces) where source == .microphone && isFilteringEcho:
            lastActivity = .now
            let now = Date.now
            heldMicrophonePieces += pieces.map { ($0, now) }
            scheduleEchoFlush()
        case .committed(let pieces):
            if !pieces.isEmpty {
                lastActivity = .now
                holdPreviewTranslation(of: source)
            }
            for piece in pieces {
                add(piece, from: source)
            }
            if !pieces.isEmpty {
                scheduleSave()
                translatePending()
            }
        }
    }

    // MARK: - Speaker echo

    private func scheduleEchoFlush() {
        guard echoFlush == nil else { return }
        echoFlush = Task {
            try? await Task.sleep(for: .seconds(echoHoldSeconds))
            echoFlush = nil
            flushHeldMicrophonePieces(all: false)
            if !heldMicrophonePieces.isEmpty { scheduleEchoFlush() }
        }
    }

    /// Adds held microphone pieces that have waited long enough, dropping those that system audio also heard,
    /// unless system audio heard them later: then the microphone's are the user's own words and the system
    /// copy is the other side's microphone picking them up, which goes instead.
    func flushHeldMicrophonePieces(all: Bool) {
        let now = Date.now
        let cutoff = now.addingTimeInterval(-echoHoldSeconds)
        var added = false
        heldMicrophonePieces.removeAll { held in
            guard all || held.time <= cutoff else { return false }
            let time = pipelineStart.addingTimeInterval(held.piece.start)
            if EchoFilter.isEcho(held.piece.text, of: recentSystemText(around: time)) {
                guard isUser(held.piece.speaker), let copy = farEndCopy(of: held.piece.text, saidAt: time) else { return true }
                session.entries.remove(at: copy)
            } else if EchoFilter.isEcho(held.piece.text, of: previews[.system] ?? "") {
                // System audio is still finishing the same words; wait to see which came first.
                if !all, held.time > now.addingTimeInterval(-3 * echoHoldSeconds) { return false }
                return true
            }
            add(held.piece, from: .microphone)
            added = true
            return true
        }
        if added {
            scheduleSave()
            translatePending()
        }
    }

    /// How much later system audio must start the same words for the microphone's to be the original. The
    /// speakers reach the microphone within a few hundredths of a second; the user's voice coming back from
    /// the other side has crossed their microphone, the network and their jitter buffer, a few tenths.
    static let farEndEchoDelay: TimeInterval = 0.15

    /// The system-audio paragraph that is only `text`, said at `time` into the microphone, heard back from the
    /// other side: it started at least `farEndEchoDelay` later. Being only these words, it started when its
    /// first piece did, not its last (`lastUpdate`).
    func farEndCopy(of text: String, saidAt time: Date) -> Int? {
        session.entries.indices.last { index in
            let entry = session.entries[index]
            let delay = entry.startedAt.timeIntervalSince(time)
            // The time first: comparing the text is the slow part, and most paragraphs are far off.
            guard entry.speaker.source == .system, abs(delay) <= EchoFilter.window, EchoFilter.isEcho(entry.text, of: text) else { return false }
            Log.audio.info("Same words on both sources; system audio \(delay, format: .fixed(precision: 2), privacy: .public) s later")
            return delay >= Self.farEndEchoDelay
        }
    }

    /// True when system-audio text is the user's own words heard back from the other side: the microphone
    /// already has them, from at least `farEndEchoDelay` earlier. Timed from the sentence they match, which in a
    /// paragraph of several need not be the last.
    func isFarEndEcho(_ text: String, heardAt time: Date) -> Bool {
        session.entries.contains { entry in
            guard entry.speaker.source == .microphone, entry.speaker.run == run, isUser(entry.speaker.slot),
                  let said = sentenceStarts.start(of: text, in: entry) else { return false }
            let delay = time.timeIntervalSince(said)
            return delay >= Self.farEndEchoDelay && delay <= EchoFilter.window
        }
    }

    /// Whether a microphone speaker may be the user. With a voice profile only the recognized user is, so the
    /// other side repeating someone else in the room ("so he said Wednesday?") isn't taken for an echo.
    func isUser(_ slot: Int) -> Bool {
        voiceProfile == nil || slot == microphoneMeSlot
    }

    /// What system audio said within `EchoFilter.window` of a moment.
    func recentSystemText(around time: Date) -> String {
        session.entries
            .filter { $0.speaker.source == .system && $0.lastUpdate >= time.addingTimeInterval(-EchoFilter.window)
                && $0.startedAt <= time.addingTimeInterval(EchoFilter.window) }
            .map(\.text)
            .joined(separator: " ")
    }

    // MARK: - Committed text

    func add(_ raw: SourcePipeline.Piece, from source: AudioSource) {
        let piece = SourcePipeline.Piece(speaker: raw.speaker, text: WordReplacements.apply(wordReplacements, to: raw.text),
                                         start: raw.start, language: raw.language)
        guard !piece.text.isEmpty else { return }
        if source == .microphone, isSpokenEcho(piece.text) {
            Log.audio.info("Dropped the microphone hearing our own spoken translation")
            return
        }
        if source == .system, isFilteringEcho, isFarEndEcho(piece.text, heardAt: pipelineStart.addingTimeInterval(piece.start)) {
            Log.audio.info("Dropped system audio repeating the user's own words")
            return
        }
        let key = SpeakerKey(run: run, source: source, slot: piece.speaker)
        let isMe = source == .microphone && piece.speaker == microphoneMeSlot && voiceProfile != nil
        let time = pipelineStart.addingTimeInterval(piece.start)
        let entryID = session.append(piece.text, language: piece.language, at: time, from: key, me: (isMe, voiceProfile?.name))
        if let entry = session.entries.last(where: { $0.id == entryID }) {
            sentenceStarts.forget(before: time.addingTimeInterval(-2 * EchoFilter.window))
            sentenceStarts.note(piece.text, in: entry, at: time)
        }
        if source == .microphone { speakTranslation(of: piece, in: entryID) }
        if source == .system { readAloud(piece, in: entryID) }
        recognizeWhileRecording(key)
    }

    // MARK: - Pausing, levels and silence

    func togglePause() {
        guard isRunning else { return }
        isPaused.toggle()
        pauseFlag.isOn = isPaused
        if isPaused {
            recordingClock.pause()
            previews.removeAll()
            levels.removeAll()
        } else {
            recordingClock.resume()
            lastActivity = .now   // the silence clock doesn't count the pause
        }
        Log.recording.info("Recording \(self.isPaused ? "paused" : "resumed", privacy: .public)")
    }

    /// Samples each pipeline's loudness ten times a second for the meters, and keeps the elapsed time.
    func watchLevels() {
        levelWatch?.cancel()
        levelWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.isPaused { self.levels = self.pipelines.mapValues(\.level) }
                let elapsed = Int(self.recordingClock.recorded())
                if elapsed != self.elapsedSeconds { self.elapsedSeconds = elapsed }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// True when nothing has been heard for `autoStopMinutes`.
    func isSilentTooLong(now: Date = .now) -> Bool {
        autoStopMinutes > 0 && now.timeIntervalSince(lastActivity) >= Double(autoStopMinutes) * 60
    }

    func markStoppedForSilence() { stoppedForSilence = true }

    func watchForSilence() {
        silenceWatch?.cancel()
        silenceWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, !Task.isCancelled, self.isRunning else { return }
                if self.isPaused { self.lastActivity = .now; continue }
                if self.isSilentTooLong() {
                    Log.recording.info("Stopping after \(self.autoStopMinutes) minutes without speech")
                    await self.stop()
                    self.markStoppedForSilence()
                    return
                }
            }
        }
    }

    /// Applies `keepRecordingsDays`, sparing the open transcript.
    func deleteOldRecordings(now: Date = .now) {
        guard keepRecordingsDays > 0 else { return }
        library.deleteRecordings(recordedBefore: now.addingTimeInterval(-Double(keepRecordingsDays) * 86_400), except: session.id)
    }
}
