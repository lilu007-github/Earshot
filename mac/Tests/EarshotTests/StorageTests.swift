import FluidAudio
import Foundation
import Testing
@testable import Earshot

struct StorageTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    private func makeModel(_ name: String, bytes: Int) throws {
        let folder = directory.appending(path: name).appending(path: "nested")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: bytes).write(to: folder.appending(path: "weights.bin"))
    }

    @Test func listsModelsLargestFirstWithTheirPurpose() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try makeModel("sortformer", bytes: 2_000)
        try makeModel("parakeet-tdt-0.6b-v2", bytes: 5_000)
        try makeModel("parakeet-ja", bytes: 3_000)
        try makeModel("sensevoice-small", bytes: 1_000)
        try Data(count: 10).write(to: directory.appending(path: "stray-file.txt"))   // not a model folder

        let models = Storage.models(in: directory)
        #expect(models.map(\.folder.lastPathComponent) == ["parakeet-tdt-0.6b-v2", "parakeet-ja", "sortformer", "sensevoice-small"])
        #expect(models.map(\.bytes) == [5_000, 3_000, 2_000, 1_000])
        #expect(models.map(\.purpose) == ["English transcription (Parakeet)", "Japanese transcription (Parakeet)",
                                          "Speaker separation (Sortformer)", "Chinese and language detection (SenseVoice)"])
    }

    @Test func deletesAModel() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try makeModel("sortformer", bytes: 100)
        let model = try #require(Storage.models(in: directory).first)
        try Storage.delete(model)
        #expect(Storage.models(in: directory).isEmpty)
    }

    @Test func missingFoldersAreEmpty() {
        #expect(Storage.models(in: directory).isEmpty)
        #expect(Storage.size(of: directory) == 0)
    }

    @Test func formatsSizes() {
        #expect(!Storage.format(0).isEmpty)   // "Zero KB"
        #expect(Storage.format(450_000_000).contains("450"))
    }
}

struct DownloadedModelTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")

    /// Hibiki finds the models Earshot downloaded, so its loading message doesn't promise a download.
    @Test func knowsWhichLanguagesModelsAreOnDisk() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["sensevoice-small", "parakeet-tdt-0.6b-v2"] {
            let folder = directory.appending(path: name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: 10).write(to: folder.appending(path: "model.bin"))
        }
        try FileManager.default.createDirectory(at: directory.appending(path: "parakeet-ja"), withIntermediateDirectories: true)   // empty: not there
        #expect(Storage.hasModel(for: .chinese, in: directory) && Storage.hasModel(for: .korean, in: directory))
        #expect(Storage.hasModel(for: .english, in: directory))
        #expect(!Storage.hasModel(for: .japanese, in: directory))
        #expect(!Storage.hasSpeakerModel(in: directory))
        let sortformer = directory.appending(path: "sortformer")
        try FileManager.default.createDirectory(at: sortformer, withIntermediateDirectories: true)
        try Data(count: 10).write(to: sortformer.appending(path: "model.bin"))
        #expect(Storage.hasSpeakerModel(in: directory))
    }
}

struct ModelProgressTests {
    @Test func describesEachPhase() {
        #expect(ModelLibrary.status(of: "Sortformer", .init(fractionCompleted: 0, phase: .listing)) == "Checking Sortformer…")
        #expect(ModelLibrary.status(of: "Sortformer", .init(fractionCompleted: 0.426, phase: .downloading(completedFiles: 1, totalFiles: 3)))
                == "Downloading Sortformer… 43%")
        #expect(ModelLibrary.status(of: "SenseVoice", .init(fractionCompleted: 1, phase: .compiling(modelName: "x")))
                == "Preparing SenseVoice…")
    }

    @Test func everyLanguageNamesItsModel() {
        #expect(TranscriptionLanguage.allCases.allSatisfy { !$0.modelName.isEmpty })
    }
}

struct ModelPurposeTests {
    @Test func namesTheVoiceRecognitionModel() {
        let model = Storage.Model(folder: URL(fileURLWithPath: "/tmp/speaker-diarization"), bytes: 1)
        #expect(model.purpose == "Voice recognition (WeSpeaker)")
    }
}
