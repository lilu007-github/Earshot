import AVFoundation
import Foundation

/// A short recording of the user's voice, so the microphone's diarizer can label their speech as them in
/// every recording. Kept only on this Mac, in ~/Library/Application Support/Earshot/Voice.
struct VoiceProfile: Equatable {
    /// What the user's paragraphs are labelled, e.g. "我".
    var name: String
    /// 16 kHz mono samples.
    var samples: [Float]

    static let sampleRate = 16_000.0
    static let recordingSeconds = 12.0
    /// Enrollment needs at least this much speech to recognize a voice reliably.
    static let minimumSpeechSeconds = 4.0

    /// Seconds of the recording loud enough to be speech (in 100 ms frames).
    static func speechSeconds(in samples: [Float], threshold: Float = 0.01) -> Double {
        let frame = Int(sampleRate / 10)
        guard samples.count >= frame else { return 0 }
        let loudFrames = stride(from: 0, through: samples.count - frame, by: frame).filter { start in
            let slice = samples[start..<(start + frame)]
            let rms = (slice.reduce(0) { $0 + $1 * $1 } / Float(frame)).squareRoot()
            return rms >= threshold
        }.count
        return Double(loudFrames) / 10
    }

    static func hasEnoughSpeech(_ samples: [Float]) -> Bool {
        speechSeconds(in: samples) >= minimumSpeechSeconds
    }
}

/// Saves and loads the voice profile: the samples as raw Float32 and the name as text.
struct VoiceProfileStore {
    static let defaultDirectory = URL.applicationSupportDirectory
        .appending(path: "Earshot", directoryHint: .isDirectory)
        .appending(path: "Voice", directoryHint: .isDirectory)

    let directory: URL

    init(directory: URL = VoiceProfileStore.defaultDirectory) {
        self.directory = directory
    }

    private var samplesURL: URL { directory.appending(path: "me.f32") }
    private var nameURL: URL { directory.appending(path: "name.txt") }

    func load() -> VoiceProfile? {
        guard let data = try? Data(contentsOf: samplesURL), !data.isEmpty else { return nil }
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let name = (try? String(contentsOf: nameURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return VoiceProfile(name: name?.isEmpty == false ? name! : "我", samples: samples)
    }

    func save(_ profile: VoiceProfile) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = profile.samples.withUnsafeBufferPointer { Data(buffer: $0) }
        try data.write(to: samplesURL, options: .atomic)
        try profile.name.write(to: nameURL, atomically: true, encoding: .utf8)
    }

    func delete() {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Records the voice sample from the microphone Earshot would use.
@MainActor
@Observable
final class VoiceRecorder {
    enum State: Equatable {
        case idle
        case recording(secondsLeft: Int)
        case finished
        case failed(String)
    }

    private(set) var state: State = .idle
    /// Loudness of the latest audio, 0…1, for a level meter.
    private(set) var level: Float = 0
    private(set) var samples: [Float] = []

    private let microphone = MicrophoneCapture()
    private var timer: Task<Void, Never>?

    func start(microphoneUID: String?) async {
        guard await MicrophoneCapture.requestPermission() else {
            state = .failed(MicrophoneError.permissionDenied.localizedDescription)
            return
        }
        samples = []
        let converter = PCMConverter.float16kMono()
        do {
            try microphone.start(device: { AudioInputDevices.current(preferredUID: microphoneUID)?.id }) { [weak self] buffer in
                guard let chunk = converter.samples(from: buffer) else { return }
                let rms = (chunk.reduce(0) { $0 + $1 * $1 } / Float(max(chunk.count, 1))).squareRoot()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.samples += chunk
                        self?.level = min(1, rms * 8)
                    }
                }
            }
        } catch {
            state = .failed(error.localizedDescription)
            return
        }

        let total = Int(VoiceProfile.recordingSeconds)
        state = .recording(secondsLeft: total)
        timer = Task {
            for left in stride(from: total - 1, through: 0, by: -1) {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                state = .recording(secondsLeft: left)
            }
            stop()
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        microphone.stop()
        level = 0
        if case .recording = state { state = .finished }
    }
}
