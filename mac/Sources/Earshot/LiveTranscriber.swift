import AVFoundation
import Speech

enum TranscriberError: LocalizedError {
    case localeUnsupported(String)
    case noAudioFormat

    var errorDescription: String? {
        switch self {
        case .localeUnsupported(let id): String(localized: "Speech recognition does not support \(id) on this Mac.")
        case .noAudioFormat: String(localized: "Speech recognition has no compatible audio format.")
        }
    }
}

/// Streams audio into Apple's on-device SpeechAnalyzer for the fast live preview.
/// `append` may be called from any audio thread, but only from one thread at a time.
final class LiveTranscriber: @unchecked Sendable {
    /// Times are seconds since the first appended buffer. Final results are split into words (or characters
    /// in Japanese) with their own times; volatile results come as one run covering the whole result.
    typealias ResultHandler = @Sendable (_ runs: [SentenceAligner.TimedText], _ isFinal: Bool) -> Void

    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var converter: PCMConverter?
    /// Guards `input` and `converter`: `append` runs on the capture thread while `stop()` clears them elsewhere.
    private let lock = NSLock()
    /// Seconds of session audio before this transcriber's first buffer (set by the pipeline when it swaps one in).
    private var _timeOffset = 0.0
    var timeOffset: Double {
        get { lock.withLock { _timeOffset } }
        set { lock.withLock { _timeOffset = newValue } }
    }
    /// How long `stop()` waits for the last results.
    static let finishTimeout = 3.0

    /// Downloads the language model if needed.
    static func prepare(localeID: String) async throws -> Locale {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeID)) else {
            throw TranscriberError.localeUnsupported(localeID)
        }
        let probe = SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
            try await request.downloadAndInstall()
        }
        return locale
    }

    func start(locale: Locale, onResult: @escaping ResultHandler) async throws {
        let transcriber = SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriberError.noAudioFormat
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.analyzer = analyzer
        lock.withLock {
            converter = PCMConverter(outputFormat: format)
            input = continuation
        }

        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    let runs = result.text.runs[\.audioTimeRange].map { timeRange, range in
                        let span = timeRange ?? result.range
                        return SentenceAligner.TimedText(text: String(result.text[range].characters),
                                                         start: Self.seconds(span.start, or: 0),
                                                         end: Self.seconds(span.end, or: Self.seconds(span.start, or: 0)))
                    }
                    onResult(runs, result.isFinal)
                }
            } catch {
                // The stream ends with an error when analysis is cancelled; nothing to report.
            }
        }

        do {
            try await analyzer.start(inputSequence: stream)
        } catch {
            // Nothing will arrive: close the stream and the results task, or both would wait forever.
            lock.withLock {
                input?.finish()
                input = nil
                converter = nil
            }
            resultsTask?.cancel()
            resultsTask = nil
            self.analyzer = nil
            throw error
        }
    }

    private static func seconds(_ time: CMTime, or fallback: Double) -> Double {
        time.isNumeric ? time.seconds : fallback
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        let (input, converter) = lock.withLock { (self.input, self.converter) }
        guard let input, let converted = converter?.convert(buffer) else { return }
        input.yield(AnalyzerInput(buffer: converted))
    }

    func stop() async {
        lock.withLock {
            input?.finish()
            input = nil
        }
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        // The results normally end once the analyzer has finished. Sometimes (stopping a few seconds after
        // starting, with nobody speaking) they never did, and Stop hung with the transcript unsaved; give up after
        // a few seconds and cancel the analysis (LESSONS #38).
        if let resultsTask, !(await wait(for: resultsTask, atMost: Self.finishTimeout)) {
            Log.recording.error("Live transcription didn't finish; cancelling it")
            await analyzer?.cancelAndFinishNow()
            resultsTask.cancel()
        }
        analyzer = nil
        resultsTask = nil
        lock.withLock { converter = nil }
    }
}
