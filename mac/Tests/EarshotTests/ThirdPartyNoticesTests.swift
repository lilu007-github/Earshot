import Foundation
import Testing
@testable import Earshot

/// The notices credit every library and model the apps use, as their licenses require.
struct ThirdPartyNoticesTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func notices() throws -> String {
        try String(contentsOf: Self.root.appending(path: "Resources/\(ThirdPartyNotices.fileName)"), encoding: .utf8)
    }

    @Test(arguments: ["FluidAudio", "Parakeet TDT 0.6B v2", "Parakeet TDT-CTC 0.6B Japanese", "Sortformer",
                      "SenseVoiceSmall", "WeSpeaker", "pyannote", "Kokoro-82M", "BlackHole"])
    func creditsEachComponent(_ name: String) throws {
        #expect(try notices().contains(name))
    }

    /// Apache 2.0 needs its full text; the FunASR license needs its terms; CC BY 4.0 needs a link.
    @Test func includesTheLicenseTexts() throws {
        let text = try notices()
        #expect(text.contains("TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION"))
        #expect(text.contains("FunASR Model Open Source License Agreement"))
        #expect(text.contains("https://creativecommons.org/licenses/by/4.0/"))
    }

    /// Every model the app downloads is credited: a new model must be added to the notices.
    @Test func everyRecognitionModelIsCredited() throws {
        let text = try notices()
        for language in TranscriptionLanguage.allCases {
            switch language.parakeetModel {
            case .v2?: #expect(text.contains("parakeet-tdt-0.6b-v2"))
            case .tdtJa?: #expect(text.contains("parakeet-tdt_ctc-0.6b-ja"))
            case nil: #expect(text.contains("SenseVoiceSmall"))
            default: Issue.record("\(language) uses a Parakeet model the notices don't credit")
            }
        }
    }
}
