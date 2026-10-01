import AVFoundation
import Speech

enum TranscriberError: LocalizedError {
    case localeUnsupported(String)
    case noAudioFormat

    var errorDescription: String? {
        switch self {
        case .localeUnsupported(let id): "Speech recognition does not support \(id) on this Mac."
        case .noAudioFormat: "Speech recognition has no compatible audio format."
        }
    }
}

/// Streams audio into Apple's on-device SpeechAnalyzer for the fast live preview.
/// `append` may be called from any audio thread, but only from one thread at a time.
final class LiveTranscriber: @unchecked Sendable {
    /// `start` and `end` are seconds since the first appended buffer.
    typealias ResultHandler = @Sendable (_ text: String, _ isFinal: Bool, _ start: Double, _ end: Double) -> Void

    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var converter: PCMConverter?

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
        converter = PCMConverter(outputFormat: format)

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.analyzer = analyzer
        self.input = continuation

        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    let range = result.range
                    let start = range.start.isNumeric ? range.start.seconds : 0
                    let end = range.end.isNumeric ? range.end.seconds : start
                    onResult(String(result.text.characters), result.isFinal, start, end)
                }
            } catch {
                // The stream ends with an error when analysis is cancelled; nothing to report.
            }
        }

        try await analyzer.start(inputSequence: stream)
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let input, let converted = converter?.convert(buffer) else { return }
        input.yield(AnalyzerInput(buffer: converted))
    }

    func stop() async {
        input?.finish()
        input = nil
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        analyzer = nil
        resultsTask = nil
        converter = nil
    }
}
