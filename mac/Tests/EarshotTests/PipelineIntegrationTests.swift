import AVFoundation
import Foundation
import Testing
@testable import Earshot

/// Runs the real pipeline (Apple speech, Parakeet, Sortformer) over synthesized two-voice conversations.
/// Needs the models on disk (downloaded on first run), so it only runs with EARSHOT_INTEGRATION=1.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"), .serialized)
struct PipelineIntegrationTests {
    /// conversation.wav alternates a male voice (lines 1, 3, 5) and a female voice (lines 2, 4, 6):
    /// "Hey, what's up?" / "Not too much. I'm here. Anything on your mind tonight?" /
    /// "Not too much. Just small talk." / "Sure, small talk. You know, it's that time of year…" /
    /// "Yeah, I guess I sleep more in the winter." / "That makes sense. Do you have any other habits…"
    @Test(.timeLimit(.minutes(5)))
    func transcribesAndSeparatesTwoEnglishSpeakers() async throws {
        let pieces = try await transcribe("conversation", language: .english)
        let text = pieces.map(\.text).joined(separator: " ").lowercased()
        for phrase in ["what's up", "small talk", "sleep more in the winter", "when the seasons do"] {
            #expect(text.contains(phrase), "missing \"\(phrase)\" in: \(text)")
        }
        try expectTwoSpeakers(pieces, male: ["what's up", "sleep more"],
                              female: ["anything on your mind", "routines", "seasons do"], lowercased: true)
    }

    /// conversation-ja.wav, male voice then female voice:
    /// 「もしもし、今ちょっと話せますか。」/「はい、大丈夫ですよ。どうしましたか。」/
    /// 「来週の会議の時間を変更したいんです。」/「わかりました。何曜日がいいですか。」/
    /// 「水曜日の午後はどうでしょう。」/「水曜日の午後三時なら空いています。」
    @Test(.timeLimit(.minutes(10)))
    func transcribesAndSeparatesTwoJapaneseSpeakers() async throws {
        let pieces = try await transcribe("conversation-ja", language: .japanese)
        let text = pieces.map(\.text).joined()
        for phrase in ["もしもし", "会議", "わかりました", "水曜日の午後"] {
            #expect(text.contains(phrase), "missing 「\(phrase)」 in: \(text)")
        }
        #expect(!text.contains(" "), "Japanese should not contain spaces: \(text)")
        try expectTwoSpeakers(pieces, male: ["もしもし", "会議", "どうでしょう"],
                              female: ["どうしましたか", "わかりました", "なら"], lowercased: false)
    }

    /// conversation-zh.wav, male voice then female voice:
    /// 「喂，你好，现在方便说话吗？」/「方便，你说吧，有什么事？」/「我想把下周的会议改个时间。」/
    /// 「可以啊，你想改到星期几？」/「星期三下午怎么样？」/「星期三下午三点我有空。」
    @Test(.timeLimit(.minutes(10)))
    func transcribesAndSeparatesTwoChineseSpeakers() async throws {
        let pieces = try await transcribe("conversation-zh", language: .chinese)
        let text = pieces.map(\.text).joined()
        for phrase in ["方便说话", "下周的会议", "星期三下午"] {
            #expect(text.contains(phrase), "missing 「\(phrase)」 in: \(text)")
        }
        #expect(text.contains("，"), "SenseVoice should add punctuation: \(text)")
        #expect(pieces.allSatisfy { $0.language == .chinese })
        try expectTwoSpeakers(pieces, male: ["喂", "会议", "怎么样"], female: ["有什么事", "星期几", "有空"], lowercased: false)
    }

    /// conversation-ko.wav, male voice (Reed) then female voice (Yuna):
    /// 「여보세요, 지금 잠깐 통화할 수 있어요?」/「네, 괜찮아요. 무슨 일이에요?」/「다음 주 회의 시간을 바꾸고 싶어요.」/
    /// 「알겠어요. 수요일 오후는 어때요?」/「수요일 오후 세 시면 좋아요.」
    @Test(.timeLimit(.minutes(10)))
    func transcribesAndSeparatesTwoKoreanSpeakers() async throws {
        let pieces = try await transcribe("conversation-ko", language: .korean)
        let text = pieces.map(\.text).joined(separator: " ")
        for phrase in ["여보세요", "회의", "수요일"] {
            #expect(text.contains(phrase), "missing 「\(phrase)」 in: \(text)")
        }
        #expect(pieces.allSatisfy { $0.language == .korean })
        try expectTwoSpeakers(pieces, male: ["여보세요", "바꾸고"], female: ["괜찮아요", "어때요"], lowercased: false)
    }

    /// conversation-yue.wav, one Cantonese voice (Sinji):
    /// 「你好，今日得唔得閒傾下計？」/「我想改下聽日開會嘅時間。」/「星期三下晝三點好唔好？」
    /// With Automatic, SenseVoice should recognize Cantonese rather than Mandarin.
    @Test(.timeLimit(.minutes(10)))
    func recognizesCantoneseAutomatically() async throws {
        let pieces = try await transcribe("conversation-yue", language: nil)
        let text = pieces.map(\.text).joined()
        let described = pieces.map { "\($0.language): \($0.text)" }.joined(separator: "\n")
        #expect(text.contains("星期三") || text.contains("開會") || text.contains("开会"), "\(described)")
        #expect(pieces.filter { $0.language == .cantonese }.count * 2 > pieces.count, "\(described)")
    }

    /// conversation-mixed.wav: the Japanese, Chinese, and English conversations back to back. Automatic
    /// detection should give each sentence its own language and move the live preview along.
    @Test(.timeLimit(.minutes(10)))
    func detectsTheLanguageOfEachSentence() async throws {
        var switches: [TranscriptionLanguage] = []
        let pieces = try await transcribe("conversation-mixed", language: nil, onSwitch: { switches.append($0) })
        let described = pieces.map { "\($0.language): \($0.text)" }.joined(separator: "\n")

        func language(of phrase: String) -> TranscriptionLanguage? {
            pieces.first { $0.text.lowercased().contains(phrase) }?.language
        }
        #expect(language(of: "もしもし") == .japanese, "\(described)")
        #expect(language(of: "水曜日") == .japanese, "\(described)")
        #expect(language(of: "下周") == .chinese, "\(described)")
        #expect(language(of: "星期三") == .chinese, "\(described)")
        #expect(language(of: "small talk") == .english, "\(described)")
        #expect(language(of: "winter") == .english, "\(described)")
        #expect(switches.contains(.chinese) && switches.contains(.english), "preview switches: \(switches)")
    }

    /// Enrolling the female voice (from a separate recording) should give all her sentences the enrolled
    /// slot, even though the male voice speaks first.
    @Test(.timeLimit(.minutes(5)))
    func recognizesAnEnrolledVoice() async throws {
        let url = try #require(Bundle.module.url(forResource: "enroll-samantha", withExtension: "wav", subdirectory: "Fixtures"))
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let enrollment = try #require(PCMConverter.float16kMono().samples(from: buffer))

        var slot: Int?
        let pieces = try await transcribe("conversation", language: .english, enrollment: enrollment) { slot = $0 }
        let me = try #require(slot)
        let described = pieces.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n")
        for phrase in ["anything on your mind", "routines", "seasons do"] {
            #expect(pieces.first { $0.text.lowercased().contains(phrase) }?.speaker == me, "「\(phrase)」 slot \(me)\n\(described)")
        }
        for phrase in ["what's up", "sleep more"] {
            #expect(pieces.first { $0.text.lowercased().contains(phrase) }?.speaker != me, "「\(phrase)」 slot \(me)\n\(described)")
        }
    }

    /// The English conversation with the language set to Chinese: sentences come out as English with spaces,
    /// not run together and marked Chinese (a friend's testing).
    @Test(.timeLimit(.minutes(5)))
    func englishWithTheLanguageSetToChineseKeepsItsSpaces() async throws {
        let pieces = try await transcribe("conversation", language: .chinese)
        let english = pieces.filter { $0.language == .english }
        #expect(english.count >= pieces.count / 2, "\(pieces.map { "\($0.language): \($0.text)" })")
        for piece in english where piece.text.filter(\.isLetter).count > 12 {
            #expect(piece.text.contains(" "), "\(piece.text)")
        }
    }

    /// A friend's "哈喽哈喽" at the start of an Automatic recording came out as Japanese "ハのーハの". Spoken by the
    /// system's Mandarin voice, SenseVoice guesses Japanese for it and for "嗯嗯"; choosing between Chinese and
    /// English only, the sentence is read again as Chinese.
    @Test(.timeLimit(.minutes(3)), arguments: ["哈喽哈喽", "嗯嗯"])
    func shortChineseIsNotTakenForJapanese(_ phrase: String) async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "EarshotSay-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Tingting", "-o", file.path(percentEncoded: false), phrase]
        try say.run()
        say.waitUntilExit()
        try #require(say.terminationStatus == 0, "the Tingting voice isn't installed")
        let samples = try await FileTranscriber.loadSamples(file)
        let recognizer = AutomaticRecognizer(senseVoice: try await ModelLibrary.shared.senseVoiceManager(), initialLanguage: .chinese,
                                             allowed: [.chinese, .english])
        let recognition = try #require(await recognizer.recognize(samples, offset: 0))
        let text = recognition.words.map(\.text).joined()
        #expect(recognition.language == .chinese)
        #expect(!text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }, "kana in \(text)")
    }

    // MARK: - Helpers

    /// `language` nil uses automatic detection, starting the preview in Japanese.
    private func transcribe(_ fixture: String, language: TranscriptionLanguage?, enrollment: [Float]? = nil,
                            onEnrolled: (Int?) -> Void = { _ in },
                            onSwitch: @escaping (TranscriptionLanguage) -> Void = { _ in }) async throws -> [SourcePipeline.Piece] {
        let url = try #require(Bundle.module.url(forResource: fixture, withExtension: "wav", subdirectory: "Fixtures"))
        let file = try AVAudioFile(forReading: url)

        let recognizer: any SpeechRecognizing = if let language {
            try await ModelLibrary.shared.recognizer(for: language)
        } else {
            AutomaticRecognizer(senseVoice: try await ModelLibrary.shared.senseVoiceManager(), initialLanguage: .japanese)
        }
        let tracker = SpeakerTracker(models: try await ModelLibrary.shared.sortformerModels(), enrollment: enrollment)
        onEnrolled(tracker.enrolledSlot)

        var pieces: [SourcePipeline.Piece] = []
        let pipeline = SourcePipeline(previewLanguage: language ?? .japanese, automatic: language == nil,
                                      recognizer: recognizer, tracker: tracker) { event in
            switch event {
            case .committed(let committed): pieces += committed
            case .languageDetected(let detected): onSwitch(detected)
            case .preview: break
            }
        }
        try await pipeline.start()

        // Feed 100 ms chunks at 4x real time; the pipeline does not depend on wall-clock pacing.
        let chunk = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
        while file.framePosition < file.length {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk))
            try file.read(into: buffer, frameCount: chunk)
            pipeline.append(buffer)
            try await Task.sleep(for: .milliseconds(25))
        }
        await pipeline.finish()
        try await Task.sleep(for: .milliseconds(200))   // let queued main-thread events land
        return pieces
    }

    /// Every piece belongs to one of exactly two speakers, and each speaker said their own lines.
    private func expectTwoSpeakers(_ pieces: [SourcePipeline.Piece], male: [String], female: [String],
                                   lowercased: Bool) throws {
        let described = pieces.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n")
        #expect(Set(pieces.map(\.speaker)).count == 2, "\(described)")

        func speaker(saying phrase: String) -> Int? {
            pieces.first { (lowercased ? $0.text.lowercased() : $0.text).contains(phrase) }?.speaker
        }
        let maleSpeaker = try #require(speaker(saying: male[0]), "\(described)")
        let femaleSpeaker = try #require(speaker(saying: female[0]), "\(described)")
        #expect(maleSpeaker != femaleSpeaker, "\(described)")
        for phrase in male.dropFirst() { #expect(speaker(saying: phrase) == maleSpeaker, "「\(phrase)」\n\(described)") }
        for phrase in female.dropFirst() { #expect(speaker(saying: phrase) == femaleSpeaker, "「\(phrase)」\n\(described)") }
    }
}
