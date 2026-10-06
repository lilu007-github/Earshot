import AVFoundation
import Foundation
import Testing
@testable import Earshot

struct RecordingExporterTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
    private let rate = AudioFileRecorder.sampleRate

    /// Writes `seconds` of a tone (or silence) the way recording does.
    private func record(_ name: String, seconds: Double, tone: Bool = true) throws {
        let recorder = try AudioFileRecorder(url: folder.appending(path: name))
        let count = Int(seconds * rate)
        recorder.write((0..<count).map { tone ? 0.3 * Float(Foundation.sin(Double($0) * 2 * .pi * 440 / rate)) : 0 })
        recorder.finish()
    }

    private func loudness(of samples: [Float], from start: Double, to end: Double) -> Float {
        let slice = samples[Int(start * rate)..<min(samples.count, Int(end * rate))]
        return slice.map(abs).max() ?? 0
    }

    private func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    @Test func mixesBothSidesOfARunAndPutsRunsOneAfterAnother() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let start = Date(timeIntervalSince1970: 1_000)
        // Run 1: the user from 0–2 s; the other side starts 1 s later and talks for 2 s (until 3 s).
        try record("run1-microphone.m4a", seconds: 2)
        try record("run1-system.m4a", seconds: 2)
        // Run 2, an hour later: 1 s of silence then nothing else, so its place is easy to find.
        try record("run2-microphone.m4a", seconds: 1, tone: false)
        var session = TranscriptSession()
        session.recordings = [
            Recording(run: 1, source: .microphone, fileName: "run1-microphone.m4a", startedAt: start),
            Recording(run: 1, source: .system, fileName: "run1-system.m4a", startedAt: start.addingTimeInterval(1)),
            Recording(run: 2, source: .microphone, fileName: "run2-microphone.m4a", startedAt: start.addingTimeInterval(3_600)),
        ]
        let runs = RecordingExporter.runs(of: session, audioDirectory: folder)
        #expect(runs.map { $0.map(\.offset) } == [[0, 1], [0]])

        let output = folder.appending(path: "call.m4a")
        try RecordingExporter.export(session, audioDirectory: folder, to: output)
        let mixed = try read(output)
        // 3 s for run 1, the 1 s pause, 1 s for run 2 — not the hour in between.
        #expect(abs(Double(mixed.count) / rate - 5) < 0.2, "\(Double(mixed.count) / rate) s")
        #expect(loudness(of: mixed, from: 0.2, to: 0.8) > 0.2)          // the user alone
        #expect(loudness(of: mixed, from: 1.2, to: 1.8) > 0.4)          // both at once, added together
        #expect(loudness(of: mixed, from: 2.2, to: 2.8) > 0.2)          // the other side alone
        #expect(loudness(of: mixed, from: 3.2, to: 4.8) < 0.05)         // the pause and the silent second run
    }

    @Test func withoutRecordingFilesThereIsNothingToExport() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var session = TranscriptSession()
        session.recordings = [Recording(run: 1, source: .microphone, fileName: "gone.m4a", startedAt: .now)]   // deleted after the keep period
        #expect(throws: RecordingExportError.self) {
            try RecordingExporter.export(session, audioDirectory: folder, to: folder.appending(path: "out.m4a"))
        }
    }
}
