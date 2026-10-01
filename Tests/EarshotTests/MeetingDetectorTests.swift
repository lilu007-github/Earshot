import Foundation
import Testing
@testable import Earshot

struct MeetingDetectorTests {
    @Test func suggestsStartingWhenAMeetingAppStartsRecording() {
        var detector = MeetingDetector()
        #expect(detector.update(recordingApps: [], isRecording: false) == nil)
        #expect(detector.update(recordingApps: ["us.zoom.xos"], isRecording: false) == .start(app: "Zoom"))
        // Only once per meeting.
        #expect(detector.update(recordingApps: ["us.zoom.xos"], isRecording: false) == nil)
    }

    @Test func ignoresAppsThatAreNotMeetings() {
        var detector = MeetingDetector()
        #expect(detector.update(recordingApps: ["com.google.Chrome", "com.apple.VoiceMemos"], isRecording: false) == nil)
    }

    @Test func staysQuietWhileAlreadyRecording() {
        var detector = MeetingDetector()
        #expect(detector.update(recordingApps: ["com.microsoft.teams2"], isRecording: true) == nil)
        // Recording was not started for this meeting, so its end is not announced either.
        #expect(detector.update(recordingApps: [], isRecording: true) == nil)
    }

    @Test func suggestsStoppingWhenTheMeetingItStartedForEnds() {
        var detector = MeetingDetector()
        #expect(detector.update(recordingApps: ["com.apple.FaceTime"], isRecording: false) == .start(app: "FaceTime"))
        detector.startedRecordingForMeeting()
        #expect(detector.update(recordingApps: ["com.apple.FaceTime"], isRecording: true) == nil)
        #expect(detector.update(recordingApps: [], isRecording: true) == .stop(app: "FaceTime"))
        #expect(detector.update(recordingApps: [], isRecording: true) == nil)
    }

    @Test func notNowLastsUntilTheMeetingEnds() {
        var detector = MeetingDetector()
        #expect(detector.update(recordingApps: ["us.zoom.xos"], isRecording: false) == .start(app: "Zoom"))
        detector.dismiss()
        #expect(detector.update(recordingApps: [], isRecording: false) == nil)
        #expect(detector.update(recordingApps: ["us.zoom.xos"], isRecording: false) == .start(app: "Zoom"))   // a new meeting
    }

    @Test func readsThisMacsAudioProcessesWithoutItself() {
        let apps = AudioProcesses.recordingApps()
        #expect(!apps.contains("com.luli.Earshot"))
    }
}

@MainActor
struct MeetingPromptStoreTests {
    @Test func promptsOnceAndCanBeTurnedOff() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        var prompts: [MeetingDetector.Suggestion] = []
        store.presentMeetingPrompt = { prompts.append($0) }
        store.detectMeetings = true

        store.checkForMeeting(recordingApps: ["us.zoom.xos"])
        store.checkForMeeting(recordingApps: ["us.zoom.xos"])
        #expect(prompts == [.start(app: "Zoom")])
        #expect(store.meetingSuggestion == .start(app: "Zoom"))

        store.detectMeetings = false
        store.checkForMeeting(recordingApps: [])
        store.checkForMeeting(recordingApps: ["com.apple.FaceTime"])
        #expect(prompts.count == 1)
    }
}
