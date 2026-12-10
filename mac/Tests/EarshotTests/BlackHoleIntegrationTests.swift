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

    /// Choosing another microphone mid-recording moves capture there without stopping, and buffers keep coming. The
    /// two run at different sample rates, as the built-in microphone and a USB one or AirPods often do: the tap
    /// used to be installed in the old microphone's format, which AVAudioEngine answers with an exception that
    /// ends the app (it crashed here once BlackHole had been left at 44.1 kHz).
    @Test(.timeLimit(.minutes(1))) @MainActor
    func captureSwitchesMicrophonesWithoutStopping() async throws {
        let inputs = AudioInputDevices.all()
        guard let builtIn = inputs.first(where: { $0.name.contains("MacBook") || $0.uid.contains("BuiltIn") }),
              let blackHole = inputs.first(where: { $0.name.contains("BlackHole") }),
              let builtInRate = Self.sampleRate(of: builtIn.id), let original = Self.sampleRate(of: blackHole.id) else { return }
        defer { Self.setSampleRate(original, of: blackHole.id) }
        Self.setSampleRate(builtInRate == 48_000 ? 44_100 : 48_000, of: blackHole.id)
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

    /// A call app moving the output device to another sample rate (AirPods in call mode run at 16 or 24 kHz, Zoom
    /// sets its devices) changes what the aggregate device delivers, but the tap's own format still said the old
    /// rate: in a Zoom call the other side came out three times too fast, chopped up with silence (LESSONS #58).
    /// Here BlackHole stands in for the output device: already at another rate when capture starts, then changed
    /// under a running capture. A 440 Hz tone must still be heard at 440 Hz each time. BlackHole also records, so
    /// this covers the tap's buffers being picked out of the IO list (`tapBuffers`).
    @Test(.timeLimit(.minutes(2))) @MainActor
    func systemAudioFollowsTheOutputDeviceSampleRate() async throws {
        guard let blackHole = AudioOutputDevices.all().first(where: { $0.name.localizedCaseInsensitiveContains("BlackHole") }) else { return }
        let original = try #require(Self.sampleRate(of: blackHole.id))
        let defaultOutput = try #require(Self.defaultOutputDevice())
        try #require(Self.setDefaultOutputDevice(blackHole.id))
        defer {
            Self.setDefaultOutputDevice(defaultOutput)
            Self.setSampleRate(original, of: blackHole.id)
        }
        Self.setSampleRate(44_100, of: blackHole.id)
        try await Task.sleep(for: .seconds(1))

        let heard = HeardAudio()
        let capture = SystemAudioCapture()
        defer { capture.stop() }
        try capture.start { heard.add($0) }
        try await Task.sleep(for: .seconds(1))
        try await Self.playTone(440, seconds: 1.5, on: blackHole.id)
        try #require(heard.buffers > 0, "the tap delivered nothing to the test host")
        let atStart = heard.dominantFrequency()
        #expect(abs(atStart - 440) < 15, "capture started with the device at 44.1 kHz: heard \(atStart) Hz in \(heard.count) samples")

        heard.clear()
        Self.setSampleRate(48_000, of: blackHole.id)
        try await Task.sleep(for: .seconds(2))   // capture rebuilds on the new rate
        try await Self.playTone(440, seconds: 1.5, on: blackHole.id)
        let afterChange = heard.dominantFrequency()
        #expect(abs(afterChange - 440) < 15, "device changed to 48 kHz while capturing: heard \(afterChange) Hz in \(heard.count) samples")
        print("System audio at 44.1 kHz then 48 kHz: heard \(atStart) Hz and \(afterChange) Hz")
    }

    /// The part of that fix which needs no audio permission to check: the capture takes the output device's current
    /// rate rather than the tap's format, and a rate change under a running capture rebuilds it at the new rate.
    @Test(.timeLimit(.minutes(1))) @MainActor
    func captureUsesTheOutputDeviceRateAndFollowsChanges() async throws {
        guard let blackHole = AudioOutputDevices.all().first(where: { $0.name.localizedCaseInsensitiveContains("BlackHole") }) else { return }
        let original = try #require(Self.sampleRate(of: blackHole.id))
        let defaultOutput = try #require(Self.defaultOutputDevice())
        try #require(Self.setDefaultOutputDevice(blackHole.id))
        defer {
            Self.setDefaultOutputDevice(defaultOutput)
            Self.setSampleRate(original, of: blackHole.id)
        }
        Self.setSampleRate(44_100, of: blackHole.id)
        try await Task.sleep(for: .seconds(1))

        let capture = SystemAudioCapture()
        defer { capture.stop() }
        try capture.start { _ in }
        #expect(capture.sampleRate == 44_100, "the tap's format, not the device's rate: \(capture.sampleRate)")

        Self.setSampleRate(48_000, of: blackHole.id)
        for _ in 0..<50 where capture.reconnections == 0 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(capture.reconnections == 1, "capture was not rebuilt when the device changed its rate")
        #expect(capture.sampleRate == 48_000, "\(capture.sampleRate)")
    }

    /// Captured system audio as 16 kHz mono, converted the way the pipeline does (from the buffer's own format).
    private final class HeardAudio: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []
        private let converter = PCMConverter.float16kMono()

        func add(_ buffer: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            buffers += 1
            samples += converter.samples(from: buffer) ?? []
        }
        var buffers = 0

        func clear() {
            lock.lock(); defer { lock.unlock() }
            samples.removeAll()
        }

        var count: Int {
            lock.lock(); defer { lock.unlock() }
            return samples.count
        }

        /// The frequency of the loudest half second heard, from its zero crossings: a sine at the wrong rate
        /// comes out at the wrong pitch.
        func dominantFrequency() -> Double {
            lock.lock(); defer { lock.unlock() }
            let window = 8_000   // 0.5 s
            guard samples.count >= window, samples.contains(where: { abs($0) > 0.05 }) else { return 0 }
            var best = 0..<window, bestEnergy: Float = -1
            for start in stride(from: 0, to: samples.count - window, by: 1_600) {
                let energy = samples[start..<start + window].reduce(0) { $0 + $1 * $1 }
                if energy > bestEnergy { (best, bestEnergy) = (start..<start + window, energy) }
            }
            let piece = Array(samples[best])
            var crossings = 0
            for i in 1..<piece.count where (piece[i - 1] < 0) != (piece[i] < 0) { crossings += 1 }
            return Double(crossings) / 2 / (Double(window) / 16_000)
        }
    }

    /// Plays a sine on a device from a separate process, as a meeting app would: the tap leaves out this
    /// process's own sound (spoken translation must not be transcribed), so the tone can't come from here.
    /// Compiling the script takes a few seconds before the tone starts; returns once it has finished.
    private static func playTone(_ frequency: Double, seconds: Double, on device: AudioObjectID) async throws {
        let script = FileManager.default.temporaryDirectory.appending(path: "EarshotTone-\(UUID().uuidString).swift")
        defer { try? FileManager.default.removeItem(at: script) }
        try """
        import AVFoundation
        let engine = AVAudioEngine()
        var device = AudioObjectID(CommandLine.arguments[1])!
        AudioUnitSetProperty(engine.outputNode.audioUnit!, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                             &device, UInt32(MemoryLayout<AudioObjectID>.size))
        let format = engine.outputNode.inputFormat(forBus: 0)
        let step = 2 * Double.pi * \(frequency) / format.sampleRate
        var phase = 0.0
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for frame in 0..<Int(frameCount) {
                let value = Float(sin(phase)) * 0.5
                phase += step
                for buffer in buffers { buffer.mData!.assumingMemoryBound(to: Float.self)[frame] = value }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        try! engine.start()
        Thread.sleep(forTimeInterval: \(seconds))
        engine.stop()
        """.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/swift")
        process.arguments = [script.path(percentEncoded: false), String(device)]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        while process.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        try #require(process.terminationStatus == 0, "the tone script failed")
    }

    private static func defaultOutputDevice() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr ? device : nil
    }

    @discardableResult private static func setDefaultOutputDevice(_ device: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = device
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                         UInt32(MemoryLayout<AudioObjectID>.size), &value) == noErr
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
