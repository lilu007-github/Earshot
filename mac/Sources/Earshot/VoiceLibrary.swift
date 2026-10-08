import AVFoundation
import FluidAudio
import Foundation

/// Turns a clip of one person speaking into a voiceprint (a 256-number WeSpeaker embedding).
protocol VoiceEmbedding: Sendable {
    func embedding(of samples: [Float]) async throws -> [Float]
}

/// WeSpeaker through FluidAudio's diarizer models (about 30 MB, downloaded the first time).
actor WeSpeakerEmbedder: VoiceEmbedding {
    static let shared = WeSpeakerEmbedder()
    static let modelName = "WeSpeaker"
    private var manager: DiarizerManager?

    func embedding(of samples: [Float]) async throws -> [Float] {
        if manager == nil {
            let models = try await DiarizerModels.downloadIfNeeded()
            let manager = DiarizerManager()
            manager.initialize(models: models)
            self.manager = manager
        }
        return try manager!.extractSpeakerEmbedding(from: samples)
    }
}

enum Voiceprint {
    /// Cosine similarity, 1 for the same direction.
    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0, normA: Float = 0, normB: Float = 0
        for i in a.indices {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        return normA > 0 && normB > 0 ? dot / (normA.squareRoot() * normB.squareRoot()) : 0
    }
}

/// Someone whose voice Earshot recognizes in new transcripts.
struct KnownVoice: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// The average voiceprint of every sample remembered for this person, normalized.
    var embedding: [Float]
    var samples = 1
    var updatedAt = Date.now
}

/// The people Earshot has learned to recognize, saved in ~/Library/Application Support/Earshot/Voices.json.
/// Only voiceprints are kept, never audio.
@MainActor
@Observable
final class VoiceLibrary {
    nonisolated static let defaultURL = URL.applicationSupportDirectory
        .appending(path: "Earshot", directoryHint: .isDirectory)
        .appending(path: "Voices.json")
    /// How alike two voiceprints must be to count as the same person (same voice ≈ 0.7–0.9 in tests,
    /// different voices ≤ 0.5).
    static let matchThreshold: Float = 0.6
    /// The best match must beat the runner-up by this much, so similar voices aren't confused.
    static let matchMargin: Float = 0.08

    private(set) var voices: [KnownVoice] = []
    private let url: URL

    init(url: URL = VoiceLibrary.defaultURL) {
        self.url = url
        if let data = try? Data(contentsOf: url) {
            voices = (try? JSONDecoder().decode([KnownVoice].self, from: data)) ?? []
        }
    }

    /// Adds a voiceprint for `name`, averaging it into what is already known about them.
    func remember(_ name: String, embedding: [Float]) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !embedding.isEmpty else { return }
        if let index = voices.firstIndex(where: { $0.name == name }), voices[index].embedding.count == embedding.count {
            let old = voices[index]
            let weight = Float(min(old.samples, 9))   // recent samples keep some say as voices change
            let mixed = zip(old.embedding, Self.normalized(embedding)).map { ($0 * weight + $1) / (weight + 1) }
            voices[index].embedding = Self.normalized(mixed)
            voices[index].samples += 1
            voices[index].updatedAt = .now
        } else {
            voices.removeAll { $0.name == name }
            voices.append(KnownVoice(name: name, embedding: Self.normalized(embedding)))
        }
        save()
    }

    /// Moves a person's voiceprint to a new name (a corrected spelling, say), merging it into the
    /// voice already known by that name so the two never compete as near-identical matches.
    func rename(_ old: String, to new: String) {
        let new = new.trimmingCharacters(in: .whitespaces)
        guard old != new, !new.isEmpty, let index = voices.firstIndex(where: { $0.name == old }) else { return }
        let moved = voices.remove(at: index)
        if let existing = voices.firstIndex(where: { $0.name == new }) {
            let total = Float(voices[existing].samples + moved.samples)
            let mixed = zip(voices[existing].embedding, moved.embedding).map {
                ($0 * Float(voices[existing].samples) + $1 * Float(moved.samples)) / total
            }
            voices[existing].embedding = Self.normalized(mixed)
            voices[existing].samples += moved.samples
        } else {
            voices.append(KnownVoice(id: moved.id, name: new, embedding: moved.embedding, samples: moved.samples))
        }
        save()
    }

    func forget(_ id: KnownVoice.ID) {
        voices.removeAll { $0.id == id }
        save()
    }

    /// Puts back an earlier state, for undoing a rename that moved and learned a voice.
    func restore(_ voices: [KnownVoice]) {
        self.voices = voices
        save()
    }

    /// The known person this voiceprint belongs to, if one is clearly the closest.
    func match(_ embedding: [Float]) -> (voice: KnownVoice, similarity: Float)? {
        let ranked = voices.map { ($0, Voiceprint.similarity($0.embedding, embedding)) }.sorted { $0.1 > $1.1 }
        guard let best = ranked.first, best.1 >= Self.matchThreshold else { return nil }
        if ranked.count > 1, best.1 - ranked[1].1 < Self.matchMargin { return nil }
        return best
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(voices).write(to: url, options: .atomic)
        } catch {
            Log.storage.error("Could not save voices: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func normalized(_ vector: [Float]) -> [Float] {
        let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return norm > 0 ? vector.map { $0 / norm } : vector
    }
}

/// Reads what one speaker said from the saved audio.
protocol SpeakerAudioReading: Sendable {
    /// 16 kHz mono samples of `speaker`, at most `maxSeconds`; nil when there is no audio.
    func samples(of speaker: SpeakerKey, in session: TranscriptSession, audioDirectory: URL, maxSeconds: Double) async -> [Float]?
}

enum SpeakerAudio {
    /// Each paragraph by `speaker` runs until the next paragraph in the same file starts, at most
    /// `maxClip` seconds. Returns (file, offset, duration) clips in order.
    static func clips(of speaker: SpeakerKey, in session: TranscriptSession, audioDirectory: URL,
                      maxClip: Double = 15) -> [(url: URL, offset: Double, duration: Double)] {
        let located = session.entries.compactMap { entry in
            PlaybackLocator.location(of: entry, in: session, audioDirectory: audioDirectory).map { (entry, $0) }
        }
        return located.indices.compactMap { index in
            let (entry, location) = located[index]
            guard entry.speaker == speaker else { return nil }
            let next = located[(index + 1)...].first { $0.1.url == location.url }
            let end = next.map { $0.1.offset } ?? location.offset + maxClip
            let duration = min(max(0, end - location.offset), maxClip)
            return duration >= 0.5 ? (location.url, location.offset, duration) : nil
        }
    }
}

/// Reads clips from the recordings (or the imported file) with AVAudioFile.
struct RecordedSpeakerAudio: SpeakerAudioReading {
    func samples(of speaker: SpeakerKey, in session: TranscriptSession, audioDirectory: URL, maxSeconds: Double) async -> [Float]? {
        var collected: [Float] = []
        let limit = Int(maxSeconds * SpeakerTracker.sampleRate)
        for clip in SpeakerAudio.clips(of: speaker, in: session, audioDirectory: audioDirectory) where collected.count < limit {
            guard let file = try? AVAudioFile(forReading: clip.url) else { continue }
            let rate = file.processingFormat.sampleRate
            // Offsets come from clock time; a file with a gap (the tap reconnected) can be shorter.
            let start = AVAudioFramePosition(clip.offset * rate)
            guard start >= 0, start < file.length else { continue }
            file.framePosition = start
            let frames = AVAudioFrameCount(max(0, min(clip.duration * rate, Double(file.length - start))))
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
                  (try? file.read(into: buffer, frameCount: frames)) != nil,
                  let samples = PCMConverter.float16kMono().samples(from: buffer) else { continue }
            collected += samples
        }
        return collected.isEmpty ? nil : Array(collected.prefix(limit))
    }
}
