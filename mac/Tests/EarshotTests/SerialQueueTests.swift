import Foundation
import Testing
@testable import Earshot

/// Parakeet transcriptions share one `AsrManager` per language and must never overlap (LESSONS #34).
struct SerialQueueTests {
    final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var running = 0
        private(set) var maxRunning = 0
        private(set) var order: [Int] = []

        func begin(_ index: Int) { lock.withLock { running += 1; maxRunning = max(maxRunning, running); order.append(index) } }
        func end() { lock.withLock { running -= 1 } }
        var snapshot: (max: Int, order: [Int]) { lock.withLock { (maxRunning, order) } }
    }

    @Test func jobsRunOneAtATimeInOrder() async {
        let queue = SerialQueue()
        let probe = Probe()
        await withTaskGroup(of: Int.self) { group in
            for index in 0..<8 {
                group.addTask {
                    await queue.run {
                        probe.begin(index)
                        try? await Task.sleep(for: .milliseconds(20))   // awaits mid-job, like Parakeet
                        probe.end()
                        return index
                    }
                }
                try? await Task.sleep(for: .milliseconds(2))   // submit in a known order
            }
            for await _ in group {}
        }
        #expect(probe.snapshot.max == 1)
        #expect(probe.snapshot.order == Array(0..<8))
    }

    @Test func returnsEachJobsResult() async {
        let queue = SerialQueue()
        let results = await (queue.run { 1 }, queue.run { "two" })
        #expect(results.0 == 1 && results.1 == "two")
    }
}
