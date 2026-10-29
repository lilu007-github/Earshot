import AVFoundation

/// Converts capture buffers of any format into one fixed format.
/// Not thread-safe: use one instance per audio thread. `Sendable` only so it can be handed to the audio thread
/// that will be its one user.
final class PCMConverter: @unchecked Sendable {
    let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var reportedFailure = false

    init(outputFormat: AVAudioFormat) {
        self.outputFormat = outputFormat
    }

    /// 16 kHz mono Float32, the format the FluidAudio models expect.
    static func float16kMono() -> PCMConverter {
        PCMConverter(outputFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
                                                 channels: 1, interleaved: false)!)
    }

    /// Always returns a new buffer, so the result outlives capture buffers that are reused after the callback.
    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0 else { return nil }

        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: outputFormat)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }

        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }

        // The input block runs synchronously inside `convert`, so sharing these with it is safe though the
        // compiler can't tell (the block is typed `@Sendable`).
        nonisolated(unsafe) var consumed = false
        nonisolated(unsafe) let buffer = buffer
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0 else {
            if let error, !reportedFailure {
                reportedFailure = true   // once: this runs for every buffer
                Log.audio.error("Audio format conversion failed; that audio is dropped: \(error.localizedDescription, privacy: .public)")
            }
            return nil
        }
        return output
    }

    /// Mono Float32 samples; only valid for converters whose output format is Float32 mono.
    func samples(from buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let converted = convert(buffer), let data = converted.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(converted.frameLength)))
    }
}
