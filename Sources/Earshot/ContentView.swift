import SwiftUI

struct ContentView: View {
    @State private var store = TranscriptStore()

    var body: some View {
        VStack(spacing: 0) {
            transcript
            Divider()
            statusBar
        }
        .frame(minWidth: 420, minHeight: 360)
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: $store.captureMicrophone) {
                    Label("Microphone", systemImage: "mic")
                }
                .help("Transcribe your microphone")
                .disabled(store.isRunning || store.isBusy)
                Toggle(isOn: $store.captureSystemAudio) {
                    Label("System Audio", systemImage: "speaker.wave.2")
                }
                .help("Transcribe audio playing on this Mac")
                .disabled(store.isRunning || store.isBusy)
            }

            ToolbarItemGroup {
                Button("Copy", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.plainText, forType: .string)
                }
                .disabled(store.entries.isEmpty)
                Button("Clear", systemImage: "trash") { store.clear() }
                    .disabled(store.entries.isEmpty || store.isRunning || store.isBusy)
                recordButton
            }
        }
    }

    private var recordButton: some View {
        Button {
            Task { store.isRunning ? await store.stop() : await store.start() }
        } label: {
            Label(store.isRunning ? "Stop" : "Start",
                  systemImage: store.isRunning ? "stop.circle.fill" : "record.circle")
        }
        .tint(store.isRunning ? .red : nil)
        .keyboardShortcut(.space, modifiers: [])
        .disabled(store.isBusy || !(store.captureMicrophone || store.captureSystemAudio))
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(store.entries) { entry in
                        EntryView(entry: entry, speaker: store.speaker(for: entry.speaker),
                                  sessionStart: store.sessionStart) { store.rename(entry.speaker, to: $0) }
                            .id(entry.id)
                    }
                    ForEach(AudioSource.allCases, id: \.self) { source in
                        if let text = store.previews[source]?.text, !text.isEmpty {
                            PreviewView(source: source, text: text)
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(16)
            }
            .overlay {
                if store.entries.isEmpty && store.previews.values.allSatisfy({ $0.text.isEmpty }) {
                    ContentUnavailableView("No transcript yet",
                                           systemImage: "waveform",
                                           description: Text("Press Start or the space bar, then speak or play audio."))
                }
            }
            .onChange(of: store.entries.last?.text) { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: store.previews.values.map(\.text)) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 6) {
            switch store.status {
            case .idle:
                Text(store.entries.isEmpty ? "Ready" : "Stopped")
            case .preparing(let message):
                ProgressView().controlSize(.small)
                Text(message)
            case .running:
                Image(systemName: "circle.fill").foregroundStyle(.red).font(.system(size: 8))
                Text("Listening")
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(message).lineLimit(2)
            }
            Spacer()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

private struct EntryView: View {
    let entry: TranscriptEntry
    let speaker: Speaker
    let sessionStart: Date?
    let onRename: (String) -> Void

    @State private var isRenaming = false
    @State private var draftName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    draftName = speaker.name ?? ""
                    isRenaming = true
                } label: {
                    Text(speaker.displayName)
                        .fontWeight(.semibold)
                        .foregroundStyle(speaker.color)
                }
                .buttonStyle(.plain)
                .help("Rename this speaker")
                .popover(isPresented: $isRenaming) {
                    TextField(speaker.displayName, text: $draftName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .padding(12)
                        .onSubmit {
                            onRename(draftName)
                            isRenaming = false
                        }
                }

                Image(systemName: entry.speaker.source.systemImage)
                    .foregroundStyle(.tertiary)
                    .help(entry.speaker.source.label)
                Text(timestamp)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .font(.caption)

            Text(entry.text)
                .font(.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var timestamp: String {
        let seconds = max(0, Int(entry.startedAt.timeIntervalSince(sessionStart ?? entry.startedAt)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// Words still being recognized, shown in grey until the accurate pass assigns a speaker.
private struct PreviewView: View {
    let source: AudioSource
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Listening", systemImage: source.systemImage)
                .font(.caption)
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
