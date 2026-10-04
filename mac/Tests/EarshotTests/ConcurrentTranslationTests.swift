import Foundation
import Testing
@testable import Earshot

/// Several requests arriving together on a pair that has no session yet: one session is created and every
/// request is translated, one after another (LESSONS #33).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EARSHOT_INTEGRATION"] == "1"))
struct ConcurrentTranslationIntegrationTests {
    @Test(.timeLimit(.minutes(3)))
    func simultaneousFirstRequestsAllSucceed() async throws {
        let translator = AppleTranslator()
        let sentences = (1...10).map { "我们把第\($0)次会议改到星期三下午三点吧。" }
        let results = try await withThrowingTaskGroup(of: (Int, String).self) { group in
            for (index, sentence) in sentences.enumerated() {
                group.addTask { (index, try await translator.translate(sentence, from: .chinese, to: .english)) }
            }
            var results: [Int: String] = [:]
            for try await (index, text) in group { results[index] = text }
            return results
        }
        #expect(results.count == 10)
        #expect(results.values.allSatisfy { $0.localizedCaseInsensitiveContains("wednesday") }, "\(results)")
    }
}
