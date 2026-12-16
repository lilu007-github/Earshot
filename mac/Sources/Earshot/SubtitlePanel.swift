import AppKit
import SwiftUI

/// What the floating subtitles show, styled like a video's own captions: the latest speech in the
/// original language and the most recent Chinese translation.
struct Caption: Equatable {
    /// The last sentence of the latest paragraph followed by whatever is still being recognized. Long text is
    /// cut from the front when displayed, so the newest words are always visible.
    let original: String
    /// The last sentence of the most recent paragraph translation available. It may trail the original by a
    /// sentence while the newest text is being translated, which keeps the Chinese line from flickering.
    let translation: String?
    /// Rough translation of the live text, shown after `translation` until that text is committed.
    let liveTranslation: String?
    let speakerNumber: Int?
    /// The speaker's name when the user (or voice recognition) gave one; numbered speakers have none.
    var speakerName: String? = nil
    /// Earlier paragraphs, oldest first, shown dimmer above the caption.
    var history: [HistoryLine] = []

    struct HistoryLine: Equatable {
        let original: String
        let translation: String?
    }

    var hasTranslation: Bool { translation != nil || liveTranslation != nil }

    @MainActor
    static func make(session: TranscriptSession, previews: [AudioSource: String],
                     previewTranslations: [AudioSource: String] = [:], heldTranslations: [AudioSource: String] = [:], clean: Bool,
                     translate: Bool, language: TranscriptionLanguage, target: TranscriptionLanguage = .chinese,
                     historyCount: Int = 0, shownSince: Date? = nil, now: Date = .now) -> Caption? {
        let latest = session.entries.last { !$0.displayText(clean: clean).isEmpty }
        let latestIndex = latest.flatMap { entry in session.entries.lastIndex { $0.id == entry.id } } ?? session.entries.count
        let history = session.entries[..<latestIndex]
            .filter { !$0.displayText(clean: clean).isEmpty }
            .suffix(historyCount)
            .map { HistoryLine(original: $0.displayText(clean: clean), translation: translate ? $0.translation(in: target) : nil) }
        let live = AudioSource.allCases
            .compactMap { previews[$0] }
            .map { clean ? TextCleaner.clean($0, language: language) : $0 }
            .filter { !$0.isEmpty }

        let separator = language.usesWordSpacing ? " " : ""
        // Only the newest sentence of a paragraph: one speaker talking on is one paragraph, and the whole of it
        // piled up on the screen, lagging further behind the video with every sentence.
        let latestText = latest.map { recentSentences($0.displayText(clean: clean), language: $0.language) }
        let original = ([latestText].compactMap { $0 } + live).joined(separator: separator)
        // Until the newest paragraph's translation catches up, its newest sentence shows the rough translation it had
        // as live text, instead of the paragraph's previous sentence or nothing.
        let held = AudioSource.allCases.compactMap { heldTranslations[$0] }.filter { !$0.isEmpty }.joined()
        let translation = !translate ? nil : !held.isEmpty ? held
            : session.entries.reversed().lazy.compactMap { $0.translation(in: target) }.first(where: { !$0.isEmpty })
                .map { recentSentences($0, language: target) }
        // Only sources whose live text is shown (an echoed microphone preview is hidden, so is its translation).
        let liveTranslation = translate
            ? AudioSource.allCases.filter { previews[$0]?.isEmpty == false }
                .compactMap { previewTranslations[$0] }.filter { !$0.isEmpty }.joined()
            : ""
        guard !original.isEmpty || translation != nil || !liveTranslation.isEmpty else { return nil }
        // Once everyone has stopped talking, the last sentence goes after time to read it, instead of staying up
        // through a long silence as if it had just been said. Timed from when the caption last changed on screen
        // (`shownSince`), not the entry's `lastUpdate`: that is when its last piece *began*, so a long sentence
        // would have cleared moments after it appeared.
        if live.isEmpty, held.isEmpty, liveTranslation.isEmpty, let latest, let shownSince {
            let shown = translation ?? latestText ?? ""
            let readIn = lingerSeconds(for: shown, language: translation == nil ? latest.language : target)
            if now.timeIntervalSince(shownSince) > readIn { return nil }
        }
        return Caption(original: original, translation: translation,
                       liveTranslation: liveTranslation.isEmpty ? nil : liveTranslation,
                       speakerNumber: latest.map { session.speaker(for: $0.speaker).number },
                       speakerName: latest.flatMap { session.speaker(for: $0.speaker).name }, history: history)
    }
}

extension Caption {
    /// How long a caption stays after its last word with nobody speaking: a few seconds plus time to read it
    /// (about 15 letters a second in English, 6 characters in Chinese), never more than `longestLinger`.
    static let shortestLinger: TimeInterval = 3
    static let longestLinger: TimeInterval = 10

    static func lingerSeconds(for text: String, language: TranscriptionLanguage) -> TimeInterval {
        let characters = Double(text.filter { $0.isLetter || $0.isNumber }.count)
        return min(longestLinger, shortestLinger + characters / (language.usesWordSpacing ? 15 : 6))
    }

    /// The last sentence of `text`, with the one before it when the last is very short ("Yeah.", "是的。"), so a
    /// caption is never just a word.
    static func recentSentences(_ text: String, language: TranscriptionLanguage) -> String {
        let sentences = TranscriptExporter.sentences(text, language: language)
        guard let last = sentences.last else { return text }
        let short = last.filter { $0.isLetter || $0.isNumber }.count < (language.usesWordSpacing ? 12 : 5)
        guard short, sentences.count > 1 else { return last }
        return sentences[sentences.count - 2] + (language.usesWordSpacing ? " " : "") + last
    }
}

/// A floating window that never takes focus, so the app you are watching (a browser playing a video)
/// stays active. Clicking or dragging it does not activate Earshot. The window is transparent; only the
/// caption text has a background, and the window's height follows the text with its bottom edge fixed.
final class SubtitlePanel: NSPanel {
    init(visibleWhenSharing: Bool = false) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 760, height: 120),
                   styleMask: [.borderless, .nonactivatingPanel, .resizable],
                   backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        minSize = NSSize(width: 320, height: 40)
        sharingType = SubtitlePanelController.sharingType(visibleWhenSharing: visibleWhenSharing)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Fits the window to its content's height, growing upwards like captions do.
    func fitHeight(_ height: CGFloat) {
        let height = max(minSize.height, ceil(height))
        guard abs(frame.height - height) > 0.5 else { return }
        setFrame(NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: height), display: true)
    }

    // MARK: Moving and sizing
    // The window is transparent and its content is SwiftUI, so AppKit's own background dragging and edge
    // resizing do not work. The captions drive these instead.

    private var dragStart: (mouse: NSPoint, origin: NSPoint)?

    /// Moves the window with the mouse; `mouse` is in screen coordinates.
    func drag(to mouse: NSPoint) {
        if dragStart == nil { dragStart = (mouse, frame.origin) }
        guard let start = dragStart else { return }
        setFrameOrigin(NSPoint(x: start.origin.x + mouse.x - start.mouse.x, y: start.origin.y + mouse.y - start.mouse.y))
    }

    func endDrag() {
        dragStart = nil
    }

    /// Makes the window wider or narrower around its centre.
    func adjustWidth(by delta: CGFloat) {
        let maxWidth = screen?.visibleFrame.width ?? 4000
        let width = min(max(frame.width + delta, minSize.width), maxWidth)
        setFrame(NSRect(x: frame.midX - width / 2, y: frame.minY, width: width, height: frame.height), display: true)
    }
}

/// Earshot is never the active app while subtitles are in use, so every click is a "first mouse" click;
/// accept it so dragging and the buttons work on the first try.
final class SubtitleHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// What the subtitle view can ask of its window.
struct SubtitleWindowActions {
    var fitHeight: (CGFloat) -> Void = { _ in }
    var drag: (NSPoint) -> Void = { _ in }
    var endDrag: () -> Void = {}
    var adjustWidth: (CGFloat) -> Void = { _ in }
}

@MainActor
final class SubtitlePanelController {
    static let shared = SubtitlePanelController()
    private var panel: SubtitlePanel?
    private var locked = false
    private var visibleWhenSharing = false

    /// What screen sharing, recording and screenshots get of the window: nothing, unless the user asked for the
    /// subtitles to show there. Checked on macOS 26 against `screencapture` and a ScreenCaptureKit capture of the
    /// display, which is what meeting apps share.
    static func sharingType(visibleWhenSharing: Bool) -> NSWindow.SharingType {
        visibleWhenSharing ? .readOnly : .none
    }

    var isVisible: Bool { panel?.isVisible ?? false }
    /// Whether the panel ignores the mouse right now.
    var isLocked: Bool { panel?.ignoresMouseEvents ?? locked }

    /// Locked: the mouse goes through the subtitles to whatever is under them, so a video player's controls
    /// stay reachable; the hover controls, dragging and resizing are off until unlocked (menu bar, Settings).
    func setLocked(_ locked: Bool) {
        self.locked = locked
        panel?.ignoresMouseEvents = locked
    }

    /// Whether the window shows up when the screen is shared or recorded.
    var isVisibleWhenSharing: Bool { visibleWhenSharing }

    /// Off: people the screen is shared with, screen recordings and screenshots don't see the subtitles.
    func setVisibleWhenSharing(_ visible: Bool) {
        visibleWhenSharing = visible
        panel?.sharingType = Self.sharingType(visibleWhenSharing: visible)
    }

    func show(store: TranscriptStore) {
        if panel == nil {
            let panel = SubtitlePanel(visibleWhenSharing: visibleWhenSharing)
            let actions = SubtitleWindowActions(
                fitHeight: { [weak panel] in panel?.fitHeight($0) },
                drag: { [weak panel] in panel?.drag(to: $0) },
                endDrag: { [weak panel] in panel?.endDrag() },
                adjustWidth: { [weak panel] in panel?.adjustWidth(by: $0) })
            panel.contentView = SubtitleHostingView(rootView: SubtitleView(store: store, window: actions))
            if !panel.setFrameUsingName("EarshotSubtitles"), let screen = NSScreen.main?.visibleFrame {
                // First run: centred near the bottom of the screen, where subtitles usually are.
                panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.minY + 60))
            }
            panel.setFrameAutosaveName("EarshotSubtitles")
            panel.ignoresMouseEvents = locked
            self.panel = panel
        }
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

struct SubtitleView: View {
    let store: TranscriptStore
    let window: SubtitleWindowActions

    @AppStorage("cleanTranscript") private var clean = false
    @AppStorage("subtitleFontSize") private var fontSize = 24.0
    @AppStorage("subtitleShowsOriginal") private var showsOriginal = true
    @AppStorage(SubtitleStyle.historyKey) private var historyCount = 0
    @State private var isHovering = false
    @State private var showsControls = false
    @State private var hideControls: Task<Void, Never>?
    /// When what the caption says last changed, so it clears a reading time after that (`Caption.make`).
    @State private var shownSince = Date.now
    @AppStorage(SubtitleHint.key) private var controlsFound = false

    /// Everything that changes the caption's words: the newest paragraph and its translation, live text and its
    /// rough translation, and held translations.
    private var captionContent: [String] {
        let latest = store.session.entries.last
        return [latest?.id.uuidString ?? "", latest?.text ?? "", latest?.translation ?? ""]
            + AudioSource.allCases.flatMap { [store.visiblePreviews[$0] ?? "", store.previewTranslations[$0] ?? "",
                                               store.heldTranslations[$0]?.text ?? ""] }
    }

    private func caption(at now: Date) -> Caption? {
        Caption.make(session: store.session, previews: store.visiblePreviews, previewTranslations: store.previewTranslations,
                     heldTranslations: store.heldTranslations.mapValues(\.text),
                     clean: clean, translate: store.showTranslation, language: store.language, target: store.translationTarget,
                     historyCount: SubtitleStyle.history(historyCount), shownSince: shownSince, now: now)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                if showsControls { controls } else if SubtitleHint.isShown(controlsFound: controlsFound, locked: store.subtitlesLocked) { hint }
                captionStack
                    .gesture(DragGesture(minimumDistance: 2)
                        .onChanged { _ in window.drag(NSEvent.mouseLocation) }
                        .onEnded { _ in window.endDrag() })
                    .help("Drag to move")
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { window.fitHeight($0) }
            .onHover(perform: hover)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Only the drawn parts of a transparent window receive the mouse, so moving from the captions to the
    /// controls briefly leaves both; wait a moment before hiding the controls.
    private func hover(_ inside: Bool) {
        hideControls?.cancel()
        if inside {
            showsControls = true
            controlsFound = true
        } else {
            hideControls = Task {
                try? await Task.sleep(for: .seconds(1.2))
                if !Task.isCancelled { showsControls = false }
            }
        }
    }

    /// Until the pointer first rests on the subtitles, say what's there: a tester couldn't find how to hide the
    /// English. Outside the caption, so it never counts as new words for the reading time.
    private var hint: some View {
        Text("Point here to hide the original, change the size, or close")
            .font(.system(size: max(11, fontSize * 0.45)))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.black.opacity(0.6), in: Capsule())
    }

    /// Redrawn every second so a caption clears in silence, when nothing in the store changes.
    private var captionStack: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            captionLines(caption(at: context.date))
        }
        .onChange(of: captionContent) { shownSince = .now }
    }

    private func captionLines(_ caption: Caption?) -> some View {
        VStack(spacing: 4) {
            if let caption {
                let translated = caption.hasTranslation
                ForEach(Array(caption.history.enumerated()), id: \.offset) { _, line in
                    let text = translated && !showsOriginal ? (line.translation ?? line.original) : line.original
                    CaptionText(text: text, size: fontSize * 0.55, opacity: 0.55, accent: nil)
                }
                if !caption.original.isEmpty && (showsOriginal || !translated) {
                    CaptionText(text: caption.original, size: translated ? fontSize * 0.68 : fontSize,
                                opacity: translated ? 0.85 : 1, accent: caption.speakerNumber, name: caption.speakerName)
                }
                if translated {
                    CaptionText(text: caption.translation ?? "", live: caption.liveTranslation,
                                size: fontSize, opacity: 1, accent: nil)
                }
            } else {
                // Always leave something visible to grab.
                CaptionText(text: store.isRunning ? String(localized: "Listening…") : String(localized: "Earshot subtitles · press Start"),
                            size: fontSize * 0.6, opacity: 0.7, accent: nil)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Button("Narrower", systemImage: "arrow.right.and.line.vertical.and.arrow.left") { window.adjustWidth(-80) }
            Button("Wider", systemImage: "arrow.left.and.line.vertical.and.arrow.right") { window.adjustWidth(80) }
            Divider().frame(height: 14)
            Button("Smaller text", systemImage: "textformat.size.smaller") { fontSize = max(14, fontSize - 2) }
            Button("Larger text", systemImage: "textformat.size.larger") { fontSize = min(56, fontSize + 2) }
            Button(showsOriginal ? LocalizedStringKey("Hide original") : LocalizedStringKey("Show original"),
                   systemImage: showsOriginal ? "eye.slash" : "eye") { showsOriginal.toggle() }
                .help("When translating, show only the translation")
            Button("Close", systemImage: "xmark") { store.showSubtitles = false }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .foregroundStyle(.white)
        .padding(5)
        .background(.black.opacity(0.6), in: Capsule())
    }
}

/// The hint on the floating subtitles, shown until the pointer first rests on them and the controls appear.
enum SubtitleHint {
    static let key = "subtitleControlsFound"

    static func isShown(defaults: UserDefaults = .standard) -> Bool { !defaults.bool(forKey: key) }

    /// Until the pointer first rests on the subtitles, and never while they are locked: the hint says to point
    /// at them, which does nothing then, and a user who locked before ever hovering would keep it for good.
    static func isShown(controlsFound: Bool, locked: Bool) -> Bool { !controlsFound && !locked }
}

/// How the floating subtitles look, from Settings > Subtitles.
enum SubtitleStyle {
    static let opacityKey = "subtitleBackgroundOpacity"
    static let linesKey = "subtitleMaxLines"
    static let speakerDotKey = "subtitleShowsSpeakerDot"
    static let historyKey = "subtitleHistoryLines"
    static let defaultOpacity = 0.75
    static let defaultLines = 2

    static func lines(_ value: Int) -> Int { min(max(value, 1), 3) }
    static func opacity(_ value: Double) -> Double { min(max(value, 0), 1) }
    static func history(_ value: Int) -> Int { min(max(value, 0), 2) }
}

/// One caption line: centred text on a background that hugs it, a few lines at most, cut from the front.
private struct CaptionText: View {
    @AppStorage(SubtitleStyle.opacityKey) private var backgroundOpacity = SubtitleStyle.defaultOpacity
    @AppStorage(SubtitleStyle.linesKey) private var maxLines = SubtitleStyle.defaultLines
    @AppStorage(SubtitleStyle.speakerDotKey) private var showsSpeakerDot = true
    let text: String
    /// Text still being recognized, drawn dimmer after `text`.
    var live: String? = nil
    let size: Double
    let opacity: Double
    /// Speaker number whose colour marks the line, if any.
    let accent: Int?
    /// Shown after the dot when the speaker has a name.
    var name: String? = nil

    var body: some View {
        Text(styled)
            .font(.system(size: size, weight: .medium))
            .multilineTextAlignment(.center)
            .lineLimit(SubtitleStyle.lines(maxLines))
            .truncationMode(.head)
            .padding(.horizontal, size * 0.4)
            .padding(.vertical, size * 0.12)
            .background(.black.opacity(SubtitleStyle.opacity(backgroundOpacity)), in: RoundedRectangle(cornerRadius: size * 0.22))
    }

    private var styled: AttributedString {
        var body = AttributedString(text)
        body.foregroundColor = .white.opacity(opacity)
        if let live, !live.isEmpty {
            var dim = AttributedString(live)
            dim.foregroundColor = .white.opacity(opacity * 0.6)
            body += dim
        }
        guard let accent, accent > 0, showsSpeakerDot else { return body }
        // A coloured dot marks who is speaking, as part of the text so it lines up with it.
        var dot = AttributedString("● ")
        dot.foregroundColor = Speaker(number: accent).color
        dot.font = .system(size: size * 0.6)
        if let name, !name.isEmpty {
            var label = AttributedString(name + "  ")
            label.foregroundColor = Speaker(number: accent).color
            label.font = .system(size: size * 0.75, weight: .semibold)
            dot += label
        }
        return dot + body
    }
}
