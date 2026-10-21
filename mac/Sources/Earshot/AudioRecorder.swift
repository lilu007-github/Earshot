import AVFoundation

/// Writes one source's audio to a compressed file while recording, so transcripts can be played back.
/// `write` may be called from any thread; writes happen in order on a private queue.
final class AudioFileRecorder: @unchecked Sendable {
    static let sampleRate = 16_000.0
    /// AAC at 16 kHz mono and this bit rate is about 14 MB per hour.
    static let bitRate = 24_000

    let url: URL
    private let queue = DispatchQueue(label: "Earshot.AudioFileRecorder")
    private var file: AVAudioFile?
    /// Set once a write fails (disk full, say); logged the first time, so a recording that is silently missing
    /// its audio at least says so in the log.
    private(set) var failed = false
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!

    init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Self.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: Self.bitRate,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    /// Appends 16 kHz mono samples.
    func write(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        queue.async { [self] in
            guard let file, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
            else { return }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { source in
                buffer.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
            }
            do {
                try file.write(from: buffer)
            } catch {
                if !failed {
                    failed = true
                    Log.audio.error("Recording file write failed; audio from here on is lost: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    /// Flushes and closes the file.
    func finish() {
        queue.sync { file = nil }
    }
}

/// Where a moment of a transcript can be heard: a recorded or imported file and the offset into it.
struct PlaybackLocation: Equatable {
    let url: URL
    /// Seconds into the file.
    let offset: TimeInterval
    /// When the file's second zero happened, for turning playback positions back into transcript times.
    let fileStart: Date
}

enum PlaybackLocator {
    /// The audio for a paragraph: its run's recording of its source, or the imported file. A source turned off and
    /// on again mid-recording has a file for each stretch; the paragraph is in the last one started by then.
    static func location(of entry: TranscriptEntry, in session: TranscriptSession, audioDirectory: URL) -> PlaybackLocation? {
        let files = (session.recordings ?? []).filter { $0.run == entry.speaker.run && $0.source == entry.speaker.source }
        if let recording = files.last(where: { $0.startedAt <= entry.startedAt.addingTimeInterval(1) }) ?? files.first {
            return PlaybackLocation(url: audioDirectory.appending(path: recording.fileName),
                                    offset: max(0, entry.startedAt.timeIntervalSince(recording.startedAt)),
                                    fileStart: recording.startedAt)
        }
        if let file = session.sourceFile, let start = session.startedAt {
            return PlaybackLocation(url: file, offset: max(0, entry.startedAt.timeIntervalSince(start)), fileStart: start)
        }
        return nil
    }

    /// The paragraph being heard at `time`: the last one that started by then, among those in the same file.
    static func entry(at time: Date, in session: TranscriptSession, playing url: URL, audioDirectory: URL) -> TranscriptEntry.ID? {
        session.entries
            .filter { location(of: $0, in: session, audioDirectory: audioDirectory)?.url == url }
            .last { $0.startedAt <= time.addingTimeInterval(0.25) }?
            .id
    }
}
