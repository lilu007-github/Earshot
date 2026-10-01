import Foundation
import Observation

@MainActor
@Observable
final class TranscriptStore {
    enum Status: Equatable {
        case idle
        case preparing(String)
        case running
        case failed(String)
    }

    /// The same speaker continues one paragraph unless they pause longer than this.
    private static let paragraphGap: TimeInterval = 10
    private static let localeID = "en-US"

    private static let saveDelay: Duration = .seconds(1)

    let library: SessionLibrary
    var status: Status = .idle
    private(set) var session = TranscriptSession()
    var previews: [AudioSource: LivePreview] = [:]
    var captureMicrophone = true
    var captureSystemAudio = true

    private var pipelines: [AudioSource: SourcePipeline] = [:]
    private var pipelineStart = Date.now
    private var run = 0
    private var microphone: MicrophoneCapture?
    private var systemAudio: SystemAudioCapture?
    private var pendingSave: Task<Void, Never>?

    init(library: SessionLibrary) {
        self.library = library
    }

    var isRunning: Bool { status == .running }
    var isBusy: Bool { if case .preparing = status { true } else { false } }
    /// Switching or deleting transcripts is only allowed while nothing is recording.
    var isIdle: Bool { !isRunning && !isBusy }

    func rename(_ key: SpeakerKey, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        session.speakers[key]?.name = trimmed.isEmpty ? nil : trimmed
        scheduleSave()
    }

    // MARK: - Transcripts

    func newSession() {
        guard isIdle else { return }
        saveNow()
        session = TranscriptSession()
        previews.removeAll()
    }

    func open(_ id: UUID) {
        guard isIdle, id != session.id, let saved = library.sessions.first(where: { $0.id == id }) else { return }
        saveNow()
        session = saved
        previews.removeAll()
    }

    func delete(_ id: UUID) {
        guard isIdle else { return }
        if id == session.id {
            pendingSave?.cancel()
            session = TranscriptSession()
        }
        library.delete(id)
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task {
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    private func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        library.save(session)
    }

    func start() async {
        guard !isRunning, !isBusy, captureMicrophone || captureSystemAudio else { return }

        do {
            status = .preparing("Loading Apple speech model…")
            let locale = try await LiveTranscriber.prepare(localeID: Self.localeID)

            status = .preparing("Loading Parakeet and speaker models (the first run downloads ~700 MB)…")
            let asr = try await ModelLibrary.shared.asrManager()

            if captureMicrophone {
                status = .preparing("Waiting for microphone access…")
                guard await MicrophoneCapture.requestPermission() else { throw MicrophoneError.permissionDenied }
            }

            status = .preparing("Starting…")
            let sources = AudioSource.allCases.filter { $0 == .microphone ? captureMicrophone : captureSystemAudio }
            for source in sources {
                let tracker = SpeakerTracker(models: try await ModelLibrary.shared.sortformerModels())
                let pipeline = SourcePipeline(tracker: tracker, asr: asr) { [weak self] event in
                    MainActor.assumeIsolated { self?.handle(event, from: source) }
                }
                try await pipeline.start(locale: locale)
                pipelines[source] = pipeline
            }

            session.runs += 1
            run = session.runs
            pipelineStart = .now
            if let pipeline = pipelines[.microphone] {
                let capture = MicrophoneCapture()
                microphone = capture
                try capture.start { pipeline.append($0) }
            }
            if let pipeline = pipelines[.system] {
                let capture = SystemAudioCapture()
                systemAudio = capture
                try capture.start { pipeline.append($0) }
            }

            if session.startedAt == nil { session.startedAt = pipelineStart }
            status = .running
        } catch {
            await teardown()
            status = .failed(error.localizedDescription)
        }
    }

    func stop() async {
        guard isRunning else { return }
        status = .preparing("Finishing…")
        await teardown()
        saveNow()
        status = .idle
    }

    private func teardown() async {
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
        previews.removeAll()
    }

    private func handle(_ event: SourcePipeline.Event, from source: AudioSource) {
        switch event {
        case .volatile(let text):
            previews[source, default: LivePreview()].volatile = text
        case .pending(let id, let text):
            previews[source, default: LivePreview()].pending.append((id, text))
            previews[source]?.volatile = ""
        case .committed(let id, let pieces):
            previews[source]?.pending.removeAll { $0.id == id }
            for piece in pieces {
                add(piece, from: source)
            }
            if !pieces.isEmpty { scheduleSave() }
        }
    }

    private func add(_ piece: SourcePipeline.Piece, from source: AudioSource) {
        guard !piece.text.isEmpty else { return }
        let key = SpeakerKey(run: run, source: source, slot: piece.speaker)
        if session.speakers[key] == nil {
            session.speakers[key] = Speaker(number: session.speakers.count + 1)
        }

        let time = pipelineStart.addingTimeInterval(piece.start)
        if let last = session.entries.indices.last, session.entries[last].speaker == key,
           time.timeIntervalSince(session.entries[last].lastUpdate) < Self.paragraphGap {
            session.entries[last].text += " " + continuing(session.entries[last].text, with: piece.text)
            session.entries[last].lastUpdate = max(time, session.entries[last].lastUpdate)
        } else {
            session.entries.append(TranscriptEntry(speaker: key, startedAt: time, text: piece.text, lastUpdate: time))
        }
    }

    /// A sentence split across two clips comes back as "just" + "Small talk."; lowercase the join.
    private func continuing(_ previous: String, with next: String) -> String {
        guard let end = previous.last, !".?!".contains(end),
              let firstWord = next.split(separator: " ").first,
              !firstWord.hasPrefix("I'"), firstWord != "I",
              firstWord.dropFirst().allSatisfy({ !$0.isUppercase }) else { return next }
        return next.prefix(1).lowercased() + next.dropFirst()
    }
}
