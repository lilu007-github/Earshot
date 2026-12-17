import AppKit
import SwiftUI

/// How long a recording has run, not counting pauses: the floating bar and the menu bar show this, and a
/// paused recording's time stands still.
struct RecordingClock: Equatable {
    var startedAt: Date
    var pausedTotal: TimeInterval = 0
    var pausedSince: Date?

    mutating func pause(at now: Date = .now) {
        if pausedSince == nil { pausedSince = now }
    }

    mutating func resume(at now: Date = .now) {
        guard let since = pausedSince else { return }
        pausedTotal += now.timeIntervalSince(since)
        pausedSince = nil
    }

    /// When the recording would have started had it never paused: a running timer counts from here.
    var countingFrom: Date { startedAt.addingTimeInterval(pausedTotal) }

    func recorded(at now: Date = .now) -> TimeInterval {
        let pausedNow = pausedSince.map { now.timeIntervalSince($0) } ?? 0
        return max(0, now.timeIntervalSince(startedAt) - pausedTotal - pausedNow)
    }
}

/// Shows or hides the floating recording bar; Earshot sets one, Hibiki and the tests leave it nil.
@MainActor
protocol RecordingBarPresenting: AnyObject {
    func show(store: TranscriptStore)
    func hide()
}

/// A small bar that floats over every window while recording, like Otter's: whether Earshot is recording,
/// for how long, and buttons to pause, stop or open Earshot without leaving the call. A non-activating panel,
/// so clicking it never takes focus from the app in use. Left out of screen sharing, recordings and screenshots: it
/// is the user's own control, and sharing the screen in the call it records shouldn't show it.
final class RecordingBarPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 220, height: 40),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        sharingType = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Its content is SwiftUI on a transparent window, so AppKit's background dragging doesn't apply (as with
    // the subtitles); the bar's drag gesture moves it.
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?

    func drag(to mouse: NSPoint) {
        if dragStart == nil { dragStart = (mouse, frame.origin) }
        guard let start = dragStart else { return }
        setFrameOrigin(NSPoint(x: start.origin.x + mouse.x - start.mouse.x, y: start.origin.y + mouse.y - start.mouse.y))
    }

    func endDrag() { dragStart = nil }
}

@MainActor
final class RecordingBarController: RecordingBarPresenting {
    static let shared = RecordingBarController()
    static let frameName = "EarshotRecordingBar"
    private var panel: RecordingBarPanel?
    /// Opens Earshot's main window; set by the window itself (SwiftUI's `openWindow`), which the panel can't reach.
    var openMainWindow: (() -> Void)?

    func show(store: TranscriptStore) {
        if panel == nil {
            let panel = RecordingBarPanel()
            let view = RecordingBarView(store: store, openEarshot: { [weak self] in
                self?.openMainWindow?()
                NSApp.activate()
            }, drag: { [weak panel] in panel?.drag(to: $0) }, endDrag: { [weak panel] in panel?.endDrag() })
            let host = SubtitleHostingView(rootView: view)
            host.sizingOptions = [.intrinsicContentSize]
            panel.contentView = host
            panel.setContentSize(host.fittingSize)
            // A saved place on a screen that's no longer connected would put the bar out of sight.
            let restored = panel.setFrameUsingName(Self.frameName)
                && NSScreen.screens.contains { $0.visibleFrame.intersects(panel.frame) }
            if !restored, let screen = NSScreen.main?.visibleFrame {
                // First time: top right, under the menu bar, out of the way of video and call windows.
                panel.setFrameOrigin(NSPoint(x: screen.maxX - panel.frame.width - 20, y: screen.maxY - panel.frame.height - 12))
            }
            panel.setFrameAutosaveName(Self.frameName)
            self.panel = panel
        }
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

struct RecordingBarView: View {
    let store: TranscriptStore
    let openEarshot: () -> Void
    var drag: (NSPoint) -> Void = { _ in }
    var endDrag: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: store.isPaused ? "pause.circle.fill" : "record.circle")
                .foregroundStyle(store.isPaused ? .orange : .red)
                .symbolEffect(.pulse, isActive: !store.isPaused)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if store.isPaused {
                    Text("Paused · \(formatDuration(store.recordingClock.recorded(at: context.date)))")
                } else {
                    Text(verbatim: formatDuration(store.recordingClock.recorded(at: context.date)))
                }
            }
            .monospacedDigit()
            .foregroundStyle(.white)
            Divider().frame(height: 16)
            Button(store.isPaused ? LocalizedStringKey("Resume") : LocalizedStringKey("Pause"),
                   systemImage: store.isPaused ? "play.fill" : "pause.fill") {
                store.togglePause()
            }
            .help(store.isPaused ? LocalizedStringKey("Resume recording") : LocalizedStringKey("Pause without ending the recording"))
            Button("Stop", systemImage: "stop.fill") { Task { await store.stop() } }
                .help("Stop recording and save the transcript")
            Button("Open Earshot", systemImage: "macwindow", action: openEarshot)
                .help("Open the Earshot window")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .foregroundStyle(.white)
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.75), in: Capsule())
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 2)
            .onChanged { _ in drag(NSEvent.mouseLocation) }
            .onEnded { _ in endDrag() })
        .fixedSize()
    }
}
