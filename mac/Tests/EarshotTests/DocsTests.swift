import Foundation
import Testing

/// The docs are kept in sync with the code and with each other (CLAUDE.md rule 4): every Chinese doc has an
/// English twin with the same headings, and both READMEs list every source file.
struct DocsTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let pairs = ["README", "CHANGELOG", "docs/DESIGN", "docs/LESSONS", "docs/BACKLOG", "docs/INSTALL"]

    private func read(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appending(path: path), encoding: .utf8)
    }

    /// The heading levels in order, e.g. "#", "##", "###"…, ignoring code blocks.
    private func headingLevels(_ text: String) -> [Int] {
        var inCode = false
        var levels: [Int] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("```") { inCode.toggle(); continue }
            guard !inCode, line.hasPrefix("#") else { continue }
            let level = line.prefix { $0 == "#" }.count
            if line.dropFirst(level).hasPrefix(" ") { levels.append(level) }
        }
        return levels
    }

    @Test(arguments: pairs)
    func everyChineseDocHasAnEnglishTwinWithTheSameHeadings(_ name: String) throws {
        let chinese = try read(name + ".md")
        let english = try read(name + ".en.md")
        #expect(headingLevels(chinese) == headingLevels(english),
                "\(name): \(headingLevels(chinese).count) headings in Chinese, \(headingLevels(english).count) in English")
        #expect(chinese.contains(".en.md"), "\(name).md should link to its English version")
        #expect(english.contains("[中文]"), "\(name).en.md should link back to Chinese")
    }

    @Test(arguments: ["README.md", "README.en.md"])
    func theReadmeListsEverySourceFile(_ readme: String) throws {
        let text = try read(readme)
        let sources = try FileManager.default.contentsOfDirectory(atPath: Self.root.appending(path: "Sources/Earshot").path(percentEncoded: false))
            .filter { $0.hasSuffix(".swift") }
        let missing = sources.filter { !text.contains($0) }.sorted()
        #expect(missing.isEmpty, "\(readme) doesn't list: \(missing.joined(separator: ", "))")
    }
}
