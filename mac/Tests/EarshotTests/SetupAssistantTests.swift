import Foundation
import Testing
@testable import Earshot

/// What the first-run setup assistant checks and downloads for the chosen language.
struct SetupAssistantTests {
    @Test func showsUntilFinished() {
        let defaults = MemoryDefaults()
        #expect(SetupAssistant.shouldShow(defaults))
        SetupAssistant.markDone(defaults)
        #expect(!SetupAssistant.shouldShow(defaults))
    }

    /// Quitting in the middle of the setup brings it back at the next launch; someone it was never offered to
    /// (an existing user) isn't bothered.
    @Test func comesBackAfterQuittingMidway() {
        let defaults = MemoryDefaults()
        #expect(!SetupAssistant.shouldResume(defaults))
        SetupAssistant.markOffered(defaults)
        #expect(SetupAssistant.shouldResume(defaults))
        SetupAssistant.markDone(defaults)
        #expect(!SetupAssistant.shouldResume(defaults))
    }

    /// One language translates into the target; Automatic needs every common language; the target itself none.
    @Test func translationPairsFollowTheLanguages() {
        #expect(SetupAssistant.translationPairs(spoken: .english, target: .chinese)
                == [.init(source: .english, target: .chinese)])
        #expect(SetupAssistant.translationPairs(spoken: .chinese, target: .chinese).isEmpty)
        #expect(SetupAssistant.translationPairs(spoken: nil, target: .chinese).map(\.source) == [.english, .japanese])
        #expect(SetupAssistant.translationPairs(spoken: nil, target: .english).map(\.source) == [.chinese, .japanese])
    }

    /// Speaker separation always; the language's recognition model; Automatic detects with SenseVoice and
    /// reads English with Parakeet.
    @Test func modelsFollowTheLanguage() {
        #expect(SetupAssistant.models(spoken: .japanese) == [.speakers, .recognition(.japanese)])
        #expect(SetupAssistant.models(spoken: .korean) == [.speakers, .recognition(.korean)])
        #expect(SetupAssistant.models(spoken: nil) == [.speakers, .recognition(.chinese), .recognition(.english)])
    }

    @Test func knowsWhichModelsAreOnDisk() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = directory.appending(path: "sortformer-v2")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: folder.appending(path: "model.bin"))
        #expect(SetupAssistant.Model.speakers.isDownloaded(in: directory))
        #expect(!SetupAssistant.Model.recognition(.english).isDownloaded(in: directory))
    }
}
