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
