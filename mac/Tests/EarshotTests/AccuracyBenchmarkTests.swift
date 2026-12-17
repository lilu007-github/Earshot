import AVFoundation
import Foundation
import Testing
@testable import Earshot

/// How much Earshot's second pass adds over Apple's recognizer alone, which is all some other apps use: the same
/// synthesized conversations, clean and with noise, through Apple's final results, Earshot with the language set, and
/// Earshot on automatic detection, scored by `ErrorRate`. Prints a table, and writes it to
/// `EARSHOT_BENCHMARK_REPORT` when set. Several minutes, so only with `./scripts/test.sh --benchmark`.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_BENCHMARK"] == "1"), .serialized)
struct AccuracyBenchmarkTests {
    struct Sample {
        let fixture: String
        let language: TranscriptionLanguage
        let reference: [String]
        /// Other correct ways to write part of the script, rewritten to the script's form before scoring, so only
        /// recognition errors count.
        var variants: [String: String] = [:]

        func score(_ recognized: String) -> ErrorRate {
            let text = variants.reduce(recognized) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
            return ErrorRate.of(text, against: reference.joined(separator: language.usesWordSpacing ? " " : ""), language: language)
        }
    }

    /// The fixtures' scripts, as given to `say` (see `PipelineIntegrationTests`).
    static let samples = [
        Sample(fixture: "conversation", language: .english, reference: [
            "Hey, what's up?",
            "Not too much. I'm here. Anything on your mind tonight?",
            "Not too much. Just small talk.",
            "Sure, small talk. You know, it's that time of year where everything feels like it's shifting. The light is changing, and people's routines are changing too.",
            "Yeah, I guess I sleep more in the winter.",
            "That makes sense. Do you have any other habits that shift when the seasons do?"]),
        Sample(fixture: "conversation-ja", language: .japanese, reference: [
            "もしもし、今ちょっと話せますか。", "はい、大丈夫ですよ。どうしましたか。", "来週の会議の時間を変更したいんです。",
            "わかりました。何曜日がいいですか。", "水曜日の午後はどうでしょう。", "水曜日の午後三時なら空いています。"],
               variants: ["なんようび": "何曜日", "分かりました": "わかりました"]),
        Sample(fixture: "conversation-zh", language: .chinese, reference: [
            "喂，你好，现在方便说话吗？", "方便，你说吧，有什么事？", "我想把下周的会议改个时间。",
            "可以啊，你想改到星期几？", "星期三下午怎么样？", "星期三下午三点我有空。"]),
        Sample(fixture: "conversation-ko", language: .korean, reference: [
            "여보세요, 지금 잠깐 통화할 수 있어요?", "네, 괜찮아요. 무슨 일이에요?", "다음 주 회의 시간을 바꾸고 싶어요.",
            "알겠어요. 수요일 오후는 어때요?", "수요일 오후 세 시면 좋아요."]),
        Sample(fixture: "conversation-yue", language: .cantonese, reference: [
            "你好，今日得唔得閒傾下計？", "我想改下聽日開會嘅時間。", "星期三下晝三點好唔好？"],
               variants: ["倾下偈": "倾下计", "傾下偈": "傾下計"]),
    ]

    enum Condition: String, CaseIterable {
        case clean
        case noisy = "noise, 10 dB SNR"
    }

    struct Row {
        let sample: Sample
        let condition: Condition
        var apple: ErrorRate?
        var earshot: ErrorRate
        var automatic: ErrorRate
    }

    @Test(.timeLimit(.minutes(30)))
    func comparesEarshotWithAppleAlone() async throws {
        var rows: [Row] = []
        var transcripts: [String] = []
        for sample in Self.samples {
            for condition in Condition.allCases {
                let audio = try Self.load(sample.fixture, noisy: condition == .noisy)
                let fixed = try await run(audio, language: sample.language, withApple: true)
                let automatic = try await run(audio, language: nil, withApple: false)
                let row = Row(sample: sample, condition: condition,
                              apple: fixed.apple.map(sample.score), earshot: sample.score(fixed.earshot),
                              automatic: sample.score(automatic.earshot))
                rows.append(row)
                transcripts.append("\(sample.fixture), \(condition.rawValue)\n  apple:     \(fixed.apple ?? "—")\n"
                                   + "  earshot:   \(fixed.earshot)\n  automatic: \(automatic.earshot)")
                #expect(!fixed.earshot.isEmpty, "\(sample.fixture), \(condition.rawValue): nothing recognized")
            }
        }
        let report = Self.table(rows) + "\n\n```\n" + transcripts.joined(separator: "\n") + "\n```\n"
        print(report)
        if let path = ProcessInfo.processInfo.environment["EARSHOT_BENCHMARK_REPORT"] {
            try report.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Running

    /// Feeds the audio to Earshot's pipeline and, alongside it, to a transcriber of its own whose final results are
    /// Apple's text. `language` nil is automatic detection among all languages, starting from English.
    private func run(_ audio: [AVAudioPCMBuffer], language: TranscriptionLanguage?,
                     withApple: Bool) async throws -> (earshot: String, apple: String?) {
        let recognizer: any SpeechRecognizing = if let language {
            try await ModelLibrary.shared.recognizer(for: language)
        } else {
            AutomaticRecognizer(senseVoice: try await ModelLibrary.shared.senseVoiceManager(), initialLanguage: .english)
        }
        let tracker = SpeakerTracker(models: try await ModelLibrary.shared.sortformerModels(), enrollment: nil)
        var pieces: [SourcePipeline.Piece] = []
        let pipeline = SourcePipeline(previewLanguage: language ?? .english, automatic: language == nil,
                                      recognizer: recognizer, tracker: tracker) { event in
            if case .committed(let committed) = event { pieces += committed }
        }
        try await pipeline.start()

        let finals = FinalText()
        var apple: LiveTranscriber?
        if withApple, let language, let locale = try? await LiveTranscriber.prepare(localeID: language.appleLocaleID) {
            let transcriber = LiveTranscriber()
            try await transcriber.start(locale: locale) { runs, isFinal in
                if isFinal { finals.add(runs.map(\.text).joined(separator: language.usesWordSpacing ? " " : "")) }
            }
            apple = transcriber
        }

        // 100 ms chunks at 4x real time, as in `PipelineIntegrationTests`.
        for buffer in audio {
            pipeline.append(buffer)
            apple?.append(buffer)
            try await Task.sleep(for: .milliseconds(25))
        }
        await pipeline.finish()
        await apple?.stop()
        try await Task.sleep(for: .milliseconds(200))   // let queued main-thread events land

        let separator = (language ?? .english).usesWordSpacing || language == nil ? " " : ""
        return (pieces.map(\.text).joined(separator: separator), apple == nil ? nil : finals.text(separator: separator))
    }

    /// Collects final results from the transcriber's own task; a lock instead of an actor, since the handler is
    /// synchronous.
    private final class FinalText: @unchecked Sendable {
        private let lock = NSLock()
        private var parts: [String] = []
        func add(_ text: String) { lock.withLock { parts.append(text) } }
        func text(separator: String) -> String { lock.withLock { parts.joined(separator: separator) } }
    }

    // MARK: - Audio

    /// The fixture in 100 ms buffers, with pink noise mixed in at 10 dB below the speech when `noisy`.
    static func load(_ fixture: String, noisy: Bool) throws -> [AVAudioPCMBuffer] {
        let url = try #require(Bundle.module.url(forResource: fixture, withExtension: "wav", subdirectory: "Fixtures"))
        let file = try AVAudioFile(forReading: url)
        let whole = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: whole)
        if noisy { addNoise(to: whole, snr: 10) }

        let chunk = Int(file.processingFormat.sampleRate / 10)
        let channels = Int(file.processingFormat.channelCount)
        var buffers: [AVAudioPCMBuffer] = []
        var start = 0
        while start < Int(whole.frameLength) {
            let count = min(chunk, Int(whole.frameLength) - start)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)))
            buffer.frameLength = AVAudioFrameCount(count)
            for channel in 0..<channels {
                buffer.floatChannelData![channel].update(from: whole.floatChannelData![channel] + start, count: count)
            }
            buffers.append(buffer)
            start += count
        }
        return buffers
    }

    /// Pink noise (Paul Kellet's filter over seeded white noise, the same every run) scaled so the speech is `snr` dB
    /// louder. Speech loudness is measured over the 20 ms frames above -40 dBFS, so pauses don't dilute it.
    static func addNoise(to buffer: AVAudioPCMBuffer, snr: Double) {
        let frames = Int(buffer.frameLength)
        let samples = buffer.floatChannelData![0]
        let frame = Int(buffer.format.sampleRate / 50)
        var speechPower = 0.0, speechFrames = 0
        for start in stride(from: 0, to: frames - frame, by: frame) {
            var power = 0.0
            for i in start..<start + frame { power += Double(samples[i] * samples[i]) }
            power /= Double(frame)
            if power > 1e-4 { speechPower += power; speechFrames += 1 }
        }
        guard speechFrames > 0 else { return }
        speechPower /= Double(speechFrames)

        var random = SeededRandom(seed: 7)
        var b = [Double](repeating: 0, count: 7)
        var noise = [Double](repeating: 0, count: frames)
        for i in 0..<frames {
            let white = Double.random(in: -1...1, using: &random)
            b[0] = 0.99886 * b[0] + white * 0.0555179; b[1] = 0.99332 * b[1] + white * 0.0750759
            b[2] = 0.96900 * b[2] + white * 0.1538520; b[3] = 0.86650 * b[3] + white * 0.3104856
            b[4] = 0.55000 * b[4] + white * 0.5329522; b[5] = -0.7616 * b[5] - white * 0.0168980
            noise[i] = b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + white * 0.5362
            b[6] = white * 0.115926
        }
        let noisePower = noise.reduce(0) { $0 + $1 * $1 } / Double(frames)
        let gain = (speechPower / pow(10, snr / 10) / noisePower).squareRoot()
        for channel in 0..<Int(buffer.format.channelCount) {
            let data = buffer.floatChannelData![channel]
            for i in 0..<frames { data[i] += Float(noise[i] * gain) }
        }
    }

    /// SplitMix64, so the noise is the same on every run.
    struct SeededRandom: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: - Report

    static func table(_ rows: [Row]) -> String {
        func percent(_ score: ErrorRate?) -> String {
            guard let score else { return "—" }
            return String(format: "%.1f%%", score.rate * 100)
        }
        var lines = ["| Recording | Audio | Unit | Apple alone | Earshot | Earshot, automatic |",
                     "|---|---|---|---|---|---|"]
        for row in rows {
            let unit = row.sample.language == .english ? "words" : "characters"
            lines.append("| \(row.sample.language.englishName) (\(row.earshot.units) \(unit)) | \(row.condition.rawValue) | "
                         + "\(row.sample.language == .english ? "WER" : "CER") | \(percent(row.apple)) | "
                         + "\(percent(row.earshot)) | \(percent(row.automatic)) |")
        }
        for condition in Condition.allCases {
            let picked = rows.filter { $0.condition == condition }
            // The mean of the languages' rates: words and characters can't be pooled.
            let withApple = picked.filter { $0.apple != nil }
            func mean(_ rates: [Double]) -> String {
                rates.isEmpty ? "—" : String(format: "%.1f%%", rates.reduce(0, +) / Double(rates.count) * 100)
            }
            lines.append("| **Mean of the languages Apple supports** | \(condition.rawValue) | | "
                         + "**\(mean(withApple.compactMap { $0.apple?.rate }))** | **\(mean(withApple.map(\.earshot.rate)))** | "
                         + "\(mean(withApple.map(\.automatic.rate))) |")
        }
        return lines.joined(separator: "\n")
    }
}
