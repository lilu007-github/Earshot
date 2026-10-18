import AppKit
import Testing
@testable import Earshot

/// A tester couldn't tell what the toolbar buttons do or how to hide the English in the floating subtitles.
@MainActor
struct DiscoverabilityTests {
    private let defaults = UserDefaults(suiteName: "EarshotTests-\(UUID().uuidString)")!

    private func windowWithToolbar() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        let toolbar = NSToolbar(identifier: "test")
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        return window
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }

    @Test func toolbarShowsLabelsUntilTheUserPicksOtherwise() {
        #expect(ToolbarDisplay.mode(defaults: defaults) == .iconAndLabel)
        ToolbarDisplay.save(.default, defaults: defaults)
        #expect(ToolbarDisplay.mode(defaults: defaults) == .iconAndLabel)
        ToolbarDisplay.save(.iconOnly, defaults: defaults)
        #expect(ToolbarDisplay.mode(defaults: defaults) == .iconOnly)
    }

    /// Every launch, not only the first: the toolbar itself forgets the mode between launches.
    @Test func everyWindowGetsTheLabelsAndTheUsersChoiceIsKept() async throws {
        let first = windowWithToolbar()
        #expect(first.contentView != nil)
        first.contentView?.addSubview(ToolbarDisplayView(defaults: defaults))
        try await settle()
        #expect(first.toolbar?.displayMode == .iconAndLabel)

        first.toolbar?.displayMode = .labelOnly
        #expect(ToolbarDisplay.mode(defaults: defaults) == .labelOnly)

        let next = windowWithToolbar()
        next.contentView?.addSubview(ToolbarDisplayView(defaults: defaults))
        try await settle()
        #expect(next.toolbar?.displayMode == .labelOnly)
    }

    @Test func subtitleHintShowsUntilTheControlsAreFound() {
        #expect(SubtitleHint.isShown(defaults: defaults))
        defaults.set(true, forKey: SubtitleHint.key)
        #expect(!SubtitleHint.isShown(defaults: defaults))
    }
}
