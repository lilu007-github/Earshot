import SwiftUI

/// Whether the welcome sheet has been seen.
enum Welcome {
    static let key = "didShowWelcome"

    static func shouldShow(_ defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: key)
    }

    static func markShown(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: key)
    }
}

/// Shown on first launch (and from the Help menu): what Earshot does and how to start.
struct WelcomeView: View {
    let store: TranscriptStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to Earshot").font(.largeTitle.bold())
                    Text("Live transcripts of what you hear, with who said it, translated into Chinese.")
                        .foregroundStyle(.secondary)
                }
            }

            InterfaceLanguageMenu(store: store)
                .frame(maxWidth: 320)

            VStack(alignment: .leading, spacing: 14) {
                Step(icon: "record.circle", title: "Start transcribing",
                     detail: "Press Start (or Control-Option-E from any app). Earshot listens to your microphone and to what this Mac plays, such as Zoom or a video. macOS asks for microphone and system audio permission the first time.")
                Step(icon: "globe", title: "Languages",
                     detail: "English, Japanese, Chinese, Korean, and Cantonese, or Automatic to detect each sentence. Each language's model downloads the first time it is used (about 250–610 MB).")
                Step(icon: "captions.bubble", title: "Subtitles and translation",
                     detail: "Turn on translation for Chinese under every sentence, and floating subtitles (Control-Option-S) that stay above a video without pausing it.")
                Step(icon: "person.crop.circle.badge.checkmark", title: "Recognize voices",
                     detail: "Record a short sample so your words are always labelled as you. Name anyone once, and Earshot recognizes their voice in later transcripts.")
                Step(icon: "square.and.arrow.down", title: "Files, notes, and summaries",
                     detail: "Drop an audio or video file to transcribe it, click a timestamp to hear that moment, take your own notes beside the transcript, and get a summary when recording stops.")
            }

            HStack {
                Button("Set Up My Voice…") {
                    finish()
                    store.showVoiceSetup = true
                }
                Spacer()
                Button("Get Started") { finish() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 580)
    }

    private func finish() {
        Welcome.markShown()
        WhatsNew.markSeen(version: WhatsNew.currentVersion)   // a new user needn't hear what changed
        dismiss()
    }
}

private struct Step: View {
    let icon: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
