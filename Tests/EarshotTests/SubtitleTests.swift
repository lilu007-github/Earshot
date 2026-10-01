import AppKit
import Foundation
import Testing
@testable import Earshot

@MainActor
struct SubtitleLineTests {
    private let key = SpeakerKey(run: 1, source: .system, slot: 0)

    private func session(_ texts: [String]) -> TranscriptSession {
        var session = TranscriptSession()
        session.speakers[key] = Speaker(number: 1, name: "Host")
        session.entries = texts.map {
            TranscriptEntry(speaker: key, startedAt: .now, text: $0, lastUpdate: .now, spokenLanguage: .japanese)
        }
        return session
    }

    @Test func showsTheLatestParagraphsOldestFirst() {
        let lines = SubtitleLine.latest(in: session(["一。", "二。", "三。", "四。"]), previews: [:], clean: false,
                                        translate: false, language: .japanese, limit: 3)
        #expect(lines.map(\.original) == ["二。", "三。", "四。"])
        #expect(lines.allSatisfy { $0.speakerName == "Host" && !$0.isLive })
    }

    @Test func includesTranslationsOnlyWhenTranslating() {
        var session = session(["はい。"])
        session.applyTranslation("是的。", of: "はい。", to: session.entries[0].id)
        #expect(SubtitleLine.latest(in: session, previews: [:], clean: false, translate: true, language: .japanese)
            .first?.translation == "是的。")
        #expect(SubtitleLine.latest(in: session, previews: [:], clean: false, translate: false, language: .japanese)
            .first?.translation == nil)
    }

    @Test func appendsLivePreviewsAndSkipsEmptyText() {
        let lines = SubtitleLine.latest(in: session(["えーと、", "会議です。"]),
                                        previews: [.system: "えーと、水曜日", .microphone: ""],
                                        clean: true, translate: true, language: .japanese)
        #expect(lines.map(\.original) == ["会議です。", "水曜日"])
        #expect(lines.map(\.isLive) == [false, true])
    }
}

@MainActor
struct SubtitlePanelTests {
    @Test func neverTakesFocusFromTheAppBeingWatched() {
        let panel = SubtitlePanel()
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(!panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
        #expect(!panel.hidesOnDeactivate)
    }

    @Test func floatsAboveOtherWindowsAndFullScreenVideo() {
        let panel = SubtitlePanel()
        #expect(panel.level == .floating)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.isMovableByWindowBackground)
    }
}
