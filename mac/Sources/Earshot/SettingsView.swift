import Carbon.HIToolbox
import SwiftUI

/// The Settings window (⌘,).
struct SettingsView: View {
    @Bindable var store: TranscriptStore

    var body: some View {
        VStack(spacing: 0) {
            if !store.isIdle {
                Label("Stop recording to change settings", systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
            TabView {
                GeneralSettings(store: store)
                    .tabItem { Label("General", systemImage: "gearshape") }
                AudioSettings(store: store)
                    .tabItem { Label("Audio", systemImage: "mic") }
                SpokenTranslationSettings(store: store)
                    .tabItem { Label("Speak to Meeting", systemImage: "person.wave.2") }
                SubtitleSettings()
                    .tabItem { Label("Subtitles", systemImage: "captions.bubble") }
                ClaudeSettings(store: store)
                    .tabItem { Label("AI", systemImage: "sparkle") }
                VocabularySettings(store: store)
                    .tabItem { Label("Custom Words", systemImage: "character.book.closed") }
                StorageSettings(store: store)
                    .tabItem { Label("Models & Storage", systemImage: "internaldrive") }
            }
            .frame(width: 560)
            .disabled(!store.isIdle)
        }
    }
}

private struct GeneralSettings: View {
    @Bindable var store: TranscriptStore
    @AppStorage("cleanTranscript") private var clean = false
    @State private var launchesAtLogin = AppPresence.launchesAtLogin
    @State private var loginError: String?
    @AppStorage(AppPresence.showInDockKey) private var showInDock = true
    @State private var calendarDenied = false
    @AppStorage(MenuBarLabel.showsTimeKey) private var menuBarShowsTime = true

    var body: some View {
        Form {
            InterfaceLanguageMenu(store: store)
            Picker("Spoken Language", selection: $store.languageChoice) {
                LanguageOptions(detected: nil)
            }
            LabeledContent("Automatic Detects") {
                Menu(store.automaticLanguages.map(\.displayName).joined(separator: ", ")) { AutomaticLanguageToggles(store: store) }
                    .fixedSize()
            }
            Toggle("Translate", isOn: $store.showTranslation)
            Picker("Translate Into", selection: $store.translationTarget) {
                ForEach(TranscriptionLanguage.translationTargets) { language in
                    Text(verbatim: language.displayName).tag(language)
                }
            }
            Toggle("Summarize When Recording Stops", isOn: $store.summarizeWhenDone)
                .help("Write a summary with Apple's on-device model after recording or importing (needs Apple Intelligence)")
            if store.summarizeWhenDone, let reason = store.summaryUnavailable {
                Label(reason.message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle("Clean", isOn: $clean)
            Toggle("Save Audio for Playback", isOn: $store.saveAudio)
            Toggle("Check for Updates Automatically", isOn: $store.checkForUpdates)
                .help("Once a day, look on GitHub for a newer version and offer it at the bottom of the window.")
            Toggle("Open at Login", isOn: $launchesAtLogin)
                .onChange(of: launchesAtLogin) {
                    loginError = AppPresence.setLaunchesAtLogin(launchesAtLogin)
                    launchesAtLogin = AppPresence.launchesAtLogin
                }
            if let loginError {
                Text(loginError).font(.caption).foregroundStyle(.orange)
            }
            Toggle("Recording Time in Menu Bar", isOn: $menuBarShowsTime)
            Toggle("Show in Dock", isOn: $showInDock)
                .onChange(of: showInDock) { AppPresence.applyDockPreference() }
                .help("When off, Earshot lives in the menu bar only")
            Toggle("Name Transcripts After Calendar Meetings", isOn: $store.nameFromCalendar)
                .onChange(of: store.nameFromCalendar) {
                    guard store.nameFromCalendar, !EventKitCalendar.hasAccess else { return }
                    Task {
                        calendarDenied = !(await EventKitCalendar.requestAccess())
                        if calendarDenied { store.nameFromCalendar = false }
                    }
                }
                .help("Use the title of the meeting in your calendar, and offer the people invited as speaker names")
            if calendarDenied {
                Text("Earshot can't read your calendars. Allow it in System Settings → Privacy & Security → Calendars.")
                    .font(.caption).foregroundStyle(.orange)
            }
            Toggle("Offer to Transcribe Meetings", isOn: $store.detectMeetings)
                .help("When Zoom, Teams, FaceTime, or another meeting app starts using the microphone, offer to start transcribing")
            Section("Shortcuts from Any App") {
                ForEach(GlobalHotKey.Action.allCases) { action in
                    LabeledContent { ShortcutRecorder(action: action) } label: { Text(action.title) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct AudioSettings: View {
    @Bindable var store: TranscriptStore

    var body: some View {
        Form {
            Section("Microphone") {
                Toggle("Transcribe Microphone", isOn: $store.captureMicrophone)
                MicrophonePicker(store: store).pickerStyle(.menu)
                Toggle("Remove Speaker Echo", isOn: $store.removeSpeakerEcho)
                VoiceProfileButton(store: store)
            }
            Section("System Audio") {
                Toggle("Transcribe audio playing on this Mac", isOn: $store.captureSystemAudio)
                SystemAudioAppPicker(store: store).pickerStyle(.menu)
            }
            Section {
                Toggle("Recognize People by Voice", isOn: $store.recognizeVoices)
                ForEach(store.voiceLibrary.voices) { voice in
                    LabeledContent(voice.name) {
                        Button("Forget", role: .destructive) { store.voiceLibrary.forget(voice.id) }
                    }
                }
            } header: {
                Text("People")
            } footer: {
                Text("When you name a speaker, Earshot remembers their voice (only a voiceprint, no audio) and names them in later transcripts. Needs saved audio.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("Stop When Nobody Speaks For", selection: $store.autoStopMinutes) {
                    Text("Never").tag(0)
                    ForEach([5, 15, 30, 60], id: \.self) { minutes in
                        Text("\(minutes) minutes").tag(minutes)
                    }
                }
            } footer: {
                Text("Saves you from recording for hours after a meeting ends.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Optional AI features: Claude through an API key, or the user's Claude or ChatGPT subscription
/// through the Claude Code or Codex command-line tool.
struct ClaudeSettings: View {
    @Bindable var store: TranscriptStore
    @State private var key = ""
    @State private var keychainFailed = false
    @State private var testResult: String?
    @State private var isTesting = false

    /// A model Codex no longer lists is marked: requests fall back to Codex's own setting.
    private func codexModelLabel(_ model: String) -> Text {
        store.isCodexModelUsable(model) ? Text(verbatim: model) : Text("\(model) (not available)")
    }

    /// The models the user's Codex lists, plus the one chosen if it isn't among them (typed by hand, or since removed).
    private func codexModels(including chosen: String) -> [String] {
        let listed = CodexModels.available()
        return chosen.isEmpty || listed.contains(chosen) ? listed : [chosen] + listed
    }

    private var isReady: Bool { store.aiClient != nil }

    var body: some View {
        Form {
            Section {
                Picker("Use", selection: $store.aiBackend) {
                    ForEach(AIBackend.allCases) { Text(verbatim: $0.title).tag($0) }
                }
                if store.aiBackend != .codex {
                    Picker("Model", selection: $store.claudeModel) {
                        ForEach(ClaudeClient.Model.allCases) { Text(verbatim: $0.title).tag($0) }
                    }
                } else {
                    Picker("Model", selection: $store.codexModel) {
                        Text("Codex Setting").tag("")
                        ForEach(codexModels(including: store.codexModel), id: \.self) { codexModelLabel($0).tag($0) }
                    }
                }
                switch store.aiBackend {
                case .apiKey: apiKeyRows
                case .claudeCode, .codex: toolStatus
                }
                HStack {
                    Button("Test") { test() }
                        .disabled(!isReady || isTesting)
                    if isTesting { ProgressView().controlSize(.small) }
                    if let testResult { Text(testResult).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
            } footer: {
                Text(footer).foregroundStyle(.secondary)
            }
            Section {
                if store.aiBackend == .codex {
                    Picker("Model", selection: $store.replyCodexModel) {
                        Text("Same as Above").tag("")
                        ForEach(codexModels(including: store.replyCodexModel), id: \.self) { codexModelLabel($0).tag($0) }
                    }
                } else {
                    Picker("Model", selection: $store.replyClaudeModel) {
                        Text("Same as Above").tag(ClaudeClient.Model?.none)
                        ForEach(ClaudeClient.Model.allCases) { Text(verbatim: $0.title).tag(ClaudeClient.Model?.some($0)) }
                    }
                }
            } header: {
                Text("Reply Suggestions")
            } footer: {
                Text("Suggestions need to arrive while the other side waits, so they use a quick model of their own: Claude Haiku, or for Codex a fast model at low effort (about 3.5 s instead of 5–7 s). \"Same as Above\" uses the model chosen above. Some Codex models aren't available with a ChatGPT account; then the suggestion panel shows Codex's message.")
                    .foregroundStyle(.secondary)
            }
            .disabled(!isReady)
            Section {
                Toggle("Polish Translations", isOn: $store.polishWithClaude)
                Toggle("Summaries and Questions", isOn: $store.useClaudeForAI)
            } footer: {
                Text("Optional and off by default. Polishing: Apple's on-device translation still appears first; once a paragraph is finished, it and the paragraphs before it are sent to the AI, and its better translation replaces Apple's. Summaries and questions (also chapter titles, Ask All Transcripts, the speaking coach, and reply suggestions): the transcript is sent to the AI instead of Apple's on-device model.")
                    .foregroundStyle(.secondary)
            }
            .disabled(!isReady)
        }
        .formStyle(.grouped)
        .onChange(of: store.aiBackend) { testResult = nil }
    }

    @ViewBuilder private var apiKeyRows: some View {
        SecureField("API Key", text: $key, prompt: Text(verbatim: "sk-ant-…"))
            .onSubmit(saveKey)
        HStack {
            Button("Save Key", action: saveKey)
                .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
            if !(store.claudeAPIKey ?? "").isEmpty {
                if !keychainFailed {
                    Label("Key saved in the keychain", systemImage: "checkmark.seal").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Remove Key", role: .destructive) {
                    ClaudeKeychain.save("")
                    store.claudeAPIKey = nil
                }
            }
        }
        if keychainFailed {
            Text("The keychain didn't accept the key, so it is only kept until Earshot quits.")
                .font(.caption).foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var toolStatus: some View {
        let name = store.aiBackend == .codex ? "codex" : "claude"
        if let url = store.findTool(store.aiBackend) {
            LabeledContent("Found") {
                Text(verbatim: url.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        } else {
            Label("“\(name)” isn't installed. Install it and sign in once in Terminal, then come back.",
                  systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    private var footer: String {
        switch store.aiBackend {
        case .apiKey:
            String(localized: "Uses your own API key from console.anthropic.com, which Anthropic bills per use.")
        case .claudeCode:
            String(localized: "Runs the Claude Code tool on this Mac, signed in with your Claude subscription: no API key and no extra cost, but each request takes a few seconds and counts against your plan's usage limits.")
        case .codex:
            String(localized: "Runs the Codex tool on this Mac, signed in with your ChatGPT subscription: no API key and no extra cost, but each request takes several seconds and counts against your plan's usage limits.")
        }
    }

    private func test() {
        guard let client = store.aiClient else { return }
        isTesting = true
        testResult = nil
        let start = Date.now
        Task {
            do {
                let reply = try await client.complete(system: "Reply with exactly one word.", prompt: "Say OK.", maxTokens: 20)
                let seconds = Date.now.timeIntervalSince(start)
                testResult = String(localized: "Works (\(reply.prefix(20)), \(seconds.formatted(.number.precision(.fractionLength(1)))) s)")
            } catch {
                testResult = error.localizedDescription
            }
            isTesting = false
        }
    }

    private func saveKey() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        keychainFailed = !ClaudeKeychain.save(trimmed)
        store.claudeAPIKey = trimmed
        key = ""
    }
}

private struct SpokenTranslationSettings: View {
    @Bindable var store: TranscriptStore

    var body: some View {
        Form {
            Section {
                SpokenTranslationMenu(store: store)
            } footer: {
                Text("In some places, such as Washington and California, everyone on a call must know it is recorded or transcribed. Say Introduction tells them at the start of a call; following the law where you and they are is your responsibility.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct SubtitleSettings: View {
    @AppStorage("subtitleFontSize") private var fontSize = 24.0
    @AppStorage("subtitleShowsOriginal") private var showsOriginal = true
    @AppStorage(SubtitleStyle.opacityKey) private var backgroundOpacity = SubtitleStyle.defaultOpacity
    @AppStorage(SubtitleStyle.linesKey) private var maxLines = SubtitleStyle.defaultLines
    @AppStorage(SubtitleStyle.speakerDotKey) private var showsSpeakerDot = true
    @AppStorage(SubtitleStyle.historyKey) private var historyCount = 0

    var body: some View {
        Form {
            LabeledContent("Text Size") {
                Slider(value: $fontSize, in: 14...56, step: 2) { Text(verbatim: "\(Int(fontSize)) pt") }
            }
            LabeledContent("Background") {
                Slider(value: $backgroundOpacity, in: 0...1) { Text(verbatim: "\(Int(backgroundOpacity * 100))%") }
            }
            Picker("Lines per Caption", selection: $maxLines) {
                ForEach(1...3, id: \.self) { Text(verbatim: "\($0)").tag($0) }
            }
            Picker("Earlier Sentences", selection: $historyCount) {
                Text("None").tag(0)
                ForEach(1...2, id: \.self) { Text(verbatim: "\($0)").tag($0) }
            }
            .help("Keep the last sentences visible above the caption, dimmer, so you can catch up")
            Toggle("Show original", isOn: $showsOriginal)
            Toggle("Show Speaker", isOn: $showsSpeakerDot)
                .help("A coloured dot for each speaker, with their name once they have one")
        }
        .formStyle(.grouped)
    }
}

/// Corrections for names and terms the recognizer keeps getting wrong.
struct VocabularySettings: View {
    @Bindable var store: TranscriptStore
    @State private var selection: WordReplacement.ID?
    @State private var appliedCount: Int?

    var body: some View {
        Form {
            Section {
                Table($store.wordReplacements, selection: $selection) {
                    TableColumn("Heard as") { $item in TextField("Heard as", text: $item.find).labelsHidden() }
                    TableColumn("Replace with") { $item in TextField("Replace with", text: $item.replace).labelsHidden() }
                }
                .frame(minHeight: 160)
                HStack {
                    Button("Add", systemImage: "plus") {
                        let item = WordReplacement(find: "", replace: "")
                        store.wordReplacements.append(item)
                        selection = item.id
                    }
                    Button("Remove", systemImage: "minus") {
                        store.wordReplacements.removeAll { $0.id == selection }
                        selection = nil
                    }
                    .disabled(selection == nil)
                    Spacer()
                    Button("Apply to Open Transcript") { appliedCount = store.applyWordReplacementsToTranscript() }
                        .disabled(store.wordReplacements.isEmpty || store.session.entries.isEmpty)
                }
                .labelStyle(.iconOnly)
                if let appliedCount {
                    Text("Changed \(appliedCount) paragraphs.").foregroundStyle(.secondary)
                }
            } footer: {
                Text("Each finished sentence is corrected as it is transcribed, for example a name the recognizer keeps writing wrong. Capitals don't matter; English words only match whole.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct StorageSettings: View {
    let store: TranscriptStore
    @State private var models: [Storage.Model] = []
    @State private var transcriptBytes: Int64 = 0
    @State private var pendingDelete: Storage.Model?

    @State private var exportError: String?

    private func chooseNotesFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose a folder for a Markdown copy of every transcript")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        store.notesFolder = folder.path(percentEncoded: false)
    }

    private func exportAll() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Export")
        panel.message = String(localized: "Choose a folder for the Markdown files")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            try TranscriptExporter.exportAll(store.library.sessions, to: folder,
                                             clean: UserDefaults.standard.bool(forKey: "cleanTranscript"), target: store.translationTarget)
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch {
            exportError = error.localizedDescription
        }
    }

    var body: some View {
        Form {
            Section("Models") {
                if models.isEmpty {
                    Text("No models downloaded yet. They download the first time they are needed.")
                        .foregroundStyle(.secondary)
                }
                ForEach(models) { model in
                    LabeledContent {
                        HStack {
                            Text(verbatim: Storage.format(model.bytes)).monospacedDigit().foregroundStyle(.secondary)
                            Button("Delete…", role: .destructive) { pendingDelete = model }
                        }
                    } label: {
                        Text(verbatim: model.purpose)
                    }
                }
                Button("Show Models in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Storage.modelsDirectory])
                }
                Picker("Download Models From", selection: Bindable(store).modelSource) {
                    ForEach(ModelSource.allCases) { source in Text(source.label).tag(source) }
                }
                Text("Automatic uses hf-mirror.com in mainland China, where Hugging Face is slow or blocked, and Hugging Face elsewhere. If a download fails, the other one is tried.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Recordings") {
                Picker("Keep Recordings", selection: Bindable(store).keepRecordingsDays) {
                    Text("Forever").tag(0)
                    Text("30 Days").tag(30)
                    Text("90 Days").tag(90)
                    Text("1 Year").tag(365)
                }
                Text("Older recordings are deleted; their transcripts stay.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Transcripts") {
                LabeledContent("Transcripts and Recordings") {
                    Text(verbatim: Storage.format(transcriptBytes)).monospacedDigit().foregroundStyle(.secondary)
                }
                Button("Show Transcripts in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([store.library.directory])
                }
                Button("Export All as Markdown…") { exportAll() }
                    .disabled(store.library.sessions.isEmpty)
                    .help("Save every transcript as a Markdown file in a folder, for backup or a notes app")
            }
            Section {
                if let folder = store.notesFolder {
                    LabeledContent("Notes Folder") {
                        Text(verbatim: folder.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    HStack {
                        Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: folder)) }
                        Button("Change…") { chooseNotesFolder() }
                        Spacer()
                        Button("Stop Saving") { store.notesFolder = nil }
                    }
                } else {
                    Button("Keep Notes in a Folder…") { chooseNotesFolder() }
                }
                if let error = store.notesSyncError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            } footer: {
                Text("Every transcript is saved as a Markdown file in this folder (for example an Obsidian vault or a folder in iCloud Drive) and kept up to date when recording stops, after summaries and edits, and when renamed or deleted. Earshot rewrites these files, so edit transcripts in Earshot.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .alert("Export Failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
        .confirmationDialog("Delete this model?", isPresented: .constant(pendingDelete != nil), presenting: pendingDelete) { model in
            Button("Delete", role: .destructive) {
                try? Storage.delete(model)
                pendingDelete = nil
                refresh()
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { _ in
            Text("It will be downloaded again the next time it is needed.")
        }
    }

    private func refresh() {
        models = Storage.models()
        transcriptBytes = Storage.size(of: store.library.directory)
    }
}

/// Shows a global shortcut; click, then press new keys to change it (Esc cancels).
struct ShortcutRecorder: View {
    let action: GlobalHotKey.Action
    @State private var shortcut: GlobalHotKey.Shortcut?
    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var conflict: GlobalHotKey.Action?
    @State private var taken = false

    var body: some View {
        HStack(spacing: 6) {
            if let conflict {
                Text("Used for “\(String(localized: conflict.title))”").font(.caption).foregroundStyle(.orange)
            } else if taken {
                Text("Taken by another app").font(.caption).foregroundStyle(.orange)
            }
            Button {
                isRecording ? stopRecording() : startRecording()
            } label: {
                Text(isRecording ? String(localized: "Press keys…") : (shortcut ?? action.shortcut()).display)
                    .monospaced()
                    .frame(minWidth: 90)
            }
            if (shortcut ?? action.shortcut()) != action.defaultShortcut {
                Button("Reset", systemImage: "arrow.uturn.backward") {
                    action.save(nil)
                    shortcut = action.defaultShortcut
                    HotKeys.reload()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Use the default shortcut")
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private func startRecording() {
        isRecording = true
        conflict = nil
        HotKeys.suspend()   // or pressing a combination already in use would run that action instead
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            let recorded = GlobalHotKey.Shortcut(
                keyCode: UInt32(event.keyCode),
                modifiers: GlobalHotKey.Shortcut.carbonModifiers(event.modifierFlags),
                keyName: (event.charactersIgnoringModifiers ?? "").uppercased())
            guard recorded.isUsable, !recorded.keyName.isEmpty else { return nil }
            if let other = action.conflict(with: recorded) {
                conflict = other
                stopRecording()
                return nil
            }
            action.save(recorded)
            shortcut = recorded
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        let wasRecording = isRecording
        monitor = nil
        isRecording = false
        if wasRecording { HotKeys.reload() }
        taken = HotKeys.unregistered.contains(action)
    }
}
