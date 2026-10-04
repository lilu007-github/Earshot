import Foundation
import Testing
@testable import Earshot

@MainActor
struct DiagnosticsTests {
    @Test func reportHasSettingsAndLogButNoTranscriptText() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(defaults: MemoryDefaults(), library: SessionLibrary(directory: directory), translator: FakeTranslator(),
                                    summarizer: FakeSummarizer())
        store.showTranslation = false
        store.removeSpeakerEcho = false
        store.handle(.committed([.init(speaker: 0, text: "PRIVATE-WORDS-1234", start: 0)]), from: .system)
        store.claudeAPIKey = "sk-ant-SECRET-5678"
        store.wordReplacements = [WordReplacement(find: "PRIVATE-FIND", replace: "PRIVATE-REPLACE")]
        let marker = "diagnostics-test-\(UUID().uuidString)"
        Log.storage.info("\(marker, privacy: .public)")

        var report = ""
        for _ in 0..<20 {
            report = Diagnostics.report(store: store)
            if report.contains(marker) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(report.contains("Settings"))
        #expect(report.contains("macOS"))
        #expect(report.contains(marker), "the log entry was not in the report")
        #expect(!report.contains("PRIVATE-WORDS-1234"))
        #expect(!report.contains("SECRET") && !report.contains("PRIVATE-FIND"))
        #expect(report.contains("Claude: key set"))
        #expect(report.contains("custom words: 1"))
    }
}
