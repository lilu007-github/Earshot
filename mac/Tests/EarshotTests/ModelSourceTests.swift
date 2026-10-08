import FluidAudio
import Foundation
import Testing
@testable import Earshot

/// Models download from Hugging Face, or its mirror in mainland China, falling back to the other on failure.
@Suite(.serialized)
struct ModelSourceTests {
    @Test func automaticPicksTheMirrorInMainlandChina() {
        #expect(ModelSource.automatic.baseURL(region: "CN") == ModelSource.mirrorURL)
        #expect(ModelSource.automatic.baseURL(region: "US") == ModelSource.huggingFaceURL)
        #expect(ModelSource.automatic.baseURL(region: nil) == ModelSource.huggingFaceURL)
        #expect(ModelSource.huggingFace.baseURL(region: "CN") == ModelSource.huggingFaceURL)
        #expect(ModelSource.mirror.baseURL(region: "US") == ModelSource.mirrorURL)
    }

    @Test func fallsBackToTheOtherHost() {
        #expect(ModelSource.fallback(for: ModelSource.huggingFaceURL) == ModelSource.mirrorURL)
        #expect(ModelSource.fallback(for: ModelSource.mirrorURL) == ModelSource.huggingFaceURL)
    }

    /// A failed load is tried once more from the other host; when that fails too, the error says what to do.
    @Test func retriesOnceFromTheOtherHost() async throws {
        let original = ModelRegistry.baseURL
        defer { ModelRegistry.baseURL = original }
        ModelRegistry.baseURL = ModelSource.huggingFaceURL
        let hosts = HostLog()
        let value = try await ModelLibrary.withFallback { () async throws -> Int in
            hosts.add(ModelRegistry.baseURL)
            if ModelRegistry.baseURL == ModelSource.huggingFaceURL { throw URLError(.timedOut) }
            return 7
        }
        #expect(value == 7)
        #expect(hosts.all == [ModelSource.huggingFaceURL, ModelSource.mirrorURL])

        await #expect(throws: ModelDownloadError.self) {
            _ = try await ModelLibrary.withFallback { () async throws -> Int in throw URLError(.notConnectedToInternet) }
        }
        let message = ModelDownloadError(underlying: "x").localizedDescription
        #expect(message.contains("Settings → Models & Storage"))
    }
}

private final class HostLog: @unchecked Sendable {
    private let lock = NSLock()
    private var hosts: [String] = []
    func add(_ host: String) { lock.withLock { hosts.append(host) } }
    var all: [String] { lock.withLock { hosts } }
}
