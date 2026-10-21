import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import Earshot

/// Speak to Meeting through the real BlackHole virtual microphone: what Earshot says into it is what a
/// meeting app would hear, recorded by a separate process (ffmpeg). Skipped without BlackHole or ffmpeg.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"), .serialized)
struct BlackHoleIntegrationTests {
    /// Records `seconds` of BlackHole with ffmpeg, a separate process, the way a meeting app would hear it,
    /// while `work` runs. Returns 16 kHz mono samples, or nil when ffmpeg isn't installed.
    private func record(seconds: Double, while work: () async -> Void) async throws -> [Float]? {
        guard let ffmpeg = CommandLineCompleter.find("ffmpeg") else { return nil }
        let file = FileManager.default.temporaryDirectory.appending(path: "EarshotBlackHole-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = ffmpeg
        process.arguments = ["-hide_banner", "-loglevel", "error", "-f", "avfoundation", "-i", ":BlackHole 2ch",
                             "-t", String(seconds + 10), "-ac", "1", "-ar", "16000", "-y", file.path(percentEncoded: false)]
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        // Speak only once ffmpeg is really recording (its file grows); a busy machine can take seconds.
        func recordedBytes() -> Int {
            (try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.size] as? Int) ?? 0
        }
        for _ in 0..<300 where recordedBytes() < 16_000 { try await Task.sleep(for: .milliseconds(50)) }
        try #require(recordedBytes() >= 16_000, "ffmpeg never started recording BlackHole")
        await work()
        try await Task.sleep(for: .seconds(seconds))
        process.interrupt()   // ends the recording cleanly, finishing the file
        while process.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        let audio = try AVAudioFile(forReading: file)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        return PCMConverter.float16kMono().samples(from: buffer) ?? []
    }

    @Test(.timeLimit(.minutes(3)))
    func whatEarshotSaysReachesTheVirtualMicrophone() async throws {
        let outputs = AudioOutputDevices.all()
        guard let blackHole = outputs.first(where: { $0.name.localizedCaseInsensitiveContains("BlackHole") }) else { return }
        #expect(AudioOutputDevices.choose(from: outputs, preferredUID: nil)?.uid == blackHole.uid)   // picked by default

        let output = try SpeechOutput(deviceID: blackHole.id)
        guard let heard = try await record(seconds: 6, while: {
            await MainActor.run { output.speak("I would like to move the design review to Wednesday afternoon.", in: .english) }
        }) else { return }
        #expect(output.currentDeviceID == blackHole.id, "speech drifted off BlackHole")
        output.stop()
        #expect(VoiceProfile.speechSeconds(in: heard) > 1.5, "only \(VoiceProfile.speechSeconds(in: heard)) s of sound came through")

        // What the other side hears, transcribed.
        let recognizer = try await ModelLibrary.shared.recognizer(for: .english)
        let text = (await recognizer.recognize(heard, offset: 0))?.words.map(\.text).joined(separator: " ").lowercased() ?? ""
        #expect(text.contains("wednesday") && text.contains("review"), "the meeting would hear: \(text)")
        print("Through BlackHole:", text)
    }

    /// The natural voice (Kokoro) instead of the system voice, two sentences back to back: both arrive whole,
    /// in order, and clearly enough to transcribe.
    @Test(.timeLimit(.minutes(5)))
    func theNaturalVoiceReachesTheVirtualMicrophone() async throws {
        let outputs = AudioOutputDevices.all()
        guard let blackHole = outputs.first(where: { $0.name.localizedCaseInsensitiveContains("BlackHole") }) else { return }
        let output = try SpeechOutput(deviceID: blackHole.id)
        output.prepareNaturalVoice(for: .english)
        for _ in 0..<1_200 where !output.naturalVoiceIsReady(for: .english) { try await Task.sleep(for: .milliseconds(100)) }
        try #require(output.naturalVoiceIsReady(for: .english), "Kokoro didn't load")

        guard let heard = try await record(seconds: 9, while: {
            await MainActor.run {
                output.speak("I would like to move the design review to Wednesday afternoon.", in: .english)
                output.speak("Three o'clock works for everyone.", in: .english)
            }
        }) else { return }
        output.stop()
        let recognizer = try await ModelLibrary.shared.recognizer(for: .english)
        let text = (await recognizer.recognize(heard, offset: 0))?.words.map(\.text).joined(separator: " ").lowercased() ?? ""
        let first = text.range(of: "wednesday"), second = text.range(of: "three")
        #expect(first != nil && second != nil, "the meeting would hear: \(text)")
        if let first, let second { #expect(first.lowerBound < second.lowerBound, "out of order: \(text)") }
        print("Natural voice through BlackHole:", text)
    }

    /// The audio hardware reconfiguring mid-sentence — a meeting app starting to use BlackHole, AirPods switching
    /// to call mode — stops the engine. The sentence playing then never reports that it finished, and every later
    /// sentence used to wait behind it forever: the meeting heard nothing more. Changing BlackHole's sample rate
    /// mid-sentence causes the same reconfiguration; the next sentence must still come through.
    /// Reading the other side to the user names no device: it plays on the system's default output (headphones or
    /// speakers), never the meeting device.
    @Test(.timeLimit(.minutes(1)))
    func readingAloudFollowsTheDefaultOutput() throws {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var defaultOutput = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try #require(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &defaultOutput) == noErr)
        let output = try SpeechOutput(deviceID: nil)
        defer { output.stop() }
        #expect(output.currentDeviceID == defaultOutput)
    }

    /// Sources turned on and off mid-recording start and stop without stopping the recording; the last one on
    /// stays on, and each stretch gets its own file. Here with the real microphone and system audio.
    @Test(.timeLimit(.minutes(3))) @MainActor
    func turnsSourcesOnAndOffMidRecording() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(),
                                    voiceStore: VoiceProfileStore(directory: directory.appending(path: "voice")))
        store.languageChoice = .english
        store.captureSystemAudio = false
        await store.start()
        try #require(store.isRunning, "\(store.status)")
        try await Task.sleep(for: .seconds(1))

        store.captureSystemAudio = true
        await store.sourceChange?.value
        #expect(store.captureError == nil, "\(store.captureError ?? "")")
        #expect(store.pipelines[.system] != nil && store.systemAudioActive)
        #expect((store.sourceOffsets[.system] ?? 0) > 0.5)

        store.captureMicrophone = false
        await store.sourceChange?.value
        #expect(store.pipelines[.microphone] == nil && store.microphone == nil && store.isRunning)
        store.captureSystemAudio = false
        #expect(store.captureSystemAudio)   // the last one on

        store.captureMicrophone = true
        await store.sourceChange?.value
        #expect(store.pipelines[.microphone] != nil)
        store.captureSystemAudio = false
        await store.sourceChange?.value
        #expect(store.pipelines[.system] == nil && !store.systemAudioActive)

        await store.stop()
        #expect(store.session.recordings?.map(\.fileName) == ["run1-microphone.m4a", "run1-system.m4a", "run1-microphone-2.m4a"])
    }

    /// Speak to Meeting can be turned on, moved to another device, and turned off while recording.
    @Test(.timeLimit(.minutes(1))) @MainActor
    func speakToMeetingStartsAndStopsMidRecording() throws {
        let outputs = AudioOutputDevices.all()
        guard let blackHole = outputs.first(where: { $0.name.contains("BlackHole") }) else { return }
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory.appending(path: "library")),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(),
                                    voiceStore: VoiceProfileStore(directory: directory.appending(path: "voice")))
        store.status = .running
        defer { store.stopSpeechOutput() }

        store.speakTranslation = true
        let first = try #require(store.speaker as? SpeechOutput, "\(store.speechError ?? "no output")")
        #expect(store.passThroughSlot.current === first)
        #expect(store.speaker === first)

        store.speechOutputUID = blackHole.uid   // another choice of device starts the output again
        let second = try #require(store.speaker as? SpeechOutput)
        #expect(second !== first)
        #expect(second.currentDeviceID == blackHole.id)
        #expect(store.passThroughSlot.current === second)

        store.speakTranslation = false
        #expect(store.speaker == nil)
        #expect(store.passThroughSlot.current == nil)
    }

    /// Choosing another microphone mid-recording moves capture there without stopping, and buffers keep coming.
    @Test(.timeLimit(.minutes(1))) @MainActor
    func captureSwitchesMicrophonesWithoutStopping() async throws {
        let inputs = AudioInputDevices.all()
        guard let builtIn = inputs.first(where: { $0.name.contains("MacBook") || $0.uid.contains("BuiltIn") }),
              let blackHole = inputs.first(where: { $0.name.contains("BlackHole") }) else { return }
        let capture = MicrophoneCapture()
        var chosen = builtIn.id
        let counter = BufferCounter()
        try capture.start(device: { chosen }) { _ in counter.add() }
        defer { capture.stop() }
        try await Task.sleep(for: .seconds(1))
        #expect(capture.connectedDeviceID == builtIn.id)

        chosen = blackHole.id
        capture.switchDevice()
        let before = counter.count
        try await Task.sleep(for: .seconds(1))
        #expect(capture.connectedDeviceID == blackHole.id)
        #expect(counter.count > before, "no audio after switching")
    }

    @Test(.timeLimit(.minutes(3)))
    func speechKeepsGoingAfterTheHardwareReconfigures() async throws {
        let outputs = AudioOutputDevices.all()
        guard let blackHole = outputs.first(where: { $0.name.localizedCaseInsensitiveContains("BlackHole") }),
              let original = Self.sampleRate(of: blackHole.id) else { return }
        defer { Self.setSampleRate(original, of: blackHole.id) }
        let output = try SpeechOutput(deviceID: blackHole.id)

        guard let heard = try await record(seconds: 14, while: {
            await MainActor.run {
                output.speak("I would like to move the design review to Wednesday afternoon, if that works for the whole team.", in: .english)
            }
            try? await Task.sleep(for: .seconds(1))
            Self.setSampleRate(original == 48_000 ? 44_100 : 48_000, of: blackHole.id)
            try? await Task.sleep(for: .seconds(1))
            Self.setSampleRate(original, of: blackHole.id)
            try? await Task.sleep(for: .seconds(2))
            await MainActor.run { output.speak("Three o'clock works for everyone.", in: .english) }
        }) else { return }
        output.stop()
        let recognizer = try await ModelLibrary.shared.recognizer(for: .english)
        let text = (await recognizer.recognize(heard, offset: 0))?.words.map(\.text).joined(separator: " ").lowercased() ?? ""
        #expect((text.contains("clock") || text.contains("works")) && text.contains("everyone"), "after the reconfiguration the meeting heard: \(text)")
        print("Through BlackHole after a reconfiguration:", text)
    }

    private static func sampleRateAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func sampleRate(of device: AudioObjectID) -> Float64? {
        var address = sampleRateAddress()
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr ? rate : nil
    }

    private static func setSampleRate(_ rate: Float64, of device: AudioObjectID) {
        var address = sampleRateAddress()
        var value = rate
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float64>.size), &value)
    }

    /// Starts voice processing in a separate process, as a call app does: Core Audio then moves other apps'
    /// engines to the system default, here BlackHole, without telling them (LESSONS #39).
    private func startCallApp() throws -> Process {
        let script = FileManager.default.temporaryDirectory.appending(path: "EarshotCallApp-\(UUID().uuidString).swift")
        try """
        import AVFoundation
        let engine = AVAudioEngine()
        try? engine.inputNode.setVoiceProcessingEnabled(true)
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: engine.inputNode.outputFormat(forBus: 0)) { _, _ in }
        try? engine.start()
        RunLoop.main.run(until: Date().addingTimeInterval(8))
        """.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/swift")
        process.arguments = [script.path(percentEncoded: false)]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    /// With BlackHole as the system default input, the way "Make It the System Microphone" leaves it during a
    /// WeChat call. In this serialized suite because the call app moves other engines too.
    @Test(.timeLimit(.minutes(2))) @MainActor
    func captureStaysOnTheChosenMicrophoneWhenACallStarts() async throws {
        let devices = AudioInputDevices.all()
        guard let blackHole = devices.first(where: { $0.uid == "BlackHole2ch_UID" }),
              let builtIn = devices.first(where: \.isBuiltIn) else { return }
        let system = CoreAudioSystemInput()
        // A default already left on BlackHole by an earlier run is not worth restoring: use the built-in one.
        let original = system.defaultInputUID.flatMap { $0 == blackHole.uid ? nil : $0 }
        defer {   // the original (AirPods) may have gone away meanwhile; never leave BlackHole as the default
            if !(original.map { system.setDefaultInput(uid: $0) } ?? false) { _ = system.setDefaultInput(uid: builtIn.uid) }
            if system.defaultInputUID == blackHole.uid { _ = system.setDefaultInput(uid: builtIn.uid) }
        }
        #expect(system.setDefaultInput(uid: blackHole.uid))

        let capture = MicrophoneCapture()
        try capture.start(device: { builtIn.id }, onBuffer: { _ in })
        defer { capture.stop() }
        #expect(capture.connectedDeviceID == builtIn.id)

        let call = try startCallApp()
        defer {   // wait for it to exit before the default input is restored, or its teardown can undo that
            if call.isRunning { call.terminate() }
            call.waitUntilExit()
        }
        // `swift` compiles the script first; watch through the call app's whole run.
        var moved = 0
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(500))
            if capture.connectedDeviceID != builtIn.id { moved += 1 }
        }
        #expect(capture.connectedDeviceID == builtIn.id, "capture ended up on \(capture.connectedDeviceID ?? 0)")
        #expect(moved <= 2, "capture was off the built-in microphone for about \(Double(moved) / 2) s")
    }
}

private final class BufferCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func add() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}
