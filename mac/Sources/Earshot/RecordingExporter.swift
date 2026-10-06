import AVFoundation

enum RecordingExportError: LocalizedError {
    case noRecordings

    var errorDescription: String? {
        switch self {
        case .noRecordings: String(localized: "This transcript has no saved recordings.")
        }
    }
}

/// Mixes a transcript's saved recordings into one audio file to keep or share. Within a run the microphone
/// (the user) and the computer audio (the other side of a call) play together, lined up by when each started;
/// runs follow one another with a short pause instead of the real time between them.
enum RecordingExporter {
    struct Track: Equatable {
        let url: URL
        /// Seconds after the start of its run.
        let offset: TimeInterval
    }

    static let pauseBetweenRuns: TimeInterval = 1
    private static let sampleRate = AudioFileRecorder.sampleRate
    private static let chunk: AVAudioFrameCount = 160_000   // 10 s at a time, so an hour never sits in memory

    /// The tracks of each run, in order; recordings whose files are gone (deleted after the keep period) are left out.
    static func runs(of session: TranscriptSession, audioDirectory: URL) -> [[Track]] {
        let recordings = (session.recordings ?? []).filter {
            FileManager.default.fileExists(atPath: audioDirectory.appending(path: $0.fileName).path(percentEncoded: false))
        }
        return Dictionary(grouping: recordings, by: \.run).sorted { $0.key < $1.key }.map { _, recordings in
            let start = recordings.map(\.startedAt).min()!
            return recordings.sorted { $0.source.rawValue < $1.source.rawValue }.map {
                Track(url: audioDirectory.appending(path: $0.fileName), offset: $0.startedAt.timeIntervalSince(start))
            }
        }
    }

    static func export(_ session: TranscriptSession, audioDirectory: URL, to url: URL) throws {
        let runs = runs(of: session, audioDirectory: audioDirectory)
        guard !runs.isEmpty else { throw RecordingExportError.noRecordings }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        try? FileManager.default.removeItem(at: url)
        let output = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: AudioFileRecorder.bitRate,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        for (index, run) in runs.enumerated() {
            if index > 0 { try writeSilence(seconds: pauseBetweenRuns, to: output, format: format) }
            try mix(run, into: output, format: format)
        }
    }

    private static func mix(_ tracks: [Track], into output: AVAudioFile, format: AVAudioFormat) throws {
        let files = try tracks.map { (file: try AVAudioFile(forReading: $0.url), start: AVAudioFramePosition($0.offset * sampleRate)) }
        let length = files.map { $0.start + $0.file.length }.max() ?? 0
        guard let mixed = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk),
              let read = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
        var position: AVAudioFramePosition = 0
        while position < length {
            let count = AVAudioFrameCount(min(AVAudioFramePosition(chunk), length - position))
            mixed.frameLength = count
            let out = mixed.floatChannelData![0]
            out.update(repeating: 0, count: Int(count))
            for (file, start) in files {
                // The part of this file inside [position, position + count).
                let from = max(position, start), to = min(position + AVAudioFramePosition(count), start + file.length)
                guard from < to else { continue }
                file.framePosition = from - start
                try file.read(into: read, frameCount: AVAudioFrameCount(to - from))
                let samples = read.floatChannelData![0]
                for i in 0..<Int(read.frameLength) { out[Int(from - position) + i] += samples[i] }
            }
            for i in 0..<Int(count) { out[i] = min(1, max(-1, out[i])) }
            try output.write(from: mixed)
            position += AVAudioFramePosition(count)
        }
    }

    private static func writeSilence(seconds: TimeInterval, to output: AVAudioFile, format: AVAudioFormat) throws {
        let frames = AVAudioFrameCount(seconds * sampleRate)
        guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        silence.frameLength = frames
        silence.floatChannelData![0].update(repeating: 0, count: Int(frames))
        try output.write(from: silence)
    }
}
