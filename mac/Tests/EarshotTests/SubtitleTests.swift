import AppKit
import SwiftUI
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

    @Test func carriesTheSpeakersNameOnceTheyHaveOne() {
        var named = session(["一。"])
        let key = named.entries[0].speaker
        #expect(caption(named)?.speakerName == nil)
        named.speakers[key]?.name = "Kim"
        #expect(caption(named)?.speakerName == "Kim")
    }

    @Test func keepsTheRequestedNumberOfEarlierSentences() {
        var withTranslations = session(["一。", "二。", "三。", "四。"])
        for index in withTranslations.entries.indices {
            withTranslations.entries[index].translation = "T\(index)"
            withTranslations.entries[index].translationSource = withTranslations.entries[index].textToTranslate
        }
        let none = Caption.make(session: withTranslations, previews: [:], clean: false, translate: true, language: .japanese)
        #expect(none?.history.isEmpty == true)
        let two = Caption.make(session: withTranslations, previews: [:], clean: false, translate: true, language: .japanese,
                               historyCount: 2)
        #expect(two?.history == [.init(original: "二。", translation: "T1"), .init(original: "三。", translation: "T2")])
        #expect(two?.original == "四。")
        #expect(SubtitleStyle.history(5) == 2)
    }

    /// One speaker talking on is one paragraph; only its newest sentence is shown, not the whole pile.
    @Test func showsOnlyTheNewestSentenceOfALongParagraph() {
        var session = session(["It's so awkward. Yes, that would freak him out. It freaked me out. Again, Nikki will throw up."],
                              language: .english)
        session.applyTranslation("太尴尬了。是的，那会让他吓坏。这让我吓坏了。再说一遍，Nikki会呕吐。", of: session.entries[0].text,
                                 to: session.entries[0].id, in: .chinese)
        let result = Caption.make(session: session, previews: [.system: "You told me to"], previewTranslations: [.system: "你让我"],
                                  clean: false, translate: true, language: .english)
        #expect(result?.original == "Again, Nikki will throw up. You told me to")
        #expect(result?.translation == "再说一遍，Nikki会呕吐。")
        #expect(result?.liveTranslation == "你让我")
    }

    @Test(arguments: [("One. Two three four five six seven.", "Two three four five six seven."),
                      ("We should go now. Yeah.", "We should go now. Yeah."),
                      ("No sentence end", "No sentence end")])
    func keepsAVeryShortLastSentenceWithTheOneBefore(_ text: String, expected: String) {
        #expect(Caption.recentSentences(text, language: .english) == expected)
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

    /// A sentence just committed keeps its rough translation until the paragraph's own translation catches up.
    @Test func aHeldTranslationStandsInForTheNewestSentence() {
        var session = session(["はい。水曜日です。"])
        session.applyTranslation("是的。", of: "はい。", to: session.entries[0].id)   // translated before it grew
        let result = Caption.make(session: session, previews: [:], heldTranslations: [.system: "是周三。"],
                                  clean: false, translate: true, language: .japanese)
        #expect(result?.original == "水曜日です。")
        #expect(result?.translation == "是周三。")
        let off = Caption.make(session: session, previews: [:], heldTranslations: [.system: "是周三。"],
                               clean: false, translate: false, language: .japanese)
        #expect(off?.translation == nil)
    }

    @Test func liveTranslationFollowsTheParagraphTranslation() {
        var session = session(["はい。"])
        session.applyTranslation("是的。", of: "はい。", to: session.entries[0].id)
        let result = Caption.make(session: session, previews: [.system: "水曜日の"], previewTranslations: [.system: "周三的"],
                                  clean: false, translate: true, language: .japanese)
        #expect(result?.translation == "是的。")
        #expect(result?.liveTranslation == "周三的")
        #expect(result?.hasTranslation == true)

        let off = Caption.make(session: session, previews: [.system: "水曜日の"], previewTranslations: [.system: "周三的"],
                               clean: false, translate: false, language: .japanese)
        #expect(off?.liveTranslation == nil)
        #expect(off?.hasTranslation == false)
    }

    @Test func cleanModeAppliesToCaptions() {
        let result = caption(session(["えーと、会議です。", "えーと、"]), previews: [.system: "あのー、水曜日"], clean: true)
        #expect(result?.original == "会議です。水曜日")
    }

    /// The last sentence stays long enough to read, then clears while nobody speaks, instead of sitting there
    /// through the silence until the next one. Timed from when it was shown: its `lastUpdate` is when it began,
    /// long before a long sentence is committed and appears.
    @Test func clearsInSilenceAfterTimeToReadIt() {
        let said = session(["水曜日です。"])
        let shown = said.entries[0].lastUpdate.addingTimeInterval(8)
        let at = { (seconds: TimeInterval) in
            Caption.make(session: said, previews: [:], clean: false, translate: false, language: .japanese,
                         shownSince: shown, now: shown.addingTimeInterval(seconds))
        }
        let linger = Caption.lingerSeconds(for: "水曜日です", language: .japanese)
        #expect(linger > Caption.shortestLinger && linger < Caption.longestLinger)
        #expect(at(linger - 0.5)?.original == "水曜日です。")
        #expect(at(linger + 0.5) == nil)
        #expect(Caption.lingerSeconds(for: String(repeating: "word ", count: 200), language: .english) == Caption.longestLinger)
        // Without a time it was shown, it never clears.
        #expect(Caption.make(session: said, previews: [:], clean: false, translate: false, language: .japanese,
                             now: shown.addingTimeInterval(600)) != nil)
    }

    /// Someone still talking, or a translation still on its way, keeps the caption up however long it has been.
    @Test func staysWhileSomeoneIsStillTalking() {
        let said = session(["水曜日です。"])
        let later = said.entries[0].lastUpdate.addingTimeInterval(60)
        let talking = Caption.make(session: said, previews: [.system: "木曜"], clean: false, translate: false,
                                   language: .japanese, shownSince: said.entries[0].lastUpdate, now: later)
        #expect(talking?.original == "水曜日です。木曜")
        let held = Caption.make(session: said, previews: [:], heldTranslations: [.system: "是周三。"], clean: false,
                                translate: true, language: .japanese, shownSince: said.entries[0].lastUpdate, now: later)
        #expect(held?.translation == "是周三。")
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

    @Test func acceptsTheFirstClick() {
        #expect(SubtitleHostingView(rootView: Text("x")).acceptsFirstMouse(for: nil))
    }

    @Test func dragsWithTheMouse() {
        let panel = SubtitlePanel()
        panel.setFrame(NSRect(x: 100, y: 50, width: 700, height: 120), display: false)
        panel.drag(to: NSPoint(x: 500, y: 100))     // first event only records where the drag began
        panel.drag(to: NSPoint(x: 530, y: 80))
        #expect(panel.frame.origin == NSPoint(x: 130, y: 30))
        panel.endDrag()
        panel.drag(to: NSPoint(x: 0, y: 0))         // a new drag starts from the new position
        panel.drag(to: NSPoint(x: 10, y: 10))
        #expect(panel.frame.origin == NSPoint(x: 140, y: 40))
    }

    @Test func adjustsWidthAroundItsCentre() {
        let panel = SubtitlePanel()
        panel.setFrame(NSRect(x: 100, y: 50, width: 700, height: 120), display: false)
        panel.adjustWidth(by: 100)
        #expect(panel.frame == NSRect(x: 50, y: 50, width: 800, height: 120))
        panel.adjustWidth(by: -10_000)
        #expect(panel.frame.width == panel.minSize.width)
        #expect(panel.frame.midX == 450)
    }

    @Test func floatsAboveOtherWindowsAndFullScreenVideo() {
        let panel = SubtitlePanel()
        #expect(panel.level == .floating)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.isMovableByWindowBackground)
    }
}

struct SubtitleStyleTests {
    @Test func clampsSettings() {
        #expect(SubtitleStyle.lines(0) == 1)
        #expect(SubtitleStyle.lines(2) == 2)
        #expect(SubtitleStyle.lines(9) == 3)
        #expect(SubtitleStyle.opacity(-1) == 0)
        #expect(SubtitleStyle.opacity(0.4) == 0.4)
        #expect(SubtitleStyle.opacity(3) == 1)
    }
}
