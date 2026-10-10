import AppKit
import SwiftUI
import Testing
@testable import Earshot

/// Renders views to PNG files for a visual check without a screen: EARSHOT_SNAPSHOTS=/some/folder.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_SNAPSHOTS"] != nil))
struct SnapshotRender {
    let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["EARSHOT_SNAPSHOTS"] ?? "/tmp")

    func render<V: View>(_ view: V, size: CGSize, name: String) throws {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date.now.addingTimeInterval(0.5))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: name + ".png"))
    }

    func sampleStore() -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotSnap-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer(),
                                    voiceLibrary: VoiceLibrary(url: directory.appending(path: "Voices.json")))
        store.showTranslation = false
        store.handle(.committed([.init(speaker: 0, text: "Um, can we move the design review to Wednesday?", start: 0)]), from: .system)
        store.handle(.committed([.init(speaker: 1, text: "Sure. Wednesday afternoon works for me. What time?", start: 6)]), from: .system)
        store.handle(.committed([.init(speaker: 0, text: "Three o'clock, uh, in the big room.", start: 14)]), from: .system)
        store.rename(store.session.entries[0].speaker, to: "Kim")
        store.updateNotes("Ask about the budget")
        return store
    }

    @Test func mainWindow() async throws {
        let store = sampleStore()
        await store.summarize()
        try render(ContentView(store: store), size: CGSize(width: 1000, height: 700), name: "main")
    }

    /// Missing translation language packs come first in the status bar, with a button to System Settings.
    @Test func missingLanguagePacks() throws {
        let store = sampleStore()
        store.translationError = TranslatorError.languagePackMissing(.english, .chinese).localizedDescription
        store.translationNeedsLanguagePacks = true
        store.summaryError = "Summaries use Apple's on-device model, which is not available."
        try render(ContentView(store: store), size: CGSize(width: 1000, height: 700), name: "language-packs")
    }

    @Test func aiChat() throws {
        let store = sampleStore()
        store.session.chat = [ChatMessage(question: "Outline the timeline with dates.", answer: """
            Here's the timeline **as stated in the call**:

            | Date | What happened |
            |---|---|
            | September 15, 2025 | The escrow refund was sent by ACH; the bank returned it. |
            | January 2026 | A stop payment was requested and a new check issued. |

            - The dates conflict at (12:47), so treat them as unconfirmed.
            """)]
        try render(ChatView(store: store), size: CGSize(width: 360, height: 640), name: "ai-chat")
    }

    /// The summary starts folded to its first lines and opens with a click.
    @Test func summaryCard() throws {
        let summary = TranscriptSummary(overview: "The team moved the design review to Wednesday at three, in the big room, and agreed to bring the budget numbers.",
                                        keyPoints: ["Design review moves to Wednesday 3 pm", "Big room booked"],
                                        actionItems: ["Kim sends the invite"], vocabulary: [.init(term: "design review", meaning: "设计评审")], createdAt: .now, entryCount: 3)
        let card = { SummaryCard(summary: summary, isOutdated: false, isSummarizing: false, onRegenerate: {}).padding().frame(width: 700) }
        defer { UserDefaults.standard.removeObject(forKey: "summaryExpanded") }
        UserDefaults.standard.set(false, forKey: "summaryExpanded")
        try render(card(), size: CGSize(width: 700, height: 140), name: "summary-folded")
        UserDefaults.standard.set(true, forKey: "summaryExpanded")
        try render(card(), size: CGSize(width: 700, height: 360), name: "summary-open")
    }

    @Test func whatsNew() throws {
        try render(WhatsNewView(version: "0.6"), size: CGSize(width: 520, height: 720), name: "whats-new")
    }

    @Test func setupAssistant() throws {
        for step in SetupAssistant.Step.allCases {
            try render(SetupAssistantView(store: sampleStore(), step: step), size: CGSize(width: 600, height: 480),
                       name: "setup-\(step.rawValue)")
        }
    }

    @Test func settings() throws {
        try render(SettingsView(store: sampleStore()), size: CGSize(width: 560, height: 640), name: "settings")
    }

    /// While recording, Settings says why it can't be changed.
    @Test func settingsWhileRecording() throws {
        let store = sampleStore()
        store.status = .running
        try render(SettingsView(store: store), size: CGSize(width: 560, height: 680), name: "settings-recording")
    }

    @Test func subtitlesApp() throws {
        let store = sampleStore()
        SubtitlesApp.configure(store)
        try render(SubtitlesView(store: store), size: CGSize(width: 480, height: 300), name: "subtitles-app")
    }

    @Test func vocabulary() async throws {
        let store = sampleStore()
        await store.summarize()
        store.flush()
        try render(VocabularyView(store: store), size: CGSize(width: 720, height: 300), name: "vocabulary")
    }

    @Test func panels() async throws {
        let store = sampleStore()
        store.wordReplacements = [WordReplacement(find: "lou lee", replace: "Lu Li")]
        store.voiceLibrary.remember("Kim (snapshot)", embedding: [1, 0])
        try render(AudioSettings(store: store), size: CGSize(width: 560, height: 640), name: "audio")
        try render(VocabularySettings(store: store), size: CGSize(width: 560, height: 420), name: "words")
        try render(SpeakerStatsView(stats: SpeakerStats.compute(for: store.session)), size: CGSize(width: 560, height: 200), name: "stats")
        try render(NotesView(store: store), size: CGSize(width: 320, height: 200), name: "notes")
        store.aiBackend = .claudeCode
        try render(ClaudeSettings(store: store), size: CGSize(width: 560, height: 520), name: "claude")
        var long = TranscriptSession()
        long.startedAt = Date(timeIntervalSince1970: 0)
        for slot in 0..<3 { long.speakers[SpeakerKey(run: 1, source: .system, slot: slot)] = Speaker(number: slot + 1) }
        long.entries = (0..<40).map { index in
            let time = Date(timeIntervalSince1970: Double(index * 20))
            return TranscriptEntry(speaker: SpeakerKey(run: 1, source: .system, slot: [0, 0, 1, 2, 1][index % 5]),
                                   startedAt: time, text: "x", lastUpdate: time.addingTimeInterval(12))
        }
        store.speakingCoach = SnapshotCoach()
        await store.coach(store.session.entries[0].speaker)
        try render(CoachView(store: store), size: CGSize(width: 340, height: 620), name: "coach")
        store.libraryAnswerer = SnapshotLibraryAnswerer()
        store.flush()
        await store.askLibrary("What did we decide about the review?")
        try render(LibraryChatView(store: store), size: CGSize(width: 520, height: 420), name: "library")
        try render(SpeakerTimelineBar(segments: SpeakerTimeline.segments(for: long)) { _ in }.padding(),
                   size: CGSize(width: 600, height: 50), name: "timeline")
    }
}

private struct SnapshotCoach: SpeakingCoaching {
    func review(_ lines: [String], speaker: String, spoken: TranscriptionLanguage, feedback: TranscriptionLanguage) async throws -> String {
        #"{"overview": "表达很清楚！重点练习过去时和 th 的发音。", "corrections": [{"original": "I go to office yesterday.", "better": "I went to the office yesterday.", "explanation": "说昨天的事要用过去时 went，office 前加 the。"}], "phrases": [{"phrase": "Let's touch base on Friday.", "meaning": "周五再碰一下"}], "pronunciation": [{"heard": "sink", "meant": "think", "tip": "th 要把舌尖轻放在上下齿之间吹气，不是 s。"}]}"#
    }
}

private struct SnapshotLibraryAnswerer: LibraryAnswering {
    var budget: Int { 5_000 }
    func answer(_ question: String, context: String) async throws -> String {
        "The design review moves to Wednesday at three o'clock, in the big room (New Transcript, 0:06)."
    }
}
