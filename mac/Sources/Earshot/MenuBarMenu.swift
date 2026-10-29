import AppKit
import SwiftUI

/// The menu bar menu. Choosing an item does not activate Earshot, so a video playing in the browser keeps
/// focus; only "Open Earshot Window" brings the app forward.
struct MenuBarMenu: View {
    @Bindable var store: TranscriptStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(statusText)

        Button(store.isRunning ? LocalizedStringKey("Stop") : LocalizedStringKey("Start")) {
            Task { await store.toggleRecording() }
        }
        .keyboardShortcut(GlobalHotKey.Action.toggleRecording.shortcut().keyboardShortcut)
        .disabled(store.isBusy)
        if store.isRunning {
            Button(store.isPaused ? "Resume" : "Pause") { store.togglePause() }
        }

        Divider()

        if store.isRunning {
            Text("Stop recording to change the language")
        }
        Picker("Language", selection: $store.languageChoice) {
            LanguageOptions(detected: store.isRunning && store.languageChoice == nil ? store.detectedLanguage : nil)
        }
        .disabled(!store.isIdle)
        Menu("Automatic Detects") { AutomaticLanguageToggles(store: store) }
            .disabled(!store.isIdle)
        Menu("Microphone") {
            Toggle("Transcribe Microphone", isOn: $store.captureMicrophone)
                .disabled(store.isOnlySource(.microphone))
            Divider()
            MicrophonePicker(store: store).pickerStyle(.inline)
            Divider()
            VoiceProfileButton(store: store) {
                openWindow(id: EarshotApp.mainWindowID)
                NSApp.activate()
            }
            .disabled(!store.isIdle)
            Toggle("Remove Speaker Echo", isOn: $store.removeSpeakerEcho)
        }
        .disabled(store.isBusy)
        Menu("Speak to Meeting") {
            SpokenTranslationMenu(store: store)
        }
        Toggle("Translate", isOn: $store.showTranslation)
        ReadTranslationsAloudToggle(store: store)
        TranslationTargetPicker("Translate Into", selection: $store.translationTarget)
        Toggle("Subtitles", isOn: $store.showSubtitles)
            .keyboardShortcut(GlobalHotKey.Action.toggleSubtitles.shortcut().keyboardShortcut)
        Toggle("Lock Subtitles", isOn: $store.subtitlesLocked)
            .help("Clicks pass through the subtitles to the video under them; unlock here or in Settings → Subtitles")
        Toggle("Save Audio for Playback", isOn: $store.saveAudio)

        Divider()

        InterfaceLanguageMenu(store: store)

        SettingsLink { Text("Settings…") }
            .keyboardShortcut(",")
        Button("Open Earshot Window") {
            openWindow(id: EarshotApp.mainWindowID)
            NSApp.activate()
        }
        Button("Quit Earshot") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// " · 12:34" while recording, else nothing; interpolated into the status so the sentence stays one key.
    private var elapsed: String {
        store.isRunning ? " · " + formatDuration(store.recordingClock.recorded()) : ""
    }

    private var statusText: String {
        switch store.status {
        case .idle: String(localized: "Not recording · \(store.language.displayName)")
        case .preparing(let message): message
        case .running where store.languageChoice == nil: String(localized: "Recording · \(store.language.displayName) (detected)\(elapsed)")
        case .running: String(localized: "Recording · \(store.language.displayName)\(elapsed)")
        case .failed(let message): message
        }
    }
}

/// Lists the connected microphones. "Automatic" prefers the built-in microphone over a Bluetooth
/// headset's, so AirPods keep playing in full quality.
struct MicrophonePicker: View {
    @Bindable var store: TranscriptStore

    var body: some View {
        let devices = AudioInputDevices.all()
        let automatic = AudioInputDevices.choose(from: devices, preferredUID: nil, defaultID: AudioInputDevices.defaultInputID())
        Picker("Microphone", selection: $store.microphoneUID) {
            AutomaticLabel(detail: automatic?.name).tag(String?.none)
            ForEach(devices) { device in
                Group {
                    if device.isBluetooth {
                        Text("\(device.name) — lowers headphone sound quality")
                    } else {
                        Text(verbatim: device.name)
                    }
                }
                .tag(String?.some(device.uid))
            }
        }
    }
}

/// The language picker's options: Automatic, then each language.
struct LanguageOptions: View {
    /// Shown next to Automatic while recording.
    let detected: TranscriptionLanguage?

    var body: some View {
        AutomaticLabel(detail: detected?.displayName).tag(TranscriptionLanguage?.none)
        Divider()
        ForEach(TranscriptionLanguage.allCases) { language in
            Text(language.displayName).tag(TranscriptionLanguage?.some(language))
        }
    }
}

/// A picker of the languages translations (and spoken translations) can go into, in their own names. It was
/// written out in five places: the toolbar, the menu bar, Settings, the setup assistant and Hibiki.
struct TranslationTargetPicker: View {
    let title: LocalizedStringKey
    @Binding var selection: TranscriptionLanguage

    init(_ title: LocalizedStringKey, selection: Binding<TranscriptionLanguage>) {
        self.title = title
        _selection = selection
    }

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(TranscriptionLanguage.translationTargets) { language in
                Text(verbatim: language.displayName).tag(language)
            }
        }
    }
}

/// Which languages Automatic chooses among (`automaticLanguages`), one switch each; the last one can't be
/// turned off. A guess outside them is read again as one of them.
struct AutomaticLanguageToggles: View {
    @Bindable var store: TranscriptStore

    var body: some View {
        ForEach(TranscriptionLanguage.allCases) { language in
            Toggle(language.displayName, isOn: Binding(
                get: { store.automaticLanguages.contains(language) },
                set: { on in
                    if on {
                        if !store.automaticLanguages.contains(language) { store.automaticLanguages.append(language) }
                    } else {
                        store.automaticLanguages.removeAll { $0 == language }
                    }
                }))
                .disabled(store.automaticLanguages == [language])
        }
    }
}

/// Settings for speaking the user's words, translated, into a meeting app's microphone.
struct SpokenTranslationMenu: View {
    @Bindable var store: TranscriptStore

    var body: some View {
        let devices = AudioOutputDevices.all()
        let device = AudioOutputDevices.choose(from: devices, preferredUID: store.speechOutputUID)
        Toggle("Speak My Words Translated", isOn: $store.speakTranslation)
        if device == nil {
            InstallBlackHoleButton(store: store)
        }
        Button("Say Introduction") { store.sayIntroduction() }
            .disabled(store.speaker == nil)
            .help("Tells the other side, in their language, that you're a real person using a live translator, that they'll hear you a few seconds late, and that the call is transcribed (and recorded, if audio is saved). Works while recording with Speak My Words Translated on.")
        Divider()
        TranslationTargetPicker("Other Side Hears", selection: $store.spokenLanguage)
        Picker("Voice", selection: $store.spokenVoice) {
            if store.naturalVoiceReady {
                Text("Natural Voice, Female").tag(SpokenVoice.natural(.female))
                Text("Natural Voice, Male").tag(SpokenVoice.natural(.male))
            } else {
                // Until Kokoro is downloaded (700 MB, the first time Speak to Meeting runs) the system voice
                // speaks whatever is picked; say so instead of offering a choice that changes nothing yet.
                Text("Natural Voice, Female (not downloaded yet)").tag(SpokenVoice.natural(.female))
                Text("Natural Voice, Male (not downloaded yet)").tag(SpokenVoice.natural(.male))
            }
            Divider()
            if let voice = SpeechOutput.voices(for: store.spokenLanguage).first {
                Text("System Voice (\(voice.name))").tag(SpokenVoice.system)
            } else {
                Text("System Voice").tag(SpokenVoice.system)
            }
        }
        .help("The natural voice is Kokoro, running on this Mac. The system voice is the best one installed for the language; macOS ships compact ones, and better ones can be downloaded in System Settings → Accessibility → Spoken Content.")
        Picker("Send To", selection: $store.speechOutputUID) {
            AutomaticLabel(detail: AudioOutputDevices.choose(from: devices, preferredUID: nil)?.name).tag(String?.none)
            ForEach(devices) { device in
                Text(verbatim: device.name).tag(String?.some(device.uid))
            }
        }
        if store.previewFeatures {   // hidden until tried on real calls (BACKLOG 13)
            Toggle("Polish What I Say in \(store.spokenLanguage.displayName)", isOn: $store.polishSpeech)
                .help("When you already speak the language the other side hears, they hear it said again, corrected and more natural, instead of your own voice. Uses Apple Intelligence on this Mac.")
        }
        Toggle("Also Send My Own Voice", isOn: $store.sendOriginalVoice)
            .help("Your voice goes quietly under the translation, so the other side knows you're talking. When you speak the language they hear, your voice goes through in full anyway.")
        if store.passingOwnVoice {
            Text("Sending your own voice: you're speaking \(store.spokenLanguage.displayName)")
        }
        Toggle("Read the Other Side to Me in \(store.translationTarget.displayName)", isOn: $store.readOtherSideAloud)
            .help("Reads what the other side says, translated, in your headphones or speakers, for calls when you aren't looking at the screen. The subtitles come about 3 seconds sooner. Wear headphones if you can.")
        Toggle("Save Audio of Calls", isOn: $store.saveAudioWhenSpeaking)
            .disabled(!store.saveAudio)
            .help("When off, recordings with Speak My Words Translated on keep only the text. In some places, such as Washington and California, everyone on a call must know it is recorded.")
        Toggle("Make It the System Microphone", isOn: $store.switchSystemMicrophone)
            .help("For apps with no microphone setting, such as WeChat: while speaking into a meeting, the system microphone is the virtual device, and yours comes back afterwards.")
    }
}

/// Reading the other side's words, translated, aloud (`readOtherSideAloud`). It is about listening, so it sits
/// with translation, where a friend looked for it, as well as in the Speak to Meeting menu.
struct ReadTranslationsAloudToggle: View {
    @Bindable var store: TranscriptStore

    var body: some View {
        Toggle("Read Translations Aloud", isOn: $store.readOtherSideAloud)
            .help("Reads what others say (the sound this Mac plays), translated, in your headphones or speakers. No extra software needed; the subtitles come about 3 seconds sooner.")
    }
}

/// For Speak to Meeting without a virtual device: downloads the official BlackHole installer and opens it. The
/// progress lives in the store (`blackHoleInstall`), so it survives the menu closing.
struct InstallBlackHoleButton: View {
    let store: TranscriptStore

    var body: some View {
        switch store.blackHoleInstall {
        case .idle where store.isRunning:
            Text("Stop recording to install BlackHole (audio restarts for a moment).")
        case .idle:
            Button("Install BlackHole (Needed to Speak to Meetings)…") { Task { await store.installBlackHole() } }
                .help("Downloads the free BlackHole virtual microphone and installs it; macOS asks for your password. Meeting apps then use BlackHole as their microphone to hear your translated words.")
        case .downloading:
            Text("Installing BlackHole… Enter your password if macOS asks.")
        case .installed:
            Text("BlackHole is installed. Choose it as the microphone in your meeting app.")
        case .needsRestart:
            Text("BlackHole is installed. Restart the Mac if it doesn't appear in the device list.")
        case .opened:
            Text("Finish in the Installer window. If BlackHole doesn't appear afterwards, restart the Mac.")
        case .failed(let message):
            Text(verbatim: message)
            Button("Try Again") { Task { await store.installBlackHole() } }
        }
    }
}

/// "Automatic", with what it currently means in brackets.
struct AutomaticLabel: View {
    let detail: String?

    var body: some View {
        if let detail {
            Text("Automatic (\(detail))")
        } else {
            Text("Automatic")
        }
    }
}

/// Opens the voice setup sheet; shows the profile's name once there is one.
struct VoiceProfileButton: View {
    let store: TranscriptStore
    /// Runs first, e.g. to bring the main window forward from the menu bar.
    var before: () -> Void = {}

    var body: some View {
        Button {
            before()
            store.showVoiceSetup = true
        } label: {
            if let name = store.voiceProfile?.name {
                Text("My Voice: \(name)…")
            } else {
                Text("Set Up My Voice…")
            }
        }
    }
}

/// The language of Earshot's own menus and buttons. macOS picks it from the system languages; this
/// overrides that for Earshot alone, which takes effect when the app restarts.
enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case chinese = "zh-Hans"
    case japanese = "ja"

    var id: Self { self }

    static var current: InterfaceLanguage {
        InterfaceLanguage(rawValue: UserDefaults.standard.string(forKey: "interfaceLanguage") ?? "") ?? .system
    }

    /// Stores the choice in Earshot's own preferences, where macOS reads it at launch.
    func apply(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: "interfaceLanguage")
        if self == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([rawValue], forKey: "AppleLanguages")
        }
    }
}

struct InterfaceLanguageMenu: View {
    let store: TranscriptStore
    @State private var choice = InterfaceLanguage.current

    var body: some View {
        Picker("Interface Language", selection: $choice) {
            Text("System").tag(InterfaceLanguage.system)
            Text(verbatim: "English").tag(InterfaceLanguage.english)
            Text(verbatim: "中文").tag(InterfaceLanguage.chinese)
            Text(verbatim: "日本語").tag(InterfaceLanguage.japanese)
        }
        .onChange(of: choice) {
            choice.apply()
            relaunch()
        }
    }

    /// Starts a new copy of the app and quits this one, so the new language is used.
    private func relaunch() {
        guard store.isIdle else { return }   // never interrupt a recording; the change applies next launch
        store.flush()
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-n", Bundle.main.bundlePath]
        try? open.run()
        NSApp.terminate(nil)
    }
}

/// Capture every app's sound, or just one app's (for example only Zoom, so music and alerts stay out).
struct SystemAudioAppPicker: View {
    @Bindable var store: TranscriptStore

    var body: some View {
        let apps = AudioProcesses.capturableApps()
        Picker("Capture From", selection: $store.systemAudioApp) {
            Text("All Apps").tag(String?.none)
            if let chosen = store.systemAudioApp, !apps.contains(where: { $0.bundleID == chosen }) {
                Text(verbatim: chosen).tag(String?.some(chosen))   // chosen earlier, not running now
            }
            ForEach(apps, id: \.bundleID) { app in
                Text(verbatim: app.name).tag(String?.some(app.bundleID))
            }
        }
        .disabled(store.isRunning)   // the capture is set up when system audio starts
    }
}

/// The menu bar icon, with the recording time next to it while recording (if wanted).
struct MenuBarLabel: View {
    let store: TranscriptStore
    @AppStorage(MenuBarLabel.showsTimeKey) private var showsTime = true
    static let showsTimeKey = "menuBarShowsTime"

    var body: some View {
        if store.isRunning {
            Image(systemName: store.isPaused ? "pause.circle.fill" : "waveform.circle.fill")
            if showsTime {
                Text(verbatim: formatDuration(Double(store.elapsedSeconds))).monospacedDigit()
            }
        } else {
            Image(systemName: "waveform")
        }
    }
}
