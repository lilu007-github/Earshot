import Foundation
import Testing
@testable import Earshot

/// The READMEs' network list ("联网清单" / "Network use") names every host the app itself connects to, so a new one
/// can't be added without saying so.
struct NetworkListTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static let hosts: [String] = [
        UpdateChecker.feedURL.host(),
        ClaudeClient.endpoint.host(),
        URL(string: ModelSource.huggingFaceURL)?.host(),
        URL(string: ModelSource.mirrorURL)?.host(),
    ].compactMap { $0 } + BlackHoleInstaller.sources.compactMap { $0.host() }

    @Test(arguments: ["README.md", "README.en.md"])
    func everyHostIsListed(_ readme: String) throws {
        let text = try String(contentsOf: Self.root.appending(path: readme), encoding: .utf8)
        let heading = readme == "README.md" ? "## 联网清单" : "## Network use"
        let start = try #require(text.range(of: heading), "no network list in \(readme)")
        let section = String(text[start.upperBound...]).components(separatedBy: "\n## ")[0]
        #expect(Self.hosts.count >= 5)
        for host in Self.hosts {
            #expect(section.contains("`\(host)`"), "\(host) isn't in \(readme)'s network list")
        }
    }
}
