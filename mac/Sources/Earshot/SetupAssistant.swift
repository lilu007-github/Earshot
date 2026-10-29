import AVFoundation
import FluidAudio
import SwiftUI
import Translation

/// The first-run setup: the things a new user otherwise discovers one failure at a time (a friend testing
/// the app found each of them): the usual language, permissions, translation language packs, the models,
/// and whether Apple Intelligence is available. Each step checks the current state and offers the fix.
enum SetupAssistant {
    static let key = "didFinishSetup"

    static func shouldShow(_ defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: key)
    }

    static func markDone(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: key)
    }

    /// Set the first time the assistant is shown on its own, after the welcome sheet. Offered but not finished
    /// (the user quit in the middle), it comes back at the next launch; existing users, to whom it was never
    /// offered, aren't bothered. It used to come back only through Help → Setup Assistant.
    static let offeredKey = "setupOffered"

    static func markOffered(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: offeredKey)
    }

    static func shouldResume(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: offeredKey) && shouldShow(defaults)
    }

    enum Step: Int, CaseIterable, Identifiable {
        case language, permissions, translation, models, appleIntelligence
        var id: Int { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .language: "Languages"
            case .permissions: "Permissions"
            case .translation: "Translation"
            case .models: "Models"
            case .appleIntelligence: "Summaries"
            }
        }
    }

    /// A translation Apple has to be able to do: from a language the user may hear to the translation language.
    struct Pair: Hashable, Identifiable {
        let source: TranscriptionLanguage
        let target: TranscriptionLanguage
        var id: String { source.rawValue + "→" + target.rawValue }
    }

    /// The language packs translation will need. With Automatic, the common languages (English, Chinese,
    /// Japanese) all translate into the target; with one language chosen, just that one.
    static func translationPairs(spoken: TranscriptionLanguage?, target: TranscriptionLanguage) -> [Pair] {
        let sources: [TranscriptionLanguage] = spoken.map { [$0] } ?? [.english, .chinese, .japanese]
        return sources.filter { $0 != target }.map { Pair(source: $0, target: target) }
    }

    /// A model the chosen language needs before the first recording.
    enum Model: Hashable, Identifiable {
        case speakers
        case recognition(TranscriptionLanguage)
        var id: String { name }

        var name: String {
            switch self {
            case .speakers: String(localized: "Speaker separation (Sortformer)")
            case .recognition(let language): language.modelName
            }
        }

        var size: String {
            switch self {
            case .speakers: ModelCatalog.sortformer.sizeText
            case .recognition(let language): language.modelSize
            }
        }

        /// What the folder of the model on disk starts with.
        var folderPrefix: String {
            switch self {
            case .speakers: "sortformer"
            case .recognition(let language): Storage.modelFolderPrefix(for: language)
            }
        }

        func isDownloaded(in directory: URL = Storage.modelsDirectory) -> Bool {
            Storage.models(in: directory).contains { $0.folder.lastPathComponent.lowercased().hasPrefix(folderPrefix) && $0.bytes > 0 }
        }

        /// Downloads (if needed) and loads the model, as the first recording would.
        func load(progress: @escaping ProgressHandler) async throws {
            switch self {
            case .speakers: _ = try await ModelLibrary.shared.sortformerModels(progress: progress)
            case .recognition(let language): _ = try await ModelLibrary.shared.recognizer(for: language, progress: progress)
            }
        }
    }

    /// Speaker separation, plus the recognition model for the language. Automatic detects the language with
    /// SenseVoice (the Chinese model) and reads English again with Parakeet, the most common case.
    static func models(spoken: TranscriptionLanguage?) -> [Model] {
        let languages: [TranscriptionLanguage] = spoken.map { [$0] } ?? [.chinese, .english]
        return [.speakers] + languages.map(Model.recognition)
    }
}

/// The setup assistant's window: one step per page, each showing what's already fine and what needs doing.
struct SetupAssistantView: View {
    @Bindable var store: TranscriptStore
    @Environment(\.dismiss) private var dismiss
    @State private var step: SetupAssistant.Step

    init(store: TranscriptStore, step: SetupAssistant.Step = .language) {
        self.store = store
        _step = State(initialValue: step)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(SetupAssistant.Step.allCases) { item in
                    Text(item.title)
                        .font(.callout.weight(item == step ? .semibold : .regular))
                        .foregroundStyle(item == step ? .primary : .secondary)
                    if item != SetupAssistant.Step.allCases.last {
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.bottom, 18)

            Group {
                switch step {
                case .language: LanguageStep(store: store)
                case .permissions: PermissionsStep(store: store)
                case .translation: TranslationStep(store: store)
                case .models: ModelsStep(store: store)
                case .appleIntelligence: AppleIntelligenceStep(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                Button("Skip Setup") { finish() }
                Spacer()
                if step != .language {
                    Button("Back") { step = SetupAssistant.Step(rawValue: step.rawValue - 1) ?? .language }
                }
                if let next = SetupAssistant.Step(rawValue: step.rawValue + 1) {
                    Button("Next") { step = next }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Done") { finish() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(28)
        .frame(width: 600, height: 480)
    }

    private func finish() {
        SetupAssistant.markDone()
        dismiss()
    }
}

private struct StepHeader: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title2.bold())
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 14)
    }
}

/// One thing to check: a mark for its state, what it is, and an action when it needs one.
private struct CheckRow<Action: View>: View {
    enum State { case done, needed, unavailable, working }
    let state: State
    let title: String
    var detail: String?
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                switch state {
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .needed: Image(systemName: "circle").foregroundStyle(.secondary)
                case .unavailable: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                case .working: ProgressView().controlSize(.small)
                }
            }
            .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                if let detail {
                    Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            action
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 1. Languages

private struct LanguageStep: View {
    @Bindable var store: TranscriptStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StepHeader(title: "What do your meetings mostly sound like?",
                       detail: "Choose the language you usually hear. One language is the most accurate and the fastest; Automatic is for conversations that mix languages. You can change it any time before recording.")
            Form {
                Section {
                    Picker("Spoken Language", selection: $store.languageChoice) {
                        LanguageOptions(detected: nil)
                    }
                    if store.languageChoice == nil {
                        LabeledContent("Automatic Detects") {
                            Menu(store.automaticLanguages.map(\.displayName).joined(separator: ", ")) {
                                AutomaticLanguageToggles(store: store)
                            }
                            .fixedSize()
                        }
                    }
                } footer: {
                    Text("Listening to English with Chinese selected runs the words together and leaves them untranslated: pick the language people actually speak.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Translate", isOn: $store.showTranslation)
                    TranslationTargetPicker("Translate Into", selection: $store.translationTarget)
                    .disabled(!store.showTranslation)
                    ReadTranslationsAloudToggle(store: store)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
        }
    }
}

// MARK: - 2. Permissions

private struct PermissionsStep: View {
    let store: TranscriptStore
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @AppStorage("setupAskedSystemAudio") private var askedSystemAudio = false
    @State private var asking = false
    /// What the last test capture found; nil before any.
    @State private var verdict: SystemAudioCheck.Verdict?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StepHeader(title: "Allow Earshot to listen",
                       detail: "Earshot needs the microphone to hear you, and system audio recording to hear what this Mac plays: the other side of a call, a meeting, or a video. Nothing leaves this Mac.")
            CheckRow(state: microphone == .authorized ? .done : microphone == .notDetermined ? .needed : .unavailable,
                     title: String(localized: "Microphone"),
                     detail: microphone == .denied || microphone == .restricted
                        ? String(localized: "Turned off. Turn it on in System Settings → Privacy & Security → Microphone.") : nil) {
                switch microphone {
                case .notDetermined:
                    Button("Allow…") {
                        Task {
                            _ = await AVCaptureDevice.requestAccess(for: .audio)
                            microphone = AVCaptureDevice.authorizationStatus(for: .audio)
                        }
                    }
                case .denied, .restricted:
                    Button("Open Privacy Settings") { SystemSettingsLink.openPrivacy() }
                default: EmptyView()
                }
            }
            CheckRow(state: asking ? .working : verdict == .heard ? .done : verdict == .blocked ? .unavailable
                        : askedSystemAudio ? .done : .needed,
                     title: String(localized: "System audio recording"),
                     detail: systemAudioDetail) {
                if !askedSystemAudio {
                    Button("Allow…") { askForSystemAudio() }.disabled(asking)
                } else {
                    if verdict != .heard { Button("Open Privacy Settings") { SystemSettingsLink.openPrivacy() } }
                    Button("Check Again") { askForSystemAudio() }.disabled(asking)
                }
            }
            CheckRow(state: BlackHoleInstaller.isInstalled || store.blackHoleInstall == .installed ? .done : .needed,
                     title: String(localized: "Virtual microphone for Speak to Meeting (optional)"),
                     detail: String(localized: "BlackHole lets meeting apps hear your translated words. Skip it if you only want transcripts and subtitles.")) {
                if !BlackHoleInstaller.isInstalled, store.blackHoleInstall == .idle {
                    Button("Install…") { Task { await store.installBlackHole() } }
                }
            }
            if !BlackHoleInstaller.isInstalled, store.blackHoleInstall != .idle {
                InstallBlackHoleButton(store: store).font(.caption)
            }
        }
    }

    private var systemAudioDetail: String? {
        switch verdict {
        case .heard:
            String(localized: "Working: what this Mac plays is heard.")
        case .blocked:
            String(localized: "Sound was playing, but none of it was heard. If you could hear it, turn on Earshot in System Settings → Privacy & Security → Screen & System Audio Recording, then check again.")
        case .unknown, nil:
            askedSystemAudio
                ? String(localized: "Asked. Play something on this Mac and click Check Again to make sure it is heard; if you clicked Don't Allow, turn on Earshot in System Settings → Privacy & Security → Screen & System Audio Recording.")
                : nil
        }
    }

    /// macOS has no way to ask for system audio recording up front, or to tell whether it was allowed:
    /// starting a capture for a moment brings up its question. The capture also listens: sound heard means
    /// the permission is on; an app playing but nothing heard means it is off (`SystemAudioCheck.verdict`),
    /// except on the first ask, when the question itself swallows the audio.
    private func askForSystemAudio() {
        asking = true
        let firstAsk = !askedSystemAudio
        let capture = SystemAudioCapture()
        let heard = SoundFlag()
        let converter = PCMConverter.float16kMono()
        let playingBefore = SystemAudioCheck.playingApp(AudioProcesses.playingApps(), app: nil) != nil
        try? capture.start { buffer in
            if let samples = converter.samples(from: buffer) { heard.note(level: AudioLevel.meter(samples)) }
        }
        Task {
            try? await Task.sleep(for: .seconds(3))
            let playing = playingBefore || SystemAudioCheck.playingApp(AudioProcesses.playingApps(), app: nil) != nil
            capture.stop()
            verdict = SystemAudioCheck.verdict(heard: heard.heard, playing: playing, firstAsk: firstAsk)
            asking = false
            askedSystemAudio = true
        }
    }
}

// MARK: - 3. Translation

private struct TranslationStep: View {
    let store: TranscriptStore
    @State private var status: [SetupAssistant.Pair: LanguageAvailability.Status] = [:]
    /// The pair whose language packs Apple's download window is showing.
    @State private var downloading: TranslationSession.Configuration?

    private var pairs: [SetupAssistant.Pair] {
        store.showTranslation ? SetupAssistant.translationPairs(spoken: store.languageChoice, target: store.translationTarget) : []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StepHeader(title: "Translation language packs",
                       detail: "Translation runs on this Mac with Apple's translation, which needs a language pack for each language. They download once and are shared with other apps.")
            if pairs.isEmpty {
                Text(store.showTranslation ? "Nothing to download: you hear the language translations are written in."
                                           : "Translation is off, so no language packs are needed.")
                    .foregroundStyle(.secondary)
            }
            ForEach(pairs) { pair in
                let state = status[pair]
                CheckRow(state: state == .installed ? .done : state == .unsupported ? .unavailable : state == nil ? .working : .needed,
                         title: "\(pair.source.displayName) → \(pair.target.displayName)",
                         detail: state == .unsupported ? String(localized: "Apple can't translate this pair directly; Earshot goes through English.") : nil) {
                    if state == .supported {
                        Button("Download…") {
                            downloading = TranslationSession.Configuration(source: Locale.Language(identifier: pair.source.translationCode),
                                                                           target: Locale.Language(identifier: pair.target.translationCode))
                        }
                    }
                }
            }
            if status.values.contains(.supported) {
                Button("Open Translation Languages") { SystemSettingsLink.openTranslationLanguages() }
                    .buttonStyle(.link)
                    .padding(.top, 6)
            }
        }
        .task(id: pairs) { await check() }
        .translationTask(downloading) { session in
            // Shows Apple's window to download the packs; then look again.
            // The session is Apple's to hand over and is used only here; it isn't marked Sendable.
            nonisolated(unsafe) let session = session
            try? await session.prepareTranslation()
            await MainActor.run { downloading = nil }
            await check()
        }
    }

    private func check() async {
        var result: [SetupAssistant.Pair: LanguageAvailability.Status] = [:]
        let availability = LanguageAvailability()
        for pair in pairs {
            result[pair] = await availability.status(from: Locale.Language(identifier: pair.source.translationCode),
                                                     to: Locale.Language(identifier: pair.target.translationCode))
        }
        await MainActor.run { status = result }
    }
}

// MARK: - 4. Models

private struct ModelsStep: View {
    let store: TranscriptStore
    @State private var downloaded: Set<SetupAssistant.Model> = []
    @State private var current: SetupAssistant.Model?
    @State private var progress = ""
    @State private var failure: String?

    private var models: [SetupAssistant.Model] { SetupAssistant.models(spoken: store.languageChoice) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StepHeader(title: "Download the models",
                       detail: "Transcription runs on this Mac with these models. Download them now so the first recording starts right away; otherwise they download when you first press Start.")
            ForEach(models) { model in
                CheckRow(state: downloaded.contains(model) ? .done : current == model ? .working : .needed,
                         title: model.name,
                         detail: current == model ? progress : model.size) { EmptyView() }
            }
            if let failure {
                Text(verbatim: failure).font(.caption).foregroundStyle(.red)
            }
            Button(current == nil ? "Download" : "Downloading…") { Task { await download() } }
                .disabled(current != nil || models.allSatisfy(downloaded.contains))
                .padding(.top, 6)
        }
        .onAppear { downloaded = Set(models.filter { $0.isDownloaded() }) }
    }

    private func download() async {
        failure = nil
        for model in models where !downloaded.contains(model) {
            current = model
            progress = String(localized: "Starting…")
            do {
                try await model.load { update in
                    let line = ModelLibrary.status(of: model.name, update)
                    Task { @MainActor in progress = line }
                }
                downloaded.insert(model)
            } catch {
                failure = error.localizedDescription
                break
            }
        }
        current = nil
    }
}

// MARK: - 5. Apple Intelligence

private struct AppleIntelligenceStep: View {
    let store: TranscriptStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StepHeader(title: "Summaries and questions",
                       detail: "Summaries, chapters, and questions about a transcript use Apple Intelligence on this Mac, or Claude or ChatGPT if you set them up in Settings → AI.")
            if let reason = store.summaryUnavailable {
                CheckRow(state: .unavailable, title: String(localized: "Apple Intelligence"), detail: reason.message) {
                    if reason == .notEnabled {
                        Button("Open Apple Intelligence Settings") { SystemSettingsLink.openAppleIntelligence() }
                    }
                }
                Text("Everything else (transcription, translation, subtitles) works without it.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                CheckRow(state: .done, title: String(localized: "Ready"),
                         detail: String(localized: "Summaries are written when a recording stops.")) { EmptyView() }
            }
            Divider().padding(.vertical, 10)
            Text("That's it. Press Start (or Control-Option-E from any app) to begin.")
        }
    }
}
