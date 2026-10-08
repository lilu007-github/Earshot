import Foundation
import Testing
@testable import Earshot

struct TranscriptSessionTests {
    private func session() -> TranscriptSession {
        let start = Date(timeIntervalSince1970: 1_000)
        var session = TranscriptSession()
        session.startedAt = start
        let me = SpeakerKey(run: 1, source: .microphone, slot: 0)
        let other = SpeakerKey(run: 1, source: .microphone, slot: 1)
        session.speakers = [me: Speaker(number: 1, name: "Me"), other: Speaker(number: 2)]
        session.entries = [
            TranscriptEntry(speaker: me, startedAt: start, text: "Um hello hello?", lastUpdate: start.addingTimeInterval(2)),
            TranscriptEntry(speaker: other, startedAt: start.addingTimeInterval(3), text: "Uh.", lastUpdate: start.addingTimeInterval(3)),
            TranscriptEntry(speaker: other, startedAt: start.addingTimeInterval(4), text: "Hi there.", lastUpdate: start.addingTimeInterval(65)),
        ]
        return session
    }

    @Test func plainTextUsesSpeakerNames() {
        #expect(session().plainText(clean: false) == "Me: Um hello hello?\n\nSpeaker 2: Uh.\n\nSpeaker 2: Hi there.")
    }

    @Test func cleanPlainTextDropsEmptiedEntries() {
        #expect(session().plainText(clean: true) == "Me: Hello?\n\nSpeaker 2: Hi there.")
    }

    @Test func durationRunsFromStartToLastUpdate() {
        #expect(session().duration == 65)
        #expect(TranscriptSession().duration == 0)
    }

    @Test func unknownSpeakerGetsAPlaceholder() {
        #expect(session().speaker(for: SpeakerKey(run: 9, source: .system, slot: 0)).displayName == "Speaker 0")
    }

    @Test func transcriptsSavedBeforeLanguagesLoadAsEnglish() throws {
        let json = """
        {"id":"\(UUID().uuidString)","speaker":{"run":1,"source":"microphone","slot":0},
         "startedAt":"2026-09-30T12:00:00Z","text":"Um hi.","lastUpdate":"2026-09-30T12:00:01Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entry = try decoder.decode(TranscriptEntry.self, from: Data(json.utf8))
        #expect(entry.language == .english)
        #expect(entry.displayText(clean: true) == "Hi.")
    }

    @Test func cleansEachEntryInItsOwnLanguage() {
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        let entry = TranscriptEntry(speaker: key, startedAt: .now, text: "えーと、はい。", lastUpdate: .now,
                                    spokenLanguage: .japanese)
        #expect(entry.displayText(clean: true) == "はい。")
        #expect(entry.displayText(clean: false) == "えーと、はい。")
    }

    @Test func formatsDurations() {
        #expect(formatDuration(42) == "0:42")
        #expect(formatDuration(725) == "12:05")
        #expect(formatDuration(3725) == "1:02:05")
        #expect(formatDuration(-3) == "0:00")
    }
}

@MainActor
struct SessionLibraryTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    private func session(text: String, createdAt: Date) -> TranscriptSession {
        var session = TranscriptSession()
        session.createdAt = createdAt
        let key = SpeakerKey(run: 1, source: .system, slot: 0)
        session.speakers[key] = Speaker(number: 1, name: "Host")
        session.entries = [TranscriptEntry(speaker: key, startedAt: createdAt, text: text, lastUpdate: createdAt)]
        return session
    }

    @Test func savesAndReloadsSessions() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let older = session(text: "first", createdAt: Date(timeIntervalSince1970: 100))
        let newer = session(text: "second", createdAt: Date(timeIntervalSince1970: 200))

        let library = SessionLibrary(directory: directory)
        library.save(older)
        library.save(newer)
        #expect(library.sessions.map(\.id) == [newer.id, older.id])

        let reloaded = SessionLibrary(directory: directory)
        #expect(reloaded.sessions.map(\.id) == [newer.id, older.id])
        #expect(reloaded.sessions.last?.plainText(clean: false) == "Host: first")
    }

    /// Times keep their fraction of a second across save and load (playback offsets depend on it), and files
    /// written before fractions were saved still load.
    @Test func keepsFractionsOfASecondAndReadsOldWholeSecondFiles() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = session(text: "tick", createdAt: Date(timeIntervalSince1970: 100.25))
        session.entries[0].startedAt = Date(timeIntervalSince1970: 100.75)
        let library = SessionLibrary(directory: directory)
        library.save(session)
        let reloaded = try #require(SessionLibrary(directory: directory).sessions.first)
        #expect(abs(reloaded.createdAt.timeIntervalSince1970 - 100.25) < 0.001)
        #expect(abs(reloaded.entries[0].startedAt.timeIntervalSince1970 - 100.75) < 0.001)

        // A file from before: whole seconds only.
        let old = try String(contentsOf: library.fileURL(for: session.id), encoding: .utf8)
            .replacingOccurrences(of: "1970-01-01T00:01:40.750Z", with: "1970-01-01T00:01:40Z")
        try old.write(to: library.fileURL(for: session.id), atomically: true, encoding: .utf8)
        let older = try #require(SessionLibrary(directory: directory).sessions.first)
        #expect(older.entries[0].startedAt == Date(timeIntervalSince1970: 100))
    }

    @Test func savingAgainUpdatesInPlace() {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        var saved = session(text: "draft", createdAt: .now)
        library.save(saved)
        saved.entries[0].text = "final"
        library.save(saved)

        #expect(library.sessions.count == 1)
        #expect(SessionLibrary(directory: directory).sessions.first?.entries.first?.text == "final")
    }

    @Test func skipsEmptySessions() {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        library.save(TranscriptSession())
        #expect(library.sessions.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test func deletesSessions() {
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let saved = session(text: "bye", createdAt: .now)
        library.save(saved)
        library.delete(saved.id)

        #expect(library.sessions.isEmpty)
        #expect(SessionLibrary(directory: directory).sessions.isEmpty)
    }
}

struct TalkTimeTests {
    private let a = SpeakerKey(run: 1, source: .system, slot: 0)
    private let b = SpeakerKey(run: 1, source: .system, slot: 1)

    private func entry(_ speaker: SpeakerKey, _ text: String, _ language: TranscriptionLanguage) -> TranscriptEntry {
        TranscriptEntry(speaker: speaker, startedAt: .now, text: text, lastUpdate: .now, spokenLanguage: language)
    }

    @Test func sharesFollowEstimatedSpeakingTime() throws {
        var session = TranscriptSession()
        session.speakers = [a: Speaker(number: 1), b: Speaker(number: 2)]
        // 42 English letters ≈ 3 s; 7 Japanese characters ≈ 1 s.
        session.entries = [entry(a, String(repeating: "a", count: 42), .english), entry(b, "あいうえおかき", .japanese)]
        let shares = session.talkShares()
        #expect(shares.map(\.key) == [a, b])
        #expect(abs(shares[0].share - 0.75) < 1e-9)
        #expect(abs(shares.map(\.share).reduce(0, +) - 1) < 1e-9)
    }

    @Test func noSharesWithASingleSpeaker() {
        var session = TranscriptSession()
        session.entries = [entry(a, "Hello.", .english)]
        #expect(session.talkShares().isEmpty)
        #expect(TranscriptSession().talkShares().isEmpty)
    }
}

struct SpeakerStatsTests {
    @Test func countsFillersLikeCleaningRemovesThem() {
        #expect(TextCleaner.fillerCount(in: "Um, I think, uh, we should (um) go.", language: .english) == 3)
        #expect(TextCleaner.fillerCount(in: "Umbrella is fine.", language: .english) == 0)
        #expect(TextCleaner.fillerCount(in: "えーと、あの、本を読みます。あの本です。", language: .japanese) == 2)
        #expect(TextCleaner.fillerCount(in: "嗯嗯，那个，我觉得呃可以。那个人", language: .chinese) == 3)
    }

    @Test func summarizesEachSpeaker() {
        var session = TranscriptSession()
        session.startedAt = .now
        let a = SpeakerKey(run: 1, source: .microphone, slot: 0)
        let b = SpeakerKey(run: 1, source: .system, slot: 0)
        session.speakers = [a: Speaker(number: 1, name: "Me"), b: Speaker(number: 2)]
        func entry(_ key: SpeakerKey, _ text: String, _ language: TranscriptionLanguage = .english) -> TranscriptEntry {
            TranscriptEntry(speaker: key, startedAt: .now, text: text, lastUpdate: .now, spokenLanguage: language)
        }
        session.entries = [
            entry(a, "Um, can we start?"),
            entry(a, "I have two items."),
            entry(b, "好的，嗯，请说。", .chinese),
            entry(a, "First the budget. Uh, what do you think?"),
        ]
        let stats = SpeakerStats.compute(for: session)
        let me = try! #require(stats.first { $0.key == a })
        let other = try! #require(stats.first { $0.key == b })
        #expect(me.turns == 2)
        #expect(me.words == 4 + 4 + 8)
        #expect(me.longestTurn == 8)
        #expect(me.questions == 2)
        #expect(me.fillers == 2)
        #expect(!me.countsCharacters)
        #expect(other.countsCharacters)
        #expect(other.words == 5)
        #expect(other.fillers == 1)
        #expect(abs(me.share + other.share - 1) < 0.001)
        #expect(stats.first?.key == a)
    }

    @Test func aSoloSpeakerHasTheWholeShare() {
        var session = TranscriptSession()
        let a = SpeakerKey(run: 1, source: .microphone, slot: 0)
        session.speakers = [a: Speaker(number: 1)]
        session.entries = [TranscriptEntry(speaker: a, startedAt: .now, text: "Practice makes perfect.", lastUpdate: .now)]
        #expect(SpeakerStats.compute(for: session).first?.share == 1)
        #expect(SpeakerStats.compute(for: TranscriptSession()).isEmpty)
    }
}

struct SpeakerTimelineTests {
    private func session(_ turns: [(Int, Double)]) -> TranscriptSession {
        var session = TranscriptSession()
        let start = Date(timeIntervalSince1970: 0)
        session.startedAt = start
        for slot in Set(turns.map(\.0)) {
            session.speakers[SpeakerKey(run: 1, source: .system, slot: slot)] = Speaker(number: slot + 1)
        }
        session.entries = turns.map { slot, seconds in
            TranscriptEntry(speaker: SpeakerKey(run: 1, source: .system, slot: slot), startedAt: start.addingTimeInterval(seconds),
                            text: "x", lastUpdate: start.addingTimeInterval(seconds + 2))
        }
        return session
    }

    @Test func joinsNeighboursAndScalesToTheRecording() {
        // Speaker 1 at 0 s and 10 s, speaker 2 at 20 s, speaker 1 again at 50 s (ends at 55 s).
        let segments = SpeakerTimeline.segments(for: session([(0, 0), (0, 10), (1, 20), (0, 50)]))
        #expect(segments.map(\.speakerNumber) == [1, 2, 1])
        #expect(abs(segments[0].start) < 0.001 && abs(segments[0].end - 20.0 / 55) < 0.001)
        #expect(abs(segments[1].end - 32.0 / 55) < 0.001)   // capped 10 s after its last words, not up to 50 s
        #expect(abs(segments[2].end - 1) < 0.001)
    }

    @Test func findsTheStretchUnderAClick() {
        let segments = SpeakerTimeline.segments(for: session([(0, 0), (1, 20), (0, 50)]))
        #expect(SpeakerTimeline.segment(at: 0.5, in: segments)?.speakerNumber == 2)
        #expect(SpeakerTimeline.segment(at: 0.99, in: segments)?.speakerNumber == 1)
        #expect(SpeakerTimeline.segments(for: session([(0, 0)])).isEmpty)
    }
}
