import FluidAudio
import Foundation

/// Meeting prompts and calendar naming.
extension TranscriptStore {

    // MARK: - Calendar

    /// Titles a new transcript after the meeting going on now and remembers who was invited.
    func nameAfterCalendarMeeting(at date: Date = .now) {
        guard nameFromCalendar, session.name == nil else { return }
        let sessionID = session.id
        Task {
            let meetings = await calendar.meetings(around: date)
            guard let meeting = CalendarMatcher.meeting(at: date, in: meetings),
                  session.id == sessionID, session.name == nil else { return }
            session.name = meeting.title
            session.attendees = meeting.attendees.isEmpty ? nil : meeting.attendees
            Log.recording.info("Named the transcript after a calendar meeting with \(meeting.attendees.count) attendees")
            scheduleSave()
        }
    }

    // MARK: - Meetings

    /// Polls which apps use the microphone every few seconds and shows a prompt when a meeting starts or ends.
    func watchForMeetings() {
        guard detectMeetings, meetingWatch == nil else { return }
        meetingWatch = Task { [weak self] in
            while !Task.isCancelled, let self {
                self.checkForMeeting(recordingApps: AudioProcesses.recordingApps())
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// One detection step; separate from polling so it can be tested.
    func checkForMeeting(recordingApps: Set<String>) {
        guard detectMeetings,
              let suggestion = meetingDetector.update(recordingApps: recordingApps, isRecording: isRunning || isBusy)
        else { return }
        meetingSuggestion = suggestion
        if let presentMeetingPrompt {
            presentMeetingPrompt(suggestion)
        } else {
            MeetingPromptController.shared.show(suggestion, store: self)
        }
    }

    func startForMeeting() async {
        meetingDetector.startedRecordingForMeeting()
        await start()
    }

    func dismissMeeting() {
        meetingDetector.dismiss()
    }
}
