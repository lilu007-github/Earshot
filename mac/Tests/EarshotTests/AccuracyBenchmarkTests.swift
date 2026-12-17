import AVFoundation
import Foundation
import Testing
@testable import Earshot

/// How much Earshot's second pass adds over Apple's recognizer alone, which is all some other apps use: meeting talk in
/// each language, clean, with noise and at phone quality, through Apple's final results, Earshot with the language set,
/// and Earshot on automatic detection, scored by `ErrorRate`. Prints a table, and writes it to
/// `EARSHOT_BENCHMARK_REPORT` when set. Over ten minutes, so only with `./scripts/test.sh --benchmark`.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_BENCHMARK"] == "1"), .serialized)
struct AccuracyBenchmarkTests {
    struct Sample {
        let language: TranscriptionLanguage
        let source: Source
        /// Other correct ways to write part of the script, rewritten to the script's form before scoring, so only
        /// recognition errors count.
        var variants: [String: String] = [:]

        enum Source {
            /// Synthesized with `say` when the test runs, the voices taking turns, one sentence each.
            case spoken(voices: [String], sentences: [String])
            /// A recording in Fixtures with its script (no Cantonese voice is installed to synthesize more).
            case fixture(String, script: [String])
        }

        var script: [String] {
            switch source {
            case .spoken(_, let sentences): sentences
            case .fixture(_, let script): script
            }
        }

        var name: String {
            switch source {
            case .spoken(let voices, let sentences): "\(language.englishName), \(sentences.count) sentences, \(voices.joined(separator: " and "))"
            case .fixture(let name, let script): "\(language.englishName), \(name).wav, \(script.count) sentences"
            }
        }

        func score(_ recognized: String) -> ErrorRate {
            let text = variants.reduce(recognized) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
            return ErrorRate.of(text, against: script.joined(separator: language.usesWordSpacing ? " " : ""), language: language)
        }
    }

    /// The standard voice of each language (the fixtures' voices). macOS also has Reed, Flo, Eddy and Grandma in every
    /// language, but they sound so synthetic that both recognizers miss many words (Mandarin 36% for Apple, 13% for
    /// Earshot, clean), which measures the voices rather than the recognizers.

    static let samples = [
        Sample(language: .english, source: .spoken(voices: ["Samantha"], sentences: [
            "Good morning everyone, let's get started with the weekly update.",
            "First, the release date moved to Thursday.",
            "Can you share your screen so we can look at the numbers?",
            "Sales were up a little compared with last quarter.",
            "That's better than we expected, but costs went up as well.",
            "I think we should hire two more engineers before March.",
            "Who is responsible for the customer survey this time?",
            "Maria will send the draft by Friday afternoon.",
            "We still haven't heard back from the legal team.",
            "Let's put that on the agenda for next week.",
            "The new dashboard gets slow when there is a lot of data.",
            "Could we cache the results instead of loading them every time?",
            "That might work, but the data has to stay up to date.",
            "How long would it take to build a prototype?",
            "Probably two or three days if nothing else comes up.",
            "Okay, please keep me posted on the progress.",
            "One more thing, the office will be closed on Monday.",
            "Does anyone have questions before we wrap up?",
            "I'd like to talk about the budget for the trade show.",
            "We spent too much on travel last year.",
            "Maybe we can send a smaller team this time.",
            "Sounds reasonable, let's decide by the end of the month.",
            "Thanks everyone, see you next week.",
            "Have a great weekend."]),
               variants: ["2 more": "two more", "2 or 3": "two or three", "OK,": "Okay,", "ok,": "okay,"]),
        Sample(language: .japanese, source: .spoken(voices: ["Kyoko"], sentences: [
            "おはようございます。それでは週次の打ち合わせを始めましょう。",
            "まず、リリースの日程が木曜日に変わりました。",
            "画面を共有してもらえますか。",
            "売り上げは前の四半期より少し増えました。",
            "予想より良かったですが、コストも上がっています。",
            "来月までにエンジニアをもう二人採用したいと思います。",
            "今回のアンケートは誰が担当しますか。",
            "田中さんが金曜日の午後までに下書きを送ります。",
            "法務チームからはまだ返事がありません。",
            "それは来週の議題に入れましょう。",
            "新しい画面はデータが多いと表示が遅くなります。",
            "毎回読み込むのではなく、結果を保存しておけませんか。",
            "それもいいですが、データは常に最新でなければなりません。",
            "試作品を作るのにどのくらいかかりますか。",
            "ほかに何もなければ、二、三日でできると思います。",
            "わかりました。進み具合を教えてください。",
            "もう一つ、月曜日は事務所が休みです。",
            "終わる前に何か質問はありますか。",
            "展示会の予算について話したいです。",
            "去年は出張費を使いすぎました。",
            "今回は少ない人数で行くのはどうでしょう。",
            "いいですね。月末までに決めましょう。",
            "皆さん、ありがとうございました。",
            "また来週お願いします。"]),
               variants: ["分かりました": "わかりました", "打合せ": "打ち合わせ", "売上げ": "売り上げ", "売上": "売り上げ",
                          "みなさん": "皆さん", "他に": "ほかに", "良いですね": "いいですね"]),
        Sample(language: .chinese, source: .spoken(voices: ["Tingting"], sentences: [
            "大家早上好，我们开始这周的例会吧。",
            "首先，发布日期改到了周四。",
            "你能共享一下屏幕吗？我们看看数据。",
            "销售额比上个季度增长了不少。",
            "比预期的好，不过成本也上去了。",
            "我觉得三月之前应该再招两个工程师。",
            "这次的客户调查由谁负责？",
            "小王周五下午之前把初稿发出来。",
            "法务那边还没有回复我们。",
            "这个放到下周的议程里吧。",
            "新的报表数据一多就很慢。",
            "能不能把结果缓存起来，不用每次都重新加载？",
            "可以是可以，但是数据必须保持最新。",
            "做一个原型大概需要多长时间？",
            "如果没有别的事情，两三天应该够了。",
            "好的，有进展随时告诉我。",
            "还有一件事，周一办公室不开门。",
            "结束之前大家还有什么问题吗？",
            "我想说一下展会的预算。",
            "去年差旅费花得太多了。",
            "这次也许可以少派几个人去。",
            "有道理，我们月底之前定下来。",
            "谢谢大家，下周见。",
            "周末愉快。"]),
               variants: ["2个": "两个", "2到3天": "两三天", "2、3天": "两三天", "2-3天": "两三天", "23天": "两三天"]),
        Sample(language: .korean, source: .spoken(voices: ["Yuna"], sentences: [
            "안녕하세요, 이번 주 회의를 시작하겠습니다.",
            "먼저 출시 날짜가 목요일로 바뀌었습니다.",
            "화면을 공유해 주실 수 있나요?",
            "매출이 지난 분기보다 조금 늘었습니다.",
            "예상보다 좋았지만 비용도 올라갔어요.",
            "다음 달까지 개발자를 두 명 더 뽑고 싶어요.",
            "이번 설문 조사는 누가 맡나요?",
            "김 대리가 금요일 오후까지 초안을 보낼 거예요.",
            "법무팀에서는 아직 답이 없어요.",
            "그건 다음 주 안건에 넣읍시다.",
            "새 화면은 데이터가 많으면 느려져요.",
            "매번 불러오지 말고 결과를 저장해 두면 어떨까요?",
            "그것도 좋지만 데이터는 항상 최신이어야 해요.",
            "시제품을 만드는 데 얼마나 걸릴까요?",
            "다른 일이 없으면 이삼 일이면 될 것 같아요.",
            "알겠습니다. 진행 상황을 알려 주세요.",
            "그리고 월요일에는 사무실이 쉽니다.",
            "끝내기 전에 질문 있으신가요?",
            "전시회 예산에 대해 이야기하고 싶어요.",
            "작년에는 출장비를 너무 많이 썼어요.",
            "이번에는 인원을 줄여서 보내는 건 어때요?",
            "좋아요, 월말까지 정합시다.",
            "모두 감사합니다.",
            "다음 주에 뵙겠습니다."]),
               variants: ["2명": "두 명", "2~3일": "이삼 일", "2-3일": "이삼 일", "23일": "이삼 일"]),
        Sample(language: .cantonese, source: .fixture("conversation-yue", script: [
            "你好，今日得唔得閒傾下計？", "我想改下聽日開會嘅時間。", "星期三下晝三點好唔好？"]),
               variants: ["倾下偈": "倾下计", "傾下偈": "傾下計"]),
    ]

    enum Condition: String, CaseIterable {
        case clean
        case noisy = "noise, 10 dB SNR"
        case phone = "phone, 8 kHz"
    }

    struct Row {
        let sample: Sample
        let condition: Condition
        var apple: ErrorRate?
        var earshot: ErrorRate
        var automatic: ErrorRate
    }

    @Test(.timeLimit(.minutes(60)))
    func comparesEarshotWithAppleAlone() async throws {
        var rows: [Row] = []
        var transcripts: [String] = []
        let only = ProcessInfo.processInfo.environment["EARSHOT_BENCHMARK_LANGUAGES"]?.split(separator: ",").map(String.init)
        for sample in Self.samples where only?.contains(sample.language.rawValue) ?? true {
            let speech: [Float]
            do { speech = try await Self.audio(for: sample) } catch {
                transcripts.append("\(sample.name): skipped, \(error)")
                continue
            }
            for condition in Condition.allCases {
                let audio = Self.buffers(Self.apply(condition, to: speech))
                let fixed = try await run(audio, language: sample.language, withApple: true)
                let automatic = try await run(audio, language: nil, withApple: false)
                rows.append(Row(sample: sample, condition: condition, apple: fixed.apple.map(sample.score),
                                earshot: sample.score(fixed.earshot), automatic: sample.score(automatic.earshot)))
                transcripts.append("\(sample.name), \(condition.rawValue)\n  apple:     \(fixed.apple ?? "—")\n"
                                   + "  earshot:   \(fixed.earshot)\n  automatic: \(automatic.earshot)")
                #expect(!fixed.earshot.isEmpty, "\(sample.name), \(condition.rawValue): nothing recognized")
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

        // 100 ms chunks, by default at 4x real time as in `PipelineIntegrationTests`.
        for buffer in audio {
            pipeline.append(buffer)
            apple?.append(buffer)
            try await Task.sleep(for: .milliseconds(100 / Self.speed))
        }
        await pipeline.finish()
        await apple?.stop()
        try await Task.sleep(for: .milliseconds(200))   // let queued main-thread events land

        let separator = language == nil || language?.usesWordSpacing == true ? " " : ""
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

    static let sampleRate = 16_000.0
    /// How many times faster than real time the audio is fed (`EARSHOT_BENCHMARK_SPEED`, default 4).
    static let speed = Int(ProcessInfo.processInfo.environment["EARSHOT_BENCHMARK_SPEED"] ?? "") ?? 4

    /// The sample's speech as 16 kHz mono: the fixture, or each sentence spoken by the next voice with 0.7 s between.
    static func audio(for sample: Sample) async throws -> [Float] {
        switch sample.source {
        case .fixture(let name, _):
            let url = try #require(Bundle.module.url(forResource: name, withExtension: "wav", subdirectory: "Fixtures"))
            return try await FileTranscriber.loadSamples(url)
        case .spoken(let voices, let sentences):
            let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotBenchmark-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let pause = [Float](repeating: 0, count: Int(sampleRate * 0.7))
            var speech: [Float] = []
            for (index, sentence) in sentences.enumerated() {
                let voice = voices[index % voices.count]
                let file = folder.appending(path: "\(index).wav")
                let say = Process()
                say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                say.arguments = ["-v", voice, "-o", file.path(percentEncoded: false),
                                 "--file-format=WAVE", "--data-format=LEF32@16000", sentence]
                try say.run()
                say.waitUntilExit()
                guard say.terminationStatus == 0 else { throw MissingVoice(voice: voice) }
                speech += try await FileTranscriber.loadSamples(file) + pause
            }
            return speech
        }
    }

    struct MissingVoice: Error, CustomStringConvertible {
        let voice: String
        var description: String { "the voice \(voice) isn't installed" }
    }

    static func apply(_ condition: Condition, to speech: [Float]) -> [Float] {
        switch condition {
        case .clean: speech
        case .noisy: addingNoise(to: speech, snr: 10)
        case .phone: phoneQuality(speech)
        }
    }

    /// 16 kHz mono in 100 ms buffers, the way capture delivers it.
    static func buffers(_ samples: [Float]) -> [AVAudioPCMBuffer] {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        let chunk = Int(sampleRate / 10)
        return stride(from: 0, to: samples.count, by: chunk).map { start in
            let count = min(chunk, samples.count - start)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress! + start, count: count) }
            return buffer
        }
    }

    /// Down to 8 kHz and back, as a phone call or a call app on a poor line carries it: nothing above 4 kHz.
    static func phoneQuality(_ samples: [Float]) -> [Float] {
        let narrow = PCMConverter(outputFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 8_000,
                                                              channels: 1, interleaved: false)!)
        let wide = PCMConverter.float16kMono()
        return buffers(samples).flatMap { buffer -> [Float] in
            guard let low = narrow.convert(buffer) else { return [] }
            return wide.samples(from: low) ?? []
        }
    }

    /// Pink noise (Paul Kellet's filter over seeded white noise, the same every run) scaled so the speech is `snr` dB
    /// louder. Speech loudness is measured over the 20 ms frames above -40 dBFS, so pauses don't dilute it.
    static func addingNoise(to samples: [Float], snr: Double) -> [Float] {
        let frame = Int(sampleRate / 50)
        var speechPower = 0.0, speechFrames = 0
        for start in stride(from: 0, to: samples.count - frame, by: frame) {
            let power = samples[start..<start + frame].reduce(0.0) { $0 + Double($1 * $1) } / Double(frame)
            if power > 1e-4 { speechPower += power; speechFrames += 1 }
        }
        guard speechFrames > 0 else { return samples }
        speechPower /= Double(speechFrames)

        var random = SeededRandom(seed: 7)
        var b = [Double](repeating: 0, count: 7)
        var noise = [Double](repeating: 0, count: samples.count)
        for i in noise.indices {
            let white = Double.random(in: -1...1, using: &random)
            b[0] = 0.99886 * b[0] + white * 0.0555179; b[1] = 0.99332 * b[1] + white * 0.0750759
            b[2] = 0.96900 * b[2] + white * 0.1538520; b[3] = 0.86650 * b[3] + white * 0.3104856
            b[4] = 0.55000 * b[4] + white * 0.5329522; b[5] = -0.7616 * b[5] - white * 0.0168980
            noise[i] = b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + white * 0.5362
            b[6] = white * 0.115926
        }
        let noisePower = noise.reduce(0) { $0 + $1 * $1 } / Double(noise.count)
        let gain = (speechPower / pow(10, snr / 10) / noisePower).squareRoot()
        return zip(samples, noise).map { $0 + Float($1 * gain) }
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
        func mean(_ rates: [Double]) -> String {
            rates.isEmpty ? "—" : String(format: "%.1f%%", rates.reduce(0, +) / Double(rates.count) * 100)
        }
        var lines = ["| Recording | Audio | Apple alone | Earshot | Earshot, automatic |", "|---|---|---|---|---|"]
        for row in rows {
            let unit = row.sample.language == .english ? "words, WER" : "characters, CER"
            lines.append("| \(row.sample.name) (\(row.earshot.units) \(unit)) | \(row.condition.rawValue) | "
                         + "\(percent(row.apple)) | \(percent(row.earshot)) | \(percent(row.automatic)) |")
        }
        // The mean of the languages' rates: words and characters can't be pooled.
        for condition in Condition.allCases {
            let picked = rows.filter { $0.condition == condition && $0.apple != nil }
            lines.append("| **Mean of the languages** | \(condition.rawValue) | **\(mean(picked.compactMap { $0.apple?.rate }))** | "
                         + "**\(mean(picked.map(\.earshot.rate)))** | \(mean(picked.map(\.automatic.rate))) |")
        }
        return lines.joined(separator: "\n")
    }
}
