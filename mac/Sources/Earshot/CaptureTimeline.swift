import AVFoundation

/// Keeps a source's audio in step with the clock. Each source's times are counted in samples, so when capture
/// stops delivering for a while (the output device reconfigured as a call connected, the microphone engine
/// restarted) everything after it would be dated too early: on a FaceTime test call system audio lost 12 s,
/// the other side's sentences landed ahead of the user's, and echo matching by time stopped working
/// (LESSONS #47). Missing time is filled with silence, so a sentence's session time is when it was heard.
final class CaptureTimeline: @unchecked Sendable {
    /// A shorter shortfall is the capture thread running late, not missing audio; it catches up by itself.
    static let tolerance: TimeInterval = 0.25
    /// Longer than this is not a gap but a clock that can't be trusted; it starts counting afresh.
    static let longestGap: TimeInterval = 600
    /// Silence goes out in pieces no longer than this, like ordinary capture buffers.
    static let silenceChunk: TimeInterval = 1

    private let lock = NSLock()
    /// The host time of session time 0.
    private var origin: UInt64
    /// Seconds of audio passed on so far.
    private var delivered: TimeInterval = 0
    /// Set while paused: what isn't captured then is left out rather than filled.
    private var needsRebase = false

    init(origin: UInt64 = mach_absolute_time()) {
        self.origin = origin
    }

    /// Seconds of audio passed on so far: where this source is on the recording's audio time.
    var deliveredSeconds: TimeInterval { lock.withLock { delivered } }

    /// What to pass on for `buffer`, captured at `hostTime`: silence first when audio is missing, nothing while
    /// paused. Called on a capture thread.
    func buffers(for buffer: AVAudioPCMBuffer, at hostTime: UInt64, paused: Bool = false) -> [AVAudioPCMBuffer] {
        let rate = buffer.format.sampleRate
        guard rate > 0 else { return [buffer] }
        let gap: TimeInterval = lock.withLock {
            if paused {
                needsRebase = true
                return 0
            }
            if needsRebase {
                origin = hostTime &- AVAudioTime.hostTime(forSeconds: delivered)
                needsRebase = false
            }
            let start = hostTime > origin ? AVAudioTime.seconds(forHostTime: hostTime - origin) : 0
            var gap = start - delivered
            if gap > Self.longestGap {
                origin = hostTime &- AVAudioTime.hostTime(forSeconds: delivered)
                gap = 0
            }
            gap = gap > Self.tolerance ? gap : 0
            delivered += gap + Double(buffer.frameLength) / rate
            return gap
        }
        if paused { return [] }
        guard gap > 0 else { return [buffer] }
        Log.audio.info("Capture missed \(gap, format: .fixed(precision: 2), privacy: .public) s; filled with silence")
        return Self.silence(seconds: gap, like: buffer.format) + [buffer]
    }

    static func silence(seconds: TimeInterval, like format: AVAudioFormat) -> [AVAudioPCMBuffer] {
        var frames = AVAudioFrameCount((seconds * format.sampleRate).rounded())
        let chunk = AVAudioFrameCount(silenceChunk * format.sampleRate)
        var buffers: [AVAudioPCMBuffer] = []
        while frames > 0, chunk > 0 {
            let count = min(frames, chunk)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { break }
            buffer.frameLength = count
            for audio in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
                if let data = audio.mData { memset(data, 0, Int(audio.mDataByteSize)) }
            }
            buffers.append(buffer)
            frames -= count
        }
        return buffers
    }
}
