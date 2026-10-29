import Foundation
import Testing
@testable import Earshot

/// The catalog is the one list of models; the notices, the READMEs and the sizes in the app follow it.
struct ModelCatalogTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func file(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appending(path: path), encoding: .utf8)
    }

    @Test(arguments: ModelCatalog.all)
    func theNoticesCreditTheModel(_ model: ModelInfo) throws {
        let notices = try file("Resources/\(ThirdPartyNotices.fileName)")
        #expect(notices.contains(model.name), "\(model.id): name")
        #expect(notices.contains(model.original.absoluteString), "\(model.id): original URL")
        if let conversion = model.conversion {
            #expect(notices.contains(conversion.absoluteString), "\(model.id): conversion URL")
        }
        if model.attributionRequired {
            #expect(notices.contains(model.license), "\(model.id): license named for attribution")
        }
        for other in model.alsoCredited {
            #expect(notices.contains(other), "\(model.id): bundled \(other)")
        }
    }

    @Test(arguments: ["README.md", "README.en.md"])
    func theReadmeListsEveryModelWithItsSize(_ readme: String) throws {
        let text = try file(readme)
        for model in ModelCatalog.all {
            #expect(text.contains(model.name), "\(readme): \(model.name)")
            #expect(text.contains(model.sizeText), "\(readme): \(model.name) \(model.sizeText)")
        }
    }

    @Test func theAppShowsTheCatalogSizes() {
        #expect(TranscriptionLanguage.english.modelSize == "450 MB")
        #expect(TranscriptionLanguage.japanese.modelSize == "610 MB")
        #expect(TranscriptionLanguage.cantonese.modelSize == ModelCatalog.senseVoice.sizeText)
        #expect(SenseVoiceRecognizer.modelSize == "460 MB")
        #expect(Set(ModelCatalog.all.map(\.id)).count == ModelCatalog.all.count, "ids are unique")
    }
}
