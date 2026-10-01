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
        run = 1
        pipelineStart = imported.startedAt ?? .now
        microphoneMeSlot = nil
        status = .preparing(String(localized: "Transcribing “\(name)”…") + queueSuffix)

        let choice = languageChoice
        let task = Task { [fileTranscriber] in
            do {
                let pieces = try await fileTranscriber.transcribe(url, language: choice) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.isImporting else { return }
                        self.status = .preparing(String(localized: "Transcribing “\(name)”… \(Int(fraction * 100))%") + self.queueSuffix)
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
}
