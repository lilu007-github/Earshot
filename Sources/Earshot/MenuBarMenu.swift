import AppKit
import SwiftUI

/// The menu bar menu. Choosing an item does not activate Earshot, so a video playing in the browser keeps
/// focus; only "Open Earshot Window" brings the app forward.
struct MenuBarMenu: View {
    @Bindable var store: TranscriptStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(statusText)

        Button(store.isRunning ? "Stop" : "Start") {
            Task { await store.toggleRecording() }
        }
        .keyboardShortcut("e", modifiers: [.control, .option])
        .disabled(store.isBusy)

        Divider()

        Picker("Language", selection: $store.languageChoice) {
            LanguageOptions(detected: store.isRunning && store.languageChoice == nil ? store.detectedLanguage : nil)
        }
        .disabled(!store.isIdle)
        Menu("Microphone") {
            Toggle("Transcribe Microphone", isOn: $store.captureMicrophone)
            Divider()
            MicrophonePicker(store: store)
            Divider()
            Button(store.voiceProfile == nil ? "Set Up My Voice…" : "My Voice: \(store.voiceProfile?.name ?? "")…") {
                openWindow(id: EarshotApp.mainWindowID)
                NSApp.activate()
                store.showVoiceSetup = true
            }
            Toggle("Remove Speaker Echo", isOn: $store.removeSpeakerEcho)
        }
        .disabled(!store.isIdle)
        Menu("Speak to Meeting") {
            SpokenTranslationMenu(store: store)
        }
        .disabled(!store.isIdle)
        Toggle("Translate to Chinese", isOn: $store.translateToChinese)
        Toggle("Subtitles", isOn: $store.showSubtitles)
            .keyboardShortcut("s", modifiers: [.control, .option])
        Toggle("Save Audio for Playback", isOn: $store.saveAudio)

        Divider()

        Button("Open Earshot Window") {
            openWindow(id: EarshotApp.mainWindowID)
            NSApp.activate()
        }
        Button("Quit Earshot") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusText: String {
        switch store.status {
        case .idle: "Not recording · \(store.language.displayName)"
        case .preparing(let message): message
        case .running: "Recording · \(store.language.displayName)" + (store.languageChoice == nil ? " (detected)" : "")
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
            Text("Automatic" + (automatic.map { " (\($0.name))" } ?? "")).tag(String?.none)
            ForEach(devices) { device in
                Text(device.isBluetooth ? "\(device.name) — lowers headphone sound quality" : device.name)
                    .tag(String?.some(device.uid))
            }
        }
        .pickerStyle(.inline)
    }
}

/// The language picker's options: Automatic, then each language.
struct LanguageOptions: View {
    /// Shown next to Automatic while recording.
    let detected: TranscriptionLanguage?

    var body: some View {
        Text("Automatic" + (detected.map { " (\($0.displayName))" } ?? "")).tag(TranscriptionLanguage?.none)
        Divider()
        ForEach(TranscriptionLanguage.allCases) { language in
            Text(language.displayName).tag(TranscriptionLanguage?.some(language))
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
            Text("Needs BlackHole: brew install blackhole-2ch, then restart the Mac")
        }
        Divider()
        Picker("Other Side Hears", selection: $store.spokenLanguage) {
            ForEach(TranscriptionLanguage.allCases) { language in
                Text(language.displayName).tag(language)
            }
        }
        Picker("Voice", selection: $store.speechVoiceID) {
            Text("Automatic").tag(String?.none)
            ForEach(SpeechOutput.voices(for: store.spokenLanguage), id: \.identifier) { voice in
                Text(voice.name + (voice.quality == .premium ? " (Premium)" : voice.quality == .enhanced ? " (Enhanced)" : ""))
                    .tag(String?.some(voice.identifier))
            }
        }
        Picker("Send To", selection: $store.speechOutputUID) {
            Text("Automatic" + (AudioOutputDevices.choose(from: devices, preferredUID: nil).map { " (\($0.name))" } ?? "")).tag(String?.none)
            ForEach(devices) { device in
                Text(device.name).tag(String?.some(device.uid))
            }
        }
        Toggle("Also Send My Own Voice", isOn: $store.sendOriginalVoice)
    }
}
