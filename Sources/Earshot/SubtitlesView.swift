import SwiftUI

/// The subtitles app's only window.
struct SubtitlesView: View {
    @Bindable var store: TranscriptStore
    @AppStorage("subtitleShowsOriginal") private var showsOriginal = true

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Button {
                        Task {
                            if store.isRunning {
                                await store.stop()
                            } else {
                                store.showSubtitles = true
                                await store.start()
                            }
                        }
                    } label: {
                        Label(store.isRunning ? LocalizedStringKey("Stop Subtitles") : LocalizedStringKey("Start Subtitles"),
                              systemImage: store.isRunning ? "stop.circle.fill" : "captions.bubble.fill")
                            .frame(minWidth: 140)
                    }
                    .controlSize(.large)
                    .tint(store.isRunning ? .red : .accentColor)
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isBusy)
                    statusText
                }
                SystemAudioAppPicker(store: store).pickerStyle(.menu)
                Toggle("Show Japanese Above the Chinese", isOn: $showsOriginal)
            } header: {
                Text("While You Watch")
            } footer: {
                Text("Play a Japanese video in any app and Chinese subtitles float above it. Drag them anywhere; hover to change the size. Everything runs on this Mac.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var statusText: some View {
        switch store.status {
        case .preparing(let message): Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(2)
        case .failed(let message): Text(message).font(.callout).foregroundStyle(.orange).lineLimit(3)
        case .running: Text("Listening for Japanese…").font(.callout).foregroundStyle(.secondary)
        case .idle: EmptyView()
        }
    }
}
