import FluidAudio
import SwiftUI

/// Where models download from. Hugging Face is slow or unreachable from mainland China, where a friend
/// testing the app lives; hf-mirror.com serves the same files at the same paths.
enum ModelSource: String, CaseIterable, Identifiable {
    case automatic
    case huggingFace
    case mirror
    var id: String { rawValue }

    static let key = "modelSource"
    static let huggingFaceURL = "https://huggingface.co"
    static let mirrorURL = "https://hf-mirror.com"

    var label: LocalizedStringKey {
        switch self {
        case .automatic: "Automatic"
        case .huggingFace: "Hugging Face"
        case .mirror: "hf-mirror.com (mainland China)"
        }
    }

    /// The host to download from; Automatic picks the mirror in mainland China.
    func baseURL(region: String?) -> String {
        switch self {
        case .huggingFace: Self.huggingFaceURL
        case .mirror: Self.mirrorURL
        case .automatic: region == "CN" ? Self.mirrorURL : Self.huggingFaceURL
        }
    }

    /// The other host, tried once when a download fails.
    static func fallback(for url: String) -> String {
        url == mirrorURL ? huggingFaceURL : mirrorURL
    }

    /// The host's name for people: "hf-mirror.com" or "Hugging Face".
    static func name(of url: String) -> String {
        url == mirrorURL ? "hf-mirror.com" : "Hugging Face"
    }

    /// When a failed download moved this run to the other host, Settings says so: it used to show only the
    /// choice, which was no longer where models came from. Nil while the chosen host is in use.
    func switchedNote(region: String? = Locale.current.region?.identifier, current: String = ModelRegistry.baseURL) -> String? {
        let chosen = baseURL(region: region)
        guard current != chosen else { return nil }
        return String(localized: "Downloading from \(Self.name(of: current)) until Earshot restarts: \(Self.name(of: chosen)) didn't work.")
    }

    /// Points FluidAudio's downloads at the chosen host.
    static func apply(_ source: ModelSource, region: String? = Locale.current.region?.identifier) {
        ModelRegistry.baseURL = source.baseURL(region: region)
    }
}

/// A model that couldn't be downloaded from either host.
struct ModelDownloadError: LocalizedError {
    let underlying: String

    var errorDescription: String? {
        String(localized: "Couldn't download the models (\(underlying)). Check the internet connection, or choose another download source in Settings → Models & Storage.")
    }
}
