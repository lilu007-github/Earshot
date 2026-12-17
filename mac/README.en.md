# Earshot

[中文](README.md) | **English**

> This is the Mac version; its code lives in the repository's `mac/` folder. For the repository overview (including the Windows version), see the [top-level README](../README.md).

Earshot turns English, Japanese, Chinese, Korean, and Cantonese conversations into text on your Mac in real time. It tells speakers apart and translates into the language you need. The idea comes from [Otter.ai](https://otter.ai), but everything runs on your Mac: no audio or text is uploaded, and you need no account or API key. (The one exception is the optional AI features for polishing translations, writing summaries, and answering questions. They are off by default.)

## Features

**Live transcription**
- Transcribes the **microphone** (in-person conversations) and **computer audio** (Zoom, YouTube, phone on speaker, and so on) at the same time. Computer audio can also be limited to a single app.
- A gray preview appears as people speak, and each sentence is finalized about 1 second after it ends. The preview uses Apple's speech recognition. The final text is recognized again with NVIDIA Parakeet (English, Japanese) or SenseVoice (Chinese, Cantonese), which is more accurate; Korean takes Apple's own final text, which measured more accurate than SenseVoice.
- **English, Japanese, Chinese, Korean, Cantonese**, or **Automatic**: the language of each sentence is detected on its own (it can tell Cantonese from Mandarin), so one recording can mix languages. Translation can go into Chinese, English, or Japanese. When Chinese, Korean or Cantonese is chosen but another language keeps being heard, the status bar suggests choosing that language or Automatic.
- **Speaker separation**: speakers are labeled Speaker 1, 2, … by their voice. You can rename and merge them. After you register your own voice, everything you say is always labeled "Me".
- **Recognize people by voice**: rename a speaker once, and Earshot will recognize that person in later recordings (it stores only a voiceprint, not audio).
- **Who talked how much**: above the transcript you see each person's share of speaking time and a timeline (who spoke when; click to jump there). Click the share bar to see **Speaking Stats**: number of turns, word count, longest turn, number of questions, and how often filler words (um, えーと, 嗯) were used. Useful for speaking practice.
- **Pause / Resume**: nothing is transcribed or recorded while paused, and speaker numbers stay the same after you resume.
- **Custom Words**: names and terms that are always misrecognized ("lou lee" → "Lu Li") are fixed automatically when text is finalized. You can also fix existing transcripts in one click. Right-click a paragraph and choose "Always Correct a Word…" to add one right there, without going to Settings.
- **Clean mode**: hides um, uh, えーと, 嗯, and repeats like "you you you". The original text is kept.

**Translation and subtitles**
- A **translation** appears under each paragraph (Chinese by default, or English or Japanese). The gray preview is translated live too. It uses Apple's on-device translation, with no network.
- **Polish translations with Claude or ChatGPT** (optional, off by default): when each paragraph ends, it is sent to the AI with the text before it, and replaced with a smoother translation that keeps names and terms consistent. Summaries and Ask can use it too (no Apple Intelligence needed, and long transcripts are read in one go). You can use an Anthropic API key, or your **Claude or ChatGPT subscription** directly: Earshot calls the Claude Code or Codex command-line tool already signed in on your Mac. No API key and no extra cost (each request takes a few seconds longer and uses your subscription quota).
- **Floating recording bar**: while recording, a small bar at the top right shows the time, with Pause, Resume, Stop and Open Earshot, so you needn't switch windows, and it never takes focus from the call window; the time stands still while paused. It stays out of screen sharing, recordings and screenshots, so the other side doesn't see it. It can be turned off in Settings → General.
- **Floating subtitles**: they float on top like built-in video subtitles and never take focus, so web videos don't pause. Recognized speakers are shown by name. You can keep the previous one or two sentences (dimmed) so you can catch what you missed. When nobody is talking, the last sentence clears once there has been time to read it. "Lock Subtitles" in the menu bar lets clicks pass through them to the video (a player's controls, say); unlock in the menu bar, Settings → Subtitles or Hibiki. By default the subtitles stay out of screen sharing, screen recordings and screenshots, so people you share your screen with in a meeting don't see them; to include them, turn on "Show Subtitles When Sharing the Screen" in Settings → Subtitles or Hibiki.
- **Speak to Meeting**: translates what you say and speaks it into a virtual microphone (BlackHole), so people on Zoom, FaceTime, WeChat, and so on hear the translation. It waits until you finish a sentence, translates and speaks it whole with the on-device Kokoro natural voice (English, Mandarin, Japanese; a woman's or a man's voice), and the other side hears it about 3 seconds after you stop. When you already speak the language the other side hears, they hear your own voice. It can be turned on or off while recording, so a call that needs translation halfway through is fine. On a phone call, first click "Say Introduction" in the menu to tell the other side, in their language, that you're a real person using a live translator and will be a few seconds late, and that the call is transcribed and recorded (Washington, California, and other places require every party to know); turn off "Save Audio of Calls" to keep only the text; and turn on "Also Send My Own Voice" so they hear you while you speak instead of thinking the line dropped. When you can't look at the screen (walking around, say), turn on "Read the Other Side to Me in Chinese": what the other side says is translated and read in your headphones. It is off by default, because the subtitles come about 3 seconds sooner. If the other side plays aloud, Earshot's own translation heard by the microphone is ignored, not taken for new speech and translated again.

**Meetings**
- **Meeting alerts**: when a call starts in Zoom, Teams, FaceTime, Tencent Meeting, WeChat, and so on, a small notice appears without taking focus. One click starts transcribing. When the meeting ends, it reminds you to stop.
- **Calendar** (optional): transcripts are named after the meeting in progress in your calendar, and invitees are offered as speaker names.
- **Auto stop**: the status bar shows the recording time and level meters for the microphone and computer audio (so you can see whether sound is coming in). After 15 minutes with no speech, recording stops and is saved automatically (you can change this to 5–60 minutes or never), so it's fine if you forget to stop after a meeting.
- **Says why no computer audio arrives**: when another app is playing sound but Earshot keeps hearing none of it (usually the "System Audio Recording" permission), the status bar says so with a button to the privacy settings; the setup assistant can also "Check Again" while something plays.
- **Global shortcuts** (all can be changed): ⌃⌥E start/stop, ⌃⌥S subtitles, ⌃⌥H highlight the paragraph just spoken.
- **Menu bar**: start, stop, change language, and turn translation and subtitles on or off without switching back to Earshot. You can hide the Dock icon and open at login.
- **Link control**: `earshot://start`, `stop`, `toggle`, `pause`, `highlight`, `subtitles`, `note?text=…`, for use in Shortcuts, Raycast, Alfred, Stream Deck, or Terminal (`open earshot://start`). start, stop, toggle, pause and note control recording, so they need "Allow Links to Control Recording" in Settings → General (off by default, since any web page can open these links too); note text is capped at 1000 characters.

**Organize and review**
- **Playback and read aloud**: click the timestamp of any paragraph to play the original audio from there. Right-click to have the system voice read the original or the translation aloud (a bit slower, good for shadowing). "Recording" in the Export menu mixes the microphone and computer audio (both sides of a call, say) into one .m4a file to keep or send.
- **Editing**: fix text, split or merge paragraphs, change speakers, delete paragraphs, highlight, and rename transcripts. All of it can be undone with ⌘Z and redone with ⇧⌘Z.
- **Notes**: write your own notes in the right panel while recording. They are saved, exported, and searched with the transcript, and Summary and Ask take them into account.
- **Summary**: overview, key points, action items, and vocabulary, plus **chapters** for recordings over 10 minutes (click a heading to jump there). It is generated by the on-device large language model built into macOS, and you can pick a type such as meeting, class, or interview. It is generated automatically when you stop recording or an import finishes (this can be turned off). The summary starts folded to its first two lines; click to open it.
- **Ask All Transcripts** (⌥⌘A): not just the open one. Ask "Which meeting last week mentioned the budget?" or "What did I promise to do?" and get an answer drawn from all your transcripts, naming the transcript and time; click a source to open it.
- **Vocabulary Notebook** (⌥⌘V): vocabulary from all summaries in one place, with the sentence where each word was heard. Searchable, and exportable as CSV for Anki flashcards.
- **Ask**: ask questions about the transcript ("Which day was the meeting moved to?"). Answers are based only on what was said and include timestamps. If your mind wandered in a meeting, click "What did I miss?" to summarize the last 5 minutes.
- **Search**: search the original text, translations, notes, summaries, and speakers across all transcripts. ⌘G / ⇧⌘G steps through results in the current transcript.
- **Import files**: drag audio or video into the window (or press ⌘O) to transcribe offline. You can drag several at once and they are transcribed one after another.
- **Transcribe from a link**: paste a YouTube or other video link (⇧⌘O, or drag the link into the window). Only the audio is downloaded, then transcribed and translated on your Mac. You can play it back and export bilingual subtitles. Requires yt-dlp (`brew install yt-dlp`).
- **Export and share**: Markdown notes, Word documents, PDF, SRT / WebVTT subtitles (original, translation, or bilingual), and plain text; for a transcribed video file, also a copy of the video with the subtitles drawn into the picture (they show when casting to a TV). You can also share via AirDrop, Mail, or Notes.
- **Sync to a notes folder**: pick a folder (an Obsidian vault, an iCloud Drive folder…) and every transcript is saved there as a Markdown file (starting with properties Obsidian can filter by: title, date, minutes, languages, speakers, source link), updated when recording stops, after summaries and edits, and when renamed or deleted.

**Interface**: Chinese, English and Japanese interface (follows the system, or you can choose one for Earshot only; the Japanese is a machine first pass awaiting a native speaker's check), a Settings window (⌘,), and a welcome page on first launch.

## Hibiki (the simple subtitles app)

It does one thing: **foreign-language video in, subtitles out**. The video's language is detected automatically (English, Japanese, Mandarin, Korean, Cantonese) or can be set; subtitles are in Chinese by default, or English or Japanese. It is another app packaged from the same code as Earshot (`build/Hibiki.app`, shown as 同声字幕 on a Chinese system), with a single window:

- **While You Watch**: click Start Subtitles and play a video in any app; subtitles (optionally with the original above) float on top without taking focus. Capture can be limited to one app, such as the browser.
- **Subtitle Files**: drop video files on the window (or click Choose Video Files; several are queued) to get subtitle files named by language next to each video: for Japanese video with Chinese subtitles, `Movie.zh.srt` (Chinese) and `Movie.ja-zh.srt` (Japanese with Chinese); for English video, `.zh.srt` and `.en-zh.srt`; only one file when the video is already in the subtitle language. Players such as IINA and VLC load them automatically; if the video's folder can't be written, they go to Downloads. Takes about a tenth of the video's length. Tick "Also Make a Copy with the Subtitles in the Picture" for a `Movie.zh-subtitled.mp4` as well, with the subtitles drawn into the picture, so they show even with AirPlay from QuickTime or Safari to a TV (which sends no subtitle files); it re-encodes the video, which takes about a sixth of its length more (10 minutes for an hour), and the subtitles can't be turned off.

Its settings and transcripts are kept apart from Earshot's; the models are shared, so nothing is downloaded twice. Each app still has macOS compile a model for the Neural Engine the first time it uses it (kept per app, about 0.5 GB), so Hibiki's first start takes a little longer. Meetings, notes, summaries, and voice recognition are not part of it.

## Requirements

- macOS 26 (Tahoe) or later, Apple Silicon. Summary and Ask need Apple Intelligence turned on, or you can switch to Claude / ChatGPT in Settings → AI.
- Building needs the Swift 6 toolchain (Xcode or Command Line Tools both work).
- Models are downloaded the first time they are needed and stored in `~/Library/Application Support/FluidAudio`. You can view and delete them in Settings → Models & Storage. The download source is Automatic by default: the hf-mirror.com mirror when the Mac's region is mainland China, Hugging Face elsewhere, and if one fails the other is tried:

  | Model | Size | When it downloads |
  |---|---|---|
  | Sortformer (speaker separation, shared by all languages) | about 250 MB | First time you start recording |
  | WeSpeaker (recognize people by voice) | about 13 MB | First time you rename a speaker |
  | Kokoro (natural voice for Speak to Meeting, stored in `~/.cache/fluidaudio`) | about 700 MB (with voice packs for several languages) | First recording with Speak to Meeting on |
  | Parakeet English | about 450 MB | First time you use English |
  | Parakeet Japanese | about 610 MB | First time you use Japanese |
  | SenseVoice (Chinese, Korean, Cantonese, and automatic language detection) | about 460 MB | First time you use one of these languages or "Automatic" |

- Apple's speech recognition and translation language packs are managed by the system. For translation, download the languages in "System Settings → General → Language & Region → Translation Languages".
- "Transcribe from a link" needs yt-dlp (`brew install yt-dlp`, which uses ffmpeg).
- "Speak to Meeting" needs BlackHole: choose Install BlackHole in the Speak to Meeting menu, and Earshot downloads the official installer (first from Earshot's releases page, then from the developer's site) and installs it, asking only for your password (or `brew install blackhole-2ch`); restart your Mac if it doesn't appear. Then choose BlackHole as the microphone in your meeting app. For apps without a microphone setting, such as WeChat, turn on "Make It the System Microphone" in the Speak to Meeting menu: while speaking into a meeting the system microphone becomes BlackHole (switched back if AirPods connect meanwhile), and yours comes back afterwards; with its microphone on Automatic, Earshot never picks a virtual device and still hears you through the Mac's built-in microphone.

## Network use

Earshot goes online only for the things below. **Audio never leaves the Mac**; there are no analytics, no tracking, no crash reports, and no server of our own.

| What | Where | When | What is sent |
|---|---|---|---|
| Downloading the recognition, diarization and voice models | `huggingface.co`, or `hf-mirror.com` in mainland China | The first time a language or feature needs them; never again once downloaded | Only file downloads |
| Apple's speech recognition and translation language packs | Apple's servers, downloaded by macOS itself | The first time a language is used | Handled by the system |
| Checking for updates | `github.com` (`latest.json` in `lilu007-github/Earshot-releases`) | At most once a day; Settings → General → "Check for Updates Automatically" turns it off | An ordinary download request |
| Installing BlackHole | `github.com` first (a mirror on Earshot's releases), then `existential.audio` | Only when you click "Install BlackHole" | Only a file download, checked against its SHA-256 before installing |
| Polishing translations, summaries and questions with Claude (optional, off by default) | `api.anthropic.com` | Only once turned on in Settings → AI | Transcript text |
| A Claude Code / Codex subscription (optional, off by default) | Those command-line tools connect to Anthropic / OpenAI themselves | Only once chosen in Settings → AI | Transcript text |
| Transcribing from a link | The video's website (through yt-dlp) | Only when you paste a link | That link |

Translation uses Apple's on-device translation, and summaries use on-device Apple Intelligence by default; neither goes online.

## Build and run

```sh
cd mac                      # from the repository root; the commands below run in mac/
./scripts/setup-signing.sh  # run once: creates a local signing certificate
./scripts/build.sh          # builds build/Earshot.app and build/Hibiki.app
open build/Earshot.app
open build/Hibiki.app       # the simple app
```

The first time you start recording, macOS asks for two permissions: **Microphone** and **System Audio Recording**. `setup-signing.sh` creates a self-signed certificate just for Earshot (kept in a separate keychain, `~/Library/Keychains/earshot-signing.keychain-db`). Every build is signed with it, so macOS keeps remembering the permissions. If you haven't run this script, `build.sh` falls back to ad-hoc signing, and you may need to grant permissions again after each rebuild.

## Packaging and distribution

```sh
./scripts/make-dmg.sh --build   # build, then make build/Earshot-<version>.dmg and build/Hibiki-<version>.dmg
```

The binary ships without its symbol table (function and type names), so it is harder to reverse-engineer; `build/Earshot.dSYM` keeps them for reading crash reports. Each app gets its own DMG, so you can send just the one someone needs. Each holds the app, a link to Applications, the [install notes](docs/INSTALL.en.md) (`How to Install.txt`), and the third-party notices (`Third-Party Notices.txt`, also in the app's Help menu). Most of the libraries and models used require attribution, so a new model or library means updating `Resources/ThirdPartyNotices.txt` too. Models aren't included; they download the first time they're needed (shared by both apps), so the DMGs are small. The apps carry the local signing identity, which other Macs don't trust: the first time, the user clicks Open Anyway under System Settings → Privacy & Security (the install notes give the steps). Opening with a double-click and no warning needs a Developer ID signature and notarization, which take an Apple Developer account ($99 a year). The scripts are ready; with a certificate, package like this:

```sh
# Once: store the notarization account in the keychain (the password is an app-specific password from appleid.apple.com)
xcrun notarytool store-credentials earshot --apple-id <Apple ID> --team-id <team ID> --password <app-specific password>

EARSHOT_DEVELOPER_ID="Developer ID Application: <name> (<team ID>)" EARSHOT_NOTARY_PROFILE=earshot ./scripts/make-dmg.sh --build
```

This signs with the hardened runtime and declares the microphone and calendar entitlements (`Resources/Earshot.entitlements`), sends each DMG to Apple to notarize (a few minutes), and staples the result into it. It hasn't been run with a real certificate yet: the first time, check that recording, the calendar, calling Claude Code, and so on still work.

New builds for testers can go to a public releases repository (installers only; the source stays private):

```sh
gh repo create lilu007-github/Earshot-releases --public   # once
./scripts/make-dmg.sh --build && ./scripts/publish-release.sh
```

Installed copies check once a day (reading the release's `latest.json`) and offer a new version at the bottom of the window; Help → Check for Updates checks right away, and Settings → General can turn it off. Until the releases repository exists, the check simply finds nothing.

## Usage

**Recording**

| Action | Description |
|---|---|
| Start / Stop (the blue button at the left of the toolbar; Space; ⌃⌥E from any app) | Start or stop transcribing |
| Toolbar | Buttons show their names underneath by default (every launch, unless you change it with a right-click); those that don't fit go into "»"; right-click the toolbar to show icons only or rearrange the buttons |
| Pause / Resume | Appears while recording. Nothing is transcribed or recorded while paused, and speaker numbers stay the same after you resume |
| 🌐 Language | Automatic (detects each sentence; the status bar shows the detected language; "Automatic Detects" picks the languages to choose among, by default the system language and English), English, 日本語 (Japanese), 中文 (Chinese), 한국어 (Korean), 粵語 (Cantonese) |
| 🎤 Microphone button | Click to turn on or off (also while recording, unless it is the only source on). The small arrow menu lets you choose a microphone (also while recording, such as putting on AirPods mid-call), Set Up My Voice, and Remove Speaker Echo |
| 🔊 Computer audio button | Click to turn on or off (also while recording, unless it is the only source on). The small arrow menu lets you choose "All Apps" or record a single app only (for example only Zoom, to avoid music and notification sounds; not while recording) |
| Speak to Meeting menu | Translate and speak what you say: choose the language the other side hears, the voice, and the output device (BlackHole by default), and optionally send your original voice too; "Say Introduction" tells the other side you're using a live translator and discloses recording; optionally don't save audio of calls; optionally read the other side, translated, to you |

**Reading**

| Action | Description |
|---|---|
| Magic wand (Clean) | Switch between original and clean text |
| Translate button | Click to show or hide translations. The small arrow menu lets you translate into Chinese, English, or Japanese, and "Read Translations Aloud" reads what others say, translated, in your headphones |
| Subtitles button (⌃⌥S from any app) | Floating subtitles. Drag the subtitles to move them. Hover to adjust width and font size, or show only the translation (a hint above the subtitles says so until you first hover). Change the look in Settings → Subtitles |
| ⭐ Highlights Only | Show only highlighted paragraphs |
| Paragraph timestamp ▶ | Play the original audio from here. The playback bar at the bottom can pause, skip back or forward 5 seconds, scrub, and set speed from 1× to 2× |
| Click a speaker name | Rename (with calendar naming on, you can pick an invitee directly). Right-click to merge into another speaker |
| Right-click a paragraph | Read the original or translation aloud (a bit slower, good for shadowing), highlight, edit text (the translation is regenerated; a blank line splits it into two paragraphs), merge with the previous paragraph, change speaker or create a new speaker, copy, delete. Press ⌘Z to undo a mistake |

**Organizing**

| Action | Description |
|---|---|
| ✨ Summarize | Generate an overview, key points, action items, and vocabulary, written in the translation language and shown at the top of the transcript. The small arrow menu lets you choose the conversation type (General, Meeting, Lecture or Class, Interview) |
| Notes | Write your own notes in the right panel (you can also write an agenda before recording) |
| Ask | Ask questions about the current transcript in the right panel; answers are saved in the transcript. "What did I miss?" summarizes the last 5 minutes |
| Import button / ⌘O / drag files into the window | Transcribe audio or video files (select several to queue them up). The status bar shows progress, and you can cancel |
| ⇧⌘O / drag a web link into the window | Download audio from YouTube or other links and transcribe it. Right-click the transcript to open the original video |
| Export menu | Copy Text (⇧⌘C), Markdown notes, Word document, PDF, SRT / WebVTT subtitles, plain text, Video with Subtitles (for a transcribed video file, a copy as .mp4 with the subtitles drawn in, taking about a sixth of the video's length), the recording (you and the other side mixed into one .m4a), Share. Subtitle times count from the start of recording |
| Sidebar list and search field | Past transcripts, grouped by Today, Yesterday, Previous 7 Days, and so on. Right-click to star (pins to the top), rename, Show in Finder, or delete. Create new ones. Search the original text, translations, notes, summaries, and speakers; the status bar shows "N of M", and ⌘G / ⇧⌘G jumps to the next / previous result |

**Other**

| Action | Description |
|---|---|
| Settings (⌘,) | General (interface language, translation, automatic summary, shortcuts, open at login, menu bar timer, floating recording bar, Dock icon, meeting alerts, calendar naming), Audio (microphone, computer audio, recognize people by voice and known people, auto stop), Speak to Meeting, Subtitles (including earlier sentences), AI (API key, Claude Code or Codex subscription), Custom Words, Models & Storage (models, how long to keep recordings, export all as Markdown, notes folder) |
| Earshot icon in the menu bar | Start/stop, pause, language, translation, subtitles, interface language, Settings. While recording, the icon turns solid and shows the elapsed time |
| Window → Ask All Transcripts (⌥⌘A) | Ask about all transcripts; also reachable from the Ask panel. Click a source under an answer to open that transcript |
| Window → Vocabulary Notebook (⌥⌘V) | Vocabulary, meanings, and source sentences from all transcripts. Click a transcript name to open it. Export as flashcards (CSV) |
| Help menu | Welcome page, Setup Assistant, What's New, Check for Updates, keyboard shortcut list, Export Diagnostics (version, settings, devices, logs; no transcript content), Third-Party Notices |

You don't need headphones: when audio plays through the speakers, the microphone records it again, and "Remove Speaker Echo" (on by default) detects these duplicates. **Turn it off for shadowing practice**, or the sentences you repeat will be removed as echo.

AirPods work fine too: computer audio is captured before it is sent to the headphones, and if you put on or take off your headphones while recording, it reconnects automatically. The Mac's built-in microphone is used by default, because as soon as a Bluetooth headset's microphone is turned on, the headset switches to call mode and the sound becomes muffled; the same goes when the system default input is a virtual device such as BlackHole.

Transcripts are saved in `~/Library/Application Support/Earshot/Transcripts/` (JSON), and recordings under `Audio/<transcript ID>/` in the same folder (about 14 MB per source per hour; you can turn off saving recordings, or set how long to keep them in Settings). A transcript file that can't be opened is never deleted; the status bar says so and shows you the file.

### Apps that work with Speak to Meeting

Assuming Speak to Meeting is on and recording (the other side hears English by default). The easiest way is to turn on "Make It the System Microphone" in the Speak to Meeting menu: apps whose microphone follows the system default then need no setup of their own.

| App | How | Tested |
|---|---|---|
| FaceTime (video, audio, link calls) | Follows the system, or choose BlackHole 2ch under Video → Microphone | ✅ |
| iPhone calls taken on the Mac | Through the FaceTime app, as above (iPhone: Settings → Phone → Calls on Other Devices; Mac: FaceTime Settings → Calls from iPhone) | Not yet |
| WeChat | No microphone setting; relies on "Make It the System Microphone"; start Earshot first, then place or answer the call | ✅ |
| WhatsApp desktop | Usually follows the system | Not yet |
| Zoom, Tencent Meeting, Feishu/Lark, DingTalk, Teams, Google Meet, Webex, Slack, Discord, Telegram | The microphone usually defaults to "Same as System", so nothing to change; if a specific microphone is set, switch it to "Same as System" or BlackHole 2ch | Not yet |

What doesn't work: calls answered on the iPhone itself (the Mac can't get their audio); apps locked to a specific real microphone (switch them to "Same as System" or BlackHole).

## Testing

```sh
./scripts/test.sh                # unit tests, a few seconds
./scripts/test.sh --integration  # plus integration tests with real models, about 3 minutes (the BlackHole suite runs on its own last)
```

Interface screenshots (no screen needed, for example to check layout on an unattended machine): `EARSHOT_SNAPSHOTS=<folder> ./scripts/test.sh --filter SnapshotRender` saves the main window, Settings, Vocabulary Notebook, Speaking Stats, and more as PNG files.

The integration tests run the real models on conversations in `Tests/EarshotTests/Fixtures/` synthesized with the system `say` command (English, Japanese, Chinese, Korean, and a mix of three languages, each with two people; Cantonese with one person, plus a video). They check that key sentences are recognized, the two speakers are told apart, and each sentence's language is detected correctly. There is also a performance test with a 3-hour, 3000-paragraph transcript. `./scripts/test.sh --benchmark` (about 11 minutes) synthesizes 24 meeting sentences per language and gives them, clean, with noise and at phone quality, to Apple's recognizer alone and to Earshot, comparing their error rates; the results are in the design doc, "Accuracy measured".

## Project structure

These paths are all under `mac/`.

```
Sources/Earshot/
  AppLauncher.swift                        Decides at launch whether this is Earshot or the simple app
  EarshotApp.swift, ContentView.swift      Main window
  SubtitlesApp.swift, SubtitlesView.swift  The simple app (Hibiki)
  SubtitleFiles.swift                      Writing subtitle files next to a video
  SubtitledVideo.swift                     Drawing subtitles into a copy of a video
  TranscriptStore.swift                    UI state and settings (all mutable state lives here)
  TranscriptStore+Recording.swift          Start/stop, pause, committed text, echo removal, silence auto-stop, transcript library
  TranscriptStore+Translation.swift        Translating paragraphs and live text, AI polishing
  TranscriptStore+AI.swift                 Summaries, chapters, Ask, speaking coach
  TranscriptStore+Voices.swift             My voice, recognizing people by voice
  TranscriptStore+Editing.swift            Editing and undo
  TranscriptStore+Import.swift             Importing files and links
  TranscriptStore+Meetings.swift           Meeting prompts, calendar naming
  TranscriptStore+SpokenTranslation.swift  Speak to Meeting
  TranscriptStore+ReadingAloud.swift       Reads the other side, translated, to you
  TranscriptStore+Updates.swift            Checking for a new version
  Transcript.swift, SessionLibrary.swift   Data model, saving and loading
  TranscriptionLanguage.swift              Supported languages and their models
  MicrophoneCapture.swift, SystemAudioCapture.swift, AudioDevices.swift   Audio capture, devices
  CaptureTimeline.swift                    Fills dropped capture with silence so times match the clock
  SourcePipeline.swift                     Processing pipeline for each audio source (and ModelLibrary: each model loaded once)
  ModelPreparer.swift                      Loads Apple's speech model, the recognizer and speakers at once before recording
  LiveTranscriber.swift                    Apple SpeechAnalyzer, live preview
  SpeakerTracker.swift                     Sortformer speaker separation
  SpeechRecognizers.swift                  Final recognition: Parakeet, SenseVoice, automatic language detection
  SentenceAligner.swift                    Sentence splitting and alignment (pure functions)
  TextCleaner.swift, EchoFilter.swift      Clean mode, echo removal (and RecentSpeech: what Earshot itself just said)
  SpeakerStats.swift                       Speaking Stats
  WordReplacements.swift                   Custom Words
  BlackHoleInstaller.swift                 One-click BlackHole install (downloads the official package, checks it, installs it after one password prompt)
  ModelSource.swift                        Where models download from (Hugging Face or its mainland China mirror), with fallback
  ModelCatalog.swift                       The list of every model: purpose, size, source, license; the sizes in the app come from it, and tests check the notices and the READMEs against it
  Translator.swift                         Translation (Apple Translation framework)
  ClaudePolish.swift, AIBackends.swift    Optional AI: translation polishing, summaries, Q&A; API key or Claude Code / Codex subscription
  SubtitlePanel.swift                      Floating subtitles
  StatusLine.swift                         Which message the main window's status bar shows (precedence)
  LanguageMismatch.swift                   Notices a chosen language that isn't what is heard (several sentences in a row in another language)
  SystemAudioCheck.swift                   Whether silence while sound plays means "System Audio Recording" is off
  RecordingBar.swift                       Floating recording bar (time without pauses)
  SpeechOutput.swift, ReadAloud.swift      Speak to Meeting, reading paragraphs aloud
  SpeechQueue.swift                        Says queued sentences in order (prepared in parallel, cancelled as a whole, stuck ones skipped)
  SpeechPolisher.swift                     Polishes what you already say in the meeting's language (on-device model; preview feature, hidden by default)
  SystemInputSwitcher.swift                Makes the virtual device the system microphone during Speak to Meeting (WeChat etc.)
  SpeechSynthesis.swift                    Kokoro natural voice, whole-sentence synthesis, collecting utterances
  Summarizer.swift, TranscriptQA.swift, ChatView.swift   Summary, Ask (Apple on-device LLM)
  Chapters.swift, SpeakerTimeline.swift    Chapters, speaker timeline
  NotesView.swift                          Notes
  SpeakingCoach.swift, CoachView.swift     Speaking coach (preview feature, hidden by default)
  VocabularyNotebook.swift                 Vocabulary Notebook
  LibraryQA.swift, LibraryChatView.swift   Ask All Transcripts
  FileTranscriber.swift, LinkDownloader.swift   File import, downloading from links
  AudioRecorder.swift, PlaybackController.swift   Saving recordings, playback
  RecordingExporter.swift                  Exports the recordings mixed into one file
  TranscriptExporter.swift, TranscriptSearch.swift   Export, search
  NotesFolderSync.swift                    Sync to a notes folder
  VoiceProfile.swift, VoiceSetupView.swift Recognizing "Me"
  VoiceLibrary.swift                       Recognizing people by voice (voiceprint library)
  MeetingDetector.swift, CalendarEvents.swift   Meeting alerts, calendar naming
  MenuBarMenu.swift, GlobalHotKey.swift, AppPresence.swift   Menu bar, shortcuts, login and Dock
  URLCommands.swift, ShortcutsView.swift   earshot:// links, keyboard shortcut list
  ThirdPartyNotices.swift                  Third-party notices (Resources/ThirdPartyNotices.txt)
  SidebarGroups.swift                      Transcript list grouping
  SettingsView.swift, Storage.swift, WelcomeView.swift   Settings, storage, welcome page
  UpdateChecker.swift                      Looks for a new version once a day (latest.json in the public releases repository)
  WhatsNew.swift                           This version's new features, shown once after an update
  SetupAssistant.swift                     First-run setup assistant (languages, permissions, translation packs, models, Apple Intelligence)
  Diagnostics.swift, PCMConverter.swift    Logging and diagnostics, audio format conversion
Resources/                                 Info.plist, icon, Chinese interface (zh-Hans.lproj)
Tests/EarshotTests/                        Swift Testing tests and test audio
scripts/                                   build.sh, make-dmg.sh, publish-release.sh, test.sh, setup-signing.sh, make-icon.swift
docs/                                      Design document, development notes, backlog
```

## Documentation

- [Changelog](CHANGELOG.en.md): what each version added
- [Design document](docs/DESIGN.en.md): overall architecture, the reasons behind each technical choice, and known limitations
- [Development notes: wrong turns](docs/LESSONS.en.md): approaches tried and abandoned, and pitfalls we hit
- [Install notes](docs/INSTALL.en.md): installing from the DMG, the first launch, permissions, model downloads, uninstalling (also inside the DMG)
- [Backlog](docs/BACKLOG.en.md): things not done yet (cross-platform and iPhone versions, hotword boosting)
- [CLAUDE.md](CLAUDE.md): project rules (every feature needs tests, one feature per commit, push after committing)

## Acknowledgments

The full license notices are in [Resources/ThirdPartyNotices.txt](Resources/ThirdPartyNotices.txt).

- [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0): Core ML versions and Swift APIs for Parakeet, SenseVoice, and Sortformer
- NVIDIA [Parakeet](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) and [Sortformer](https://huggingface.co/nvidia/diar_streaming_sortformer_4spk-v2), Alibaba FunAudioLLM [SenseVoice](https://huggingface.co/FunAudioLLM/SenseVoiceSmall)
- Apple SpeechAnalyzer, Translation, Foundation Models
