import AVFoundation
import Foundation
import Testing
@testable import Earshot

struct AudioFileRecorderTests {
    @Test func writesACompressedFileOfTheRightLength() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)/run1-microphone.m4a")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let recorder = try AudioFileRecorder(url: url)
        let second = (0..<16_000).map { 0.3 * sin(Float($0) * 0.05) }
        for _ in 0..<30 { recorder.write(second) }
        recorder.finish()

        let file = try AVAudioFile(forReading: url)
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        #expect(abs(seconds - 30) < 0.2, "\(seconds) s")
        // 24 kbps AAC is 3 KB/s; allow for the container's fixed overhead.
        let bytes = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
        #expect(bytes < 150_000, "\(bytes) bytes for 30 s")
    }
}

struct PlaybackLocatorTests {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)
    private let audio = URL(fileURLWithPath: "/audio")

    private func entry(run: Int, source: AudioSource, at seconds: Double) -> TranscriptEntry {
        TranscriptEntry(speaker: SpeakerKey(run: run, source: source, slot: 0), startedAt: start.addingTimeInterval(seconds),
                        text: "x", lastUpdate: start.addingTimeInterval(seconds))
    }

    @Test func findsTheRecordingOfTheEntrysRunAndSource() throws {
        var session = TranscriptSession()
        session.startedAt = start
        session.recordings = [
            Recording(run: 1, source: .microphone, fileName: "run1-microphone.m4a", startedAt: start),
            Recording(run: 1, source: .system, fileName: "run1-system.m4a", startedAt: start),
            Recording(run: 2, source: .system, fileName: "run2-system.m4a", startedAt: start.addingTimeInterval(100)),
        ]
        let late = try #require(PlaybackLocator.location(of: entry(run: 2, source: .system, at: 130), in: session, audioDirectory: audio))
        #expect(late.url.lastPathComponent == "run2-system.m4a")
        #expect(late.offset == 30)
        let mic = try #require(PlaybackLocator.location(of: entry(run: 1, source: .microphone, at: 12), in: session, audioDirectory: audio))
        #expect(mic.url == audio.appending(path: "run1-microphone.m4a"))
        #expect(mic.offset == 12)
    }

    /// System audio turned off and on again mid-run: one file per stretch, each paragraph in the one it was said in.
    @Test func findsTheStretchOfASourceTurnedOffAndOnAgain() throws {
        var session = TranscriptSession()
        session.startedAt = start
        session.recordings = [
            Recording(run: 1, source: .system, fileName: "run1-system.m4a", startedAt: start),
            Recording(run: 1, source: .system, fileName: "run1-system-2.m4a", startedAt: start.addingTimeInterval(300)),
        ]
        let early = try #require(PlaybackLocator.location(of: entry(run: 1, source: .system, at: 40), in: session, audioDirectory: audio))
        #expect(early.url.lastPathComponent == "run1-system.m4a" && early.offset == 40)
        let late = try #require(PlaybackLocator.location(of: entry(run: 1, source: .system, at: 310), in: session, audioDirectory: audio))
        #expect(late.url.lastPathComponent == "run1-system-2.m4a" && late.offset == 10)
    }

    @Test func usesTheImportedFile() throws {
        var session = TranscriptSession()
        session.startedAt = start
        session.sourceFile = URL(fileURLWithPath: "/videos/talk.mp4")
        let location = try #require(PlaybackLocator.location(of: entry(run: 1, source: .system, at: 42), in: session, audioDirectory: audio))
        #expect(location.url.lastPathComponent == "talk.mp4")
        #expect(location.offset == 42)
    }

    @Test func noAudioMeansNoLocation() {
        var session = TranscriptSession()
        session.startedAt = start
        #expect(PlaybackLocator.location(of: entry(run: 1, source: .system, at: 1), in: session, audioDirectory: audio) == nil)
    }

    @Test func findsTheParagraphBeingHeard() {
        var session = TranscriptSession()
        session.startedAt = start
        session.recordings = [Recording(run: 1, source: .system, fileName: "run1-system.m4a", startedAt: start),
                              Recording(run: 1, source: .microphone, fileName: "run1-microphone.m4a", startedAt: start)]
        session.entries = [entry(run: 1, source: .system, at: 0), entry(run: 1, source: .microphone, at: 5),
                           entry(run: 1, source: .system, at: 10)]
        let file = audio.appending(path: "run1-system.m4a")
        #expect(PlaybackLocator.entry(at: start.addingTimeInterval(7), in: session, playing: file, audioDirectory: audio)
                == session.entries[0].id)   // the microphone paragraph is in another file
        #expect(PlaybackLocator.entry(at: start.addingTimeInterval(12), in: session, playing: file, audioDirectory: audio)
                == session.entries[2].id)
    }

    @Test func transcriptsWithoutRecordingsStillLoad() throws {
        let json = #"{"id":"\#(UUID().uuidString)","createdAt":"2026-09-30T12:00:00Z","entries":[],"speakers":[],"runs":0}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let session = try decoder.decode(TranscriptSession.self, from: Data(json.utf8))
        #expect(session.recordings == nil)
        #expect(session.name == nil)
    }
}

@MainActor
struct PlaybackControllerTests {
    @Test func seeksAndSkipsWithoutPlaying() {
        let playback = PlaybackController()
        playback.seek(to: 12)
        #expect(playback.position == 12)
        playback.skip(by: -20)
        #expect(playback.position == 0)
        playback.stop()
        #expect(playback.location == nil && !playback.isPlaying)
    }
}

@MainActor
struct DeletingAudioTests {
    @Test func deletingATranscriptDeletesItsAudio() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        var session = TranscriptSession()
        session.entries = [TranscriptEntry(speaker: SpeakerKey(run: 1, source: .system, slot: 0), startedAt: .now, text: "x", lastUpdate: .now)]
        library.save(session)
        let audioFolder = library.audioDirectory(for: session.id)
        try FileManager.default.createDirectory(at: audioFolder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: audioFolder.appending(path: "run1-system.m4a"))

        library.delete(session.id)
        #expect(!FileManager.default.fileExists(atPath: audioFolder.path))
    }
}

@MainActor
struct OldRecordingTests {
    @Test func deletesOnlyOldAudioAndKeepsTranscripts() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = SessionLibrary(directory: directory)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func make(daysAgo: Double) throws -> TranscriptSession {
            var session = TranscriptSession()
            let start = now.addingTimeInterval(-daysAgo * 86_400)
            session.recordings = [Recording(run: 1, source: .system, fileName: "run1-system.m4a", startedAt: start)]
            session.entries = [TranscriptEntry(speaker: SpeakerKey(run: 1, source: .system, slot: 0), startedAt: start,
                                               text: "x", lastUpdate: start)]
            library.save(session)
            let folder = library.audioDirectory(for: session.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appending(path: "run1-system.m4a"))
            return session
        }
        let old = try make(daysAgo: 40)
        let recent = try make(daysAgo: 5)
        let openOld = try make(daysAgo: 100)

        let deleted = library.deleteRecordings(recordedBefore: now.addingTimeInterval(-30 * 86_400), except: openOld.id)
        #expect(deleted == 1)
        #expect(!FileManager.default.fileExists(atPath: library.audioDirectory(for: old.id).path))
        #expect(FileManager.default.fileExists(atPath: library.audioDirectory(for: recent.id).path))
        #expect(FileManager.default.fileExists(atPath: library.audioDirectory(for: openOld.id).path))   // the open one is spared
        let reloaded = SessionLibrary(directory: directory)
        #expect(reloaded.sessions.count == 3)
        #expect(reloaded.sessions.first { $0.id == old.id }?.recordings == nil)
        #expect(reloaded.sessions.first { $0.id == old.id }?.entries.count == 1)
    }
}
