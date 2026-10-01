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

        Picker("Language", selection: $store.language) {
            ForEach(TranscriptionLanguage.allCases) { language in
                Text(language.displayName).tag(language)
            }
        }
        .disabled(!store.isIdle)
        Menu("Microphone") {
            Toggle("Transcribe Microphone", isOn: $store.captureMicrophone)
            Divider()
            MicrophonePicker(store: store)
            Divider()
            Toggle("Remove Speaker Echo", isOn: $store.removeSpeakerEcho)
        }
        .disabled(!store.isIdle)
        Toggle("Translate to Chinese", isOn: $store.translateToChinese)
        Toggle("Subtitles", isOn: $store.showSubtitles)
            .keyboardShortcut("s", modifiers: [.control, .option])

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
        case .running: "Recording · \(store.language.displayName)"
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
