import AVFoundation
import Foundation
import Testing
@testable import Earshot

/// Runs the real pipeline (Apple speech, Parakeet, Sortformer) over a synthesized two-voice conversation.
/// Needs the models on disk (downloaded on first run), so it only runs with EARSHOT_INTEGRATION=1.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct PipelineIntegrationTests {
    /// The fixture alternates a male voice (lines 1, 3, 5) and a female voice (lines 2, 4, 6).
    private static let lines = [
        "Hey, what's up?",
        "Not too much. I'm here. Anything on your mind tonight?",
        "Not too much. Just small talk.",
        "Sure, small talk. You know, it's that time of year where everything feels like it's shifting. The light is changing, and people's routines are changing too.",
        "Yeah, I guess I sleep more in the winter.",
        "That makes sense. Do you have any other habits that shift when the seasons do?",
    ]

    @Test(.timeLimit(.minutes(5)))
    func transcribesAndSeparatesTwoSpeakers() async throws {
        let url = try #require(Bundle.module.url(forResource: "conversation", withExtension: "wav", subdirectory: "Fixtures"))
        let file = try AVAudioFile(forReading: url)

        let locale = try await LiveTranscriber.prepare(localeID: "en-US")
        let asr = try await ModelLibrary.shared.asrManager()
        let tracker = SpeakerTracker(models: try await ModelLibrary.shared.sortformerModels())

        var pieces: [SourcePipeline.Piece] = []
        let pipeline = SourcePipeline(tracker: tracker, asr: asr) { event in
            if case .committed(_, let committed) = event { pieces += committed }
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

        let text = pieces.map(\.text).joined(separator: " ").lowercased()
        for phrase in ["what's up", "small talk", "sleep more in the winter", "when the seasons do"] {
            #expect(text.contains(phrase), "missing \"\(phrase)\" in: \(text)")
        }

        // Every piece belongs to one of exactly two speakers, and they alternate line by line.
        let speakers = Set(pieces.map(\.speaker))
        #expect(speakers.count == 2, "speakers: \(pieces.map { ($0.speaker, $0.text) })")

        let male = try #require(speaker(saying: "what's up", in: pieces))
        let female = try #require(speaker(saying: "anything on your mind", in: pieces))
        #expect(male != female)
        #expect(speaker(saying: "sleep more", in: pieces) == male)
        #expect(speaker(saying: "seasons do", in: pieces) == female)
        #expect(speaker(saying: "routines", in: pieces) == female)
    }

    private func speaker(saying phrase: String, in pieces: [SourcePipeline.Piece]) -> Int? {
        pieces.first { $0.text.lowercased().contains(phrase) }?.speaker
    }
}
