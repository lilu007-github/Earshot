# Backlog

[中文](BACKLOG.md) | **English**

Things not done yet that we want to do. Update the status and conclusions here before starting on one.

## Left over from the second code review (2026-10-08)

Of what the review with one bug-hunting subagent per area found (LESSONS #43), everything local has been fixed in 33 commits; what remains is large or needs a product decision, in order of worth.

**Product decisions**

1. (Done 2026-10-15: an "Allow Links to Control Recording" setting, off by default, a status-bar notice when blocked, note text capped at 1000) **Any web page can trigger `earshot://` links**: `earshot://start` turns on the microphone and system-audio capture, `earshot://stop` ends a meeting transcript in progress, `earshot://note?text=…` injects notes, all silently once the browser's "always allow" is set. Options: an "Allow links to control recording" setting, off by default; or a non-focus-stealing confirmation strip for start/stop (reusing `SubtitlePanel`); and a length limit on `note`. Which one depends on whether Shortcuts / Raycast users need zero confirmations.
2. (Done 2026-10-21: every feature that lets it act is off, including commands, plugins, computer use, web search and MCP; a canary file can't be read in a real test; see "Using a subscription instead of an API key" in the design doc) **The Codex backend's sandbox**: `--sandbox read-only` still runs commands and reads the whole disk, and transcript text in prompts is an injection channel (now stated in the design doc). Really tightening it means finding out whether Codex's config can turn off command execution, or keeping API keys only in a commercial version (see "What commercialization requires", item 4).

**Structural refactors (each worth its own series of commits)**

3. (Done, 2026-10-19: `TranscriptSession.append`, `SessionAppendTests`) **Move paragraph grouping and speaker numbering into `TranscriptSession`**: `TranscriptStore+Recording.add` (grouping, numbering, isMe, echo holding) is the "transcript logic" CLAUDE.md says belongs in pure types, testable only by driving the whole store; the duplicate-number bug came from the rule living in two places. Target: a `TranscriptSession.append(piece:from:run:)` with pure-function tests.
4. (Done: 2026-10-19 the two "translate, wait for the previous sentence, speak" chains became `SpeechQueue`, cancelled as a whole with a 30-second limit per sentence; 2026-10-20 `Speaking` gained `stop()` and the voice settings, so `speaker` and `listener` are the only variables and `speechOutput`/`listenerOutput` are gone) **Give `Speaking` a full lifecycle**: it has only `speak` and a played callback; stop and cancel live in `SpeechOutput` and the store, which is why the `speaker/speechOutput` and `listener/listenerOutput` pairs exist and the fakes tests inject bypass the layer where the bugs were. `speak(_:from:noting:)` and `readAloud` are the same "translate, await the previous, speak" chain written twice. Extract a testable ordered queue (chain + cancellation + per-sentence timeout).
5. (Done, 2026-10-19: pausing, the silence watch, recording cleanup and `allSessions` moved into `+Recording`, the update check into its own `+Updates`; `run` now reads `session.runs`; the three `allSessions` became one; `isSavingAudio` and `savesAudioThisRun` turned out not to duplicate each other, one being "audio files are really being written" and the other "whether to try", now said in a comment) **Re-cut the `TranscriptStore` extensions by responsibility**: `+AI.swift` holds the silence watch and recording retention, `+Voices.swift` holds pause, `+Editing.swift` holds the update check, and `TranscriptStore.swift` has empty `MARK`s; `run` duplicates `session.runs` and `isSavingAudio` duplicates `savesAudioThisRun`; `allSessions` (the library with the open transcript substituted) is written three times.
6. (Done, 2026-10-19: `StatusLine.make`, order tested in `StatusLineTests`; of the controls, the language options, Automatic's toggles and the microphone picker were already shared views, and the translation-language picker written out five times became `TranslationTargetPicker`) **Extract the status bar's priority into a pure type**: `ContentView.statusBar` is a dozen-way `switch` deciding which message wins, untestable; a `StatusLine.make(…)` would make the order testable. The language/translation/microphone controls are declared four times (toolbar, menu bar, Settings, setup assistant) and could be shared.

**Small**

7. (Done, 2026-10-19: after a switch Settings says in orange which host this run uses; the caption says Automatic goes by the system region) After the automatic model-source fallback (`ModelLibrary.withFallback` changes the global `ModelRegistry.baseURL`), Settings still shows the source the user chose; "mainland China" is the system region, not the location. At least a sentence in the Settings caption.
8. (Done, 2026-10-19: `terminate()` turned out to end the whole process group already; added SIGKILL to the group 5 seconds later and a timeout message with the seconds) `CommandLineCompleter`'s timeout only `terminate()`s the direct child; Codex's npm launcher spawns a native child that keeps the stdout pipe open, so `readDataToEndOfFile` can wait past the timeout. Terminate the process group, and say "timed out" in the error.
9. (Done 2026-10-15: lenient reading, a copy of the original, unreadable files in the status bar, a format version; see DESIGN "Unreadable transcripts don't vanish") Undecodable transcript files vanish silently (`SessionLibrary.load` uses `try?`) and there is no schema version; the next required field added to a nested type (summary, coaching, chapters) makes every transcript with a summary disappear from the library. At least log and keep the file; better, a version number and a test that loads an older JSON.
10. (Done 2026-10-15: the BlackHole suite runs on its own, timing checks loosen by `TestLoad.factor` in the integration run, the polisher's limit follows a short sentence in the same test, the summary content check gets a second try; two full integration runs in a row passed) **Integration tests are fragile under load**: the BlackHole and pipeline suites contend for the models when run together and time out, and `OnDevicePolisherIntegrationTests`' 5 s limit became 25 s in a full run; each passes alone. Unit tests have it too: `LongTranscriptPerformanceTests` (50 ms and 100 ms limits) took 0.24–0.28 s on a busy machine, and `AudioDeviceObserverTests`' coalescing timing occasionally fails; both pass when rerun alone. A full integration run on 2026-10-12 also saw `WaitTests.givesUpOnATaskThatNeverEnds` (a 2 s limit taking 5 s) and `OnDeviceSummarizerIntegrationTests` (the summary missing "Wednesday"); both pass alone too. `test.sh --integration` should run those suites one after another, or the timing assertions should be relative to a baseline.
11. **The far-end echo (`farEndCopy`) needs tuning from real calls**: each match logs the delay between the two sources. (a) Deleting a system paragraph already in the transcript is costly (a wrong call deletes the other side's words); if delays cluster near 0.15 s, require a larger margin for deleting a paragraph than for skipping a new sentence. (b) (Done 2026-10-20: `SentenceStarts` times the matched sentence; `farEndCopy` times the system paragraph from its first piece) Matching uses the paragraph's `lastUpdate` (its last sentence's start), so an earlier sentence of a multi-sentence paragraph sent back gets a wrong delay; use the matched sentence's own start. (c) (Done 2026-10-15) When the system copy finalizes first it is already queued for "Read the Other Side to Me"; deleting the paragraph should cancel that reading, or someone with reading on first hears their own words translated back.
12. (Done, 2026-10-19: reading and writing on GCD threads, GCD timers) **`CommandLineCompleter` fails when the task threads are all busy** (found in the 2026-10-19 integration run): the standard input for Claude Code is written from a `Task.detached`, which couldn't run while the test process stalled 9–14 s at startup, so Claude Code gave up with "Input must be provided either through stdin…"; the timeout's `Task.sleep` wakes too late as well (`SpeechQueue` already uses a GCD timer). Both should move to GCD or a thread, in one small commit.
13. **Preview features, to be released once verified**: behind `TranscriptStore.previewFeatures`, turned on with `defaults write com.luli.Earshot previewFeatures -bool YES`. (a) (hidden 2026-10-19) "Polish What I Say in English": the on-device model rewrites what is about to be said into a meeting, where a wrong rewrite is worse than an unpolished sentence, and the prompt once turned a question into agreement; release after trying it on real calls. (b) (hidden 2026-10-19) The speaking coach: it needs the on-device model to return JSON, small models often get the format wrong and the user sees only "unreadable answer", and it is far from the live-translation core; release once on-device parsing is reliable or users with an AI backend ask for it.

## Cross-platform

Today almost every layer of Earshot depends on Apple technology: SwiftUI / AppKit (interface), Core Audio process tap (capturing computer audio), SpeechAnalyzer (gray preview), Translation (translation), Foundation Models (summaries), and FluidAudio, which supports only Apple platforms (Core ML versions of Parakeet, SenseVoice, and Sortformer).

| Platform | Feasibility | What can be reused | Main limitations |
|---|---|---|---|
| iPhone / iPad | Easiest | Most non-UI code: `SentenceAligner`, `TextCleaner`, `Transcript`, `TranscriptSearch`, `TranscriptExporter`, `Summarizer`, `Translator`, `SessionLibrary`, `SourcePipeline`. FluidAudio, SpeechAnalyzer, Translation, and Foundation Models are all available on iOS 26 | iOS doesn't allow recording other apps' audio, so only the microphone works, which suits in-person conversations. Subtitles can't float over other apps (only a Picture in Picture workaround). Background running and memory (models are about 0.7–1.3 GB) are limited |
| Windows | Mostly a rewrite | Design, testing approach, docs, test audio | Capture system audio with WASAPI loopback. Use sherpa-onnx for recognition and speaker separation (it can also run ONNX versions of Parakeet and SenseVoice). Translate with a local model (NLLB / Opus-MT) or the cloud. Build the UI with WinUI, Tauri, or Flutter |
| Android | Mostly a rewrite | Same as Windows | Kotlin. Can record other apps' audio (AudioPlaybackCapture on Android 10+), but only from apps that allow it. Recognition can also use sherpa-onnx |

**Recommendations**

1. For mobile, start with an iPhone version: focus on in-person conversations (microphone) and viewing and searching past transcripts. Move the reusable code into a shared Swift package, so the Mac and iPhone apps each only write their own UI and audio capture.
2. If Windows / Android are needed, design a new cross-platform core (for example Rust or C++ + sherpa-onnx), with a separate UI for each platform or a cross-platform framework. The work would take months.

**Still to decide**: which platform comes first, and the main use case (watching videos, meetings, in-person chats).

### iPhone version: how to install it on a phone (discussed 2026-10-01, for later)

You can use it yourself without publishing on the App Store:

| Method | Cost | Valid for | Limitations |
|---|---|---|---|
| Install directly from Xcode (free Apple ID) | Free | 7 days; reinstall from the Mac after it expires | No iCloud sync or similar features |
| Paid developer account | $99 per year | 1 year | iCloud sync of transcripts between Mac and iPhone. Can send to others for testing via TestFlight (not public, each test build lasts 90 days) |
| App Store release | Same as above | — | Only needed if strangers should be able to download it |

Prerequisites: install the full Xcode (only Command Line Tools are installed now, which can't build the iPhone version) and sign in with an Apple ID in Xcode. The iPhone needs "Developer Mode" turned on.

Plan: first build a version for personal use with the free method, focused on in-person conversations (the iPhone can only record the microphone) and viewing transcripts. Move shared code into a shared Swift package. If it proves useful, then consider a paid account and iCloud sync.

## Ideas worth borrowing from AudioScript (2026-10-29)

Source: [AudioScript](https://github.com/niyongsheng/AudioScript) (niyongsheng, MIT licence, v0.4.0, still updated on 2026-10-29). Tauri 2 + React + Rust, one codebase for macOS 14.2+, Windows 10+ and Ubuntu, doing one thing: listen to the computer's audio and show "original + translation" bilingual subtitles in a floating window, the same niche as Hibiki. Recognition is sherpa-onnx's streaming Zipformer (zh/en, 58 MB bundled), optionally Qwen3-ASR 0.6B (multilingual, offline, text at sentence end) or SpeechAnalyzer on macOS 26; translation is Opus-MT on CTranslate2 (zh↔en, bundled), optionally NLLB-200 (CC-BY-NC, not for commercial use) or the system translation on macOS 26; capture is the Rust flexaudio crate (Core Audio process tap on the Mac, WASAPI loopback on Windows). About 15k lines of Rust and 10k of TypeScript, Rust unit tests only. No speakers, history, search, summaries, import, playback or speak-to-meeting; segments live only in memory and can only be exported as Markdown. Eight interface languages; Aptabase anonymous analytics on by default; GitHub Actions builds installers and auto-updates for all three platforms. Earshot has far more features; its strengths are cross-platform and the polish of the overlay. Ranked by value, with the place in its repository in brackets.

1. **A working reference for the Windows version.** The Rust + sherpa-onnx core that item 2 of "Cross-platform" imagines is running there: flexaudio for WASAPI loopback capture excluding its own output (`src-tauri/src/audio/mod.rs`); streaming Zipformer with the three endpoint rules (`src-tauri/src/asr/streaming.rs`; its SPEC §4.1 warns that the Rust `OnlineRecognizerConfig` defaults the three rules to 0, so they must be set explicitly or it "produces words but never splits", which looks like success); Opus-MT on CTranslate2 (`src-tauri/src/translate/local_nmt.rs`); a transparent Tauri overlay. Its CLAUDE.md records Windows-only traps: a thread created after CTranslate2 / MKL initialize hangs in the loader lock, so every thread is created at startup and the translation model is warmed up once at launch. Compare its choices and these traps when `windows/` is merged in; MIT licence, so code can be borrowed directly.
2. (Done 2026-10-29: `SilentCaptureDetector`, see "Capturing system audio" in the design doc) **Diagnosing "what we recorded is silence".** RMS every 5 seconds, a warning below 1e-4, and the UI told only when the silent state changes (`src-tauri/src/session.rs`); the system-audio permission check first asks the system whether any process is outputting audio, then captures 5.5 seconds and reaches one of four verdicts: rejected, silent while something plays (most likely permission), nothing playing, inconclusive (`classify_system_audio` in `src-tauri/src/permission/mod.rs`), retrying once when the first tap's permission prompt swallowed the window. Earshot has level meters and auto-stop when nobody speaks, but never tells the user "the computer is playing sound and Earshot gets none, check the permission". Belongs in the setup assistant and the status line.
3. (Done 2026-10-29: `subtitlesLocked`, see "Floating subtitle window" in the design doc) **A locked, click-through mode for the subtitle window.** Two states, edit and locked; locked passes clicks through to the video beneath, and the tray and a global hot key switch back (`src-tauri/src/overlay/mod.rs`, SPEC §8). Earshot's subtitles block clicks when they sit over a player's controls; a "lock" switch would do, and ⌃⌥S is already a global key.
4. (Done 2026-10-29: `LanguageMismatch`, for the languages SenseVoice reads only; see "Languages" in the design doc) **A language-mismatch hint.** It has an event for "the chosen language doesn't match what is heard" (`transcript://language-mismatch`). Earshot defaults to Automatic so this matters less, but when "Chinese" is chosen for an English video, SenseVoice's language detection already knows; one hint is enough.
5. (Partly, 2026-10-29: the Windows version uses sherpa-onnx's SenseVoiceSmall as a second pass instead of Qwen3, and Chinese, English, Japanese, Korean and Cantonese all come out as sentences; see windows/docs/DESIGN.en.md. The Qwen3-ASR comparison wasn't run.) **Qwen3-ASR as a multilingual offline recognizer candidate.** Apache-2.0, 972 MB, supported by sherpa-onnx, sentences cut by Silero VAD, final text only (`src-tauri/src/asr/offline.rs`). Usable on Windows where there is no Parakeet; compare it alongside the "Cloud recognition" tests. NLLB-200 is non-commercial, not for us.
6. (Done 2026-10-29: a Japanese interface, machine first pass to be checked; `LocalizationTests` now covers every language) **More interface languages.** Hibiki's users may be native Japanese or Korean speakers; a Japanese Localizable.strings is not much work.
7. (Done 2026-10-29: `ModelCatalog`, Swift constants rather than JSON, with tests checking the notices and the READMEs) **A machine-readable model catalog** (`src-tauri/assets/model-catalog.json`): each model's download URL, sha256, size, licence and whether attribution is required in one JSON, from which the settings page and the licence notices are generated. Earshot's ThirdPartyNotices.txt is written by hand and easy to miss when a model is added.

**Not worth borrowing**: the Tauri overlay has to be re-classed as an NSPanel with a private API to cover other apps' full-screen windows, which Earshot's native NSPanel with fullScreenAuxiliary has always done; it translates only final segments, not previews, and Earshot's live translation of the gray preview is the better experience; anonymous analytics run against Earshot's all-on-device stance.

## Hotword boosting (getting the model to recognize custom words directly)

Today "Custom Words" is a text replacement after finalizing: it can only fix known misrecognitions ("lou lee" → "Lu Li"), not ones it hasn't seen. FluidAudio has `VocabularyBoostingSession`: it uses a separate CTC model (parakeet-ctc-110m, about 100 MB) to find words from the word list in the audio, then rescores and rewrites Parakeet's result.

Why it isn't done:
- After rewriting there is only text, with no per-word timing. But Earshot relies on per-word timing to split one window between two speakers. It would have to be used only in single-speaker windows, or we would have to align the new text back to the old timing ourselves.
- It supports only English (the CTC model is English), so it doesn't help Japanese or Chinese.
- It needs one more model download, plus test audio with names to prove it really improves accuracy.

Apple SpeechAnalyzer's `contextualStrings` only affects the gray preview. Final text comes from Parakeet, so it adds little value.


**Measured 2026-10-08, decided against**: on a friend's meeting with Indian accents, the default settings changed ordinary words such as "Okay." into Qualcomm (1 occurrence became 32), and tighter settings changed almost nothing (one more fix). See LESSONS #42. Instead, add the usual misspellings as custom words with "right-click a paragraph → Always Correct a Word".
## Market research and whether to go to market (2026-10-01)

Background: the plan was to use [Subtitle Nexus](https://subtitlenexus.com/), but it was too expensive, so Earshot was built instead, and its live translation turned out well. Conclusion: **live translated subtitles alone are a crowded, cheap market and a poor main selling point; Earshot's difference is the combination of "a local Otter + translation + language learning". It can be tested cheaply, but it shouldn't be expected to make much money.**

**Subtitle Nexus sells something else**: SRT subtitles generated for video files (plus the Nexus MPV player). It charges by token: from $32 for 36 tokens up to $512 for 704. Its best model, sakura, takes Japanese only and costs 10 tokens a request, about $9, double for long requests ([pricing](https://subtitlenexus.com/products/tokens/), [models](https://subtitlenexus.com/ai/models/)). So people do pay for high-quality translation of Japanese video.

**Competitors for live translated subtitles on the Mac** (easy to build since macOS 26 opened its speech, translation, and on-device LLM APIs):

| Product | Approach | Price |
|---|---|---|
| [Transcrybe](https://apps.apple.com/us/app/transcrybe-live-translation/id6670778781?mt=12) | On-device, Whisper + Parakeet + Apple Translation | $2.99/month, or $74.99 lifetime |
| [Wakaru](https://apps.apple.com/us/app/wakaru/id6450072065) | On-device, macOS 26 APIs | 1 hour a day free, one-time unlock |
| [Tingdong](https://tingdong.app/) | Cloud, 60+ languages | $4.99/month |
| [Seagull](https://getseagull.com/blog/live-subtitles-for-mac/), Caption Captain, Live Subtitles, and others | Various | Mostly a few dollars a month |
| [v2s](https://github.com/ruanyf/weekly/issues/9386), [Mimi](https://mimi.yuxino.cn/), [Subtitles](https://github.com/daformat/subtitles) | Open source | Free |

Platforms also include free features: macOS 26 translates live in FaceTime, Phone, and Messages, and system Live Captions cover 8 languages; Chrome can caption and translate video in web pages.

**Be honest about "high translation quality"**: Earshot uses Parakeet, SenseVoice, and Apple Translation, the same building blocks as Transcrybe and others, and has not been compared with them. What really sets it apart is polishing with Claude, which needs the user's own subscription or API key.

**Earshot's difference**: speaker separation and recognizing people by voice, summaries and chapters, asking one or all transcripts, the speaking coach and vocabulary notebook, meeting prompts, everything on-device, optional Claude / ChatGPT. For comparison, Otter is $16.99/month, Granola $14/month, Notta $13.99/month; all are cloud services aimed at team meeting notes and rarely combine translation with language learning.

**Obstacles to going to market**: macOS 26 and Apple silicon only; distributing it properly needs an Apple Developer account ($99 a year) for notarization; the Mac App Store needs sandboxing, which may limit system-audio capture and running command-line tools; then support, hardware compatibility, and keeping up with each year's macOS.

**Suggested next steps** (not done):
1. Keep it as a personal tool and portfolio piece first.
2. To test the market cheaply: open-source it on GitHub and introduce it on V2EX, sspai, and Reddit r/macapps, then watch the feedback for a few weeks.
3. If people respond, charge for one niche (e.g. a $20–30 one-time purchase): Chinese speakers watching Japanese and English video; language learners (the fewest competitors); privacy-minded professionals.
4. Before testing: an English landing page, screenshots, and a pre-open-source cleanup (check for keys and personal information).

### Call translation: competitors and whether it can make money (added 2026-10-07)

Background: a call to a real customer-service agent (TurboTax) through the Google Voice web app worked with Speak to Meeting the whole way. The recording of what reached BlackHole was clear, and the agent mostly understood ("I'm getting it all perfectly fine"). But each sentence took about 3 seconds, and while the user spoke Chinese the agent heard only silence, so they kept asking "can you hear me?" and asked "Is this a robot?". That is why Say Introduction was added, and "Also Send My Own Voice" is recommended on calls.

**Competitors for call translation**:

| Kind | Products | Approach | Price |
|---|---|---|---|
| Call translation apps | [AI Call](https://blog.1aicall.com/best-real-time-phone-call-translation-apps-2026), [Telelingo](https://www.telelingo.io/), BabelPhone, [LiveLingo](https://www.livelingo.io/guides/real-time-voice-translation-guide), EzDubs | Mostly dial a normal number from the app, translated in the cloud, nothing to install on the other end; claimed latency 0.5–2 s (mostly from their own blogs) | Subscriptions, e.g. EzDubs $9.99/month |
| Built into the system | Live Translation in Apple's Phone and FaceTime, Google Pixel, Samsung Galaxy AI | Works in the default phone app | Free |
| Built into meeting apps | [Tencent Meeting AI interpreter](https://toolin.ai/blog/tencent-meeting-ai-interpreter) (Chinese–English, spoken, under 3 s), Zoom, Teams, Meet | Only in their own meetings | Included in business plans |
| Conference interpretation | Wordly, Kudo, Interprefy, [iFlyrec](https://tongchuan.iflyrec.com/) | Events and enterprises | Per event or minute |

**Apple's Live Translation is the closest and the biggest threat**:
- In the Phone app the other side hears your words as translated speech and you hear theirs translated; FaceTime only shows captions ([Apple support](https://support.apple.com/en-al/123720)). On-device, needs Apple Intelligence, one-on-one only, Phone app only (including calls made on the Mac through the iPhone).
- Languages: it launched with English, French, German, Portuguese, and Spanish; Apple said Chinese (simplified and traditional), Japanese, Korean, and Italian would follow during 2026. To use it: during a call, More → Live Translation.
- Latency: reviews range from close to real time to "sometimes as much as 5–10 seconds", and it also waits until late in a sentence or its end ([Jaide Health](https://www.jaide-health.com/blog/putting-apples-live-translation-to-the-test), [Macworld](https://www.macworld.com/article/3012435/airpods-live-translation-english-german-iphone-testing.html)). The other side hears the original voice and the translation together, and is confused if not told it is a translated call; the review suggests a notice in their language first, which Apple did not have at the time.
- Not yet tested here: call the same customer-service number from the Phone app with Live Translation on and compare latency and the other side's reaction with Earshot.

**Where Earshot stands**: works with any call app (WeChat, Google Voice, Zoom, Phone, FaceTime), and nothing else was found for WeChat calls; on-device, no per-minute fees; both directions (the other side transcribed and translated into Chinese on screen, your words translated and spoken to them); an introduction; a bilingual record, summary, and recording of the whole call. Weaknesses: about 3 s of latency; BlackHole install and restart; Mac only; the other side can hear only Chinese, English, or Japanese.

**Can it make money (judgment)**: some, but more like side income.
- Against: the big platforms build it in free and keep improving; BlackHole is a system driver that can't go in the Mac App Store, and the setup hurts conversion; every user's devices and call apps differ, so support is costly; many in the target group call mostly from their phones.
- For: a real pain point (Chinese speakers abroad whose English isn't strong, calling customer service, doctors, schools, government offices); the big platforms don't offer any-app calls plus on-device privacy; no server costs.
- Rough numbers: 1,000 copies at $30–50 one-time is about $30–50k, or 500 subscribers at $5/month about $30k a year. Beyond that means Windows, mobile, and the cloud, which is head-on competition.

**Suggested next steps** (not done):
1. First, the comparison test with Apple's Live Translation (above). If Apple is already about as good on ordinary calls, the selling point is "calls Apple doesn't cover + the record".
2. A cheap 2–4 week validation: post real call videos on Xiaohongshu and in overseas Chinese communities with a beta sign-up link, and count sign-ups and prepayments. With, say, 100 people willing to pay within a month, invest in one-click BlackHole setup, a setup assistant, Developer ID signing, and payments.

## What commercialization requires (compiled 2026-10-07; not legal advice)

Have a lawyer review this before selling. Ordered by how much legal trouble skipping it would cause:

**1. Before release**
1. **Open-source notices** (done: third-party notices in the Help menu and each DMG; SenseVoice section 3 still to confirm): every library and model used allows commercial use, but most require attribution and the license. FluidAudio and Kokoro are Apache 2.0 (include the full text); Parakeet, Sortformer, WeSpeaker, and pyannote community-1 are CC BY 4.0 (credit, note modifications, link the license); pyannote 3.1 is MIT; SenseVoice is under the FunASR Model License v1.1 (credit Alibaba and FunAudioLLM, include the terms). ⚠️ Section 3 of the SenseVoice license says "for reference and learning purposes only", and whether that limits commercial use has been questioned ([issue #334](https://github.com/QwenAudio/SenseVoice/issues/334)); have a lawyer confirm or ask Alibaba, or switch Chinese models. BlackHole is GPL-3.0: don't bundle it; users install it themselves.
2. **Consent to record calls** (done: the introduction discloses transcription and recording, the "Save Audio of Calls" switch, a reminder in Settings; no license agreement yet): Washington (RCW 9.73.030), California, and a dozen other states require every party to know a call is recorded; in Washington a violation is a gross misdemeanor, up to 364 days in jail and a $5,000 fine, and the other party can claim $1,000 plus attorney fees. To do: announce recording in the introduction, allow not saving audio on calls, and make obeying local law the user's responsibility in the license agreement.
3. **Transcribe from Link (yt-dlp)**: downloading video from YouTube and similar sites breaks their terms of service; drop it from a commercial version or keep local files only.
4. **Using Claude / ChatGPT subscriptions**: providing features through the user's signed-in Claude Code or Codex may break Anthropic's and OpenAI's consumer terms; check them, and the safe choice is API keys only in a commercial version.
5. **Name and trademark**: Earshot and Hibiki are common words; search the USPTO and the App Store for existing ones before launch, and consider registering a trademark.
6. **Employment contract**: with a full-time job, first check the contract's IP and side-project disclosure clauses; they decide whether the product is yours.

**2. Before charging**
7. Privacy policy: recordings and transcripts stay on the Mac; with AI features on, text goes to Anthropic or OpenAI; and what any future crash reports collect.
8. License agreement (EULA) and refund policy: disclaimers, especially that machine translation can't be fully relied on for medical or legal matters.
9. Form a company (LLC) and enroll in the Apple Developer Program as it (needs a D-U-N-S number).
10. Payments and tax: a merchant of record such as Paddle or Lemon Squeezy handles VAT and sales tax in each country.
11. Apple Developer account, Developer ID signing, and notarization (the scripts are ready).
12. Check Apple's acceptable-use requirements for apps using the Apple Intelligence models (used for polishing and summaries).

**3. Only for selling in China**
13. App Store listing needs an app filing (备案); comply with the Personal Information Protection Law, including the cross-border rules when data goes to overseas AI services.

## Changing language and microphones while recording (2026-10-08, from a friend's testing)

A friend trying the app asked why nothing could be clicked: during a recording, language, microphone, and system audio are greyed out. Their tooltips now say to stop first, and Speak to Meeting can already be switched mid-recording; these three still need a stop.

**The goal**: change them mid-recording; the affected part stops and restarts in the background without the user noticing, and the transcript carries on in the same paragraph.

**Hard parts**:
- A new language means a different recognition model (Parakeet English or Japanese, SenseVoice) and restarting Apple's grey preview; a new model takes seconds to load the first time, and speech in that gap must be buffered and caught up, or words are lost.
- A new microphone or system audio choice rebuilds that source's `SourcePipeline`: Sortformer's speaker state is cleared and speaker numbers may change (see whether labels can carry over, as with pause and resume), and the recording file starts a new segment (a new `Recording`).
- When a source is turned off, the sentence being recognized must finish first, not be cut off.

**Changing the microphone is done (2026-10-08)**: chosen in the menu mid-recording, capture restarts and recognition carries on. **Turning sources on or off is done (2026-10-20)** (see "Turning sources on and off while recording" in the design doc). Changing the language remains.

**Suggested approach**: start with changing the microphone (the common case: putting on or taking off headphones mid-call), reusing pause/resume; look at changing language once automatic detection is good enough, since with Automatic most people never need to change it mid-recording.

## Too hard to set up: Transync AI and a first-run setup assistant (2026-10-08)

A friend's verdict after trying it: "Feels good overall, but the initial setup is a bit complicated." A colleague of theirs uses [Transync AI](https://www.transyncai.com/), whose translation is less accurate than Earshot's.

| | Transync AI | Earshot |
|---|---|---|
| Recognition and translation | Cloud, a speech model that translates while listening, advertised as near-zero latency | On-device, a whole sentence at a time, about 3 s |
| Platforms | Mac, Windows, iPhone, Android, web | Mac |
| Speaking the translation to the other side | AI voice, male or female, voice cloning | Kokoro natural voice, male or female |
| Privacy | Uploaded, said to be deleted after processing | Nothing uploaded |
| Price | $8.99/month (10 hours) abroad; ¥399/month or ¥4,999/year in China | Free |
| Getting started | Download, join a meeting, it starts | Install BlackHole, restart, allow the app to open, grant permissions, download translation language packs… |

Why it is easy: the installer brings its own virtual audio device (the "Transync AI System Audio" on the friend's Mac), so nothing else to install and no restart; it works in the cloud, so no model downloads and no dependence on Apple's translation language packs or Apple Intelligence; and it is signed and notarized.

**First-run setup assistant** (done; see "First-run setup assistant" in the design document): walks through these on first launch, checking each:
1. The usual spoken language and the translation language (so no one listens to English with Chinese selected).
2. Permissions: microphone and system audio recording.
3. Translation language packs: Apple's download window, right inside Earshot.
4. Models: downloaded ahead for the chosen language, with progress.
5. Apple Intelligence: whether it is available, and what to use for summaries if not.

**Later**:
- (2026-10-08: done as a one-click install instead: the Speak to Meeting menu downloads the official package, checks it, and opens the installer, no Terminal.) Bundle a virtual audio device in the installer, so Speak to Meeting needs no separate BlackHole. BlackHole is GPL-3.0 and may ship with the installer with a source link and the license, or write our own driver.
- Developer ID signing and notarization (the scripts are ready; waiting for a developer account).
- Low latency: a speech model that translates while listening (none suitable on-device yet), or optional cloud recognition (see "Cloud recognition" above).

## A floating recording bar (like Otter's; asked for 2026-10-09)

(Done, 2026-10-19: see "Floating recording bar" under "Menu bar and global shortcuts" in the design doc)

On a call, pausing or stopping means switching back to Earshot's window, and it isn't obvious whether Earshot is recording at all (in the user's screenshot Otter was recording and Earshot was stopped). Otter has a small bar that stays on top: a stop button, the time, resume.

**The goal**:
- Appears when recording starts and goes away when it stops; can be turned off in Settings.
- Shows the recording state and time, with Pause/Resume, Stop, and Open Earshot; while paused it says so and the time stops.
- Floats above all windows, can be dragged and remembers where; like the floating subtitles it is a panel that never takes focus (`canBecomeKey == false`), so clicking it doesn't interrupt the app in use (such as the call window).

**Already there**: Pause/Resume (`togglePause`, toolbar and menu bar) and stopping after 15 minutes without speech (Settings → Audio). Silence is still recorded; it just produces no text.

## Subtitles when casting to a TV (AirPlay)

Current state (analysed 2026-10-01, **not tested**):

| Casting method | Do the subtitles reach the TV? |
|---|---|
| Sending the video itself (the AirPlay button in Safari, the Apple TV app, QuickTime) | **No**. The TV fetches and plays the stream itself, and the floating subtitles are a Mac window; the sound also plays on the TV, so the Mac may not hear it and live subtitles may not appear at all |
| Screen mirroring | Yes. The subtitle window floats on top, also over full-screen video (`.fullScreenAuxiliary`) |
| TV as an extended display | Yes, and it works best: drag both the video and the subtitles onto the TV's screen |

To verify: whether the process tap still captures audio once it plays on the TV (it should, as with AirPods), and whether the subtitle size suits a TV.

Subtitle files: players on Apple TV such as Infuse play videos from the Mac over the network and load the `.srt` beside them; QuickTime's AirPlay doesn't send external subtitles.

**A feature that could be added** (done 2026-10-21, with AVFoundation rather than ffmpeg; see "Video with Subtitles" under "Export" in the design doc; in Earshot's Export menu, and a checkbox in Hibiki): "video with subtitles" — burn the Chinese subtitles into the picture with ffmpeg and write a new video, so they show with any casting method and any player. Cost: re-encoding (a few to over ten minutes for an hour of video), and the subtitles can't be turned off.

## Cloud recognition (optional; discussed 2026-10-07, test before deciding)

**Why it came up**: the user installed the Otter desktop app to compare. Looking at the app: the shell is Electron (the window is the otter.ai web app), and a small Swift program records computer audio with a Core Audio process tap plus the microphone (the same APIs as Earshot) and hands it to the web page over a local WebSocket; **transcription happens in Otter's cloud** with its own, undisclosed model. The app ships no local models and names no third-party recognition service. It doesn't turn on call voice processing, so running it alongside Earshot doesn't silence Earshot's microphone.

**Two ways to do it**

| Approach | Upside | Downside |
|---|---|---|
| A. A third-party cloud recognizer (Deepgram, AssemblyAI, OpenAI, Soniox, Google, …) with the user's own API key, like the Claude API key (recommended) | Little work; usually more accurate in English; real-time streaming; some separate speakers too | Needs the network and uploads audio; charged by the hour (from tens of cents to about a dollar; check each provider's current prices) |
| B. Our own GPU server running Whisper large-v3, Parakeet, etc. | Our choice of model | Servers, accounts and security to maintain; too much for one developer; not doing it |

**How it would fit in Earshot**: recognition is already a replaceable module (`SpeechRecognizing`, with Parakeet and SenseVoice); a cloud implementation would be one more, chosen in Settings, **with on-device still the default**, uploading only when the user turns it on. Apple's live preview, translation, Speak to Meeting and summaries stay as they are; speakers come from the cloud service or from on-device Sortformer as now. The interface says plainly that audio goes to a third party.

**Order (agreed with the user)**

1. The user runs Otter and Earshot together on the same English audio (a video or podcast playing on the computer) to compare accuracy, how fast text appears, and speaker separation; Otter's transcript is exported and compared sentence by sentence.
2. Then the test audio (one clip each in Chinese, English, Japanese, Korean, Cantonese) is compared between Earshot on-device and one or two cloud services, for accuracy and speed (the user signs up and provides an API key).
3. Add a "cloud recognition" option only if the gap is clear; otherwise stay fully on-device.

**Status**: waiting for step 1.

### What the cloud means for cross-platform

With recognition in the cloud, the hardest layer to port — the models — no longer depends on the platform, but the client still has parts each platform must write itself:

| Feature | Can the cloud do it? | Notes |
|---|---|---|
| Recognition, speaker separation | Yes | Same results on Mac and Windows |
| Translation, summaries, Q&A | Yes | Now Apple's on-device translation and Apple Intelligence; could be cloud translation and a large model |
| Recording computer audio and the microphone | No | Core Audio on Mac, WASAPI loopback on Windows, a small program each (Otter is also a web shell plus a Swift recording helper) |
| Floating subtitles | No | Floating above other apps needs each platform's window APIs |
| Speak to Meeting | Partly | Speech synthesis can move to the cloud; sending it into a virtual microphone (BlackHole on Mac, VB-Cable and the like on Windows) stays per platform |

Going fully to the cloud, the interface could be one web or Electron codebase for both platforms, with a few hundred lines of recording and playback helper per platform. The cost: no offline use, every meeting uploaded (losing today's main selling point), ongoing usage fees; and without users' own keys, our own servers, accounts and billing.

**Middle way (leaning)**: the Mac version keeps on-device recognition and adds the optional cloud recognition; the Windows version can start on cloud recognition if on-device models are hard there; both agree on the same cloud services and data format so transcripts can be shared.

## A Hibiki demo for the README (2026-12-16)

The demo GIF and the video with sound on the repository's front page show only Earshot. Earshot can start and stop itself through `earshot://start` and `earshot://stop`, so it could be recorded unattended; Hibiki has no link control, and starting subtitles needs a click, so it wasn't recorded then.

Plan: take the repository's synthesized foreign-language test audio, put a plain picture to it as the "video" (no real meeting content and no copyrighted film), and record the subtitles floating over it. The start click is made by a person, or with computer use. As with the Earshot demo, make a GIF at 2× speed (in `mac/docs/images/`) and an MP4 at normal speed with sound (uploaded in the README editor on github.com), and put both in the English and the Chinese parts. Back up the settings, switch the sound output to BlackHole and turn on "Show Subtitles When Sharing the Screen" (or the recording misses the subtitles) before recording, and restore them afterwards.

## Competitor: Cicada (知了) (2026-12-16)

[wquguru/cicada](https://github.com/wquguru/cicada), Apache 2.0. Only its README, CHANGELOG, AGENTS.md and repository data were read; it wasn't installed or tested, so the accuracy comparison below is inferred from the architecture.

**Overview**: created 2026-11-01; 862 commits in six weeks, 839 by one person (also developing with AI); 4,681 stars, 777 forks; about 18,000 downloads of v1.11.0 in two weeks. Mac (Apple silicon and Intel, notarized), Windows, Linux, Android, iPhone / iPad on TestFlight; a website and a README in four languages.

| | Cicada | Earshot |
|---|---|---|
| Recognition | Apple SpeechAnalyzer only (on the device on Apple silicon Macs and iPhone); on macOS 26 it re-listens on the device after 15–30 seconds; on Intel Macs, Windows, Linux and Android audio goes to the cloud (Ant Group's Ming) | Apple's grey preview, then each sentence re-read about a second after it ends by Parakeet / SenseVoice, cut at Sortformer's pauses and speaker changes |
| Translation | Google Translate by default (online); the Ling model with a Ling key; Apple's on-device translation only as a fallback | Apple Translation on the device |
| Notes | Live structured notes during the meeting (summary, topics, conclusions, action items, a fishbone diagram, a glossary of names and terms; a conclusion jumps back to the sentence); needs a Ling key | Summary and action items from the on-device model after the meeting |
| Speakers | WeSpeaker voiceprints on the device; people remembered are recognized next time | Streaming diarization, "Me" fixed, people recognized by voiceprint, echo removed |
| Interpreting | Hold right ⌥ to talk, or hands-free with the meeting volume lowered; BlackHole; can clone the user's voice | Speak to Meeting, on-device neural voice, BlackHole |
| Other | Share links (its own Cloudflare Worker, sensitive content blocked before upload), notes window hidden from screen sharing, automatic Markdown into a folder such as an Obsidian vault, a sample meeting in onboarding | Hibiki video subtitles and subtitle files, questions across all transcripts, language-learning features |
| Tests | Unit tests only for the pure parts; real sound checked by a person or a skill | 650+ unit tests, plus integration tests with the real models and BlackHole end to end |
| Revenue | Free client; every AI feature points to Ling (¥10 free credit a month), which looks like bringing users to Ling | Not decided |

**Where Earshot is stronger**: the text stays on the Mac too (Cicada sends text to Google by default, and its notes need a cloud model), which suits people who can't send meeting content out; it works in mainland China without a proxy (Google Translate is blocked there, and Cicada's README has a section on proxies); no clear edge in recognition accuracy (measured 2026-12-17, 24 sentences per language: for clear speech Apple alone is already accurate; Earshot is better at English and Mandarin, worse at Korean, see the design doc, "Accuracy measured"); microphone and computer audio kept apart and speakers separated live; video to subtitles; depth of tests and docs.

**Where Earshot is clearly weaker**: Mac only, macOS 26 and Apple silicon required, not notarized, no website and no users; no live notes during the meeting; a high bar to start (up to 1.8 GB of models); interpreting lacks hold-to-talk, hands-free with the meeting volume lowered, and voice cloning; it can't match the pace of one person plus AI making 800-odd commits in six weeks.

**Conclusion**: don't compete head-on on "free live subtitles and interpreting for Chinese users"; Cicada is already free, open source, on every platform and has momentum. Earshot's place is "fully offline and accurate": people who can't send meeting content out, users in mainland China, Japanese, Korean and Cantonese, subtitles for video. For job hunting it makes a good trade-off story: a similar open-source product depends on the cloud; Earshot chose on-device and accuracy first, at what cost, and which tests prove it.

**Ideas worth borrowing (ideas only, no code), in order of worth**:
1. (Done for the subtitles, 2026-12-16: `subtitlesVisibleWhenSharing`, hidden by default, can be turned on in Settings → Subtitles and Hibiki; the meeting prompt and the floating recording bar are hidden too. The main window still shows) Hide the subtitle and notes windows from screen sharing, recording and screenshots (the window's `sharingType = .none`), with a setting to let others see them when sharing. Cheap and useful in meetings.
2. (Done 2026-12-17: "Network use" in the README, addresses checked by `NetworkListTests`) A "network list" in the README: which addresses the app connects to, and when.
3. Play a sample meeting in onboarding, so results show at once.
4. Interpreting with hold-to-talk, or hands-free with the meeting volume lowered while speaking.
5. (Done 2026-12-17: the notes folder already synced automatically and followed renames; files now start with YAML properties, `NotesFolderSync.frontmatter`) Save each meeting automatically as Markdown with frontmatter into a folder the user picks (such as an Obsidian vault), updated when renamed.
6. Live notes during the meeting, with conclusions and action items jumping back to the sentence; done with the on-device model, so it stays fully local.

## Accuracy (after the 2026-12-17 measurement)

See the design doc, "Accuracy measured". In order of worth:
1. (Done 2026-12-17: with Korean set, Apple's final text, noise 11.8% → 3.9%–6.8%, clean 1.4% like Apple; in noise a few sentences Apple hadn't finalized within 3 seconds still fall back to SenseVoice. Korean on Automatic is unchanged, 11.3% in noise) **Korean does worse than Apple alone** (24 sentences: clean 3.4% against 1.4%, noise 11.8% against 3.1%, phone 4.5% against 1.7%; Cantonese has only 3 sentences, 3.1% against 0% in noise): Korean is finalized by SenseVoice, which repeats syllables in noise. The gap holds with the larger sample; try Apple's final results for Korean (Earshot already runs Apple's preview), and compare with the benchmark.
2. **A more real sample** (made larger 2026-12-17: 24 sentences each in English, Japanese, Mandarin and Korean, plus phone quality): still `say`'s standard voices, one voice per language, and no voice to synthesize Cantonese. Real recordings (our own, with consent), room echo and people talking over each other are still missing.
3. **Parakeet's Japanese model drops a short opening sentence** (found 2026-12-17 with the larger sample): Kyoko saying "おはようございます。それでは週次の打ち合わせを始めましょう。" with only 0.2 s between the two (under the 0.3 s that cuts a sentence) gives a 5-second window to Parakeet, which returns only "それでは…", its first word timed at a false 0.00. Given only the first 2.5 seconds it recognizes "おはようございます"; given 3.5 seconds or more it drops it, with 0.5 s of silence in front too. It happens every time with Japanese set, not on Automatic (SenseVoice first). Possible fixes: cut Japanese sentences at 0.15 s pauses; or, when the window starts with sound but Parakeet's first word comes more than a second later, recognize the start on its own; or fill a whole missing sentence at the start from Apple's text for the window. First check whether it happens only with "short sentence + short pause". (Tried: cutting Japanese sentences at 0.15 s pauses instead of 0.3 s changed nothing; reverted.)
4. (Not seen again with 24 sentences: Automatic does about as well as a set language, and better for Japanese) Automatic detection was worse in noise (Mandarin 15.3% against 11.9% in the first, three-sentence sample).
