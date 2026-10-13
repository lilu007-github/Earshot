import AVFoundation
import Testing
@testable import Earshot

struct CaptureTimelineTests {
    private let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 2)!
    private let origin: UInt64 = 1_000_000_000

    private func buffer(seconds: Double) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(seconds * format.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in 0..<Int(format.channelCount) {
            for frame in 0..<Int(frames) { buffer.floatChannelData![channel][frame] = 0.5 }
        }
        return buffer
    }

    private func at(_ seconds: Double) -> UInt64 { origin + AVAudioTime.hostTime(forSeconds: seconds) }
    private func seconds(_ buffers: [AVAudioPCMBuffer]) -> Double {
        buffers.reduce(0) { $0 + Double($1.frameLength) / format.sampleRate }
    }

    @Test func passesSteadyAudioThrough() {
        let timeline = CaptureTimeline(origin: origin)
        for index in 0..<10 {
            // A capture thread a little late each time is not missing audio.
            let out = timeline.buffers(for: buffer(seconds: 0.1), at: at(Double(index) * 0.1 + 0.05))
            #expect(out.count == 1)
        }
    }

    /// System audio stopped for 12 s while a call connected: the gap becomes silence, so what follows keeps its time.
    @Test func fillsAGapWithSilence() throws {
        let timeline = CaptureTimeline(origin: origin)
        _ = timeline.buffers(for: buffer(seconds: 1), at: at(0))
        let out = timeline.buffers(for: buffer(seconds: 1), at: at(13))
        #expect(abs(seconds(out) - 13) < 0.001)
        #expect(out.count == 13)   // twelve one-second silences, then the audio
        let silence = try #require(out.first?.floatChannelData)
        #expect(silence[0][0] == 0 && silence[1][100] == 0)
        #expect(out.last?.floatChannelData?[0][0] == 0.5)
        // Back in step: the next buffer passes straight through.
        #expect(timeline.buffers(for: buffer(seconds: 1), at: at(14)).count == 1)
    }

    /// A source that starts late is filled from the start of the session, like one that paused.
    @Test func aLateStartIsFilledFromTheBeginning() {
        let timeline = CaptureTimeline(origin: origin)
        #expect(abs(seconds(timeline.buffers(for: buffer(seconds: 0.5), at: at(2))) - 2.5) < 0.001)
    }

    /// Paused time isn't captured on purpose: nothing passes while paused, and nothing is filled after.
    @Test func leavesOutPausedTime() {
        let timeline = CaptureTimeline(origin: origin)
        _ = timeline.buffers(for: buffer(seconds: 1), at: at(0))
        #expect(timeline.buffers(for: buffer(seconds: 1), at: at(1), paused: true).isEmpty)
        #expect(timeline.buffers(for: buffer(seconds: 1), at: at(30)).count == 1)
        #expect(timeline.buffers(for: buffer(seconds: 1), at: at(31)).count == 1)
    }

    @Test func distrustsAnImpossibleGap() {
        let timeline = CaptureTimeline(origin: origin)
        _ = timeline.buffers(for: buffer(seconds: 1), at: at(0))
        #expect(timeline.buffers(for: buffer(seconds: 1), at: at(5000)).count == 1)
        #expect(timeline.buffers(for: buffer(seconds: 1), at: at(5001)).count == 1)
    }
}
