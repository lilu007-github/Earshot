import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import Earshot

/// Speak to Meeting through the real BlackHole virtual microphone: what Earshot says into it is what a
/// meeting app would hear. Skipped when BlackHole isn't installed and loaded.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"), .serialized)
struct BlackHoleIntegrationTests {
    /// Records `seconds` of audio from an input device at 16 kHz mono.
    private func record(from deviceID: AudioObjectID, seconds: Double, while work: () async -> Void) async throws -> [Float] {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        var id = deviceID
        let unit = try #require(input.audioUnit)
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                          &id, UInt32(MemoryLayout<AudioObjectID>.size))
        try #require(status == noErr, "could not use BlackHole as input (\(status))")
        let converter = PCMConverter.float16kMono()
        let collected = Collected()
        input.installTap(onBus: 0, bufferSize: 4096, format: input.outputFormat(forBus: 0)) { buffer, _ in
            if let samples = converter.samples(from: buffer) { collected.append(samples) }
        }
        engine.prepare()
        try engine.start()
        await work()
        try await Task.sleep(for: .seconds(seconds))
        input.removeTap(onBus: 0)
        engine.stop()
        return collected.samples
    }

    @Test(.timeLimit(.minutes(3)))
    func whatEarshotSaysReachesTheVirtualMicrophone() async throws {
        let outputs = AudioOutputDevices.all()
        guard let blackHole = outputs.first(where: { $0.name.localizedCaseInsensitiveContains("BlackHole") }),
              let blackHoleInput = AudioInputDevices.all().first(where: { $0.uid == blackHole.uid }) else { return }
        #expect(AudioOutputDevices.choose(from: outputs, preferredUID: nil)?.uid == blackHole.uid)   // picked by default

        let output = try SpeechOutput(deviceID: blackHole.id)
        let heard = try await record(from: blackHoleInput.id, seconds: 6) {
            await MainActor.run { output.speak("I would like to move the design review to Wednesday afternoon.", in: .english) }
        }
        output.stop()
        #expect(VoiceProfile.speechSeconds(in: heard) > 1.5, "only \(VoiceProfile.speechSeconds(in: heard)) s of sound came through")

        // What the other side hears, transcribed.
        let recognizer = try await ModelLibrary.shared.recognizer(for: .english)
        let text = (await recognizer.recognize(heard, offset: 0))?.words.map(\.text).joined(separator: " ").lowercased() ?? ""
        #expect(text.contains("wednesday") && text.contains("review"), "the meeting would hear: \(text)")
        print("Through BlackHole:", text)
    }
}

private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: [Float] = []
    var samples: [Float] { lock.withLock { buffer } }
    func append(_ more: [Float]) { lock.withLock { buffer += more } }
}
