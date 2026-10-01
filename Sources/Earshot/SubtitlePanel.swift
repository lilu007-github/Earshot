import AppKit
import SwiftUI

/// One block in the floating subtitles: a committed paragraph, or live text still being recognized.
struct SubtitleLine: Identifiable, Equatable {
    let id: String
    let speakerName: String?
    let speakerNumber: Int
    let original: String
    let translation: String?
    let isLive: Bool

    /// The last few paragraphs plus any live preview, oldest first.
    @MainActor
    static func latest(in session: TranscriptSession, previews: [AudioSource: String], clean: Bool,
                       translate: Bool, language: TranscriptionLanguage, limit: Int = 3) -> [SubtitleLine] {
        let committed = session.entries
            .compactMap { entry -> SubtitleLine? in
                let text = entry.displayText(clean: clean)
                guard !text.isEmpty else { return nil }
                let speaker = session.speaker(for: entry.speaker)
                return SubtitleLine(id: entry.id.uuidString, speakerName: speaker.displayName, speakerNumber: speaker.number,
                                    original: text, translation: translate ? entry.translation : nil, isLive: false)
            }
            .suffix(limit)
        let live = AudioSource.allCases.compactMap { source -> SubtitleLine? in
            guard let raw = previews[source] else { return nil }
            let text = clean ? TextCleaner.clean(raw, language: language) : raw
            guard !text.isEmpty else { return nil }
            return SubtitleLine(id: "live-\(source.rawValue)", speakerName: nil, speakerNumber: 0,
                                original: text, translation: nil, isLive: true)
        }
        return Array(committed) + live
    }
}

/// A floating window that never takes focus, so the app you are watching (a browser playing a video)
/// stays active. Clicking or dragging it does not activate Earshot.
final class SubtitlePanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 640, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel, .resizable],
                   backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        minSize = NSSize(width: 320, height: 100)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class SubtitlePanelController {
    static let shared = SubtitlePanelController()
    private var panel: SubtitlePanel?

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(store: TranscriptStore) {
        if panel == nil {
            let panel = SubtitlePanel()
            panel.contentView = NSHostingView(rootView: SubtitleView(store: store))
            if !panel.setFrameUsingName("EarshotSubtitles"), let screen = NSScreen.main?.visibleFrame {
                // First run: centred near the bottom of the screen, where subtitles usually are.
                panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.minY + 80))
            }
            panel.setFrameAutosaveName("EarshotSubtitles")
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
    @AppStorage("cleanTranscript") private var clean = false
    @AppStorage("subtitleFontSize") private var fontSize = 20.0
    @AppStorage("subtitleShowsOriginal") private var showsOriginal = true
    @State private var isHovering = false

    private var lines: [SubtitleLine] {
        SubtitleLine.latest(in: store.session, previews: store.previews, clean: clean,
                            translate: store.translateToChinese, language: store.language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if lines.isEmpty {
                Text(store.isRunning ? "Listening…" : "Press Start in Earshot to see subtitles here.")
                    .foregroundStyle(.white.opacity(0.6))
                    .font(.system(size: fontSize * 0.8))
            }
            ForEach(lines) { line in
                SubtitleLineView(line: line, fontSize: fontSize, showsOriginal: showsOriginal || line.translation == nil)
            }
        }
        .padding(16)
        // Anchor at the bottom so the newest text stays visible and older text scrolls off the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .clipped()
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .topTrailing) {
            if isHovering { controls }
        }
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: lines)
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Button("Smaller text", systemImage: "textformat.size.smaller") { fontSize = max(12, fontSize - 2) }
            Button("Larger text", systemImage: "textformat.size.larger") { fontSize = min(48, fontSize + 2) }
            Button(showsOriginal ? "Hide original" : "Show original",
                   systemImage: showsOriginal ? "eye.slash" : "eye") { showsOriginal.toggle() }
                .help("When translating, show only the Chinese")
            Button("Close", systemImage: "xmark") {
                store.showSubtitles = false
                SubtitlePanelController.shared.hide()   // the main window may be closed, so do not rely on it
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .foregroundStyle(.white)
        .padding(6)
        .background(.black.opacity(0.5), in: Capsule())
        .padding(8)
    }
}

private struct SubtitleLineView: View {
    let line: SubtitleLine
    let fontSize: Double
    let showsOriginal: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsOriginal {
                Text(attributedOriginal)
                    .font(.system(size: line.translation == nil ? fontSize : fontSize * 0.75))
                    .foregroundStyle(.white.opacity(line.isLive ? 0.55 : (line.translation == nil ? 1 : 0.7)))
            }
            if let translation = line.translation {
                Text(translation)
                    .font(.system(size: fontSize, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var attributedOriginal: AttributedString {
        guard let name = line.speakerName else { return AttributedString(line.original) }
        var label = AttributedString(name + "  ")
        label.foregroundColor = Speaker(number: line.speakerNumber).color
        label.font = .system(size: fontSize * 0.6, weight: .semibold)
        return label + AttributedString(line.original)
    }
}
