import Foundation

/// Disk use: downloaded models and saved transcripts.
enum Storage {
    static let modelsDirectory = URL.applicationSupportDirectory
        .appending(path: "FluidAudio", directoryHint: .isDirectory)
        .appending(path: "Models", directoryHint: .isDirectory)

    struct Model: Identifiable, Equatable {
        let folder: URL
        let bytes: Int64
        var id: URL { folder }

        /// What the model is for, from its folder name.
        var purpose: String {
            let name = folder.lastPathComponent.lowercased()
            if name.hasPrefix("parakeet-ja") { return String(localized: "Japanese transcription (Parakeet)") }
            if name.hasPrefix("parakeet") { return String(localized: "English transcription (Parakeet)") }
            if name.hasPrefix("sensevoice") { return String(localized: "Chinese and language detection (SenseVoice)") }
            if name.hasPrefix("sortformer") { return String(localized: "Speaker separation (Sortformer)") }
            if name.hasPrefix("speaker-diarization") { return String(localized: "Voice recognition (WeSpeaker)") }
            return folder.lastPathComponent
        }
    }

    /// Where FluidAudio keeps the Kokoro natural voice (not under `modelsDirectory`).
    static let kokoroDirectory = URL.homeDirectory
        .appending(path: ".cache/fluidaudio/Models/kokoro-82m-coreml", directoryHint: .isDirectory)

    /// Whether the natural voice has been downloaded, so the picker can say when it hasn't.
    static func hasKokoro(in directory: URL = kokoroDirectory) -> Bool {
        size(of: directory) > 0
    }

    /// Downloaded models, largest first.
    static func models(in directory: URL = modelsDirectory) -> [Model] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return folders
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { Model(folder: $0, bytes: size(of: $0)) }
            .sorted { $0.bytes > $1.bytes }
    }

    /// The folder name a language's recognition model is downloaded into starts with this.
    static func modelFolderPrefix(for language: TranscriptionLanguage) -> String {
        switch language {
        case .english: "parakeet-tdt"
        case .japanese: "parakeet-ja"
        case .chinese, .korean, .cantonese: "sensevoice"
        }
    }

    /// Whether a model is already on disk (Earshot and Hibiki share it), so loading doesn't announce a download.
    static func hasModel(for language: TranscriptionLanguage, in directory: URL = modelsDirectory) -> Bool {
        let prefix = modelFolderPrefix(for: language)
        return models(in: directory).contains { $0.folder.lastPathComponent.lowercased().hasPrefix(prefix) && $0.bytes > 0 }
    }

    /// Whether Sortformer, the speaker model every recording loads, is on disk.
    static func hasSpeakerModel(in directory: URL = modelsDirectory) -> Bool {
        models(in: directory).contains { $0.folder.lastPathComponent.lowercased().hasPrefix("sortformer") && $0.bytes > 0 }
    }

    /// Total size of the files under `url`.
    static func size(of url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }

    static func delete(_ model: Model) throws {
        try FileManager.default.removeItem(at: model.folder)
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
