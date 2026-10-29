import Foundation

/// Tells a refused "System Audio Recording" permission from ordinary quiet (BACKLOG, "向 AudioScript 借鉴的" 2).
/// macOS gives no way to ask whether that permission was granted: a refused process tap is created without an
/// error and delivers digital silence for ever, so someone who clicked Don't Allow sees level meters at zero and
/// no subtitles, with nothing saying why. Silence alone proves nothing (nothing playing, a quiet moment in a call),
/// so the conclusion needs another app to have been playing sound for `patience` while the capture stayed at
/// zero, and it is never drawn once the capture has heard anything: a refused tap never does.
struct SilentCaptureDetector: Equatable {
    /// How long "playing but silent" must last first: apps keep their output running through short gaps.
    var patience: TimeInterval = 20
    private(set) var heard = false
    private(set) var silentSince: Date?
    /// True from the moment the problem is concluded until sound arrives.
    private(set) var isBlocked = false

    init(patience: TimeInterval = 20) { self.patience = patience }

    /// While paused nothing is sampled, so the clock must not keep running underneath.
    mutating func suspend() { silentSince = nil }

    /// `playing`: another app is sending sound to the speakers; `level`: the capture's meter reading, 0 for
    /// silence. Returns true once, the moment the problem is concluded.
    mutating func observe(playing: Bool, level: Float, now: Date = .now) -> Bool {
        if level > 0 {
            heard = true
            silentSince = nil
            isBlocked = false
            return false
        }
        guard playing, !heard else {
            silentSince = nil
            return false
        }
        let since = silentSince ?? now
        silentSince = since
        guard !isBlocked, now.timeIntervalSince(since) >= patience else { return false }
        isBlocked = true
        return true
    }
}

enum SystemAudioCheck {
    /// The app whose sound Earshot should be hearing, if one is playing: any app, or only `app` and its helper
    /// processes (where browsers play) when capture is limited to one. Call apps never count: Zoom, Teams,
    /// FaceTime and the like keep their audio output running for the whole call, delivering exact zeros while
    /// nobody speaks, which looks just like a refused tap (review of 8eb7429).
    static func playingApp(_ playing: Set<String>, app: String?) -> String? {
        playing.sorted().first { candidate in
            guard !isCallApp(candidate) else { return false }
            guard let app else { return true }
            return candidate == app || candidate.hasPrefix(app + ".")
        }
    }

    static func isCallApp(_ bundleID: String) -> Bool {
        MeetingDetector.meetingApps.keys.contains { bundleID == $0 || bundleID.hasPrefix($0 + ".") }
    }

    /// What the setup assistant concludes from a short test capture.
    enum Verdict: Equatable {
        case heard, blocked, unknown
    }

    /// `firstAsk`: the capture that brings up macOS's permission question delivers nothing while the question is
    /// open, so silence then says nothing about the answer.
    static func verdict(heard: Bool, playing: Bool, firstAsk: Bool) -> Verdict {
        if heard { return .heard }
        return playing && !firstAsk ? .blocked : .unknown
    }
}

/// Set from the audio thread when a test capture delivers sound.
final class SoundFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var heard: Bool { lock.withLock { value } }

    func note(level: Float) {
        if level > 0 { lock.withLock { value = true } }
    }
}
