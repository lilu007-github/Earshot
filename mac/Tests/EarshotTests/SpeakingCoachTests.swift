import Foundation
import Testing
@testable import Earshot

/// The coach is a preview feature (BACKLOG 13): the right panel offers its tab only with the flag on.
@MainActor
struct CoachVisibilityTests {
    @Test func theTabIsOfferedOnlyAsAPreview() {
        #expect(ContentView.InspectorPanel.offered(preview: false) == [.notes, .ask])
        #expect(ContentView.InspectorPanel.offered(preview: true) == [.notes, .ask, .coach])
    }

    /// Settings must not describe what a tester can't find: the AI note used to list the coach.
    @Test func settingsDoNotMentionHiddenFeatures() throws {
        let settings = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources/Earshot/SettingsView.swift")
        let code = try String(contentsOf: settings, encoding: .utf8).lowercased()
        #expect(!code.contains("speaking coach") && !code.contains("polish what i say"))
    }
}

struct SpeakingFeedbackParsingTests {
    @Test func readsTheAnswerAndDropsBrokenItems() throws {
        let reply = """
        ```json
        {"overview": "说得很流利。", "corrections": [{"original": "I go to office yesterday.", "better": "I went to the office yesterday.", "explanation": "过去时"},
         {"original": "same", "better": "same"}, {"better": "no original"}],
         "phrases": [{"phrase": "touch base", "meaning": "简单联系一下"}],
         "pronunciation": [{"heard": "sink", "meant": "think", "tip": "舌尖放在上下齿之间"}]}
        ```
        """
        let feedback = try #require(SpeakingFeedback.parse(reply, speakerName: "Me", paragraphCount: 3))
        #expect(feedback.overview == "说得很流利。")
        #expect(feedback.corrections.map(\.better) == ["I went to the office yesterday."])
        #expect(feedback.phrases.first?.phrase == "touch base")
        #expect(feedback.pronunciation.first?.meant == "think")
        #expect(SpeakingFeedback.parse("no json here", speakerName: "Me", paragraphCount: 1) == nil)
        #expect(SpeakingFeedback.parse(#"{"overview": "", "corrections": []}"#, speakerName: "Me", paragraphCount: 1) == nil)
    }

    /// The on-device model reads the end of what was said, as one unbroken stretch.
    @Test func theOnDeviceCoachReadsTheLastLinesWithoutGaps() {
        let lines = ["one", "a long line that does not fit", "two", "three"]
        #expect(OnDeviceSpeakingCoach.recent(lines, budget: 12) == ["two", "three"])
        #expect(OnDeviceSpeakingCoach.recent(lines, budget: 100) == lines)
        #expect(OnDeviceSpeakingCoach.recent(lines, budget: 2).isEmpty)
    }

    @Test func thePromptNamesBothLanguages() {
        let system = SpeakingCoachPrompt.system(spoken: .english, feedback: .chinese)
        #expect(system.contains("English speaking coach") && system.contains("Simplified Chinese"))
    }
}

private struct FakeCoach: SpeakingCoaching {
    func review(_ lines: [String], speaker: String, spoken: TranscriptionLanguage,
                feedback: TranscriptionLanguage) async throws -> String {
        #"{"overview": "\#(speaker) said \#(lines.count) lines in \#(spoken.rawValue).", "corrections": [], "phrases": [], "pronunciation": []}"#
    }
}

@MainActor
struct SpeakingCoachStoreTests {
    private func makeStore() -> TranscriptStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory),
                                    translator: FakeTranslator(), summarizer: FakeSummarizer())
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.speakingCoach = FakeCoach()
        return store
    }

    @Test func coachesTheMicrophoneSpeakerByDefaultAndSavesTheFeedback() async {
        let store = makeStore()
        store.handle(.committed([.init(speaker: 0, text: "A long answer from the other side of the call.", start: 0)]), from: .system)
        store.handle(.committed([.init(speaker: 0, text: "I go to office yesterday.", start: 5)]), from: .microphone)
        store.handle(.committed([.init(speaker: 0, text: "We discuss about project.", start: 30)]), from: .microphone)
        let me = try? #require(store.defaultCoachedSpeaker)
        #expect(me?.source == .microphone)
        guard let me else { return }
        await store.coach(me)
        #expect(store.session.coaching?.overview == "Speaker 2 said 2 lines in english.")
        #expect(store.session.coaching?.spokenLanguage == .english)
        #expect(store.coachingError == nil)
    }
}

/// The real Claude Code tool, signed in with the user's subscription.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct SpeakingCoachIntegrationTests {
    @Test(.timeLimit(.minutes(3)))
    func claudeCodeFindsMistakes() async throws {
        guard let tool = CommandLineCompleter.find("claude") else { return }
        let coach = AISpeakingCoach(client: CommandLineCompleter(tool: .claudeCode(model: "haiku"), executable: tool))
        let reply = try await coach.review(["I go to office yesterday and we discuss about the project.",
                                            "I sink we can finish it until Friday."],
                                           speaker: "Me", spoken: .english, feedback: .chinese)
        let feedback = try #require(SpeakingFeedback.parse(reply, speakerName: "Me", paragraphCount: 2), "\(reply)")
        #expect(!feedback.corrections.isEmpty, "\(reply)")
        print("Coach:", feedback.overview, feedback.corrections.map(\.better), feedback.pronunciation.map { "\($0.heard)→\($0.meant)" })
    }
}
