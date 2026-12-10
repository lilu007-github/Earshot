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
            // Apple's speech model, the recognizer and Sortformer load at once (`ModelPreparer`); the line names
            // the recognizer, the slowest after a macOS update and the only one that may need a download.
            if let choice {
                status = .preparing(Storage.hasModel(for: choice)
                    ? String(localized: "Loading \(choice.displayName) models…")
                    : String(localized: "Loading \(choice.displayName) models (the first run downloads about \(choice.modelSize))…"))
            } else {
                status = .preparing(Storage.hasModel(for: .chinese)
                    ? String(localized: "Loading language detection…")
                    : String(localized: "Loading language detection (the first run downloads about \(SenseVoiceRecognizer.modelSize))…"))
            }
            let slowNotice = explainSlowLoading()
            defer { slowNotice.cancel() }
            let recognition = try await modelPreparer.prepare(
                choice: choice, previewLanguage: previewLanguage,
                recognitionProgress: modelProgress((choice ?? .chinese).modelName),
                speakerProgress: modelProgress(SpeakerTracker.modelName))
            slowNotice.cancel()
            let recognizers: [AudioSource: any SpeechRecognizing]
            switch recognition {
            case .fixed(let shared):
                recognizers = Self.recognizers(for: sources) { shared }
            case .automatic(let senseVoice):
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
                guard let recognizer = recognizers[source] else { continue }
                let (pipeline, recording) = try await makePipeline(for: source, recognizer: recognizer, run: nextRun,
                                                                   previewLanguage: previewLanguage, saveAudio: savesAudioThisRun)
                pipelines[source] = pipeline
                if let recording { recordings.append(recording) }
            }
            sourceOffsets.removeAll()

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
            systemAudioActive = pipelines[.system] != nil
            for source in AudioSource.allCases {
                guard let pipeline = pipelines[source] else { continue }
                try startCapture(source, into: pipeline, timeline: CaptureTimeline(origin: origin))
            }

            if session.startedAt == nil {
                session.startedAt = pipelineStart
                nameAfterCalendarMeeting()
            }
            status = .running
            lastActivity = .now
            stoppedForSilence = false
            mismatchDetectors.removeAll()
            mismatchBySource.removeAll()
            watchLevels()
            // Speaker keys repeat across transcripts (each starts at run 1), so attempts start over.
            liveRecognitionAttempts.removeAll()
            watchForSilence()
            // A source switched while this was starting: `sources` was read before, so catch up now.
            applySourceChoice()
            Log.recording.info("Started run \(self.run, privacy: .public): sources \(sources.map(\.rawValue), privacy: .public), language \(choice?.rawValue ?? "automatic", privacy: .public), voice profile \(self.voiceProfile != nil), me slot \(self.microphoneMeSlot ?? -1)")
        } catch {
            Log.recording.error("Could not start: \(error.localizedDescription, privacy: .public)")
            await teardown()
            status = .failed(error.localizedDescription)
        }
    }

    /// Called once by each app at launch. The models the next recording needs are loaded in the background a
    /// moment later, and again when the language changes, so Start finds them ready: each app run used to load
    /// them only when Start was pressed, and after a macOS update the compiling took minutes at the start of a meeting.
    func startPrewarming(after delay: Duration = .seconds(2)) {
        prewarms = true
        prewarmModels(after: delay)
    }

    /// Loads, without a word in the status line, what `start()` would load for the current language, through the
    /// same `ModelLibrary`, so a Start during it waits for the same load rather than starting another (LESSONS #33).
    /// Only models already on disk: a first download is announced by Start or the setup assistant, not done unasked.
    @discardableResult
    func prewarmModels(after delay: Duration = .zero) -> Task<Void, Never>? {
        guard prewarms, isIdle, modelsOnDisk(languageChoice) else { return nil }
        let choice = languageChoice
        let preview = language
        let preparer = modelPreparer
        prewarmTask?.cancel()   // only a wait that hasn't started loading; a load under way finishes in ModelLibrary
        prewarmTask = Task.detached(priority: .utility) {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let started = ContinuousClock.now
            do {
                _ = try await preparer.prepare(choice: choice, previewLanguage: preview)
                Log.models.info("Models ready ahead of Start (\(choice?.rawValue ?? "automatic", privacy: .public)) in \(started.duration(to: .now), privacy: .public)")
            } catch {
                Log.models.error("Loading models ahead of Start failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        return prewarmTask
    }

    /// After a macOS update the Neural Engine compiles every model again before it can be used, which takes
    /// minutes with nothing to show for it: the loading line used to sit there unexplained (it happened at the start
    /// of a meeting). When the line set before loading is still showing after `slowLoadingAfter`, it says why.
    /// A download in progress has replaced the line by then and is left alone.
    func explainSlowLoading() -> Task<Void, Never> {
        let shown = status
        let delay = slowLoadingAfter
        return Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.status == shown else { return }
            self.status = .preparing(String(localized: "Preparing the speech models for this Mac. After a macOS update this takes a few minutes, once…"))
        }
    }

    /// A source stopped delivering audio and couldn't be restarted: say so, rather than showing a recording that
    /// hears nothing. The other source (if any) carries on; stopping and starting again rebuilds both.
    func captureFailed(_ source: AudioSource, _ error: any Error) {
        guard isRunning else { return }
        Log.recording.error("\(source.rawValue, privacy: .public) capture stopped: \(error.localizedDescription, privacy: .public)")
        captureError = String(localized: "\(source.label) stopped: \(error.localizedDescription) Stop and start again to continue.")
    }

    /// One source's pipeline: diarization (enrolled with the user's voice on the microphone), the recognizer, and
    /// the file its audio is saved to.
    private func makePipeline(for source: AudioSource, recognizer: any SpeechRecognizing, run: Int,
                              previewLanguage: TranscriptionLanguage, saveAudio: Bool) async throws -> (SourcePipeline, Recording?) {
        let enrollment = source == .microphone ? voiceProfile?.samples : nil
        let models = try await ModelLibrary.shared.sortformerModels(progress: modelProgress(SpeakerTracker.modelName))
        let tracker = SpeakerTracker(models: models, enrollment: enrollment)
        if source == .microphone { microphoneMeSlot = tracker.enrolledSlot }
        var recorder: AudioFileRecorder?
        var recording: Recording?
        if saveAudio {
            let fileName = Self.recordingFileName(run: run, source: source, taken: (session.recordings ?? []).map(\.fileName))
            recorder = try? AudioFileRecorder(url: library.audioDirectory(for: session.id).appending(path: fileName))
            if recorder != nil { recording = Recording(run: run, source: source, fileName: fileName, startedAt: .now) }
        }
        let pipeline = SourcePipeline(previewLanguage: previewLanguage, automatic: languageChoice == nil,
                                      recognizer: recognizer, tracker: tracker, recorder: recorder) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event, from: source) }
        }
        try await pipeline.start()
        return (pipeline, recording)
    }

    /// `run1-system.m4a`, or with a number after it when the source was turned off and on again in that run.
    static func recordingFileName(run: Int, source: AudioSource, taken: [String]) -> String {
        var name = "run\(run)-\(source.rawValue).m4a"
        var number = 2
        while taken.contains(name) {
            name = "run\(run)-\(source.rawValue)-\(number).m4a"
            number += 1
        }
        return name
    }

    /// Starts capturing `source` into its pipeline, timed by `timeline`.
    private func startCapture(_ source: AudioSource, into pipeline: SourcePipeline, timeline: CaptureTimeline) throws {
        timelines[source] = timeline
        switch source {
        case .microphone:
            let capture = MicrophoneCapture()
            microphone = capture
            capture.onFailure = { [weak self] error in self?.captureFailed(.microphone, error) }
            let output = passThroughSlot
            try capture.start(device: { [weak self] in
                AudioInputDevices.current(preferredUID: self?.microphoneUID)?.id
            }, onTimedBuffer: { [pauseFlag] buffer, time in
                let buffers = timeline.buffers(for: buffer, at: time, paused: pauseFlag.isOn)
                guard !buffers.isEmpty else { return }
                buffers.forEach(pipeline.append)
                output.passThrough(buffer)
            })
        case .system:
            let capture = SystemAudioCapture()
            systemAudio = capture
            capture.onFailure = { [weak self] error in self?.captureFailed(.system, error) }
            silentCapture = SilentCaptureDetector(patience: silentCapture.patience)
            systemAudioBlocked = nil
            try capture.start(app: systemAudioApp, onTimedBuffer: { [pauseFlag] buffer, time in
                timeline.buffers(for: buffer, at: time, paused: pauseFlag.isOn).forEach(pipeline.append)
            })
        }
    }

    // MARK: - Turning sources on and off mid-recording

    /// Whether `source` is the only one on while recording: it can't be turned off then.
    func isOnlySource(_ source: AudioSource) -> Bool {
        let (this, other) = source == .microphone ? (captureMicrophone, captureSystemAudio) : (captureSystemAudio, captureMicrophone)
        return isRunning && this && !other
    }

    /// Called when `captureMicrophone` or `captureSystemAudio` changes: mid-recording the source starts or stops,
    /// except that the last one on stays on.
    func sourceChoiceChanged(_ source: AudioSource, from oldValue: Bool) {
        guard isRunning, oldValue != (source == .microphone ? captureMicrophone : captureSystemAudio) else { return }
        guard captureMicrophone || captureSystemAudio else {
            if source == .microphone { captureMicrophone = true } else { captureSystemAudio = true }
            return
        }
        applySourceChoice()
    }

    /// Brings the running sources in line with the choice, after any change still under way.
    func applySourceChoice() {
        let previous = sourceChange
        sourceChange = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            // Both turned off while starting: the one that is recording stays on.
            if self.isRunning, !self.captureMicrophone, !self.captureSystemAudio {
                if self.pipelines[.microphone] != nil { self.captureMicrophone = true } else { self.captureSystemAudio = true }
            }
            for source in AudioSource.allCases where self.isRunning {
                let wanted = source == .microphone ? self.captureMicrophone : self.captureSystemAudio
                if wanted, self.pipelines[source] == nil {
                    await self.startSource(source)
                } else if !wanted, self.pipelines[source] != nil {
                    await self.stopSource(source)
                }
            }
        }
    }

    /// Adds a source to the recording in progress. Its audio joins the recording's audio time where the other
    /// source has got to (`sourceOffsets`), not the wall clock, which runs on through pauses and gaps (LESSONS
    /// #47). Speakers keep this run's keys: a source turned off and on again starts diarization afresh, so its
    /// first speaker takes slot 0's number again (usually the same person, on a call).
    private func startSource(_ source: AudioSource) async {
        let run = self.run
        do {
            if source == .microphone {
                guard await MicrophoneCapture.requestPermission() else { throw MicrophoneError.permissionDenied }
            }
            let recognizer: any SpeechRecognizing
            if let choice = languageChoice {
                recognizer = try await ModelLibrary.shared.recognizer(for: choice)
            } else {
                let senseVoice = try await ModelLibrary.shared.senseVoiceManager()
                recognizer = AutomaticRecognizer(senseVoice: senseVoice, initialLanguage: language, allowed: automaticLanguages)
            }
            let (pipeline, recording) = try await makePipeline(for: source, recognizer: recognizer, run: run,
                                                               previewLanguage: language, saveAudio: isSavingAudio)
            guard isRunning, self.run == run, pipelines[source] == nil else {
                await pipeline.finish()
                return
            }
            let offset = timelines.values.first?.deliveredSeconds ?? recordingClock.recorded()
            sourceOffsets[source] = offset
            do {
                try startCapture(source, into: pipeline, timeline: CaptureTimeline())
            } catch {
                timelines[source] = nil
                await pipeline.finish()
                throw error
            }
            pipelines[source] = pipeline
            if source == .system { systemAudioActive = true }
            if let recording {
                session.recordings = (session.recordings ?? []) + [Recording(run: run, source: source, fileName: recording.fileName,
                                                                             startedAt: pipelineStart.addingTimeInterval(offset))]
            }
            Log.recording.info("Turned on \(source.rawValue, privacy: .public) mid-recording, \(offset, format: .fixed(precision: 1), privacy: .public) s in")
        } catch {
            Log.recording.error("Could not turn on \(source.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            captureError = String(localized: "Couldn't turn on \(source.label): \(error.localizedDescription)")
            if pipelines.isEmpty {
                await stop()   // the other source was turned off meanwhile: nothing left to record
            } else if source == .microphone {
                captureMicrophone = false
            } else {
                captureSystemAudio = false
            }
        }
    }

    /// Takes a source out of the recording in progress. Its last sentence is finished first, and with system
    /// audio gone, microphone text held for echo removal is compared one last time and let through.
    private func stopSource(_ source: AudioSource) async {
        guard let pipeline = pipelines[source] else { return }
        switch source {
        case .microphone:
            microphone?.stop()
            microphone = nil
        case .system:
            systemAudio?.stop()
            systemAudio = nil
        }
        pipelines[source] = nil
        timelines[source] = nil
        levels[source] = nil
        if source == .system { systemAudioBlocked = nil }
        mismatchDetectors[source] = nil
        mismatchBySource[source] = nil
        await pipeline.finish()
        // Let the last sentence's events land before letting held text through.
        await Task.yield()
        if source == .system {
            flushHeldMicrophonePieces(all: true)
            systemAudioActive = false
        }
        forgetLiveText(of: source)
        Log.recording.info("Turned off \(source.rawValue, privacy: .public) mid-recording")
    }

    /// Clears a stopped source's grey text and its rough translations, held one included, so the subtitles
    /// don't keep showing them.
    func forgetLiveText(of source: AudioSource) {
        previews[source] = nil
        previewTranslations[source] = nil
        heldTranslations[source] = nil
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
        systemAudioBlocked = nil
        elapsedSeconds = 0
        microphone?.stop()
        systemAudio?.stop()
        microphone = nil
        systemAudio = nil
        let finishing = pipelines.values
        pipelines.removeAll()
        timelines.removeAll()
        for pipeline in finishing {
            await pipeline.finish()
        }

        // Let events already queued on the main thread land before clearing the previews.
        await Task.yield()
        flushHeldMicrophonePieces(all: true)
        sourceOffsets.removeAll()
        systemAudioActive = false
        previews.removeAll()
    }

    /// Audio is saved unless turned off, or turned off for calls while Speak to Meeting is on.
    var savesAudioThisRun: Bool { saveAudio && (!speakTranslation || saveAudioWhenSpeaking) }

    func handle(_ event: SourcePipeline.Event, from source: AudioSource) {
        var event = event
        // A source started mid-recording counts from its own start; move its pieces onto the recording's time.
        if case .committed(let pieces) = event, let offset = sourceOffsets[source], offset != 0 {
            event = .committed(pieces.map {
                SourcePipeline.Piece(speaker: $0.speaker, text: $0.text, start: $0.start + offset, language: $0.language,
                                     heard: $0.heard)
            })
        }
        if case .committed(let pieces) = event, let fixed = languageChoice {
            for piece in pieces {
                if piece.heard == nil, mismatchBySource[source] != nil { mismatchBySource[source] = nil }   // agrees again
                if let heard = mismatchDetectors[source, default: LanguageMismatch()].note(heard: piece.heard) {
                    Log.recording.info("Language set to \(fixed.rawValue, privacy: .public) but \(source.rawValue, privacy: .public) keeps hearing \(heard.rawValue, privacy: .public)")
                    mismatchBySource[source] = heard
                }
            }
        }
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
            silentCapture.suspend()   // the "playing but silent" clock mustn't run through the pause
        } else {
            recordingClock.resume()
            lastActivity = .now   // the silence clock doesn't count the pause
        }
        Log.recording.info("Recording \(self.isPaused ? "paused" : "resumed", privacy: .public)")
    }

    /// Samples each pipeline's loudness ten times a second for the meters, and keeps the elapsed time; once a
    /// second it also asks whether system audio is silent while something plays.
    func watchLevels() {
        levelWatch?.cancel()
        levelWatch = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                guard let self else { return }
                if !self.isPaused {
                    self.levels = self.pipelines.mapValues(\.level)
                    ticks += 1
                    if ticks % 10 == 0, let level = self.levels[.system] { await self.checkSystemAudio(level: level) }
                }
                let elapsed = Int(self.recordingClock.recorded())
                if elapsed != self.elapsedSeconds { self.elapsedSeconds = elapsed }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Once a second: asks which apps are playing (off the main actor: the scan takes about 16 ms with forty
    /// audio processes) while the detector could still conclude, and feeds it the system audio meter. Once
    /// anything was heard this capture it can't conclude any more, so the scan stops for the rest of the run.
    func checkSystemAudio(level: Float) async {
        guard !silentCapture.heard else { return }
        let playing: Set<String> = silentCapture.isBlocked ? [] : await Task.detached { [playingApps] in playingApps() }.value
        noteSystemAudio(level: level, playing: playing)
    }

    /// Feeds the system audio meter to `silentCapture` together with the apps playing, and shows or clears
    /// the warning in the status bar, naming the app so the user can judge whether it really made a sound.
    func noteSystemAudio(level: Float, playing: Set<String>, now: Date = .now) {
        let app = SystemAudioCheck.playingApp(playing, app: systemAudioApp)
        if silentCapture.observe(playing: app != nil, level: level, now: now), let app {
            let name = AudioProcesses.appName(for: app)
            Log.audio.error("\(name, privacy: .public) has played sound for \(Int(self.silentCapture.patience)) s but system audio capture stayed silent: System Audio Recording is probably off")
            systemAudioBlocked = name
        } else if !silentCapture.isBlocked, systemAudioBlocked != nil {
            systemAudioBlocked = nil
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
