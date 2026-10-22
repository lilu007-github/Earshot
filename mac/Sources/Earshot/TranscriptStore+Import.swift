import FluidAudio
import Foundation

/// Importing files and links.
extension TranscriptStore {

    // MARK: - Importing files

    /// Transcribes an audio or video file into a new transcript; returns false if it couldn't start
    /// because Earshot was busy.
    @discardableResult
    func importFile(_ url: URL, name: String? = nil, link: URL? = nil, sessionID: UUID? = nil) async -> Bool {
        guard isIdle else { return false }
        saveNow()
        let name = name ?? url.deletingPathExtension().lastPathComponent
        var imported = TranscriptSession()
        if let sessionID { imported.id = sessionID }
        imported.name = name
        imported.sourceFile = url
        imported.sourceLink = link
        imported.startedAt = .now
        imported.runs = 1
        session = imported
        previews.removeAll()
        summaryError = nil
        // A new transcript starts clean: a translation failure on the previous file (language pack missing,
        // since downloaded) made every later subtitle job in Hibiki fail at once with the old message.
        translationError = nil
        translationNeedsLanguagePacks = false
        translationPausedUntil = .distantPast
        pipelineStart = imported.startedAt ?? .now
        microphoneMeSlot = nil
        status = .preparing(String(localized: "Transcribing “\(name)”…\(queueSuffix)"))

        let choice = languageChoice
        let seed = language
        let allowed = automaticLanguages
        let task = Task { [fileTranscriber] in
            do {
                let pieces = try await fileTranscriber.transcribe(url, language: choice, seed: seed, among: allowed) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.isImporting else { return }
                        self.status = .preparing(String(localized: "Transcribing “\(name)”… \(Int(fraction * 100))%\(self.queueSuffix)"))
                    }
                }
                for piece in pieces { add(piece, from: .system) }
                Log.recording.info("Imported a file: \(pieces.count) pieces")
                if let language = pieces.last?.language, choice == nil { detectedLanguage = language }
                saveNow()
                translatePending()
                if recognizeVoices && !voiceLibrary.voices.isEmpty {
                    // Still busy: the first time, this also downloads the voice model.
                    status = .preparing(String(localized: "Recognizing voices…"))
                    await recognizeKnownVoices()
                }
                status = .idle
                autoSummary = summarizeIfWanted()
            } catch is CancellationError {
                status = .idle
            } catch {
                Log.recording.error("Import failed: \(error.localizedDescription, privacy: .public)")
                status = .failed(error.localizedDescription)
            }
        }
        importTask = task
        await task.value
        importTask = nil
        return true
    }

    /// Reports a model download in the status line while starting.
    func modelProgress(_ model: String) -> ProgressHandler {
        { progress in
            let line = ModelLibrary.status(of: model, progress)
            Task { @MainActor [weak self] in
                guard let self, self.isBusy, !self.isImporting else { return }
                self.status = .preparing(line)
            }
        }
    }

    func cancelImport() {
        importQueue = nil
        importTask?.cancel()
        downloadTask?.cancel()
        videoTask?.cancel()
    }

    /// Downloads a web video's audio with yt-dlp into the new transcript's folder (so it plays back and is
    /// deleted with the transcript), then transcribes it like an imported file.
    @discardableResult
    func importLink(_ link: URL) async -> Bool {
        guard isIdle else { return false }
        let id = UUID()
        let folder = library.audioDirectory(for: id)
        let site = link.host() ?? link.absoluteString
        status = .preparing(String(localized: "Downloading audio from \(site)…"))
        let downloader = self.downloader
        let task = Task {
            try await downloader.download(link, into: folder) { fraction in
                Task { @MainActor [weak self] in
                    guard let self, self.downloadTask != nil else { return }
                    self.status = .preparing(String(localized: "Downloading audio from \(site)… \(Int(fraction * 100))%"))
                }
            }
        }
        downloadTask = task
        defer { downloadTask = nil }
        do {
            let (title, file) = try await task.value
            status = .idle
            return await importFile(file, name: title, link: link, sessionID: id)
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: folder)
            status = .idle
        } catch {
            try? FileManager.default.removeItem(at: folder)
            Log.recording.error("Link download failed: \(error.localizedDescription, privacy: .public)")
            status = .failed(error.localizedDescription)
        }
        return false
    }

    /// Imports files one after another, each into its own transcript. Cancelling stops the rest too.
    func importFiles(_ urls: [URL]) async {
        guard isIdle, !urls.isEmpty else { return }
        for (index, url) in urls.enumerated() {
            if index > 0 && importQueue == nil { break }   // cancelled
            importQueue = urls.count > 1 ? (index + 1, urls.count) : nil
            guard await importFile(url) else {
                Log.recording.error("Batch import stopped: Earshot was busy")
                break
            }
            await autoSummary?.value   // summarize this file before the next one replaces it
            autoSummary = nil
        }
        importQueue = nil
    }

    // MARK: - Subtitle files

    /// Waits until every paragraph is translated, or translation fails, or nothing has moved for `patience`.
    /// Returns how many paragraphs are still untranslated.
    @discardableResult
    func waitForTranslations(patience: Duration = .seconds(60)) async -> Int {
        let target = translationTarget
        var remaining = session.entries.filter { $0.needsTranslation(into: target) }.count
        var lastProgress = ContinuousClock.now
        while remaining > 0, translationError == nil, ContinuousClock.now - lastProgress < patience {
            try? await Task.sleep(for: .milliseconds(200))
            let now = session.entries.filter { $0.needsTranslation(into: target) }.count
            if now < remaining { lastProgress = .now }
            remaining = now
            let done = session.entries.count - remaining
            status = .preparing(String(localized: "Translating… \(done)/\(session.entries.count)"))
        }
        return remaining
    }

    /// Transcribes a video file, translates every line into the translation target, and writes subtitle files
    /// next to it (or into Downloads); with `burnIn`, also a copy of the video with the subtitles drawn in, beside
    /// the files. Returns the files, or nil if it failed; a failed copy leaves the files and the error in `status`.
    func makeSubtitleFiles(for video: URL, burnIn: Bool = false, fallback: URL = URL.downloadsDirectory,
                           patience: Duration = .seconds(60)) async -> SubtitleFiles.Written? {
        guard await importFile(video), !session.entries.isEmpty else { return nil }
        let untranslated = await waitForTranslations(patience: patience)
        status = .idle
        if let translationError {
            status = .failed(translationError)
            return nil
        }
        // Translation that stalls without an error used to write the files anyway, untranslated lines falling
        // back to the original: subtitles in two languages that looked finished (Codex review).
        if untranslated > 0 {
            status = .failed(String(localized: "Translation stopped before finishing (\(untranslated) of \(session.entries.count) lines untranslated), so no subtitle files were written. Try again."))
            return nil
        }
        var files: SubtitleFiles.Written
        do {
            files = try SubtitleFiles.write(session, to: translationTarget, for: video, fallback: fallback)
        } catch {
            status = .failed(error.localizedDescription)
            return nil
        }
        if burnIn && SubtitledVideo.isVideo(video) {
            let copy = SubtitledVideo.url(for: video, languages: translationTarget.fileCode,
                                          in: files.translated.deletingLastPathComponent())
            if await makeSubtitledVideo(.chinese, to: copy) { files.video = copy }
        }
        return files
    }

    /// Draws `kind` subtitles of the open transcript into a copy of its source video at `output`, busy meanwhile
    /// with the progress in the status line; Cancel stops it. Returns false if it failed or was cancelled.
    func makeSubtitledVideo(_ kind: TranscriptExporter.SubtitleText, clean: Bool = true, to output: URL) async -> Bool {
        guard isIdle, let video = session.sourceFile else { return false }
        let cues = TranscriptExporter.cues(session, text: kind, clean: clean, target: translationTarget)
        let message = String(localized: "Adding subtitles to the video…")
        status = .preparing(message)
        let task = Task { () -> (any Error)? in
            do {
                try await SubtitledVideo.export(video, cues: cues, to: output) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.videoTask != nil else { return }
                        self.status = .preparing("\(message) \(Int(fraction * 100))%")
                    }
                }
                return nil
            } catch {
                return error
            }
        }
        videoTask = task
        let error = await task.value
        // Cleared before the final status: a progress update queued just before the export finished then finds
        // no task and leaves the status alone, where it used to put "99%" back for good (review).
        videoTask = nil
        switch error {
        case nil:
            Log.recording.info("Made a video with \(cues.count) subtitles")
            status = .idle
            return true
        case is CancellationError:
            status = .idle
            return false
        case let error?:
            Log.recording.error("Subtitled video failed: \(error.localizedDescription, privacy: .public)")
            status = .failed(error.localizedDescription)
            return false
        }
    }
}
