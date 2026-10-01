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

    // MARK: - Helpers

    private func transcribe(_ fixture: String, language: TranscriptionLanguage) async throws -> [SourcePipeline.Piece] {
        let url = try #require(Bundle.module.url(forResource: fixture, withExtension: "wav", subdirectory: "Fixtures"))
        let file = try AVAudioFile(forReading: url)

        let locale = try await LiveTranscriber.prepare(localeID: language.appleLocaleID)
        let asr = try await ModelLibrary.shared.asrManager(for: language)
        let tracker = SpeakerTracker(models: try await ModelLibrary.shared.sortformerModels())

        var pieces: [SourcePipeline.Piece] = []
        let pipeline = SourcePipeline(language: language, tracker: tracker, asr: asr) { event in
            if case .committed(let committed) = event { pieces += committed }
        }
        try await pipeline.start(locale: locale)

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
