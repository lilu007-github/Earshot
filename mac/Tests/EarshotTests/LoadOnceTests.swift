import Foundation
import Testing
@testable import Earshot

/// Every model is loaded once per app run, however many pipelines or windows ask for it at the same time.
struct LoadOnceTests {
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func bump() -> Int { lock.withLock { count += 1; return count } }
        var value: Int { lock.withLock { count } }
    }

    @Test func concurrentRequestsShareOneLoad() async throws {
        let cache = LoadOnce<String, Int>()
        let loads = Counter()
        let results = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    try await cache.value(for: "sortformer") {
                        let n = loads.bump()
                        try await Task.sleep(for: .milliseconds(30))   // a download in progress
                        return n * 10
                    }
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(loads.value == 1)
        #expect(results == [10, 10, 10, 10])
        #expect(try await cache.value(for: "sortformer") { 99 } == 10)   // still the first load
        #expect(try await cache.value(for: "parakeet") { 99 } == 99)     // another key loads on its own
    }

    @Test func aFailedLoadIsTriedAgain() async throws {
        let cache = LoadOnce<Int, String>()
        await #expect(throws: URLError.self) {
            try await cache.value(for: 0) { throw URLError(.notConnectedToInternet) }
        }
        #expect(try await cache.value(for: 0) { "loaded" } == "loaded")
    }
}
