import AppKit
import SwiftUI

/// What the floating subtitles show, styled like a video's own captions: the latest speech in the
/// original language and the most recent Chinese translation.
struct Caption: Equatable {
    /// The latest paragraph followed by whatever is still being recognized. Long text is cut from the
    /// front when displayed, so the newest words are always visible.
    let original: String
    /// The most recent translation available. It may trail the original by a sentence while the
    /// newest text is being translated, which keeps the Chinese line from flickering.
    let translation: String?
    let speakerNumber: Int?

    @MainActor
    static func make(session: TranscriptSession, previews: [AudioSource: String], clean: Bool,
                     translate: Bool, language: TranscriptionLanguage) -> Caption? {
        let latest = session.entries.last { !$0.displayText(clean: clean).isEmpty }
        let live = AudioSource.allCases
            .compactMap { previews[$0] }
            .map { clean ? TextCleaner.clean($0, language: language) : $0 }
            .filter { !$0.isEmpty }

        let separator = language.usesWordSpacing ? " " : ""
        let original = ([latest?.displayText(clean: clean)].compactMap { $0 } + live).joined(separator: separator)
        let translation = translate ? session.entries.last(where: { $0.translation?.isEmpty == false })?.translation : nil
        guard !original.isEmpty || translation != nil else { return nil }
        return Caption(original: original, translation: translation,
                       speakerNumber: latest.map { session.speaker(for: $0.speaker).number })
    }
}

/// A floating window that never takes focus, so the app you are watching (a browser playing a video)
/// stays active. Clicking or dragging it does not activate Earshot. The window is transparent; only the
/// caption text has a background, and the window's height follows the text with its bottom edge fixed.
final class SubtitlePanel: NSPanel {
    init() {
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
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Fits the window to its content's height, growing upwards like captions do.
    func fitHeight(_ height: CGFloat) {
        let height = max(minSize.height, ceil(height))
        guard abs(frame.height - height) > 0.5 else { return }
        setFrame(NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: height), display: true)
    }
}

@MainActor
final class SubtitlePanelController {
    static let shared = SubtitlePanelController()
    private var panel: SubtitlePanel?

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(store: TranscriptStore) {
        if panel == nil {
            let panel = SubtitlePanel()
            panel.contentView = NSHostingView(rootView: SubtitleView(store: store) { [weak panel] height in
                panel?.fitHeight(height)
            })
            if !panel.setFrameUsingName("EarshotSubtitles"), let screen = NSScreen.main?.visibleFrame {
                // First run: centred near the bottom of the screen, where subtitles usually are.
                panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.minY + 60))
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
    /// Reports the height the captions need, so the window can fit them.
    let onHeightChange: (CGFloat) -> Void

    @AppStorage("cleanTranscript") private var clean = false
    @AppStorage("subtitleFontSize") private var fontSize = 24.0
    @AppStorage("subtitleShowsOriginal") private var showsOriginal = true
    @State private var isHovering = false

    private var caption: Caption? {
        Caption.make(session: store.session, previews: store.previews, clean: clean,
                     translate: store.translateToChinese, language: store.language)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            captionStack
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeightChange($0) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .overlay {
            if isHovering {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isHovering { controls }
        }
        .onHover { isHovering = $0 }
    }

    private var captionStack: some View {
        VStack(spacing: 4) {
            if let caption {
                let translated = caption.translation != nil
                if !caption.original.isEmpty && (showsOriginal || !translated) {
                    CaptionText(text: caption.original, size: translated ? fontSize * 0.68 : fontSize,
                                opacity: translated ? 0.85 : 1, accent: caption.speakerNumber)
                }
                if let translation = caption.translation {
                    CaptionText(text: translation, size: fontSize, opacity: 1, accent: nil)
                }
            } else if isHovering || !store.isRunning {
                CaptionText(text: store.isRunning ? "Listening…" : "Earshot subtitles · press Start",
                            size: fontSize * 0.6, opacity: 0.7, accent: nil)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Button("Smaller text", systemImage: "textformat.size.smaller") { fontSize = max(14, fontSize - 2) }
            Button("Larger text", systemImage: "textformat.size.larger") { fontSize = min(56, fontSize + 2) }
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
        .padding(5)
        .background(.black.opacity(0.6), in: Capsule())
        .padding(4)
    }
}

/// One caption line: centred text on a background that hugs it, at most two lines, cut from the front.
private struct CaptionText: View {
    let text: String
    let size: Double
    let opacity: Double
    /// Speaker number whose colour marks the line, if any.
    let accent: Int?

    var body: some View {
        Text(styled)
            .font(.system(size: size, weight: .medium))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .truncationMode(.head)
            .padding(.horizontal, size * 0.4)
            .padding(.vertical, size * 0.12)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: size * 0.22))
    }

    private var styled: AttributedString {
        var body = AttributedString(text)
        body.foregroundColor = .white.opacity(opacity)
        guard let accent, accent > 0 else { return body }
        // A coloured dot marks who is speaking, as part of the text so it lines up with it.
        var dot = AttributedString("● ")
        dot.foregroundColor = Speaker(number: accent).color
        dot.font = .system(size: size * 0.6)
        return dot + body
    }
}
