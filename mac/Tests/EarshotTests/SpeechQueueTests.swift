import Foundation
import Testing
@testable import Earshot

/// Speak to Meeting and reading aloud share one queue: prepared in parallel, delivered in order.
@MainActor
struct SpeechQueueTests {
    private final class Said {
        var lines: [String] = []
    }

    @Test func deliversInOrderWhenPreparationsFinishOutOfOrder() async {
        let queue = SpeechQueue()
        let said = Said()
        queue.enqueue({ try? await Task.sleep(for: .milliseconds(150)); return "first" }) { said.lines.append($0) }
        queue.enqueue({ "second" }) { said.lines.append($0) }
        queue.enqueue({ nil }) { said.lines.append($0) }
        queue.enqueue({ "" }) { said.lines.append($0) }
        queue.enqueue({ "third" }) { said.lines.append($0) }
        await queue.drain()
        #expect(said.lines == ["first", "second", "third"])
    }

    /// Everything queued before a cancel is dropped, not just the newest item (the old chain only cancelled
    /// its last task, so earlier sentences could still be said after Stop).
    @Test func cancellingDropsEverythingWaiting() async {
        let queue = SpeechQueue()
        let said = Said()
        queue.enqueue({ try? await Task.sleep(for: .milliseconds(100)); return "one" }) { said.lines.append($0) }
        queue.enqueue({ try? await Task.sleep(for: .milliseconds(100)); return "two" }) { said.lines.append($0) }
        queue.cancelAll()
        queue.enqueue({ "after" }) { said.lines.append($0) }
        await queue.drain()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(said.lines == ["after"])
    }

    /// A preparation that never finishes doesn't hold up the sentences after it.
    @Test func aStuckPreparationIsSkipped() async {
        let queue = SpeechQueue(patience: .milliseconds(200))
        let said = Said()
        let start = Date.now
        queue.enqueue({ try? await Task.sleep(for: .seconds(30)); return "stuck" }) { said.lines.append($0) }
        queue.enqueue({ "next" }) { said.lines.append($0) }
        await queue.drain()
        #expect(said.lines == ["next"])
        // Only shows the 30 s sentence wasn't waited for: a busy machine can stall the test process for seconds.
        #expect(Date.now.timeIntervalSince(start) < 15)
    }
}
