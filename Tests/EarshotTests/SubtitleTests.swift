import AppKit
import Foundation
import Testing
@testable import Earshot

@MainActor
struct CaptionTests {
    private let key = SpeakerKey(run: 1, source: .system, slot: 0)

    private func session(_ texts: [String], language: TranscriptionLanguage = .japanese) -> TranscriptSession {
        var session = TranscriptSession()
        session.speakers[key] = Speaker(number: 2)
        session.entries = texts.map {
            TranscriptEntry(speaker: key, startedAt: .now, text: $0, lastUpdate: .now, spokenLanguage: language)
        }
        return session
    }

    private func caption(_ session: TranscriptSession, previews: [AudioSource: String] = [:], clean: Bool = false,
                         translate: Bool = false, language: TranscriptionLanguage = .japanese) -> Caption? {
        Caption.make(session: session, previews: previews, clean: clean, translate: translate, language: language)
    }

    @Test func showsTheLatestParagraphFollowedByLiveText() {
        let result = caption(session(["一。", "二。"]), previews: [.system: "三"])
        #expect(result?.original == "二。三")
        #expect(result?.speakerNumber == 2)
        #expect(result?.translation == nil)
    }

    @Test func joinsEnglishWithASpace() {
        let result = caption(session(["Hello there."], language: .english), previews: [.microphone: "how are"],
                             language: .english)
        #expect(result?.original == "Hello there. how are")
    }

    @Test func translationIsTheMostRecentOneAvailable() {
        var session = session(["はい。", "水曜日です。"])
        session.applyTranslation("是的。", of: "はい。", to: session.entries[0].id)
        // The newest paragraph is still being translated: keep showing the previous translation.
        #expect(caption(session, translate: true)?.translation == "是的。")
        session.applyTranslation("是周三。", of: "水曜日です。", to: session.entries[1].id)
        #expect(caption(session, translate: true)?.translation == "是周三。")
        #expect(caption(session, translate: false)?.translation == nil)
    }

    @Test func cleanModeAppliesToCaptions() {
        let result = caption(session(["えーと、会議です。", "えーと、"]), previews: [.system: "あのー、水曜日"], clean: true)
        #expect(result?.original == "会議です。水曜日")
    }

    @Test func nothingToShowGivesNoCaption() {
        #expect(caption(session([])) == nil)
        #expect(caption(session([]), previews: [.system: ""]) == nil)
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

    @Test func fitsItsHeightToTheCaptionsWithTheBottomEdgeFixed() {
        let panel = SubtitlePanel()
        panel.setFrame(NSRect(x: 100, y: 50, width: 700, height: 120), display: false)
        panel.fitHeight(64.3)
        #expect(panel.frame == NSRect(x: 100, y: 50, width: 700, height: 65))
        panel.fitHeight(10)   // never shorter than the minimum, so it can still be grabbed
        #expect(panel.frame.height == panel.minSize.height)
        #expect(!panel.isOpaque && panel.backgroundColor == .clear)
    }

    @Test func floatsAboveOtherWindowsAndFullScreenVideo() {
        let panel = SubtitlePanel()
        #expect(panel.level == .floating)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.isMovableByWindowBackground)
    }
}
