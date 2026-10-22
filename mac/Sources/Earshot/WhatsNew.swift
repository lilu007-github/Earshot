import SwiftUI

/// What changed in this version, shown once after an update (and from the Help menu), so people testing a
/// new build can tell it apart from the last one and find what's new.
enum WhatsNew {
    static let key = "lastSeenWhatsNew"

    /// This build's version, such as "0.6"; nil when running outside an app bundle (tests).
    static var currentVersion: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    /// After an update, once: never on a first launch (the welcome sheet and setup come first) and never for
    /// a version without notes.
    static func shouldShow(version: String?, isFirstLaunch: Bool, defaults: UserDefaults = .standard) -> Bool {
        guard let version, !isFirstLaunch, !items(for: version).isEmpty else { return false }
        return defaults.string(forKey: key) != version
    }

    static func markSeen(version: String?, defaults: UserDefaults = .standard) {
        guard let version else { return }
        defaults.set(version, forKey: key)
    }

    struct Item: Identifiable {
        let icon: String
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
        var id: String { icon }
    }

    /// The highlights of a version; the full list is in CHANGELOG.md.
    static func items(for version: String) -> [Item] {
        switch version {
        case "0.6":
            [
                Item(icon: "wand.and.stars", title: "Setup Assistant",
                     detail: "Choose your languages, allow permissions, download translation language packs and models, all in one place (Help → Setup Assistant)."),
                Item(icon: "speaker.wave.2", title: "Read Translations Aloud",
                     detail: "In the Translate menu: hear what others say, translated, in your headphones."),
                Item(icon: "exclamationmark.bubble", title: "Clearer problems",
                     detail: "Missing translation language packs come first, with a button to download them; Apple Intelligence being unavailable is explained in plain words."),
                Item(icon: "person.wave.2", title: "Speak to Meeting on calls",
                     detail: "An introduction that tells the other side you use a live translator, turning it on or off while recording, and keeping only the text of calls."),
                Item(icon: "arrow.down.circle", title: "Easier to get going",
                     detail: "Models download from a mirror in mainland China, BlackHole installs from the Speak to Meeting menu, and Earshot tells you when a new version is out."),
                Item(icon: "character.cursor.ibeam", title: "Fix a word everywhere",
                     detail: "Right-click a paragraph, choose Always Correct a Word, and a misheard name is corrected now and in later transcripts. Microphones can also be switched while recording."),
                Item(icon: "textformat", title: "Better recognition",
                     detail: "English heard with Chinese selected keeps its spaces and is translated; short \"uh\" and \"yeah\" no longer turn into another language."),
            ]
        case "0.7":
            [
                Item(icon: "externaldrive.badge.checkmark", title: "Nothing lost",
                     detail: "Quitting while recording stops and saves first; deleted paragraphs no longer come back; a delete that fails says so instead of pretending."),
                Item(icon: "waveform", title: "More accurate transcripts",
                     detail: "Words are no longer lost when someone says \"mm\" mid-sentence; Chinese paragraphs get the right times; the microphone and this Mac's audio no longer share their language guesses."),
                Item(icon: "lock.shield", title: "Clear about where things go",
                     detail: "The AI switch now covers the coach and Ask All Transcripts too, and each Ask panel says whether it answers on this Mac or sends to Claude or ChatGPT."),
                Item(icon: "captions.bubble", title: "Steadier subtitles and notes",
                     detail: "Hibiki writes no half-translated subtitles and keeps going after a failed video; transcripts from the same minute no longer overwrite each other in the notes folder."),
                Item(icon: "person.wave.2", title: "Speak to Meeting",
                     detail: "Turning it off stops the sentence being translated, and a reconnected microphone that fails to restart is reported instead of going silent."),
            ]
        case "0.8":
            [
                Item(icon: "globe.asia.australia", title: "Install BlackHole without a VPN",
                     detail: "Install BlackHole in the Speak to Meeting menu now downloads an unmodified copy from Earshot's releases page first, so it works where the developer's site is slow or blocked, such as mainland China."),
            ]
        case "0.9":
            [
                Item(icon: "key", title: "BlackHole in one step",
                     detail: "Install BlackHole (in the Speak to Meeting menu or the Setup Assistant) now installs it for you: enter your password once and it's ready, no Installer windows and no restart."),
                Item(icon: "person.wave.2", title: "A simpler voice menu",
                     detail: "Speak to Meeting offers three voices: the natural woman's or man's voice, or the best system voice installed."),
            ]
        case "0.10":
            [
                Item(icon: "rectangle.compress.vertical", title: "The summary starts folded",
                     detail: "A transcript opens on what was said; the summary shows its first two lines and opens with a click."),
                Item(icon: "captions.bubble", title: "Subtitles keep up",
                     detail: "Floating subtitles show only the newest sentence, and its Chinese appears right away instead of the previous sentence's."),
            ]
        case "0.11":
            [
                Item(icon: "person.wave.2", title: "They hear you on calls",
                     detail: "Speak to Meeting sends your own voice when you speak the other side's language, waits only for whoever is speaking, and no longer reads your own words back to you."),
                Item(icon: "captions.bubble", title: "Subtitles clear by themselves",
                     detail: "When nobody is talking, the last sentence stays long enough to read and then goes."),
                Item(icon: "externaldrive.badge.checkmark", title: "No transcript goes missing",
                     detail: "A transcript with a part that can't be read still opens, and files that can't be opened at all are kept and shown in the status bar."),
                Item(icon: "lock.shield", title: "Links need your permission",
                     detail: "earshot:// links can start or stop recording only after you allow it in Settings → General."),
            ]
        case "0.12":
            [
                Item(icon: "menubar.rectangle", title: "Toolbar buttons say what they do",
                     detail: "Each button shows its name underneath, every time you open Earshot. Right-click the toolbar to show icons only."),
                Item(icon: "captions.bubble", title: "Only the translation in subtitles",
                     detail: "Point at the floating subtitles and click the eye to hide the original; a hint shows the way the first time."),
            ]
        case "0.13":
            [
                Item(icon: "record.circle", title: "A floating recording bar",
                     detail: "While recording, a small bar shows the time, with Pause, Stop and Open Earshot, without switching away from your call."),
                Item(icon: "macwindow", title: "One Earshot window",
                     detail: "Open Earshot brings the window you have forward instead of opening a second one."),
            ]
        case "0.14":
            [
                Item(icon: "waveform.badge.minus", title: "Fewer of your own words sent back",
                     detail: "When the other side's microphone sends back what you said, that copy is removed more reliably, even from the middle of what you went on to say."),
            ]
        case "0.15":
            [
                Item(icon: "switch.2", title: "Turn sources on or off while recording",
                     detail: "Click the Microphone or System Audio button during a recording to turn that source on or off; the recording keeps going, and the last source on stays on."),
            ]
        case "0.16":
            [
                Item(icon: "film", title: "Videos with subtitles in the picture",
                     detail: "Save a transcribed video with the subtitles drawn in (Export → Video with Subtitles), so they show on a TV however you cast it."),
                Item(icon: "lock.shield", title: "Safer with Codex",
                     detail: "When Earshot asks Codex, Codex can only answer: it can't read your files, run commands, search the web or use your computer, whatever a transcript says."),
            ]
        default: []
        }
    }
}

struct WhatsNewView: View {
    let version: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("What's New in Earshot \(version)").font(.title.bold())
            ForEach(WhatsNew.items(for: version)) { item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: item.icon).font(.title2).foregroundStyle(.tint).frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.headline)
                        Text(item.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Continue") {
                    WhatsNew.markSeen(version: version)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 520)
    }
}
