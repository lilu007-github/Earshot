import AppKit
import CoreAudio
import SwiftUI

/// Apps that are using audio right now, from Core Audio's process objects (macOS 14.2+).
enum AudioProcesses {
    /// A process known to the audio system.
    struct Process: Equatable {
        let object: AudioObjectID
        let bundleID: String
    }

    /// Bundle identifiers of other apps currently recording from a microphone.
    static func recordingApps() -> Set<String> {
        let me = ProcessInfo.processInfo.processIdentifier
        return Set(processObjects().compactMap { process -> String? in
            guard uint32(kAudioProcessPropertyIsRunningInput, of: process) != 0,
                  pid(of: process) != me else { return nil }
            return bundleID(of: process)
        })
    }

    /// Bundle identifiers of other apps sending sound to the speakers right now.
    static func playingApps() -> Set<String> {
        let me = ProcessInfo.processInfo.processIdentifier
        return Set(processObjects().compactMap { process -> String? in
            guard uint32(kAudioProcessPropertyIsRunningOutput, of: process) != 0,
                  pid(of: process) != me else { return nil }
            return bundleID(of: process)
        })
    }

    /// The name of the running app with `bundleID` (or whose helper it is), for a message; the identifier's
    /// last part when it isn't running.
    @MainActor
    static func appName(for bundleID: String) -> String {
        let app = NSWorkspace.shared.runningApplications.first { app in
            guard let id = app.bundleIdentifier else { return false }
            return id == bundleID || bundleID.hasPrefix(id + ".")
        }
        return app?.localizedName ?? String(bundleID.split(separator: ".").last ?? Substring(bundleID))
    }

    /// Every other process the audio system knows, with its bundle identifier.
    static func all() -> [Process] {
        let me = ProcessInfo.processInfo.processIdentifier
        return processObjects().compactMap { object in
            guard pid(of: object) != me, let id = bundleID(of: object) else { return nil }
            return Process(object: object, bundleID: id)
        }
    }

    /// The processes of an app: the app itself and its helpers ("com.google.Chrome.helper"), which is
    /// where browsers actually play sound.
    static func processes(of bundleID: String, in processes: [Process]) -> [AudioObjectID] {
        processes.filter { $0.bundleID == bundleID || $0.bundleID.hasPrefix(bundleID + ".") }.map(\.object)
    }

    /// Apps that can be captured on their own, by name, for the picker: running apps the audio system knows.
    @MainActor
    static func capturableApps() -> [(bundleID: String, name: String)] {
        let known = Set(all().map(\.bundleID))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (String, String)? in
                guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                      known.contains(where: { $0 == id || $0.hasPrefix(id + ".") }) else { return nil }
                return (id, app.localizedName ?? id)
            }
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    private static func processObjects() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr
        else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &processes) == noErr
        else { return [] }
        return processes
    }

    private static func uint32(_ selector: AudioObjectPropertySelector, of object: AudioObjectID) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return value
    }

    private static func pid(of object: AudioObjectID) -> pid_t {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return value
    }

    private static func bundleID(of object: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        let id = value.takeRetainedValue() as String
        return id.isEmpty ? nil : id
    }
}

/// Notices meetings starting and ending: a known meeting app starts or stops using the microphone.
/// Pure state, fed with the apps that are recording; the store polls and acts on its suggestions.
struct MeetingDetector {
    enum Suggestion: Equatable {
        /// A meeting started in this app; offer to start transcribing.
        case start(app: String)
        /// The meeting that recording started for has ended; offer to stop.
        case stop(app: String)
    }

    /// Meeting and call apps by bundle identifier. Browsers are left out: they use the microphone for too
    /// many other things to guess.
    static let meetingApps: [String: String] = [
        "us.zoom.xos": "Zoom",
        "com.microsoft.teams2": "Microsoft Teams",
        "com.microsoft.teams": "Microsoft Teams",
        "com.apple.FaceTime": "FaceTime",
        "com.cisco.webexmeetingsapp": "Webex",
        "Cisco-Systems.Spark": "Webex",
        "com.tencent.meeting": "腾讯会议",
        "com.tencent.xinWeChat": "WeChat",
        "com.electron.lark": "Lark",
        "com.bytedance.macos.feishu": "飞书",
        "com.alibaba.DingTalkMac": "DingTalk",
        "com.tinyspeck.slackmacgap": "Slack",
        "com.hnc.Discord": "Discord",
        "com.skype.skype": "Skype",
        "ru.keepcoder.Telegram": "Telegram",
        "com.google.GoogleMeet": "Google Meet",
    ]

    private var meetingApp: String?
    /// The app whose meeting the user said "not now" to; not suggested again until that meeting ends.
    private var dismissedApp: String?
    /// Whether the current recording was started for a detected meeting.
    private(set) var recordingForMeeting = false

    /// Updates with the apps currently recording and whether Earshot is recording.
    mutating func update(recordingApps: Set<String>, isRecording: Bool) -> Suggestion? {
        let current = recordingApps.compactMap { Self.meetingApps[$0] }.sorted().first
        defer { meetingApp = current }

        if let current, current != meetingApp {
            // A meeting started (or moved to another app).
            if isRecording || dismissedApp == current { return nil }
            return .start(app: current)
        }
        if current == nil, let ended = meetingApp {
            dismissedApp = nil
            if isRecording && recordingForMeeting {
                recordingForMeeting = false
                return .stop(app: ended)
            }
            recordingForMeeting = false
        }
        return nil
    }

    mutating func dismiss() {
        dismissedApp = meetingApp
    }

    mutating func startedRecordingForMeeting() {
        recordingForMeeting = true
    }
}

/// A small floating prompt that never takes focus, offering to start or stop transcribing.
@MainActor
final class MeetingPromptController {
    static let shared = MeetingPromptController()
    private var panel: SubtitlePanel?
    private var hideTask: Task<Void, Never>?

    func show(_ suggestion: MeetingDetector.Suggestion, store: TranscriptStore) {
        hide()
        let panel = SubtitlePanel()
        panel.contentView = SubtitleHostingView(rootView: MeetingPromptView(suggestion: suggestion, store: store))
        panel.setContentSize(NSSize(width: 360, height: 92))
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - 380, y: screen.maxY - 112))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        hideTask = Task {
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { hide() }
        }
    }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct MeetingPromptView: View {
    let suggestion: MeetingDetector.Suggestion
    let store: TranscriptStore

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 6) {
                switch suggestion {
                case .start(let app):
                    Text("\(app) meeting started").font(.headline)
                    HStack {
                        Button("Start Transcribing") {
                            MeetingPromptController.shared.hide()
                            Task { await store.startForMeeting() }
                        }
                        .keyboardShortcut(.defaultAction)
                        Button("Not Now") {
                            MeetingPromptController.shared.hide()
                            store.dismissMeeting()
                        }
                    }
                case .stop(let app):
                    Text("\(app) meeting ended").font(.headline)
                    HStack {
                        Button("Stop Transcribing") {
                            MeetingPromptController.shared.hide()
                            Task { await store.stop() }
                        }
                        .keyboardShortcut(.defaultAction)
                        Button("Keep Going") { MeetingPromptController.shared.hide() }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
