# Earshot for Mac

This file covers the Mac app in `mac/`; every path and command below is relative to `mac/`. Rules for the
whole repository (Mac and Windows) are in `../CLAUDE.md`.

Live transcription for macOS (English, Japanese, Chinese, Korean, Cantonese), in the spirit of Otter.ai. It
captures the microphone and system audio, shows a fast live preview, then finalizes each sentence with an
accurate model, labels who spoke, and translates. Everything runs on-device except the optional AI features
(Claude API, or the user's Claude Code / Codex subscription tools).

## Rules

1. **Every feature has tests.** New features and bug fixes ship with tests in `Tests/EarshotTests` that cover
   the new behaviour. Run `./scripts/test.sh` before committing and only commit when it passes. If the change
   touches audio capture, speech recognition, diarization, or `SourcePipeline`, also run
   `./scripts/test.sh --integration`.
2. **One feature per commit.** Each commit contains exactly one feature or fix, together with its tests and
   its documentation. Do not bundle unrelated changes; split them into separate commits.
3. **Push after every commit.** After committing, run `git push` so `origin/main`
   (https://github.com/lilu007-github/Earshot) always matches local `main`.
4. **Code and docs are always in sync.** Every commit that changes behaviour updates the docs in the same
   commit — no "docs follow-up" commits. Before committing, check each of these and update what the change
   affects:
   - `README.md`: feature list, usage tables, settings summary, requirements, model table, project structure
     (every source file is listed).
   - `docs/DESIGN.md`: how it works and why, and the known limits.
   - `CHANGELOG.md`: a line under "未发布" (Unreleased).
   - `docs/LESSONS.md` for dead ends and mistakes; `docs/BACKLOG.md` when something is done or deferred.
   - This file's Architecture section when a component is added or changes role.
   - Text inside the app that describes features: the welcome sheet (`WelcomeView`), the keyboard shortcuts
     window (`ShortcutsView`), Settings footers and help tags.
   The docs are bilingual: each Chinese file has an English twin next to it (`README.md` / `README.en.md`,
   `CHANGELOG.md` / `CHANGELOG.en.md`, `docs/DESIGN.md` / `docs/DESIGN.en.md`, `docs/LESSONS.md` /
   `docs/LESSONS.en.md`, `docs/BACKLOG.md` / `docs/BACKLOG.en.md`). Update both languages in the same commit,
   with the same sections in the same order; links in English files point to the English files.
   Write the docs before running the tests, and run the tests last: if a docs pass touches code or interface
   text, the tests must run again before the commit (see LESSONS #28).

## Interface text

Write interface text in English and add its translations to `Resources/zh-Hans.lproj/Localizable.strings`
(Simplified Chinese) and `Resources/ja.lproj/Localizable.strings` (Japanese; `LocalizationTests` fails when
either lacks a string or the two differ in keys). Keep `%1$@`-style positional placeholders where word order
differs. Use literals or
`LocalizedStringKey` in views and `String(localized:)` in code; never build interface text with `+` or a
ternary of plain strings.

## Logging

Log notable events with `Log.<category>` (`Diagnostics.swift`, subsystem `com.luli.Earshot`). Never log
transcript text or translations; mark device names, languages, and error messages `privacy: .public`.

## Commands

- Build the apps: `./scripts/build.sh` → `build/Earshot.app` and `build/Hibiki.app` (one binary
  packaged twice, its symbol table stripped and kept in `build/Earshot.dSYM`; open with `open build/Earshot.app`). It signs with
  the stable local identity from `./scripts/setup-signing.sh` (run once) so macOS keeps permissions.
- Installers: `./scripts/make-dmg.sh --build` → `build/Earshot-<version>.dmg` and `build/Hibiki-<version>.dmg`
  (one app each, a link to Applications, and `docs/INSTALL.md` / `docs/INSTALL.en.md` as install notes). Locally signed, so other Macs allow it once
  (no Developer ID or notarization yet). With `EARSHOT_DEVELOPER_ID` (build.sh signs with the hardened runtime and
  `Resources/Earshot.entitlements`) and `EARSHOT_NOTARY_PROFILE` (make-dmg.sh notarizes and staples), it is ready
  to distribute; a new entitlement is needed for anything the hardened runtime blocks.
- Releases for testers: `./scripts/publish-release.sh` uploads the DMGs and `latest.json` (from make-dmg.sh) to the
  public `lilu007-github/Earshot-releases` repository, which `UpdateChecker` reads. It refuses a DMG older than the
  app it was made from, an uncommitted tree, and an unpushed HEAD. Publishing is outward-facing: only when asked.
- Unit tests: `./scripts/test.sh`
- Docs (Chinese, each with an `.en.md` English twin): `README.md`, `docs/DESIGN.md` (architecture and
  decisions), `docs/LESSONS.md` (dead ends), `docs/BACKLOG.md`, `CHANGELOG.md`. Kept in sync with the code by rule 4.
- Screenshots without a screen: `EARSHOT_SNAPSHOTS=<folder> ./scripts/test.sh --filter SnapshotRender`.
- Accuracy benchmark: `./scripts/test.sh --benchmark` (`AccuracyBenchmarkTests`: Apple alone against Earshot over the
  meeting sentences synthesized with `say`, clean, noisy and at phone quality, scored by `ErrorRate`; about 11 minutes;
  `EARSHOT_BENCHMARK_LANGUAGES=korean,japanese` runs some; table in `build/accuracy.md`, results in DESIGN "Accuracy measured").
- Unit + integration tests: `./scripts/test.sh --integration` (real models over
  `Tests/EarshotTests/Fixtures/conversation.wav`; downloads models on first run, about three minutes). A full run
  goes in two passes, the BlackHole suite on its own last; timing limits there scale by `TestLoad.factor` (LESSONS #51).

Swift 6 language mode. A callback called on another thread (audio buffers, Core Audio blocks, progress) must be
`@Sendable`: a non-Sendable closure made on the main actor is checked to run there and crashes on the audio thread.
`@unchecked Sendable` / `nonisolated(unsafe)` only with the reason written beside it (DESIGN "Project").

Only the Command Line Tools are installed (no Xcode): use SwiftPM, not `xcodebuild`. Tests use Swift Testing
(`import Testing`), not XCTest; `scripts/test.sh` adds the framework search paths the CLT need.
Settings in tests go in `MemoryDefaults()`, never `UserDefaults(suiteName:)`: a suite named per test leaves a
file in `~/Library/Preferences` on every run.

## Architecture

- `AppLauncher` (`@main`): the same binary runs as Earshot (`EarshotApp`) or as the simple video-subtitles app
  Hibiki / 同声字幕 (`SubtitlesApp`, bundle id `com.luli.EarshotSubtitles`, kept from its first name), which reuses `TranscriptStore` with
  settings fixed by `SubtitlesApp.configure` (only the video and subtitle languages are the user's);
  `makeSubtitleFiles(for:)` + `SubtitleFiles` write language-named files such as .zh.srt and .ja-zh.srt beside a video;
  `makeSubtitledVideo` + `SubtitledVideo` draw cues into a copy of the video (Core Image composition, Export menu and
  Hibiki's checkbox). Changes to shared code affect both apps.
  Both apps install `AppDelegate` (in `EarshotApp.swift`): quitting stops a recording in progress and saves first
  (`TranscriptStore.prepareToQuit`).
- `MicrophoneCapture` / `SystemAudioCapture` (Core Audio process tap) deliver `AVAudioPCMBuffer`s.
  `SystemAudioCapture` rebuilds itself when the default output device or its sample rate changes (`AudioDeviceObserver`),
  and takes the rate from the aggregate device, not the tap's format, which does not follow the device; each IO cycle it
  keeps only the tap's own buffers, the last in the list, since an output device that also records (BlackHole, a headset)
  puts its input streams first (`tapBuffers`, LESSONS #58).
  Both pass each buffer's capture host time; `CaptureTimeline` fills audio that never arrived with silence so
  times stay on the clock (LESSONS #47).
  `MicrophoneCapture` records from `AudioInputDevices.choose` (built-in mic instead of a Bluetooth or virtual default,
  so AirPods do not drop to call quality) and restarts on `AVAudioEngineConfigurationChange` or when the input
  unit's real device drifts off the chosen one (no notification when a call app starts voice processing);
  `switchDevice()` moves it to a newly chosen microphone mid-recording. Turning a source on or off mid-recording
  (`applySourceChoice`) builds or tears down its pipeline; a late source's pieces are offset onto the recording's
  audio time (`sourceOffsets`, from the other source's `CaptureTimeline.deliveredSeconds`). Both report a restart that failed even after
  a retry through `onFailure`; `TranscriptStore.captureFailed` shows it in the status bar (`captureError`).
- `SourcePipeline`, one per audio source:
  - `LiveTranscriber`: Apple `SpeechAnalyzer`, only the grey live preview (with per-word times).
  - `SpeakerTracker`: FluidAudio Sortformer streaming diarization plus recent 16 kHz audio.
  - Commit loop: when confirmed diarization shows a pause or a speaker change (`SentenceAligner.nextCut`),
    cut the audio at the quietest point (windows never overlap), transcribe it with Parakeet, and assign
    words to speakers. Do not segment by Apple's final results: in Japanese they can span 10+ seconds.
- `ModelPreparer`: `start()` loads Apple's speech model, the recognizer (`PreparedRecognition`) and Sortformer at once;
  `TranscriptStore.modelPreparer` is replaced in tests. The models themselves are loaded once per app run by
  `ModelLibrary` (`LoadOnce`). Both apps call `startPrewarming` at launch, which loads them in the background
  (and again when the language changes) if they are on disk; tests never set `prewarms`.
- `TranscriptionLanguage`: per-language settings (Apple locale, final model, word spacing, punctuation).
  `TranscriptStore.languageChoice` nil means automatic detection, choosing among `automaticLanguages` (default:
  system language + English; all in Hibiki); a guess outside them is re-read by a language-bound SenseVoice
  (`ModelLibrary.senseVoiceManager(language:)`, sharing the loaded models).
- `SpeechRecognizers`: `ParakeetRecognizer` (English, Japanese; word times; one transcription at a time through a
  `SerialQueue`, since both pipelines share one `AsrManager`), `SenseVoiceRecognizer` (Chinese,
  Korean, Cantonese; text-norm 14 for punctuation; no word times; with Korean set, `SourcePipeline` replaces its text with
  Apple's final words, `finalTextFromApple`, waiting up to `appleFinalWait` for them), `AutomaticRecognizer` (SenseVoice detects each sentence's
  language, then Parakeet re-reads English/Japanese; one per source, since it remembers the previous sentence's
  language). Pieces carry their language; in automatic mode the
  pipeline restarts Apple's preview in a new language after two sentences in it.
- `SentenceAligner`: pure functions behind the commit step (token→word, speaker labelling, grouping,
  punctuation). Put new transcript logic here or in other pure types so it can be unit tested.
- `Translator` (`AppleTranslator`, behind the `Translating` protocol): on-device translation of each paragraph's
  clean text into the target (`TranscriptionLanguage.translationTargets`: Chinese, English, Japanese), going
  through English when Apple can't translate a pair directly (Cantonese → Chinese). `TranscriptStore.translatePending()` retranslates paragraphs whose text
  changed since their last translation (`TranscriptEntry.translationSource`); `translatePreviews()` gives the
  grey live text a rough translation, one request per source at a time.
- `SubtitlePanel` / `SubtitlePanelController`: floating subtitles in a non-activating `NSPanel` that must never
  take focus (some video sites pause when the browser loses focus). Keep `canBecomeKey == false`.
  Left out of screen sharing, recordings and screenshots (`sharingType = .none`) unless
  `subtitlesVisibleWhenSharing` is on.
- `RecordingBar` (`RecordingBarController`, behind `RecordingBarPresenting`): a non-activating panel with the time,
  Pause, Stop and Open Earshot while recording, never in screen sharing (`sharingType = .none`) (`showRecordingBar`; nil presenter in Hibiki and tests). Times shown to
  the user come from `RecordingClock`, which leaves out pauses; `pipelineStart` stays audio time.
- `MenuBarMenu` and `GlobalHotKey` (Carbon `RegisterEventHotKey`, ⌃⌥E start/stop, ⌃⌥S subtitles): control
  recording without activating Earshot. The single `TranscriptStore` is created in `EarshotApp`.
- `Summarizer` (`OnDeviceSummarizer` behind `Summarizing`): overview, key points, action items, and vocabulary
  in the translation language, with summary styles (`SummaryStyle`); `Chapters` titles long transcripts. Uses `DynamicGenerationSchema` because `@Generable` needs Xcode's macro plugins.
  Feeds "original（Chinese translation）" lines and chunks long transcripts (about 4k-token context).
- `TranscriptExporter`: pure functions for Markdown notes and SRT subtitles (original / Chinese / bilingual).
- `TranscriptSearch`: case/width-insensitive search over text, translations, summaries, and speaker names,
  plus highlighting for the sidebar and transcript.
- `EchoFilter`: without headphones the microphone hears the speakers; microphone pieces are held 2.5 s and
  dropped if they approximately match (edit distance) what system audio said nearby. Toggle: Remove Speaker Echo.
  When system audio's copy starts `farEndEchoDelay` (0.15 s) or more later, it is the other side sending the
  user's words back: the microphone's copy stays and the system copy goes (`farEndCopy`, `isFarEndEcho`), timed from the
  sentence that matched (`SentenceStarts`, `EchoFilter.echoRange`), not the paragraph's last.
  `RecentSpeech` (same file): what Earshot itself said aloud in the last 15 s, counted from the end of playback;
  reading aloud and Speak to Meeting each keep one to recognize the microphone hearing it back.
- `VoiceProfile` / `VoiceSetupView`: the user's voice sample (local only). Each run enrolls it in the microphone's
  `SpeakerTracker` (Sortformer `enrollSpeaker`); that slot's speaker is named after the user (`Speaker.isMe`).
- `SpeechOutput` (behind `Speaking`, which covers speaking, `stop()` and the voice settings, so the store holds only
  `speaker` and `listener` and test fakes go through the same calls): spoken translation of the user's microphone
  words into a virtual device (BlackHole) that meeting apps use as a microphone. `UtteranceCollector` waits until the user stops talking
  (`SourcePipeline.isSpeaking`, from diarization) before speaking a whole utterance, translated early on its own
  `speechTranslator` (or, already in the other side's language with `polishSpeech`, rewritten by `SpeechPolisher`); `SpeechSynthesis` renders it completely (Kokoro natural voice, a woman's or a man's per
  `NaturalVoice`; system voice as fallback) and `SpeechOutput` plays one buffer per sentence, in order; `SpeechQueue` keeps sentences in order while they are translated (one for Speak to Meeting, one for reading aloud). Listen to changes here on
  the real device (`BlackHoleIntegrationTests` records and transcribes what reaches BlackHole). `sayIntroduction`
  speaks a fixed "I'm using a live translator; this call is transcribed (and recorded)" sentence straight to
  `speaker`; `saveAudioWhenSpeaking` off keeps calls text-only (`savesAudioThisRun`). Speak to Meeting starts and
  stops mid-recording from `speakTranslation`'s didSet; the microphone's pass-through reads the current output
  from `PassThroughSlot`. The other direction,
  `readOtherSideAloud` (`TranscriptStore+ReadingAloud`), reads system-audio pieces translated through a second
  `SpeechOutput` on the default output (`listener`), and keeps that text so the microphone's echo of it isn't sent.
  `SystemAudioCapture` excludes Earshot's own process so this speech is not transcribed. `SystemInputSwitcher`
  (optional) makes BlackHole the system microphone meanwhile, for apps like WeChat, and restores the user's afterwards.
- `FileTranscriber` (behind `FileTranscribing`): imports audio/video files; diarizes the whole file, then cuts
  windows with the live `nextCut` rules. `TranscriptStore.importFile(_:)` makes a transcript named after the file.
- `AudioFileRecorder` saves each run/source as AAC (`TranscriptSession.recordings`); `PlaybackLocator` maps
  paragraphs to file offsets and `PlaybackController` (AVPlayer) plays them. Tests must not start playback.
- `MeetingDetector` (pure state) + `AudioProcesses` (Core Audio process objects): prompts to start/stop when a
  meeting app starts/stops using the microphone. `TranscriptStore.presentMeetingPrompt` replaces the window in tests.
- `TextCleaner`: the "Clean" reading mode (drops fillers, collapses stutters). Saved text stays verbatim.
- Optional AI (`AIBackends`, `ClaudePolish`): everything goes through `TextCompleting` — `ClaudeClient`
  (API key in the keychain) or `CommandLineCompleter` (Claude Code / Codex signed in with the user's
  subscription, run once per request in an empty folder; Claude Code has no tools; Codex runs with every feature that acts turned off, `codexFeaturesOff`, see DESIGN). Used for polishing translations (`polishWithClaude`) and,
  behind the separate "Summaries and Questions" switch (`aiClientForAnswers`), for summaries, questions, chapter
  titles, Ask All Transcripts, and the speaking coach (`SpeakingCoach`, `CoachView`).
- `VoiceLibrary`: WeSpeaker voiceprints of people the user named (`Voices.json`, no audio); speakers are
  recognized while recording (`SpeakerTracker.audio(of:)`) and after stop/import (`RecordedSpeakerAudio`).
- `LinkDownloader` (`YTDLPDownloader`): yt-dlp fetches a web video's audio into the new transcript's folder,
  then it is imported like a file.
- `LibraryQA` / `LibraryChatView`: Ask All Transcripts — `LibraryContext` picks the most relevant lines across all
  transcripts by shared terms, then the AI backend or the on-device model answers with sources.
- `BlackHoleInstaller`: downloads the pinned BlackHole package (Earshot-releases mirror, then the developer),
  checks its SHA-256, installs it with one administrator prompt (`osascript`, `installer`, restart `coreaudiod`),
  falling back to Apple's Installer (Speak to Meeting menu and setup assistant when no virtual device is found).
- `ModelLibrary` (in `SourcePipeline.swift`): every model load goes through `LoadOnce`, so concurrent requests share one load.
- `ModelSource`: where FluidAudio downloads models (`ModelRegistry.baseURL`: Hugging Face, or hf-mirror.com in
  mainland China); `ModelLibrary.withFallback` retries a failed load once from the other host.
- `SetupAssistant` / `SetupAssistantView`: first-run setup after the welcome sheet (and from Help): languages,
  permissions, translation language packs (`translationPairs`, `prepareTranslation`), models (`models`, loaded
  through `ModelLibrary`), Apple Intelligence. Shown once (`didFinishSetup`).
- `WhatsNew`: this version's highlights, once after an update (`lastSeenWhatsNew`). Bump the version in
  `Resources/Info.plist` and add its items for each build handed out (`WhatsNewTests`).
- `ThirdPartyNotices`: opens `Resources/ThirdPartyNotices.txt` (Help menu of both apps; build.sh and make-dmg.sh copy
  it). Most libraries and models used require attribution: adding one means adding it there (`ThirdPartyNoticesTests`).
- Other pure helpers with tests: `StatusLine` (which message the status bar shows, in order), `WordReplacements` (custom words), `SpeakerStats`, `SpeakerTimeline`,
  `SidebarGroups`, `CalendarMatcher`, `VocabularyNotebook`, `URLCommand` (earshot:// links),
  `SilentCaptureDetector` (a refused system audio permission, from silence while an app plays), `ModelCatalog` (every
  model with its size, source and license; tests check the notices and READMEs against it), `NotesFolderSync`
  (Markdown copies in a notes folder, with YAML properties up top, written from `saveNow()` when not recording).
- `TranscriptStore` (UI state; settings through an injected `UserDefaults`, so tests pass `MemoryDefaults`). All
  stored state is declared in `TranscriptStore.swift`; behaviour lives in `TranscriptStore+<Area>.swift`
  extensions (Recording, Translation, AI, Voices, Editing, Import, Meetings, SpokenTranslation, ReadingAloud, Updates). Members the
  extensions share are internal rather than private; keep helpers used by one file `private` there. →
  `TranscriptSession` (model; `append` groups committed speech into paragraphs and numbers new speakers; its `init(from:)` skips parts that no longer decode, LESSONS #50) → `SessionLibrary` (JSON files in
  `~/Library/Application Support/Earshot/Transcripts`; unreadable files are kept and listed in `unreadable`, originals of files read in
  part go to `Originals/` before their first save, and files carry `formatVersion`).

Models are cached in `~/Library/Application Support/FluidAudio` (about 1.8 GB with every language). Without the local signing
identity the app is ad-hoc signed, and macOS asks for microphone and system-audio permission after each rebuild.
