import Foundation

/// Things to say, in order: each is prepared (translated, polished) as soon as it arrives, alongside the ones
/// before it, but delivered only after they have been, and not at all once cancelled. Speak to Meeting and
/// reading aloud each had this chain written out by hand (BACKLOG 4). A preparation that never finishes (a
/// translation stuck on a language pack download, say) used to hold up every sentence after it; it now gives
/// up after `patience` and the queue moves on.
@MainActor
final class SpeechQueue {
    nonisolated static let defaultPatience: Duration = .seconds(30)

    private var chain: Task<Void, Never>?
    private let patience: Duration
    /// Bumped by `cancelAll`: anything queued before is never delivered. Cancelling only the newest task in the
    /// chain left the earlier ones free to speak.
    private var generation = 0

    init(patience: Duration = SpeechQueue.defaultPatience) {
        self.patience = patience
    }

    /// Queues `prepare`, whose text (nil or empty for nothing) goes to `deliver` in turn.
    func enqueue(_ prepare: @escaping @Sendable () async -> String?, deliver: @escaping @MainActor (String) -> Void) {
        let (previous, patience, queuedIn) = (chain, patience, generation)
        chain = Task { [weak self] in
            let text = await Self.firstOf(prepare, orNilAfter: patience)
            await previous?.value
            guard let self, self.generation == queuedIn, let text, !text.isEmpty else { return }
            deliver(text)
        }
    }

    /// Drops everything waiting: nothing queued so far is delivered.
    func cancelAll() {
        generation += 1
        chain?.cancel()
        chain = nil
    }

    /// Whether anything has been queued since the last cancel (tests).
    var hasQueued: Bool { chain != nil }

    /// Waits for everything queued so far (tests).
    func drain() async {
        await chain?.value
    }

    /// The work's result, or nil if it takes longer than `patience`. The work keeps running in the background
    /// when it is too slow (a translation can't be cancelled), but nothing waits for it.
    nonisolated static func firstOf(_ work: @escaping @Sendable () async -> String?, orNilAfter patience: Duration) async -> String? {
        let race = Race()
        return await withCheckedContinuation { continuation in
            race.set(continuation)
            Task {
                let result = await work()
                race.finish(result)
            }
            // A dispatch timer rather than a sleeping task: when the task threads are all busy, a sleeping task
            // can wake far too late, and then the timeout doesn't protect anything.
            let seconds = Double(patience.components.seconds) + Double(patience.components.attoseconds) / 1e18
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                if race.finish(nil) { Log.audio.error("Speech: gave up preparing a sentence after \(seconds, privacy: .public) s") }
            }
        }
    }

    /// Resumes its continuation once, with whichever result comes first.
    private final class Race: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<String?, Never>?

        func set(_ continuation: CheckedContinuation<String?, Never>) {
            lock.withLock { self.continuation = continuation }
        }

        @discardableResult
        func finish(_ value: String?) -> Bool {
            let waiting = lock.withLock { () -> CheckedContinuation<String?, Never>? in
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(returning: value)
            return waiting != nil
        }
    }
}
