import SwiftUI

/// Records the user's voice sample so their microphone speech is labelled as them.
struct VoiceSetupView: View {
    let store: TranscriptStore
    @Environment(\.dismiss) private var dismiss
    @State private var recorder = VoiceRecorder()
    @State private var name = ""
    @State private var saveError: String?

    private static let passage = """
        今天天气不错，我想用 Earshot 记录我们的对话。我会像平时开会一样正常地说话，不用特别慢，也不用特别大声。
        Hello, this is my voice. I'm recording a short sample so the app can recognize me later.
        """

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(store.voiceProfile == nil ? LocalizedStringKey("Set Up My Voice") : LocalizedStringKey("Update My Voice"))
                .font(.title2.bold())
            Text("Read the text below in your normal voice for about \(Int(VoiceProfile.recordingSeconds)) seconds. Earshot uses it to recognize you on the microphone and label your speech with your name. The sample stays on this Mac, and you can delete it at any time.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(Self.passage)
                .font(.title3)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Text("Your name")
                TextField("我", text: $name).textFieldStyle(.roundedBorder).frame(width: 160)
            }

            HStack(spacing: 12) {
                switch recorder.state {
                case .idle, .failed:
                    Button("Start Recording", systemImage: "record.circle") {
                        Task { await recorder.start(microphoneUID: store.microphoneUID) }
                    }
                case .recording(let secondsLeft):
                    Button("Stop", systemImage: "stop.circle") { recorder.stop() }
                    ProgressView(value: Double(recorder.level)).frame(width: 120)
                    Text("\(secondsLeft) s").monospacedDigit()
                case .finished:
                    Button("Record Again", systemImage: "arrow.counterclockwise") {
                        Task { await recorder.start(microphoneUID: store.microphoneUID) }
                    }
                }
            }

            if case .failed(let message) = recorder.state {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else if recorder.state == .finished && !VoiceProfile.hasEnoughSpeech(recorder.samples) {
                Label("Too little speech was recorded. Move closer to the microphone and read the whole text.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }

            HStack {
                if store.voiceProfile != nil {
                    Button("Forget My Voice", role: .destructive) {
                        store.forgetVoiceProfile()
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    recorder.stop()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear { name = store.voiceProfile?.name ?? "我" }
    }

    /// A new recording with enough speech, or just a new name for the existing profile.
    private var canSave: Bool {
        if recorder.state == .finished { return VoiceProfile.hasEnoughSpeech(recorder.samples) }
        return store.voiceProfile != nil && recorder.state == .idle
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        do {
            if recorder.state == .finished {
                try store.saveVoiceProfile(VoiceProfile(name: trimmed.isEmpty ? "我" : trimmed, samples: recorder.samples))
            } else {
                try store.renameVoiceProfile(to: trimmed)
            }
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
