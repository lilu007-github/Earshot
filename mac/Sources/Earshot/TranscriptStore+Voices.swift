import FluidAudio
import Foundation

/// The voice profile and recognizing people by voice.
extension TranscriptStore {

    // MARK: - Voices

    /// "This Is Me" on a speaker: they become the user, and no one else is (the same flag the voice profile sets).
    func markAsMe(_ key: SpeakerKey) {
        for other in session.speakers.keys { session.speakers[other]?.isMe = other == key ? true : nil }
        scheduleSave()
    }

    /// A voiceprint of what `key` said in the open transcript, if there is enough saved audio.
    private func voiceprint(of key: SpeakerKey, in session: TranscriptSession) async -> [Float]? {
        guard let samples = await speakerAudio.samples(of: key, in: session, audioDirectory: library.audioDirectory(for: session.id),
                                                       maxSeconds: Self.voiceSampleSeconds),
              VoiceProfile.speechSeconds(in: samples) >= Self.minimumVoiceSpeech else { return nil }
        do {
            return try await embedder.embedding(of: samples)
        } catch {
            Log.models.error("Voiceprint failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// While recording, tries to name a new speaker whose voice is known, a few times as they say more.
    func recognizeWhileRecording(_ key: SpeakerKey) {
        guard recognizeVoices, !voiceLibrary.voices.isEmpty, session.speakers[key]?.name == nil,
              session.speakers[key]?.isMe != true else { return }
        let attempts = liveRecognitionAttempts[key, default: 0]
        guard attempts < Self.liveRecognitionSteps.count else { return }
        let said = session.entries.reduce(0) { $0 + ($1.speaker == key ? $1.text.count : 0) }
        guard said >= Self.liveRecognitionSteps[attempts], let pipeline = pipelines[key.source] else { return }
        liveRecognitionAttempts[key] = attempts + 1
        let samples = pipeline.audio(ofSpeaker: key.slot, maxSeconds: Self.voiceSampleSeconds)
        Task { await recognize(key, from: samples) }
    }

    /// Names `key` after the known person whose voice matches `samples`, unless they are named by now
    /// or that person already has a speaker in this transcript.
    func recognize(_ key: SpeakerKey, from samples: [Float]) async {
        guard VoiceProfile.speechSeconds(in: samples) >= Self.minimumVoiceSpeech else { return }
        let sessionID = session.id
        guard let embedding = try? await embedder.embedding(of: samples),
              let match = voiceLibrary.match(embedding),
              session.id == sessionID, session.speakers[key]?.name == nil,
              !session.speakers.values.contains(where: { $0.name == match.voice.name }) else { return }
        session.speakers[key]?.name = match.voice.name
        Log.recording.info("Recognized a speaker by voice while recording")
        scheduleSave()
    }

    /// Learns the voice of a speaker the user just named.
    func rememberVoice(of key: SpeakerKey, as name: String) async {
        guard recognizeVoices, session.speakers[key]?.isMe != true,
              let embedding = await voiceprint(of: key, in: session) else { return }
        voiceLibrary.remember(name, embedding: embedding)
        Log.recording.info("Remembered a voice (\(self.voiceLibrary.voices.count) known)")
    }

    /// Names unnamed speakers in the open transcript whose voices are known. Each known person is given
    /// to at most one speaker (the closest), and never to someone already named in this transcript.
    func recognizeKnownVoices() async {
        guard recognizeVoices, !voiceLibrary.voices.isEmpty else { return }
        let snapshot = session
        var candidates: [(key: SpeakerKey, name: String, similarity: Float)] = []
        for (key, speaker) in snapshot.speakers where speaker.name == nil && speaker.isMe != true {
            guard let embedding = await voiceprint(of: key, in: snapshot),
                  let match = voiceLibrary.match(embedding) else { continue }
            candidates.append((key, match.voice.name, match.similarity))
        }
        guard session.id == snapshot.id else { return }
        var used = Set(session.speakers.values.compactMap(\.name))
        var named = 0
        for candidate in candidates.sorted(by: { $0.similarity > $1.similarity })
        where !used.contains(candidate.name) && session.speakers[candidate.key]?.name == nil {
            session.speakers[candidate.key]?.name = candidate.name
            used.insert(candidate.name)
            named += 1
        }
        if named > 0 {
            Log.recording.info("Recognized \(named) speakers by voice")
            scheduleSave()
        }
    }

    // MARK: - Voice profile

    func saveVoiceProfile(_ profile: VoiceProfile) throws {
        try voiceStore.save(profile)
        voiceProfile = profile
    }

    func renameVoiceProfile(to name: String) throws {
        guard var profile = voiceProfile else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        profile.name = trimmed.isEmpty ? "我" : trimmed
        try saveVoiceProfile(profile)
    }

    func forgetVoiceProfile() {
        voiceStore.delete()
        voiceProfile = nil
    }

    func togglePause() {
        guard isRunning else { return }
        isPaused.toggle()
        pauseFlag.isOn = isPaused
        if isPaused {
            recordingClock.pause()
            previews.removeAll()
            levels.removeAll()
        } else {
            recordingClock.resume()
            lastActivity = .now   // the silence clock doesn't count the pause
        }
        Log.recording.info("Recording \(self.isPaused ? "paused" : "resumed", privacy: .public)")
    }
}
