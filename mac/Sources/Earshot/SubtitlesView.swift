import SwiftUI

/// The subtitles app's only window.
struct SubtitlesView: View {
    @Bindable var store: TranscriptStore
    @AppStorage("subtitleShowsOriginal") private var showsOriginal = true
    @AppStorage("subtitleBurnsIn") private var burnsIn = false
    @State private var made: [(video: String, files: SubtitleFiles.Written)] = []
    @State private var queue: [URL] = []
    @State private var isMaking = false

    var body: some View {
        Form {
            Section {
                Picker("Video Language", selection: $store.languageChoice) {
                    Text("Automatic").tag(TranscriptionLanguage?.none)
                    Divider()
                    ForEach(TranscriptionLanguage.allCases) { Text($0.displayName).tag(Optional($0)) }
                }
                TranslationTargetPicker("Subtitles In", selection: $store.translationTarget)
            } footer: {
                Text("Used both while you watch and for subtitle files.").foregroundStyle(.secondary)
            }
            .disabled(store.isRunning || isMaking)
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
                Toggle("Show the Original Above the Subtitles", isOn: $showsOriginal)
                Toggle("Lock Subtitles", isOn: $store.subtitlesLocked)
                    .help("Clicks pass through the subtitles to the video under them; unlock here")
                Toggle("Show Subtitles When Sharing the Screen", isOn: $store.subtitlesVisibleWhenSharing)
                    .help("When off, people you share your screen with, screen recordings and screenshots don't see the subtitles")
            } header: {
                Text("While You Watch")
            } footer: {
                Text("Play a video in any app and subtitles float above it. Drag them anywhere; hover to change the size. Everything runs on this Mac.")
                    .foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Choose Video Files…", systemImage: "film") {
                        add(MediaPicker.chooseFiles())
                    }
                    .disabled(store.isRunning)
                    if isMaking {
                        statusText
                        if queue.count > 0 { Text("\(queue.count) more waiting").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Toggle("Also Make a Copy with the Subtitles in the Picture", isOn: $burnsIn)
                    .help("For a TV: subtitles drawn into the video show however you cast it, even AirPlay from QuickTime or Safari, which sends no subtitle files. Re-encodes the video, which takes about a sixth of its length more (10 minutes for an hour), and the subtitles can't be turned off")
                    .disabled(isMaking)
                ForEach(Array(made.enumerated()), id: \.offset) { _, item in
                    LabeledContent {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(item.files.all) }
                    } label: {
                        Label(item.video, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
            } header: {
                Text("Subtitle Files")
            } footer: {
                Text("Drop video files here (or choose them) to get subtitle files next to each video, named by language: the subtitles alone (such as .zh.srt) and the original with them (such as .ja-zh.srt). Players such as IINA and VLC load them automatically. Takes about a tenth of the video's length.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .dropDestination(for: URL.self) { urls, _ in
            let videos = urls.filter(\.isFileURL)
            guard !videos.isEmpty, !store.isRunning else { return false }
            add(videos)
            return true
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Adds videos to the queue and works through it one at a time.
    private func add(_ videos: [URL]) {
        queue += videos
        guard !isMaking else { return }
        isMaking = true
        Task {
            while !queue.isEmpty {
                let video = queue.removeFirst()
                if let files = await store.makeSubtitleFiles(for: video, burnIn: burnsIn) {
                    made.append((video.lastPathComponent, files))
                }
            }
            isMaking = false
        }
    }

    /// The same status line as Earshot's status bar (`StatusLine`), so a failed translation says why: Hibiki used
    /// to pick its text from `status` alone and said nothing when the language packs were missing, so the
    /// original came without a translation and without a word about it.
    @ViewBuilder private var statusText: some View {
        let line = StatusLine.make(StatusLine.State(store: store))
        if HibikiStatus.shows(line) {
            HStack(spacing: 6) {
                switch line {
                case .languagePacksMissing(let message):
                    warning(message)
                    Button("Open Translation Languages") { SystemSettingsLink.openTranslationLanguages() }.controlSize(.small)
                case .problem(let message), .blackHoleFailed(let message):
                    warning(message)
                case .systemAudioBlocked(let app):
                    warning(String(localized: "\(app) is playing sound, but none of it is being heard. If you can hear it, check Screen & System Audio Recording in Privacy & Security."))
                    Button("Open Privacy Settings") { SystemSettingsLink.openPrivacy() }.controlSize(.small)
                case .languageMismatch(let heard, let fixed):
                    warning(String(localized: "Sounds like \(heard.displayName), but the language is set to \(fixed.displayName). Stop and choose \(heard.displayName) or Automatic."))
                case .preparing(let message, _):
                    Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                case .paused:
                    Text("Paused").font(.callout).foregroundStyle(.secondary)
                case .listening:
                    Text("Listening…").font(.callout).foregroundStyle(.secondary)
                default:
                    EmptyView()
                }
            }
        }
    }

    private func warning(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(message).font(.callout).lineLimit(3)
        }
    }
}

/// Which entries of the status line Hibiki's window shows: problems the user must fix and what is happening
/// now, not Earshot's "Ready", "Saved", updates or the transcript library.
enum HibikiStatus {
    static func shows(_ line: StatusLine) -> Bool {
        switch line {
        case .languagePacksMissing, .problem, .blackHoleFailed, .systemAudioBlocked, .languageMismatch, .preparing,
             .paused, .listening:
            true
        case .summarizing, .updateAvailable, .unreadableTranscripts, .blockedLink, .updateChecked, .stoppedForSilence,
             .ready, .saved:
            false
        }
    }
}
