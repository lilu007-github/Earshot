import Foundation
import Testing
@testable import Earshot

/// Keeps every interface language complete: every interface string in the code has a translation in each
/// language, and every translation keeps the original's placeholders.
struct LocalizationTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The translated interface languages, as their `.lproj` folders are named.
    static let languages = ["zh-Hans", "ja"]

    private func translations(_ language: String) throws -> [String: String] {
        let url = Self.root.appending(path: "Resources/\(language).lproj/Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String], "\(language) Localizable.strings does not parse")
    }

    /// Placeholders in order of appearance, ignoring positions ("%2$@" counts as "%@").
    private func placeholders(_ text: String) -> [String] {
        let regex = #/%(?:\d+\$)?(@|lld|ld|d|f|%)/#
        return text.matches(of: regex).map { String($0.output.1) }.sorted()
    }

    @Test(arguments: languages)
    func everyTranslationIsFilledInAndKeepsItsPlaceholders(_ language: String) throws {
        for (key, value) in try translations(language) {
            #expect(!value.trimmingCharacters(in: .whitespaces).isEmpty, "\(language): empty translation for \"\(key)\"")
            #expect(placeholders(key) == placeholders(value), "\(language): placeholders differ: \"\(key)\" → \"\(value)\"")
        }
    }

    /// The languages translate the same set of keys, so none lags behind the others.
    @Test func everyLanguageHasTheSameKeys() throws {
        let first = Set(try translations(Self.languages[0]).keys)
        for language in Self.languages.dropFirst() {
            let keys = Set(try translations(language).keys)
            #expect(keys == first, "\(language) differs from \(Self.languages[0]): \(keys.symmetricDifference(first).sorted())")
        }
    }

    @Test(arguments: languages)
    func everyInterfaceStringHasATranslation(_ language: String) throws {
        let translated = Set(try translations(language).keys)
        // Literal interface text: view initializers, help tags, alerts, and explicit lookups. Strings with
        // interpolation are checked by hand, since their keys depend on the interpolated types.
        let patterns = [
            #/(?:Text|Button|Label|Toggle|Menu|Picker|TextField|ContentUnavailableView)\("([^"\\]*)"/#,
            #/\.help\("([^"\\]*)"/#,
            #/\.alert\("([^"\\]*)"/#,
            #/confirmationDialog\("([^"\\]*)"/#,
            #/LocalizedStringKey\("([^"\\]*)"\)/#,
            #/String\(localized: "([^"\\]*)"\)/#,
            #/Step\(icon: "[^"]*", title: "([^"\\]*)"/#,
            #/detail: "([^"\\]*)"\)/#,
        ]
        let notInterface: Set<String> = ["我", "Earshot"]   // a name placeholder, and the app's name
        let sources = try FileManager.default.contentsOfDirectory(at: Self.root.appending(path: "Sources/Earshot"),
                                                                  includingPropertiesForKeys: nil)
        var missing: [String] = []
        for file in sources where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8)
            for pattern in patterns {
                for match in code.matches(of: pattern) {
                    let text = String(match.output.1)
                    guard text.contains(where: \.isLetter), !notInterface.contains(text) else { continue }
                    if !translated.contains(text) { missing.append("\(file.lastPathComponent): \"\(text)\"") }
                }
            }
        }
        #expect(missing.isEmpty, "missing \(language) translations:\n\(missing.sorted().joined(separator: "\n"))")
    }

    @Test func choosingAnInterfaceLanguageSetsAppleLanguages() throws {
        let defaults = MemoryDefaults()
        InterfaceLanguage.chinese.apply(to: defaults)
        #expect(defaults.array(forKey: "AppleLanguages") as? [String] == ["zh-Hans"])
        #expect(defaults.string(forKey: "interfaceLanguage") == "zh-Hans")
        InterfaceLanguage.system.apply(to: defaults)
        #expect(defaults.persistentDomain(forName: "") == nil || defaults.object(forKey: "AppleLanguages") as? [String] != ["zh-Hans"])
    }
}

struct WelcomeTests {
    @Test func showsOnlyUntilSeen() throws {
        let defaults = MemoryDefaults()
        #expect(Welcome.shouldShow(defaults))
        Welcome.markShown(defaults)
        #expect(!Welcome.shouldShow(defaults))
    }
}
