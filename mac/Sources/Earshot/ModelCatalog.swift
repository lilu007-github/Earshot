import Foundation

/// Every model the apps download, in one place: what it is for, how big, where it comes from and under which
/// license (BACKLOG, "向 AudioScript 借鉴的" 7). The sizes shown in the setup assistant and progress messages
/// come from here, and tests check that the third-party notices and both READMEs credit each entry, so a
/// model added here without its notice fails the build instead of being forgotten.
struct ModelInfo: Equatable, Identifiable {
    let id: String
    /// How the notices and READMEs name it.
    let name: String
    let purpose: String
    /// Approximate first-run download.
    let sizeMB: Int
    let original: URL
    /// The Core ML conversion actually downloaded, when there is one.
    let conversion: URL?
    let license: String
    /// Licenses that require naming the author (CC BY, FunASR); the notices must then carry the credit.
    let attributionRequired: Bool
    /// Other work inside the same download that the notices must credit too (a bundle of several models).
    var alsoCredited: [String] = []

    var sizeText: String { "\(sizeMB) MB" }
}

enum ModelCatalog {
    static let sortformer = ModelInfo(
        id: "sortformer", name: "Sortformer", purpose: "speaker separation", sizeMB: 250,
        original: URL(string: "https://huggingface.co/nvidia/diar_streaming_sortformer_4spk-v2")!,
        conversion: URL(string: "https://huggingface.co/FluidInference/diar-streaming-sortformer-coreml"),
        license: "CC BY 4.0", attributionRequired: true)
    /// The speaker-diarization bundle: WeSpeaker embeddings with pyannote's segmentation and diarization
    /// (MIT, and CC BY 4.0 for community-1) and BUT's PLDA parameters.
    static let weSpeaker = ModelInfo(
        id: "wespeaker", name: "WeSpeaker", purpose: "recognizing people by voice", sizeMB: 13,
        original: URL(string: "https://github.com/wenet-e2e/wespeaker")!,
        conversion: URL(string: "https://huggingface.co/FluidInference/speaker-diarization-coreml"),
        license: "CC BY 4.0", attributionRequired: true,
        alsoCredited: ["pyannote/speaker-diarization-3.1", "pyannote/segmentation-3.0",
                       "pyannote/speaker-diarization-community-1", "BUT-FIT"])
    static let kokoro = ModelInfo(
        id: "kokoro", name: "Kokoro", purpose: "natural voice for Speak to Meeting", sizeMB: 700,
        original: URL(string: "https://huggingface.co/hexgrad/Kokoro-82M")!,
        conversion: URL(string: "https://huggingface.co/FluidInference/kokoro-82m-coreml"),
        license: "Apache License 2.0", attributionRequired: false)
    static let parakeetEnglish = ModelInfo(
        id: "parakeet-en", name: "Parakeet", purpose: "English speech recognition", sizeMB: 450,
        original: URL(string: "https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2")!,
        conversion: URL(string: "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml"),
        license: "CC BY 4.0", attributionRequired: true)
    static let parakeetJapanese = ModelInfo(
        id: "parakeet-ja", name: "Parakeet", purpose: "Japanese speech recognition", sizeMB: 610,
        original: URL(string: "https://huggingface.co/nvidia/parakeet-tdt_ctc-0.6b-ja")!,
        conversion: URL(string: "https://huggingface.co/FluidInference/parakeet-0.6b-ja-coreml"),
        license: "CC BY 4.0", attributionRequired: true)
    static let senseVoice = ModelInfo(
        id: "sensevoice", name: "SenseVoice", purpose: "Chinese, Korean and Cantonese speech recognition and language detection",
        sizeMB: 460,
        original: URL(string: "https://huggingface.co/FunAudioLLM/SenseVoiceSmall")!,
        conversion: URL(string: "https://huggingface.co/FluidInference/sensevoice-small-coreml"),
        license: "FunASR Model Open Source License Agreement", attributionRequired: true)

    static let all = [sortformer, weSpeaker, kokoro, parakeetEnglish, parakeetJapanese, senseVoice]

    /// The final-pass recognizer for a language.
    static func recognizer(for language: TranscriptionLanguage) -> ModelInfo {
        switch language.parakeetModel {
        case .v2?: parakeetEnglish
        case .tdtJa?: parakeetJapanese
        default: senseVoice
        }
    }
}
