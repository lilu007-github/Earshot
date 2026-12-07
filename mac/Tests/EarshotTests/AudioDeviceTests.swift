import CoreAudio
import Foundation
import Testing
@testable import Earshot

@MainActor
struct AudioDeviceObserverTests {
    private func wait(_ seconds: Double) async throws {
        try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    /// Polls up to two seconds, so a busy machine does not fail the test.
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func coalescesABurstOfNotificationsIntoOneChange() async throws {
        var changes = 0
        let observer = AudioDeviceObserver(selectors: [kAudioHardwarePropertyDefaultOutputDevice], delay: 0.05) { changes += 1 }
        observer.propertyChanged()
        observer.propertyChanged()
        observer.propertyChanged()
        try await waitUntil { changes >= 1 }
        try await wait(0.2)   // no second change follows the burst
        #expect(changes == 1)

        observer.propertyChanged()
        try await waitUntil { changes >= 2 }
        #expect(changes == 2)
        observer.invalidate()
    }

    @Test func invalidatingCancelsAPendingChange() async throws {
        var changes = 0
        let observer = AudioDeviceObserver(selectors: [kAudioHardwarePropertyDefaultOutputDevice], delay: 0.1) { changes += 1 }
        observer.propertyChanged()
        observer.invalidate()
        observer.invalidate()   // safe to call twice
        try await wait(0.3)
        #expect(changes == 0)
    }
}

struct MicrophoneChoiceTests {
    private let builtIn = AudioDevice(id: 1, uid: "BuiltInMic", name: "MacBook Pro Microphone",
                                           transportType: kAudioDeviceTransportTypeBuiltIn)
    private let airPods = AudioDevice(id: 2, uid: "AirPods", name: "AirPods Pro",
                                           transportType: kAudioDeviceTransportTypeBluetooth)
    private let usb = AudioDevice(id: 3, uid: "USBMic", name: "USB Microphone",
                                       transportType: kAudioDeviceTransportTypeUSB)
    private let blackHole = AudioDevice(id: 4, uid: "BlackHole2ch_UID", name: "BlackHole 2ch",
                                        transportType: kAudioDeviceTransportTypeVirtual)

    /// WeChat has no microphone setting, so Speak to Meeting needs BlackHole as the system default; Earshot
    /// must still record the user, not its own translations.
    @Test func neverRecordsAVirtualDefault() {
        #expect(AudioInputDevices.choose(from: [blackHole, builtIn, airPods], preferredUID: nil, defaultID: blackHole.id) == builtIn)
        #expect(AudioInputDevices.choose(from: [blackHole, usb], preferredUID: nil, defaultID: blackHole.id) == usb)
        #expect(AudioInputDevices.choose(from: [blackHole, airPods], preferredUID: nil, defaultID: blackHole.id) == airPods)
    }

    @Test func aPickedVirtualDeviceStillWins() {
        #expect(AudioInputDevices.choose(from: [blackHole, builtIn], preferredUID: "BlackHole2ch_UID", defaultID: builtIn.id) == blackHole)
        #expect(AudioInputDevices.choose(from: [blackHole], preferredUID: nil, defaultID: blackHole.id) == blackHole)   // nothing else
    }

    @Test func prefersTheBuiltInMicOverABluetoothDefault() {
        #expect(AudioInputDevices.choose(from: [builtIn, airPods], preferredUID: nil, defaultID: airPods.id) == builtIn)
        #expect(airPods.isBluetooth && !builtIn.isBluetooth)
    }

    @Test func usesANonBluetoothDefault() {
        #expect(AudioInputDevices.choose(from: [builtIn, usb], preferredUID: nil, defaultID: usb.id) == usb)
    }

    @Test func aPickedMicrophoneWinsEvenIfBluetooth() {
        #expect(AudioInputDevices.choose(from: [builtIn, airPods], preferredUID: "AirPods", defaultID: builtIn.id) == airPods)
    }

    @Test func fallsBackWhenThePickedMicrophoneIsGone() {
        #expect(AudioInputDevices.choose(from: [builtIn, usb], preferredUID: "AirPods", defaultID: usb.id) == usb)
    }

    @Test func usesTheBluetoothMicWhenItIsTheOnlyOne() {
        #expect(AudioInputDevices.choose(from: [airPods], preferredUID: nil, defaultID: airPods.id) == airPods)
        #expect(AudioInputDevices.choose(from: [], preferredUID: nil, defaultID: nil) == nil)
    }

    @Test func listsThisMacsMicrophones() {
        let devices = AudioInputDevices.all()
        #expect(!devices.isEmpty)
        #expect(devices.allSatisfy { !$0.uid.isEmpty && !$0.name.isEmpty })
        #expect(!devices.contains { $0.name == SystemAudioCapture.deviceName })
        print("Microphones:", devices.map { "\($0.name)\($0.isBuiltIn ? " [built-in]" : "")\($0.isBluetooth ? " [bluetooth]" : "")" })
    }
}

struct EchoFilterTests {
    private let conversation = """
        Hey, what's up? Not too much. I'm here. Anything on your mind tonight? Not too much, just small talk. \
        Sure, small talk. You know, it's that time of year where everything feels like it's shifting. \
        The light is changing, and people's routines are changing too. Yeah, I guess I sleep more in the winter.
        """

    /// Real output from transcribing the conversation with room echo and noise added (as a microphone
    /// would hear the speakers): fragmented and slightly wrong, but still echo.
    @Test(arguments: ["what's", "up?", "Not too much, just small talk.", "The light has",
                      "and people's routines are changing too.", "Yeah, I guess I sleep more in the winter."])
    func recognizesANoisyFragmentedCopy(text: String) {
        #expect(EchoFilter.isEcho(text, of: conversation))
    }

    @Test(arguments: ["I really like learning Japanese with videos every evening.",
                      "Can you pause the video for a second?", "Wait, what did she say?"])
    func keepsWhatOnlyTheMicrophoneHeardEvenAgainstLongSystemText(text: String) {
        #expect(!EchoFilter.isEcho(text, of: conversation))
    }

    @Test func worksForJapanese() {
        #expect(EchoFilter.isEcho("水曜日の午後3時なら", of: "水曜日の午後3時なら空いています。"))
        #expect(EchoFilter.isEcho("水曜日の午後三時なら開いて", of: "わかりました。水曜日の午後3時なら空いています。"))
        #expect(!EchoFilter.isEcho("来週の会議の件です", of: "水曜日の午後3時なら空いています。"))
    }

    @Test func shortFragmentsMustMatchExactly() {
        #expect(EchoFilter.isEcho("Hey.", of: "Hey, what's up?"))
        #expect(!EchoFilter.isEcho("Hay.", of: "Hey, what's up?"))
        #expect(!EchoFilter.isEcho("a", of: "a b c"))
        #expect(!EchoFilter.isEcho("anything", of: ""))
    }

    @Test func approximateSubstringDistance() {
        #expect(EchoFilter.bestSubstringDistance(of: Array("light"), in: Array("thelightis")) == 0)
        #expect(EchoFilter.bestSubstringDistance(of: Array("lihgt"), in: Array("thelightis")) == 2)
        #expect(EchoFilter.bestSubstringDistance(of: Array("abc"), in: []) == 3)
        #expect(EchoFilter.normalized("Hi, THERE! 3pm") == Array("hithere3pm"))
        #expect(EchoFilter.bestSubstringMatch(of: Array("lihgt"), in: Array("thelightis")).range == 3..<8)
    }

    @Test func saysWhereTheEchoIs() {
        #expect(EchoFilter.echoRange(of: "Wednesday works", in: "Hi there. Wednesday works for me.") == 7..<21)
        #expect(EchoFilter.echoRange(of: "next week", in: "Hi there. Wednesday works for me.") == nil)
    }
}

struct SentenceStartsTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)

    /// A paragraph of three sentences: text matching the middle one is timed from it, not from the last.
    @Test func timesTheSentenceThatMatches() {
        var paragraph = TranscriptEntry(speaker: SpeakerKey(run: 1, source: .microphone, slot: 0), startedAt: start,
                                        text: "", lastUpdate: start)
        var starts = SentenceStarts()
        for (index, sentence) in ["My name is Lu.", "I work in Beijing.", "Nice to meet you."].enumerated() {
            paragraph.text += (paragraph.text.isEmpty ? "" : " ") + sentence
            starts.note(sentence, in: paragraph, at: start.addingTimeInterval(Double(index) * 2))
        }
        #expect(starts.start(of: "I work in Beijing", in: paragraph) == start.addingTimeInterval(2))
        #expect(starts.start(of: "my name is lu", in: paragraph) == start)
        #expect(starts.start(of: "Something else entirely", in: paragraph) == nil)

        starts.forget(before: start.addingTimeInterval(1))
        #expect(starts.start(of: "my name is lu", in: paragraph) == nil)
        #expect(starts.start(of: "Nice to meet you", in: paragraph) == start.addingTimeInterval(4))
    }
}

/// What Earshot said aloud lately, shared by reading aloud and Speak to Meeting.
struct RecentSpeechTests {
    @Test func countsTheWindowFromTheEndOfPlayback() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var recent = RecentSpeech()
        recent.queued("Who am I speaking with?", at: start)
        #expect(recent.isEcho("who am I speaking with", at: start.addingTimeInterval(3)))
        // Queued 20 s ago and still playing: the window measured from queueing has closed.
        #expect(!recent.isEcho("who am I speaking with", at: start.addingTimeInterval(20)))
        recent.played("Who am I speaking with?", at: start.addingTimeInterval(20))
        #expect(recent.items.count == 1)
        #expect(recent.isEcho("who am I speaking with", at: start.addingTimeInterval(34)))
        #expect(!recent.isEcho("who am I speaking with", at: start.addingTimeInterval(36)))
        #expect(!recent.isEcho("我的名字是李路。", at: start.addingTimeInterval(21)))
    }

    @Test func forgetsWhatIsOutOfTheWindowAndEverythingOnRemoveAll() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var recent = RecentSpeech()
        recent.queued("First sentence here.", at: start)
        recent.queued("Second sentence here.", at: start.addingTimeInterval(16))
        #expect(recent.items.map(\.text) == ["Second sentence here."])
        #expect(!recent.isEcho("anything at all", at: start.addingTimeInterval(16)))
        recent.removeAll()
        #expect(recent.items.isEmpty)
        #expect(!recent.isEcho("Second sentence here.", at: start.addingTimeInterval(16)))
    }
}

@MainActor
struct SourceChoiceTests {
    private func makeStore() -> TranscriptStore {
        TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: FileManager.default.temporaryDirectory
                            .appending(path: "EarshotTests-\(UUID().uuidString)")), translator: FakeTranslator(), summarizer: FakeSummarizer())
    }

    /// While recording, the only source on stays on: there would be nothing left to record.
    @Test func theLastSourceOnStaysOnWhileRecording() {
        let store = makeStore()
        store.captureSystemAudio = false
        #expect(!store.isOnlySource(.microphone))   // not recording: both may be off
        store.status = .running
        #expect(store.isOnlySource(.microphone) && !store.isOnlySource(.system))
        store.captureMicrophone = false
        #expect(store.captureMicrophone)
        store.status = .idle
        store.captureMicrophone = false
        #expect(!store.captureMicrophone)
    }

    /// A source turned off leaves no grey text or rough translation behind in the subtitles.
    @Test func turningASourceOffClearsItsLiveText() {
        let store = makeStore()
        store.previews = [.system: "Still talking", .microphone: "我还在说"]
        store.previewTranslations = [.system: "还在说"]
        store.heldTranslations[.system] = HeldTranslation(text: "刚说完", since: .now)
        store.forgetLiveText(of: .system)
        #expect(store.previews == [.microphone: "我还在说"])
        #expect(store.previewTranslations.isEmpty && store.heldTranslations.isEmpty)
    }

    @Test func numbersTheFilesOfASourceTurnedOnAgain() {
        #expect(TranscriptStore.recordingFileName(run: 2, source: .system, taken: []) == "run2-system.m4a")
        #expect(TranscriptStore.recordingFileName(run: 2, source: .system, taken: ["run2-system.m4a", "run2-microphone.m4a"])
                == "run2-system-2.m4a")
        #expect(TranscriptStore.recordingFileName(run: 2, source: .system, taken: ["run2-system.m4a", "run2-system-2.m4a"])
                == "run2-system-3.m4a")
    }
}

@MainActor
struct EchoRemovalTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    private func makeStore() -> TranscriptStore {
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.removeSpeakerEcho = true
        store.systemAudioActive = true
        store.echoHoldSeconds = 0.05
        return store
    }

    private func piece(_ text: String, speaker: Int = 0) -> SourcePipeline.Piece {
        .init(speaker: speaker, text: text, start: 0)
    }

    @Test func dropsMicrophoneTextThatSystemAudioAlsoHeardEvenIfItCommitsLater() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        store.handle(.committed([piece("you have any habits that shift when the season")]), from: .microphone)
        store.handle(.committed([piece("Do you have any habits that shift when the seasons do?")]), from: .system)
        store.handle(.committed([piece("I sleep more in the winter.", speaker: 1)]), from: .microphone)
        // Held text is released after a short delay; wait for it rather than for a fixed time.
        for _ in 0..<200 where store.session.entries.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(100))   // and make sure the echo does not arrive late

        #expect(store.session.entries.map(\.text) == ["Do you have any habits that shift when the seasons do?",
                                                      "I sleep more in the winter."])
    }

    private func waitForHeldText(_ store: TranscriptStore) async throws {
        for _ in 0..<200 where !store.heldMicrophonePieces.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    }

    /// On a call, the other side's microphone hears the user (same room, or their speaker loud) and sends the
    /// words back a few tenths of a second later: the user's own words stay, the copy from system audio goes,
    /// whichever commits first.
    @Test func keepsTheUsersWordsWhenTheOtherSideSendsThemBack() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "我叫李璐。", start: 10, language: .chinese)]), from: .microphone)
        store.handle(.committed([.init(speaker: 0, text: "我叫李璐。", start: 10.4, language: .chinese)]), from: .system)
        try await waitForHeldText(store)
        #expect(store.session.entries.map(\.speaker.source) == [.microphone])

        store.handle(.committed([.init(speaker: 0, text: "你今天过得好吗？", start: 20, language: .chinese)]), from: .microphone)
        try await waitForHeldText(store)
        store.handle(.committed([.init(speaker: 0, text: "你今天过得好吗？", start: 20.6, language: .chinese)]), from: .system)
        store.handle(.committed([.init(speaker: 0, text: "Good, thanks.", start: 23)]), from: .system)
        #expect(store.session.entries.map(\.text) == ["我叫李璐。", "你今天过得好吗？", "Good, thanks."])
    }

    /// The other side sending back the first sentence of a paragraph the user went on with: timed from that
    /// sentence, not from the paragraph's last (BACKLOG 11b), so the copy still goes.
    @Test func dropsTheOtherSideSendingBackAnEarlierSentence() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "我叫李璐。", start: 10, language: .chinese),
                                 .init(speaker: 0, text: "我在北京工作。", start: 11.5, language: .chinese)]), from: .microphone)
        try await waitForHeldText(store)
        store.handle(.committed([.init(speaker: 0, text: "我叫李璐。", start: 10.4, language: .chinese)]), from: .system)
        #expect(store.session.entries.map(\.speaker.source) == [.microphone])
    }

    /// System audio's copy split in two, starting with the microphone's: the speakers playing into the room, so
    /// the system copy is the original. Timed from its last piece, it looked like the other side sending the
    /// user's words back.
    @Test func timesASplitSystemCopyFromItsFirstPiece() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "Wednesday at three", start: 9.98),
                                 .init(speaker: 0, text: "works for me.", start: 10.9)]), from: .system)
        store.handle(.committed([.init(speaker: 0, text: "Wednesday at three works for me.", start: 10)]), from: .microphone)
        try await waitForHeldText(store)
        #expect(store.session.entries.map(\.speaker.source) == [.system])
    }

    /// With a voice profile, only the user's words count: someone else on the microphone heard back is left to
    /// the ordinary echo rule.
    @Test func withAVoiceProfileOnlyTheUsersWordsAreKeptOverTheirCopy() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        store.voiceProfile = VoiceProfile(name: "我", samples: [0.1])
        store.microphoneMeSlot = 1
        store.handle(.committed([.init(speaker: 0, text: "Wednesday works.", start: 10)]), from: .microphone)
        store.handle(.committed([.init(speaker: 0, text: "Wednesday works.", start: 10.5)]), from: .system)
        try await waitForHeldText(store)
        #expect(store.session.entries.map(\.speaker.source) == [.system])
    }

    @Test func keepsEverythingWhenTurnedOff() {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        store.removeSpeakerEcho = false
        store.handle(.committed([piece("Do you have any habits")]), from: .system)
        store.handle(.committed([piece("you have any habits")]), from: .microphone)
        #expect(store.session.entries.count == 2)
    }

    @Test func flushesHeldTextWhenRecordingStops() {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        store.echoHoldSeconds = 60
        store.handle(.committed([piece("Only the microphone heard this.")]), from: .microphone)
        #expect(store.session.entries.isEmpty)
        store.flushHeldMicrophonePieces(all: true)
        #expect(store.session.entries.map(\.text) == ["Only the microphone heard this."])
    }

    /// A source turned on mid-recording counts from its own start: its pieces move to where it joined.
    @Test func placesASourceStartedMidRecordingOnTheRecordingsTime() {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        store.removeSpeakerEcho = false
        store.sourceOffsets[.system] = 30
        store.handle(.committed([.init(speaker: 0, text: "Joined late.", start: 2)]), from: .system)
        #expect(store.session.entries.first?.startedAt == store.pipelineStart.addingTimeInterval(32))
    }

    @Test func hidesAnEchoedMicrophonePreview() {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        store.previews = [.system: "水曜日の午後3時なら空いています", .microphone: "水曜日の午後3時なら"]
        #expect(store.visiblePreviews[.microphone] == nil)
        store.previews[.microphone] = "来週の会議の件です"
        #expect(store.visiblePreviews[.microphone] == "来週の会議の件です")
    }
}

struct AudioLevelTests {
    @Test func metersLoudnessInDecibels() {
        #expect(AudioLevel.meter([]) == 0)
        #expect(AudioLevel.meter([0, 0, 0]) == 0)
        #expect(AudioLevel.meter([Float](repeating: 1, count: 160)) == 1)
        #expect(abs(AudioLevel.meter([Float](repeating: 0.01, count: 160)) - 0.2) < 0.001)    // −40 dB
        #expect(AudioLevel.meter([Float](repeating: 0.001, count: 160)) == 0)   // −60 dB is below the scale
        let quietSpeech = AudioLevel.meter((0..<1600).map { sin(Float($0) * 0.2) * 0.05 })
        #expect(quietSpeech > 0.3 && quietSpeech < 0.6)
    }
}


/// Which buffers of an IO cycle are the tap's: the last ones, after the output device's own input streams.
struct TapBufferTests {
    @Test func takesTheLastBuffersOfTheList() {
        let list = AudioBufferList.allocate(maximumBuffers: 3)
        defer { free(list.unsafeMutablePointer) }
        var data = [Float](repeating: 0, count: 3 * 8)
        data.withUnsafeMutableBufferPointer { storage in
            for index in 0..<3 {
                list[index] = AudioBuffer(mNumberChannels: 2, mDataByteSize: 32, mData: storage.baseAddress! + index * 8)
            }
            let one = SystemAudioCapture.tapBuffers(in: list.unsafePointer, count: 1)
            #expect(one.map(\.mData) == [list[2].mData])
            let two = SystemAudioCapture.tapBuffers(in: list.unsafePointer, count: 2)
            #expect(two.map(\.mData) == [list[1].mData, list[2].mData])
            #expect(SystemAudioCapture.tapBuffers(in: list.unsafePointer, count: 4).isEmpty)   // fewer than the tap needs
        }
    }
}
