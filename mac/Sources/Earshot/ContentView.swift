import SwiftUI

struct ContentView: View {
    @Bindable var store: TranscriptStore
    @State private var pendingDelete: TranscriptSession?
    @AppStorage("cleanTranscript") private var clean = false
    @State private var searchQuery = ""
    @State private var matchIndex = 0
    @State private var scrollTarget: TranscriptEntry.ID?
    @State private var playback = PlaybackController()
    @State private var renaming: TranscriptSession?
    @State private var showHighlightsOnly = false
    @State private var showInspector = false
    @State private var inspectorPanel = InspectorPanel.notes
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openWindow) private var openWindow
    @State private var renameDraft = ""
    @State private var linkDraft = ""

    enum InspectorPanel: CaseIterable {
        case notes, ask, coach

        /// The tabs offered. The coach is a preview feature (BACKLOG 13) until it has proved itself in real use:
        /// it asks the model for JSON, which small on-device models often get wrong.
        static func offered(preview: Bool) -> [InspectorPanel] { preview ? allCases : [.notes, .ask] }

        var title: LocalizedStringKey {
            switch self {
            case .notes: LocalizedStringKey("Notes")
            case .ask: LocalizedStringKey("Ask")
            case .coach: LocalizedStringKey("Coach")
            }
        }
    }

    /// On when the inspector shows `panel`; turning it on switches to that panel.
    private func panelBinding(_ panel: InspectorPanel) -> Binding<Bool> {
        Binding(get: { showInspector && inspectorPanel == panel },
                set: { on in
                    if on { inspectorPanel = panel; showInspector = true } else { showInspector = false }
                })
    }

    private var isSearching: Bool { !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                transcript
                if playback.location != nil {
                    Divider()
                    PlayerBar(playback: playback)
                }
                Divider()
                statusBar
            }
            .navigationTitle(store.session.entries.isEmpty ? "Earshot" : store.session.title)
            .inspector(isPresented: $showInspector) {
                VStack(spacing: 0) {
                    Picker("Panel", selection: $inspectorPanel) {
                        ForEach(InspectorPanel.offered(preview: store.previewFeatures), id: \.self) { panel in
                            Text(panel.title).tag(panel)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(10)
                    Divider()
                    switch inspectorPanel {
                    case .notes: NotesView(store: store)
                    case .ask: ChatView(store: store)
                    case .coach: CoachView(store: store)
                    }
                }
                .inspectorColumnWidth(min: 260, ideal: 320, max: 480)
            }
            .toolbar(id: "earshot-main") { detailToolbar }
            .background(ToolbarLabelsByDefault())
        }
        .frame(minWidth: 640, minHeight: 400)
        .onAppear {
            store.undoManager = undoManager
            RecordingBarController.shared.openMainWindow = { [openWindow] in openWindow(id: EarshotApp.mainWindowID) }
        }
        .onChange(of: undoManager) { store.undoManager = undoManager }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, store.isIdle else { return false }
            let files = urls.filter(\.isFileURL)
            if let link = urls.first(where: { !$0.isFileURL && ($0.scheme == "https" || $0.scheme == "http") }), files.isEmpty {
                Task { await store.importLink(link) }
            } else {
                Task { await store.importFiles(files) }
            }
            return true
        }
        .sheet(isPresented: $store.showVoiceSetup) { VoiceSetupView(store: store) }
        .sheet(isPresented: $store.showWelcome, onDismiss: {
            if SetupAssistant.shouldShow() {
                SetupAssistant.markOffered()
                store.showSetup = true
            }
        }) { WelcomeView(store: store) }
        .sheet(isPresented: $store.showSetup) { SetupAssistantView(store: store) }
        .sheet(isPresented: $store.showWhatsNew) { WhatsNewView(version: WhatsNew.currentVersion ?? "") }
        .task { await store.checkForUpdate() }
        .alert("Transcribe from a Link", isPresented: $store.showLinkPrompt) {
            TextField(text: $linkDraft, prompt: Text(verbatim: "https://www.youtube.com/watch?v=…")) { EmptyView() }
            Button("Transcribe") {
                if let link = URL(string: linkDraft.trimmingCharacters(in: .whitespacesAndNewlines)), link.scheme?.hasPrefix("http") == true {
                    Task { await store.importLink(link) }
                }
                linkDraft = ""
            }
            Button("Cancel", role: .cancel) { linkDraft = "" }
        } message: {
            Text("The audio is downloaded with yt-dlp (YouTube and many other sites) and transcribed on this Mac.")
        }
        .alert("Rename Transcript", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(renaming?.title ?? "", text: $renameDraft)
            Button("Rename") {
                if let renaming { store.renameSession(renaming.id, to: renameDraft) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Leave empty to use the date.")
        }
        .confirmationDialog("Delete this transcript?", isPresented: .constant(pendingDelete != nil),
                            presenting: pendingDelete) { session in
            Button("Delete", role: .destructive) {
                store.delete(session.id)
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { session in
            Text("“\(session.title)” will be permanently deleted.")
        }
    }

    // MARK: - Sidebar

    /// Saved transcripts plus the open one, which is not in the library until it has text.
    private var sidebarSessions: [TranscriptSession] {
        store.allSessions
    }

    /// The sidebar's sessions, narrowed to those matching the search, with their match details.
    private var visibleSessions: [(session: TranscriptSession, match: TranscriptSearch.Result?)] {
        guard isSearching else { return sidebarSessions.map { ($0, nil) } }
        return sidebarSessions.compactMap { session in
            TranscriptSearch.search(session, for: searchQuery).map { (session, $0) }
        }
    }

    private var sidebar: some View {
        List(selection: Binding(get: { store.session.id }, set: { if let id = $0 { store.open(id) } })) {
            let visible = visibleSessions
            let byID = Dictionary(visible.map { ($0.session.id, $0) }, uniquingKeysWith: { first, _ in first })
            ForEach(SidebarGroups.group(visible.map(\.session)), id: \.title) { group in
                Section(group.title) {
                    ForEach(group.sessionIDs, id: \.self) { id in
                        if let (session, match) = byID[id] { sessionRow(session, match: match) }
                    }
                }
            }
        }
        .disabled(!store.isIdle)
        .overlay {
            if isSearching && visibleSessions.isEmpty {
                ContentUnavailableView.search(text: searchQuery)
            }
        }
        .searchable(text: $searchQuery, placement: .sidebar, prompt: "Search transcripts")
        .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        .toolbar {
            Button("New Transcript", systemImage: "square.and.pencil") { store.newSession() }
                .disabled(!store.isIdle || store.session.entries.isEmpty)
                .help("Start a new transcript")
        }
    }

    private func sessionRow(_ session: TranscriptSession, match: TranscriptSearch.Result?) -> some View {
        SessionRow(session: session, isRecording: session.id == store.session.id && store.isRunning,
                   match: match, query: searchQuery)
            .tag(session.id)
            .contextMenu {
                if store.library.sessions.contains(where: { $0.id == session.id }) {
                    if session.isStarred == true {
                        Button("Remove Star") { store.toggleStar(session.id) }
                    } else {
                        Button("Star") { store.toggleStar(session.id) }
                    }
                    Button("Rename…") {
                        renameDraft = session.name ?? ""
                        renaming = session
                    }
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([store.library.fileURL(for: session.id)])
                    }
                    if let link = session.sourceLink {
                        Button("Open Original Video") { NSWorkspace.shared.open(link) }
                    }
                    Button("Delete…", role: .destructive) { pendingDelete = session }
                        .disabled(!store.isIdle)
                }
            }
    }

    // MARK: - Detail

    @ToolbarContentBuilder
    private var detailToolbar: some CustomizableToolbarContent {
        // Start/Stop sits at the leading edge so it is always visible; the rest can overflow into »
        // and be rearranged (right-click the toolbar).
        ToolbarItem(id: "record", placement: .navigation) {
            HStack(spacing: 6) {
                recordButton
                if store.isRunning {
                    Button(store.isPaused ? "Resume" : "Pause", systemImage: store.isPaused ? "play.circle" : "pause.circle") {
                        store.togglePause()
                    }
                    .help("Pause without ending the recording; speakers keep their labels when you resume")
                }
            }
        }

        ToolbarItem(id: "language") {
            Menu {
                Picker(selection: $store.languageChoice) {
                    LanguageOptions(detected: nil)
                } label: {
                    Text("Language")
                }
                .pickerStyle(.inline)
                Divider()
                Menu("Automatic Detects") { AutomaticLanguageToggles(store: store) }
            } label: {
                if let choice = store.languageChoice {
                    Text(verbatim: choice.displayName)
                } else {
                    AutomaticLabel(detail: store.isRunning ? store.detectedLanguage?.displayName : nil)
                }
            }
            .help(store.isIdle ? LocalizedStringKey("Language being spoken")
                              : LocalizedStringKey("Stop recording to change the language"))
            .disabled(!store.isIdle)
        }

        ToolbarItem(id: "microphone") {
            Menu {
                Toggle("Transcribe Microphone", isOn: $store.captureMicrophone)
                    .disabled(store.isOnlySource(.microphone))
                Divider()
                MicrophonePicker(store: store).pickerStyle(.inline)
                Divider()
                VoiceProfileButton(store: store)
                    .disabled(!store.isIdle)
                Divider()
                Toggle("Remove Speaker Echo", isOn: $store.removeSpeakerEcho)
                    .help("Without headphones the microphone hears the speakers too; drop that duplicate text. Turn off for shadowing practice.")
            } label: {
                Label("Microphone", systemImage: store.captureMicrophone ? "mic.fill" : "mic.slash")
            } primaryAction: {
                if !store.isOnlySource(.microphone) { store.captureMicrophone.toggle() }
            }
            .help(store.isOnlySource(.microphone)
                  ? LocalizedStringKey("Open the menu to switch to another microphone; turn on system audio to turn the microphone off")
                  : LocalizedStringKey("Click to turn the microphone on or off; open the menu to choose which microphone"))
            .disabled(store.isBusy)
        }

        ToolbarItem(id: "system-audio") {
            Menu {
                Toggle("Transcribe System Audio", isOn: $store.captureSystemAudio)
                    .disabled(store.isOnlySource(.system))
                Divider()
                SystemAudioAppPicker(store: store).pickerStyle(.inline)
            } label: {
                Label("System Audio", systemImage: store.captureSystemAudio ? "speaker.wave.2.fill" : "speaker.slash")
            } primaryAction: {
                if !store.isOnlySource(.system) { store.captureSystemAudio.toggle() }
            }
            .help(store.isOnlySource(.system)
                  ? LocalizedStringKey("Turn on the microphone to turn system audio off")
                  : store.isRunning ? LocalizedStringKey("Click to turn system audio on or off; stop recording to capture one app only")
                  : LocalizedStringKey("Click to turn system audio on or off; open the menu to capture one app only"))
            .disabled(store.isBusy)
        }

        ToolbarItem(id: "clean") {
            Toggle(isOn: $clean) {
                Label("Clean", systemImage: "wand.and.stars")
            }
            .help(clean ? LocalizedStringKey("Showing clean text without filler or repeated words. Click to show exactly what was said.")
                        : LocalizedStringKey("Hide filler words (um, uh) and repeated words"))
        }

        ToolbarItem(id: "speak-to-meeting") {
            Menu {
                SpokenTranslationMenu(store: store)
            } label: {
                Label("Speak to Meeting", systemImage: store.speakTranslation ? "person.wave.2.fill" : "person.wave.2")
            }
            .help("Say your words, translated, into a meeting app's microphone (Zoom hears the translation); can be turned on or off while recording")
        }

        ToolbarItem(id: "subtitles") {
            Toggle(isOn: $store.showSubtitles) {
                Label("Subtitles", systemImage: "captions.bubble")
            }
            .help("Floating subtitles that stay on top without taking focus from the video you are watching (\(GlobalHotKey.Action.toggleSubtitles.shortcut().display) from any app)")
        }

        ToolbarItem(id: "translate") {
            Menu {
                Toggle("Translate", isOn: $store.showTranslation)
                ReadTranslationsAloudToggle(store: store)
                Divider()
                TranslationTargetPicker("Translate Into", selection: $store.translationTarget)
                .pickerStyle(.inline)
            } label: {
                Label("Translate", systemImage: store.showTranslation ? "character.bubble.fill" : "character.bubble")
            } primaryAction: {
                store.showTranslation.toggle()
            }
            .help("Click to show or hide translations; open the menu to choose their language")
        }

        moreToolbarItems
    }

    /// The second half of the toolbar (a toolbar builder takes at most ten items at a time).
    @ToolbarContentBuilder
    private var moreToolbarItems: some CustomizableToolbarContent {
        ToolbarItem(id: "import") {
            Menu {
                Button("Audio or Video Files…") {
                    let urls = MediaPicker.chooseFiles()
                    if !urls.isEmpty { Task { await store.importFiles(urls) } }
                }
                Button("From a Link (YouTube…)…") { store.showLinkPrompt = true }
            } label: {
                Label("Import Audio or Video", systemImage: "square.and.arrow.down")
            } primaryAction: {
                let urls = MediaPicker.chooseFiles()
                if !urls.isEmpty { Task { await store.importFiles(urls) } }
            }
            .help(store.isIdle ? LocalizedStringKey("Transcribe audio or video files, or a video link (you can also drop either on the window)")
                              : LocalizedStringKey("Stop recording to import audio or video"))
            .disabled(!store.isIdle)
        }

        ToolbarItem(id: "notes") {
            Toggle(isOn: panelBinding(.notes)) {
                Label("Notes", systemImage: "note.text")
            }
            .help("Write your own notes next to the transcript")
        }

        ToolbarItem(id: "ask") {
            Toggle(isOn: panelBinding(.ask)) {
                Label("Ask", systemImage: "bubble.left.and.text.bubble.right")
            }
            .help("Ask questions about this transcript")
        }

        ToolbarItem(id: "summarize") {
            Menu {
                Picker("Summary Style", selection: Binding(get: { store.summaryStyle },
                                                           set: { style in Task { await store.chooseSummaryStyle(style) } })) {
                    ForEach(SummaryStyle.allCases) { style in
                        Label(style.title, systemImage: style.systemImage).tag(style)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Summarize", systemImage: "sparkles")
            } primaryAction: {
                Task { await store.summarize() }
            }
            .help("Write a summary, key points, action items, and vocabulary in the translation language with Apple's on-device model; open the menu to choose the kind of conversation")
            .disabled(store.session.entries.isEmpty || store.isSummarizing)
        }

        ToolbarItem(id: "highlights") {
            Toggle(isOn: $showHighlightsOnly) {
                Label("Highlights Only", systemImage: showHighlightsOnly ? "star.fill" : "star")
            }
            .help("Show only highlighted paragraphs (highlight with Control-Option-H while recording, or right-click a paragraph)")
            .disabled(!store.session.entries.contains { $0.isHighlighted == true } && !showHighlightsOnly)
        }

        ToolbarItem(id: "export") {
            Menu {
                Button("Copy Text") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.session.plainText(clean: clean, withTranslation: store.showTranslation,
                                                                           in: store.translationTarget),
                                                   forType: .string)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                Divider()
                Button("Markdown Notes…") { export(.markdown) }
                Button("Word Document…") { export(.word) }
                Button("PDF…") { export(.pdf) }
                Menu("Subtitles (SRT)") {
                    ForEach(TranscriptExporter.SubtitleText.allCases) { kind in
                        Button("\(kind.title)…") { export(.srt(kind)) }
                    }
                }
                Menu("Subtitles (WebVTT)") {
                    ForEach(TranscriptExporter.SubtitleText.allCases) { kind in
                        Button("\(kind.title)…") { export(.vtt(kind)) }
                    }
                }
                Menu("Video with Subtitles") {
                    ForEach(TranscriptExporter.SubtitleText.allCases) { kind in
                        Button("\(kind.title)…") { exportSubtitledVideo(kind) }
                    }
                }
                .disabled(!canMakeSubtitledVideo)
                .help("A copy of the transcribed video with the subtitles drawn into the picture, for a TV or any player; takes about a sixth of the video's length")
                Button("Plain Text…") { export(.text) }
                Button("Recording (Audio)…") { exportRecording() }
                    .disabled(store.session.recordings?.isEmpty ?? true)
                Divider()
                ShareLink(item: SharedTranscript(session: store.session, clean: clean, target: store.translationTarget),
                          preview: SharePreview(store.session.title)) {
                    Text("Share…")
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .help("Copy the transcript, or save it as notes, subtitles, text, or audio")
            .disabled(store.session.entries.isEmpty)
        }
    }

    private enum ExportFormat {
        case markdown
        case word
        case pdf
        case srt(TranscriptExporter.SubtitleText)
        case vtt(TranscriptExporter.SubtitleText)
        case text
    }

    private func export(_ format: ExportFormat) {
        let session = store.session
        let fileExtension = switch format {
        case .markdown: "md"
        case .word: "docx"
        case .pdf: "pdf"
        case .srt: "srt"
        case .vtt: "vtt"
        case .text: "txt"
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = TranscriptExporter.fileName(for: session) + "." + fileExtension
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let target = store.translationTarget
        do {
            let contents: Data = switch format {
            case .markdown: Data(TranscriptExporter.markdown(session, clean: clean, target: target).utf8)
            case .word: try TranscriptExporter.wordDocument(session, clean: clean, target: target)
            case .pdf: TranscriptExporter.pdf(session, clean: clean, target: target)
            case .srt(let kind): Data(TranscriptExporter.srt(session, text: kind, clean: clean, target: target).utf8)
            case .vtt(let kind): Data(TranscriptExporter.vtt(session, text: kind, clean: clean, target: target).utf8)
            case .text: Data(TranscriptExporter.plainText(session, clean: clean, target: target).utf8)
            }
            try contents.write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Saves the transcript's recordings mixed into one .m4a; mixing an hour takes a few seconds, off the main thread.
    private func exportRecording() {
        let session = store.session
        let audioDirectory = store.library.audioDirectory(for: session.id)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = TranscriptExporter.fileName(for: session) + ".m4a"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task.detached {
            do {
                try RecordingExporter.export(session, audioDirectory: audioDirectory, to: url)
            } catch {
                await MainActor.run { _ = NSAlert(error: error).runModal() }
            }
        }
    }

    /// The transcript came from a video file that is still there, and nothing else is running.
    private var canMakeSubtitledVideo: Bool {
        guard let video = store.session.sourceFile, SubtitledVideo.isVideo(video) else { return false }
        return store.isIdle && FileManager.default.fileExists(atPath: video.path(percentEncoded: false))
    }

    /// Asks where to save, then draws the subtitles into a copy of the video and shows it in the Finder.
    private func exportSubtitledVideo(_ kind: TranscriptExporter.SubtitleText) {
        guard let video = store.session.sourceFile else { return }
        let target = store.translationTarget
        let source = SubtitleFiles.mainLanguage(of: store.session) ?? target
        let code = switch kind {
        case .original: source.fileCode
        case .chinese: target.fileCode
        case .bilingual: source == target ? target.fileCode : "\(source.fileCode)-\(target.fileCode)"
        }
        let suggested = SubtitledVideo.url(for: video, languages: code)
        let panel = NSSavePanel()
        panel.directoryURL = suggested.deletingLastPathComponent()
        panel.nameFieldStringValue = suggested.lastPathComponent
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            if await store.makeSubtitledVideo(kind, clean: clean, to: url) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
    }

    private var recordButton: some View {
        Button {
            Task { store.isRunning ? await store.stop() : await store.start() }
        } label: {
            Label(store.isRunning ? LocalizedStringKey("Stop") : LocalizedStringKey("Start"),
                  systemImage: store.isRunning ? "stop.circle.fill" : "record.circle")
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(.borderedProminent)
        .tint(store.isRunning ? .red : .accentColor)
        .help("Start or stop (space here, \(GlobalHotKey.Action.toggleRecording.shortcut().display) from any app)")
        .keyboardShortcut(.space, modifiers: [])
        .disabled(store.isBusy || !(store.captureMicrophone || store.captureSystemAudio))
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    let shares = store.session.talkShares()
                    if !shares.isEmpty {
                        let session = store.session
                        TalkTimeBar(shares: shares) { SpeakerStats.compute(for: session) }
                        if session.duration >= 60 {
                            SpeakerTimelineBar(segments: SpeakerTimeline.segments(for: session)) { scrollTarget = $0 }
                        }
                    }
                    if let summary = store.session.summary {
                        SummaryCard(summary: summary, isOutdated: store.session.summaryIsOutdated,
                                    isSummarizing: store.isSummarizing,
                                    chapters: store.session.chapterList(), onJump: { scrollTarget = $0 }) {
                            Task { await store.summarize() }
                        }
                    }
                    ForEach(store.session.entries) { entry in
                        let text = entry.displayText(clean: clean)
                        if !text.isEmpty, !showHighlightsOnly || entry.isHighlighted == true {
                            let location = PlaybackLocator.location(of: entry, in: store.session,
                                                                    audioDirectory: store.library.audioDirectory(for: store.session.id))
                            EntryView(entry: entry, text: text,
                                      translation: shownTranslation(of: entry), highlight: isSearching ? searchQuery : "",
                                      speaker: store.session.speaker(for: entry.speaker),
                                      sessionStart: store.session.startedAt,
                                      isPlaying: entry.id == playingEntryID,
                                      onPlay: location.map { location in { playback.play(location) } },
                                      speakers: store.session.orderedSpeakers,
                                      actions: entryActions(for: entry))
                                .id(entry.id)
                        }
                    }
                    ForEach(AudioSource.allCases, id: \.self) { source in
                        if let raw = store.visiblePreviews[source] {
                            let text = clean ? TextCleaner.clean(raw, language: store.language) : raw
                            if !text.isEmpty {
                                PreviewView(source: source, text: text,
                                            translation: store.showTranslation ? store.previewTranslations[source] : nil)
                            }
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(16)
            }
            .overlay {
                if store.session.entries.isEmpty && store.visiblePreviews.values.allSatisfy(\.isEmpty) {
                    ContentUnavailableView("No transcript yet",
                                           systemImage: "waveform",
                                           description: Text("Press Start or the space bar, then speak or play audio."))
                }
            }
            .onChange(of: store.session.entries.last?.text) { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: Array(store.previews.values)) { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: store.session.id) {
                matchIndex = 0
                playback.stop()
                scrollToFirstMatch(proxy)
            }
            .onChange(of: playingEntryID) {
                if let playingEntryID, playback.isPlaying { withAnimation { proxy.scrollTo(playingEntryID, anchor: .center) } }
            }
            .onChange(of: searchQuery) {
                matchIndex = 0
                scrollToFirstMatch(proxy)
            }
            .onChange(of: scrollTarget) {
                if let scrollTarget { withAnimation { proxy.scrollTo(scrollTarget, anchor: .center) } }
            }
        }
    }

    private func entryActions(for entry: TranscriptEntry) -> EntryActions {
        EntryActions(
            rename: { store.rename(entry.speaker, to: $0) },
            editText: { store.updateText(of: entry.id, to: $0) },
            assign: { store.assign(entry.id, to: $0) },
            assignToNewSpeaker: { store.assignToNewSpeaker(entry.id) },
            mergeSpeaker: { store.merge(entry.speaker, into: $0) },
            suggestedNames: store.suggestedSpeakerNames,
            toggleHighlight: { store.toggleHighlight(entry.id) },
            markAsMe: { store.markAsMe(entry.speaker) },
            addCorrection: { store.addCorrection(heard: $0, correct: $1) },
            delete: { store.deleteEntry(entry.id) },
            mergeWithPrevious: store.session.entries.first?.id == entry.id ? nil : { store.mergeWithPrevious(entry.id) })
    }

    /// The paragraph whose audio is playing.
    private var playingEntryID: TranscriptEntry.ID? {
        guard let location = playback.location, let time = playback.currentTime else { return nil }
        return PlaybackLocator.entry(at: time, in: store.session, playing: location.url,
                                     audioDirectory: store.library.audioDirectory(for: store.session.id))
    }

    /// Translations show when translating, and also while searching if the translation is what matched.
    private func shownTranslation(of entry: TranscriptEntry) -> String? {
        guard let translation = entry.translation(in: store.translationTarget) else { return nil }
        if store.showTranslation { return translation }
        return isSearching && !TranscriptSearch.ranges(of: searchQuery, in: translation).isEmpty ? translation : nil
    }

    /// Moves to the next (or previous) paragraph that matches the search, wrapping around.
    private func jump(by offset: Int, in matches: [TranscriptEntry.ID]) {
        matchIndex = (min(matchIndex, matches.count - 1) + offset + matches.count) % matches.count
        scrollTarget = matches[matchIndex]
    }

    private func scrollToFirstMatch(_ proxy: ScrollViewProxy) {
        if isSearching, let id = TranscriptSearch.search(store.session, for: searchQuery)?.firstEntryID {
            proxy.scrollTo(id, anchor: .center)
        } else {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }

    private var statusBar: some View {
        HStack(spacing: 6) {
            switch StatusLine.make(StatusLine.State(store: store)) {
            case .summarizing(let progress):
                ProgressView().controlSize(.small)
                Text("Summarizing \(progress)…")
            case .languagePacksMissing(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(message).lineLimit(2)
                Button("Open Translation Languages") { SystemSettingsLink.openTranslationLanguages() }
                    .controlSize(.small)
            case .problem(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(message).lineLimit(2)
            case .blackHoleFailed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(message).lineLimit(2)
                Button("Try Again") { Task { await store.installBlackHole() } }.controlSize(.small)
            case .languageMismatch(let heard, let fixed):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text("Sounds like \(heard.displayName), but the language is set to \(fixed.displayName). Stop and choose \(heard.displayName) or Automatic.").lineLimit(2)
            case .systemAudioBlocked(let app):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text("\(app) is playing sound, but none of it is being heard. If you can hear it, check Screen & System Audio Recording in Privacy & Security.").lineLimit(2)
                Button("Open Privacy Settings") { SystemSettingsLink.openPrivacy() }.controlSize(.small)
            case .updateAvailable(let version, let url):
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                Text("Earshot \(version) is available.")
                Button("Download") { NSWorkspace.shared.open(url) }
                    .controlSize(.small)
            case .unreadableTranscripts(let files):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text("\(files.count) transcripts couldn't be opened. Their files are kept.").lineLimit(2)
                Button("Show Files") { NSWorkspace.shared.activateFileViewerSelecting(files) }
                    .controlSize(.small)
            case .blockedLink:
                Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                Text("Blocked a link that tried to control recording. To allow such links, turn on Allow Links to Control Recording in Settings.").lineLimit(2)
            case .updateChecked(let message):
                Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
                Text(verbatim: message)
            case .stoppedForSilence(let minutes):
                Image(systemName: "pause.circle").foregroundStyle(.secondary)
                Text("Stopped after \(minutes) minutes without speech · Saved")
            case .ready:
                Text("Ready")
            case .saved:
                Text("Saved")
            case .preparing(let message, let cancellable):
                ProgressView().controlSize(.small)
                Text(message)
                if cancellable {
                    Button("Cancel") { store.cancelImport() }.controlSize(.small)
                }
            case .paused:
                Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                Text("Paused")
            case .listening(let language, let detected):
                Image(systemName: "circle.fill").foregroundStyle(.red).font(.system(size: 8))
                LevelMeters(store: store)
                Text(timerInterval: store.recordingClock.countingFrom...Date.distantFuture, countsDown: false)
                    .monospacedDigit()
                Text(verbatim: "·")
                if detected {
                    Text("Listening · \(language.displayName) (detected)")
                } else {
                    Text("Listening · \(language.displayName)")
                }
            }
            Spacer()
            if isSearching {
                let matches = TranscriptSearch.matchingEntryIDs(in: store.session, for: searchQuery)
                if !matches.isEmpty {
                    Text("\(min(matchIndex, matches.count - 1) + 1) of \(matches.count)").monospacedDigit()
                    ControlGroup {
                        Button("Previous Match", systemImage: "chevron.up") { jump(by: -1, in: matches) }
                            .keyboardShortcut("g", modifiers: [.command, .shift])
                        Button("Next Match", systemImage: "chevron.down") { jump(by: 1, in: matches) }
                            .keyboardShortcut("g", modifiers: .command)
                    }
                    .controlSize(.small)
                    .fixedSize()
                }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

private struct SessionRow: View {
    let session: TranscriptSession
    let isRecording: Bool
    var match: TranscriptSearch.Result? = nil
    var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if isRecording {
                    Image(systemName: "circle.fill").foregroundStyle(.red).font(.system(size: 7))
                }
                Text(session.entries.isEmpty ? String(localized: "New Transcript") : session.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                if session.isStarred == true {
                    Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption2)
                }
                Spacer()
                if let match, match.matchCount > 0 {
                    Text("\(match.matchCount)")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .background(.yellow.opacity(0.45), in: Capsule())
                        .help("\(match.matchCount) matches")
                } else if session.duration > 0 {
                    Text(formatDuration(session.duration))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            if let match {
                Text(TranscriptSearch.highlighted(match.snippet, query: query))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else if !session.entries.isEmpty {
                Text(session.preview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

/// "0:42", "12:05" or "1:02:05".
func formatDuration(_ interval: TimeInterval) -> String {
    let total = max(0, Int(interval))
    let (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60)
    return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
                     : String(format: "%d:%02d", minutes, seconds)
}

private struct EntryView: View {
    let entry: TranscriptEntry
    let text: String
    let translation: String?
    /// Search text to highlight; empty for none.
    var highlight = ""
    let speaker: Speaker
    let sessionStart: Date?
    var isPlaying = false
    /// Plays the paragraph's audio; nil when there is none.
    var onPlay: (() -> Void)?
    /// Everyone in the transcript, for reassigning this paragraph.
    let speakers: [(key: SpeakerKey, speaker: Speaker)]
    let actions: EntryActions

    @State private var isRenaming = false
    @State private var draftName = ""
    @State private var isEditing = false
    @State private var draftText = ""
    @State private var isCorrecting = false
    @State private var heard = ""
    @State private var correct = ""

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
                    VStack(alignment: .leading, spacing: 6) {
                        TextField(speaker.displayName, text: $draftName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                actions.rename(draftName)
                                isRenaming = false
                            }
                        ForEach(actions.suggestedNames, id: \.self) { name in
                            Button(name) {
                                actions.rename(name)
                                isRenaming = false
                            }
                            .buttonStyle(.link)
                        }
                    }
                    .frame(width: 180)
                    .padding(12)
                }
                .contextMenu { speakerMenu }

                Image(systemName: entry.speaker.source.systemImage)
                    .foregroundStyle(.tertiary)
                    .help(entry.speaker.source.label)
                if entry.isHighlighted == true {
                    Button(action: actions.toggleHighlight) {
                        Image(systemName: "star.fill").foregroundStyle(.yellow)
                    }
                    .buttonStyle(.plain)
                    .help("Remove Highlight")
                }
                if let onPlay {
                    Button(action: onPlay) {
                        Label(timestamp, systemImage: isPlaying ? "speaker.wave.2.fill" : "play.fill")
                            .monospacedDigit()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(isPlaying ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .help("Play from here")
                } else {
                    Text(timestamp)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.caption)

            if isCorrecting {
                correctionForm
            }
            if isEditing {
                TextField("Text", text: $draftText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...12)
                Text("Option-Return starts a new line; a blank line splits the paragraph in two.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                HStack {
                    Button("Cancel") { isEditing = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Save") {
                        actions.editText(draftText)
                        isEditing = false
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .controlSize(.small)
            } else {
                Text(TranscriptSearch.highlighted(text, query: highlight))
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let translation, !isEditing {
                Text(TranscriptSearch.highlighted(translation, query: highlight))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let spoken = entry.spokenTranslation {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Button {
                        ReadAloud.shared.speak(spoken, language: ReadAloud.language(of: spoken))
                    } label: {
                        Image(systemName: "speaker.wave.2")
                    }
                    .buttonStyle(.plain)
                    .help("Said aloud to the meeting. Click to hear it on this Mac.")
                    Text(spoken)
                        .textSelection(.enabled)
                }
                .font(.callout)
                .foregroundStyle(.tint)
            }
        }
        .padding(isPlaying ? 6 : 0)
        .background(isPlaying ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6))
        .contextMenu {
            Button(entry.isHighlighted == true ? LocalizedStringKey("Remove Highlight") : LocalizedStringKey("Highlight")) {
                actions.toggleHighlight()
            }
            Button("Edit Text…") {
                draftText = entry.text
                isEditing = true
            }
            Button("Always Correct a Word…") {
                (heard, correct) = ("", "")
                isCorrecting = true
            }
            Menu("Speaker") {
                ForEach(speakers, id: \.key) { key, other in
                    Button(other.displayName) { actions.assign(key) }
                        .disabled(key == entry.speaker)
                }
                Divider()
                Button("New Speaker") { actions.assignToNewSpeaker() }
            }
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text + (translation.map { "\n" + $0 } ?? ""), forType: .string)
            }
            Menu("Read Aloud") {
                Button("Original") { ReadAloud.shared.speak(text, language: entry.language) }
                if let translation {
                    Button("Translation") { ReadAloud.shared.speak(translation, language: entry.translationLanguage ?? .chinese) }
                }
                Divider()
                Button("Stop Reading") { ReadAloud.shared.stop() }
            }
            if let mergeWithPrevious = actions.mergeWithPrevious {
                Button("Merge with Previous Paragraph", action: mergeWithPrevious)
            }
            Divider()
            Button("Delete Paragraph", role: .destructive) { actions.delete() }
        }
    }

    /// A word the recognizer keeps getting wrong ("Kukam" for "Qualcomm"): corrected in this transcript now and in
    /// every later one, as a custom word, without a trip to Settings.
    private var correctionForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Heard as", text: $heard)
                let words = WordReplacements.candidates(in: entry.text)
                if !words.isEmpty {
                    Menu("Pick") {
                        ForEach(words, id: \.self) { word in Button(word) { heard = word } }
                    }
                    .fixedSize()
                }
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                TextField("Correct to", text: $correct)
            }
            .textFieldStyle(.roundedBorder)
            Text("Corrected in this transcript and every later one; edit the list in Settings → Custom Words.")
                .font(.caption)
                .foregroundStyle(.tertiary)
            HStack {
                Button("Cancel") { isCorrecting = false }
                    .keyboardShortcut(.cancelAction)
                Button("Correct") {
                    _ = actions.addCorrection(heard, correct)
                    isCorrecting = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(heard.trimmingCharacters(in: .whitespaces).isEmpty || correct.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
    }

    /// Right-clicking a speaker's name: rename, or merge them into someone else.
    @ViewBuilder private var speakerMenu: some View {
        Button("Rename…") {
            draftName = speaker.name ?? ""
            isRenaming = true
        }
        if speaker.isMe != true {
            Button("This Is Me") { actions.markAsMe() }
        }
        if !actions.suggestedNames.isEmpty {
            Menu("Name As") {
                ForEach(actions.suggestedNames, id: \.self) { name in
                    Button(name) { actions.rename(name) }
                }
            }
        }
        Menu("Merge Into") {
            ForEach(speakers.filter { $0.key != entry.speaker }, id: \.key) { key, other in
                Button(other.displayName) { actions.mergeSpeaker(key) }
            }
        }
    }

    private var timestamp: String {
        formatDuration(entry.startedAt.timeIntervalSince(sessionStart ?? entry.startedAt))
    }
}

/// Words still being recognized, shown in grey until the accurate pass assigns a speaker.
private struct PreviewView: View {
    let source: AudioSource
    let text: String
    let translation: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Listening", systemImage: source.systemImage)
                .font(.caption)
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let translation {
                Text(translation)
                    .font(.body)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// The Chinese summary at the top of a transcript.
struct SummaryCard: View {
    let summary: TranscriptSummary
    let isOutdated: Bool
    let isSummarizing: Bool
    var chapters: [(id: TranscriptEntry.ID, time: String, title: String)] = []
    var onJump: (TranscriptEntry.ID) -> Void = { _ in }
    let onRegenerate: () -> Void
    /// Folded to its first lines by default, as in Otter, so the transcript comes first; remembered.
    @AppStorage("summaryExpanded") private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .foregroundStyle(.secondary)
                        Label("Summary", systemImage: "sparkles").font(.headline)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Hide the summary" : "Show the whole summary")
                Spacer()
                if isOutdated {
                    Text("New content since this summary").font(.caption).foregroundStyle(.orange)
                }
                Button("Regenerate", systemImage: "arrow.clockwise", action: onRegenerate)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Summarize again")
                    .disabled(isSummarizing)
                Button("Copy summary", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(plainText, forType: .string)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }

            if !isExpanded {
                if !summary.overview.isEmpty {
                    Text(summary.overview).lineLimit(2).foregroundStyle(.secondary)
                        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { isExpanded = true } }
                }
            } else {
                details
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var details: some View {
            if !summary.overview.isEmpty {
                Text(summary.overview).textSelection(.enabled)
            }
            if !summary.keyPoints.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(summary.keyPoints, id: \.self) { point in
                        Text("• " + point).textSelection(.enabled)
                    }
                }
            }
            if !chapters.isEmpty {
                Text("Chapters").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(chapters, id: \.id) { chapter in
                        Button { onJump(chapter.id) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(verbatim: chapter.time).monospacedDigit().foregroundStyle(.secondary)
                                Text(chapter.title)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Jump to this chapter")
                    }
                }
            }
            if let actions = summary.actionItems, !actions.isEmpty {
                Text("Action Items").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(actions, id: \.self) { item in
                        Label(item, systemImage: "checkmark.circle").textSelection(.enabled)
                    }
                }
            }
            if !summary.vocabulary.isEmpty {
                Divider()
                Text("Vocabulary").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    ForEach(summary.vocabulary, id: \.term) { term in
                        GridRow {
                            Text(term.term).fontWeight(.medium)
                            Text(term.meaning).foregroundStyle(.secondary)
                        }
                        .textSelection(.enabled)
                    }
                }
            }
    }

    private var plainText: String {
        var parts = [summary.overview]
        parts += summary.keyPoints.map { "• \($0)" }
        if let actions = summary.actionItems, !actions.isEmpty {
            parts.append(String(localized: "Action Items:"))
            parts += actions.map { "☐ \($0)" }
        }
        if !summary.vocabulary.isEmpty {
            parts.append(String(localized: "Vocabulary:"))
            parts += summary.vocabulary.map { "\($0.term)：\($0.meaning)" }
        }
        return parts.joined(separator: "\n")
    }
}

enum MediaPicker {
    /// Asks for an audio or video file to transcribe.
    @MainActor
    static func chooseFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie, .audiovisualContent]
        panel.allowsMultipleSelection = true
        panel.message = String(localized: "Choose audio or video files to transcribe")
        return panel.runModal() == .OK ? panel.urls : []
    }
}

/// Play/pause, position, and speed for transcript audio.
private struct PlayerBar: View {
    let playback: PlaybackController

    var body: some View {
        HStack(spacing: 10) {
            Button("Back 5 seconds", systemImage: "gobackward.5") { playback.skip(by: -5) }
                .labelStyle(.iconOnly)
            Button(playback.isPlaying ? LocalizedStringKey("Pause") : LocalizedStringKey("Play"),
                   systemImage: playback.isPlaying ? "pause.fill" : "play.fill") {
                playback.togglePlayPause()
            }
            .labelStyle(.iconOnly)
            Button("Forward 5 seconds", systemImage: "goforward.5") { playback.skip(by: 5) }
                .labelStyle(.iconOnly)
            Text(formatDuration(playback.position)).monospacedDigit().font(.caption)
            Slider(value: Binding(get: { playback.position }, set: { playback.seek(to: $0) }),
                   in: 0...max(playback.duration, max(playback.position, 1)))
            Text(formatDuration(playback.duration)).monospacedDigit().font(.caption).foregroundStyle(.secondary)
            Menu(String(format: "%g×", playback.rate)) {
                ForEach(PlaybackController.rates, id: \.self) { rate in
                    Button(String(format: "%g×", rate)) { playback.rate = rate }
                }
            }
            .fixedSize()
            Button("Close player", systemImage: "xmark") { playback.stop() }
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

/// The meters for every recording source. Its own view, so ten updates a second redraw only the meters
/// and not the whole window.
private struct LevelMeters: View {
    let store: TranscriptStore

    var body: some View {
        ForEach(AudioSource.allCases, id: \.self) { source in
            if let level = store.levels[source] {
                LevelMeter(level: level, systemImage: source.systemImage).help(source.label)
            }
        }
    }
}

/// A small bar showing how loud a source is, so you can see it is being heard.
private struct LevelMeter: View {
    let level: Float
    let systemImage: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage).font(.caption2)
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(level > 0.9 ? Color.orange : Color.green)
                    .frame(width: 36 * CGFloat(level))
                    .animation(.linear(duration: 0.1), value: level)
            }
            .frame(width: 36, height: 5)
        }
    }
}

/// What can be done to a paragraph.
struct EntryActions {
    var rename: (String) -> Void
    var editText: (String) -> Void
    var assign: (SpeakerKey) -> Void
    var assignToNewSpeaker: () -> Void
    var mergeSpeaker: (SpeakerKey) -> Void
    /// Names to offer when renaming a speaker, such as people invited to the meeting.
    var suggestedNames: [String] = []
    var toggleHighlight: () -> Void
    /// "This Is Me": this paragraph's speaker is the user (the coach reviews them by default).
    var markAsMe: () -> Void = {}
    /// Always correct a misheard word (a custom word); returns how many paragraphs changed.
    var addCorrection: (String, String) -> Int = { _, _ in 0 }
    var delete: () -> Void
    /// Nil for the first paragraph.
    var mergeWithPrevious: (() -> Void)? = nil
}

/// Who talked how much: a bar split by speaker, with percentages.
private struct TalkTimeBar: View {
    let shares: [(key: SpeakerKey, speaker: Speaker, share: Double)]
    let stats: () -> [SpeakerStats]
    @State private var showStats = false

    var body: some View {
        Button { showStats = true } label: { bar }
            .buttonStyle(.plain)
            .help("Estimated share of talking time; click for speaking stats")
            .popover(isPresented: $showStats, arrowEdge: .bottom) { SpeakerStatsView(stats: stats()) }
    }

    private var bar: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(shares, id: \.key) { share in
                        share.speaker.color
                            .frame(width: max(2, (geometry.size.width - CGFloat(shares.count - 1) * 2) * share.share))
                    }
                }
            }
            .frame(height: 6)
            .clipShape(Capsule())
            HStack(spacing: 12) {
                ForEach(shares, id: \.key) { share in
                    HStack(spacing: 4) {
                        Circle().fill(share.speaker.color).frame(width: 7, height: 7)
                        Text(verbatim: "\(share.speaker.displayName) \(Int((share.share * 100).rounded()))%")
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

/// A table of how each person spoke.
struct SpeakerStatsView: View {
    let stats: [SpeakerStats]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Speaking Stats").font(.headline)
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("Speaker").gridColumnAlignment(.leading)
                    Text("Talking")
                    Text("Turns")
                    Text("Words")
                    Text("Longest Turn")
                    Text("Questions")
                    Text("Fillers")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                Divider()
                ForEach(stats, id: \.key) { item in
                    GridRow {
                        HStack(spacing: 4) {
                            Circle().fill(item.speaker.color).frame(width: 7, height: 7)
                            Text(item.speaker.displayName)
                        }
                        Text(verbatim: "\(Int((item.share * 100).rounded()))%")
                        Text(verbatim: "\(item.turns)")
                        Text(item.countsCharacters ? "\(item.words) characters" : "\(item.words) words")
                        Text(verbatim: "\(item.longestTurn)")
                        Text(verbatim: "\(item.questions)")
                        Text(verbatim: item.fillers == 0 ? "0" : "\(item.fillers) (\(item.fillerRate.formatted(.number.precision(.fractionLength(1))))/100)")
                    }
                    .monospacedDigit()
                }
            }
            Text("Fillers are words like “um”, “えーと”, and “嗯”; the number in brackets is per 100 words. Talking time is estimated from how much was said.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 560)
    }
}

/// Labels under the toolbar icons, so every button says what it does, unless the user picks otherwise
/// (right-click the toolbar: Icon and Text, Icon Only, Text Only). The toolbar doesn't keep that choice across
/// launches by itself, and setting it only on the first launch left a tester with bare icons from the second.
enum ToolbarDisplay {
    static let key = "toolbarDisplayMode"

    static func mode(defaults: UserDefaults = .standard) -> NSToolbar.DisplayMode {
        guard let raw = defaults.object(forKey: key) as? Int, let mode = NSToolbar.DisplayMode(rawValue: UInt(raw)),
              mode != .default else { return .iconAndLabel }
        return mode
    }

    static func save(_ mode: NSToolbar.DisplayMode, defaults: UserDefaults = .standard) {
        defaults.set(Int(mode.rawValue), forKey: key)
    }
}

private struct ToolbarLabelsByDefault: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ToolbarDisplayView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Applies the saved display mode once the window has its toolbar, and saves the user's changes.
final class ToolbarDisplayView: NSView {
    private let defaults: UserDefaults
    private var observation: NSKeyValueObservation?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observation = nil
        guard window != nil else { return }
        // SwiftUI adds the toolbar after the view is in the window.
        DispatchQueue.main.async { [weak self] in
            guard let self, let toolbar = window?.toolbar else { return }
            toolbar.displayMode = ToolbarDisplay.mode(defaults: defaults)
            observation = toolbar.observe(\.displayMode, options: [.new]) { [weak self] toolbar, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    ToolbarDisplay.save(toolbar.displayMode, defaults: self.defaults)
                }
            }
        }
    }
}

