import AVFoundation
import FluidAudio

enum FileTranscriberError: LocalizedError {
    case noAudio
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .noAudio: String(localized: "The file has no audio track.")
        case .unreadable(let reason): String(localized: "Could not read the file: \(reason)")
        }
    }
}

/// Transcribes an audio or video file. Unlike live recording, all the audio is available up front, so the
/// whole file is diarized first and then cut into sentences at pauses and changes of speaker, exactly like
/// the live commit step.
protocol FileTranscribing: Sendable {
    /// `language` nil is automatic detection, which starts out assuming `seed` (the language shown in the window)
    /// until the file says otherwise: a short first sentence can't be detected and keeps the language before it,
    /// and with English assumed a Chinese file's "你好" was read by the English model. `progress` reports 0…1.
    /// `allowed` is what automatic detection chooses among (the user's `automaticLanguages`).
    func transcribe(_ url: URL, language: TranscriptionLanguage?, seed: TranscriptionLanguage, among allowed: [TranscriptionLanguage],
                    progress: @escaping @Sendable (Double) -> Void) async throws -> [SourcePipeline.Piece]
}

struct FileTranscriber: FileTranscribing {
    static let sampleRate = SpeakerTracker.sampleRate

    func transcribe(_ url: URL, language: TranscriptionLanguage?, seed: TranscriptionLanguage, among allowed: [TranscriptionLanguage],
                    progress: @escaping @Sendable (Double) -> Void) async throws -> [SourcePipeline.Piece] {
        progress(0)
        let samples = try await Self.loadSamples(url)
        try Task.checkCancellation()

        let recognizer: any SpeechRecognizing = if let language {
            try await ModelLibrary.shared.recognizer(for: language)
        } else {
            AutomaticRecognizer(senseVoice: try await ModelLibrary.shared.senseVoiceManager(), initialLanguage: seed, allowed: allowed)
        }
        let diarizer = SortformerDiarizer(config: SpeakerTracker.config)
        diarizer.initialize(models: try await ModelLibrary.shared.sortformerModels())
        let timeline = try diarizer.processComplete(samples, sourceSampleRate: nil, keepingEnrolledSpeakers: nil,
                                                    finalizeOnCompletion: true, progressCallback: nil)
        let turns = timeline.speakers.flatMap { index, speaker in
            speaker.finalizedSegments.map { SpeakerTurn(speaker: index, start: Double($0.startTime), end: Double($0.endTime)) }
        }.sorted { $0.start < $1.start }
        progress(0.2)

        let duration = Double(samples.count) / Self.sampleRate
        let windows = Self.windows(turns: turns, duration: duration) { from, to in
            let lower = max(0, Int(from * Self.sampleRate)), upper = min(samples.count, Int(to * Self.sampleRate))
            guard lower < upper else { return (from + to) / 2 }
            return SentenceAligner.quietestTime(in: Array(samples[lower..<upper]), offset: Double(lower) / Self.sampleRate,
                                                from: from, to: to)
        }
        var pieces: [SourcePipeline.Piece] = []
        var lastSpeaker = 0
        for (index, window) in windows.enumerated() {
            try Task.checkCancellation()
            let lower = Int(window.start * Self.sampleRate), upper = min(Int(window.end * Self.sampleRate), samples.count)
            guard lower < upper else { continue }
            let audio = Array(samples[lower..<upper])
            if let recognition = await recognizer.recognize(audio, offset: window.start) {
                let windowTurns = turns.filter { $0.end > window.start && $0.start < window.end }
                let fallback = SentenceAligner.dominantSpeaker(in: windowTurns, from: window.start, to: window.end) ?? lastSpeaker
                let labelled = SentenceAligner.label(recognition.words, turns: windowTurns, fallback: fallback)
                let grouped = SentenceAligner.group(labelled, defaultSpeaker: lastSpeaker, language: recognition.language)
                pieces += grouped
                if let last = grouped.last { lastSpeaker = last.speaker }
            }
            progress(0.2 + 0.8 * Double(index + 1) / Double(windows.count))
        }
        progress(1)
        return pieces
    }

    /// Sentence windows covering the speech in the file: cut at pauses, changes of speaker, and long
    /// monologues (the same rules as live), skipping silence. `cutPoint` picks where to cut within a range
    /// (the quietest moment); by default its middle.
    static func windows(turns: [SpeakerTurn], duration: Double,
                        cutPoint: (Double, Double) -> Double = { ($0 + $1) / 2 }) -> [(start: Double, end: Double)] {
        var windows: [(start: Double, end: Double)] = []
        var start = 0.0
        while start < duration {
            guard let plan = SentenceAligner.nextCut(turns: turns, after: start, confirmedUntil: duration) else {
                // The rest is one sentence that runs to the end of the file.
                if turns.contains(where: { $0.end > start }) { windows.append((start, duration)) }
                break
            }
            let point = plan.searchFrom < plan.searchTo ? cutPoint(plan.searchFrom, plan.searchTo) : plan.searchTo
            let cut = min(duration, max(start + 0.01, point))
            if plan.hasSpeech { windows.append((start, cut)) }
            start = cut
        }
        return windows
    }

    /// Decodes the audio track of any file AVFoundation can read (audio or video) to 16 kHz mono samples.
    static func loadSamples(_ url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let track: AVAssetTrack?
        do { track = try await asset.loadTracks(withMediaType: .audio).first } catch {
            throw FileTranscriberError.unreadable(error.localizedDescription)
        }
        guard let track else { throw FileTranscriberError.noAudio }

        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) } catch { throw FileTranscriberError.unreadable(error.localizedDescription) }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        guard reader.startReading() else {
            throw FileTranscriberError.unreadable(reader.error?.localizedDescription ?? "unknown error")
        }

        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            chunk.withUnsafeMutableBytes { bytes in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: bytes.baseAddress!)
            }
            samples += chunk
        }
        if reader.status == .failed {
            throw FileTranscriberError.unreadable(reader.error?.localizedDescription ?? "unknown error")
        }
        return samples
    }
}
