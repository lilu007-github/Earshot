# Backlog

[中文](BACKLOG.md) | **English**

Things not done yet that we want to do. Update the status and conclusions here before starting on one.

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

## Hotword boosting (getting the model to recognize custom words directly)

Today "Custom Words" is a text replacement after finalizing: it can only fix known misrecognitions ("lou lee" → "Lu Li"), not ones it hasn't seen. FluidAudio has `VocabularyBoostingSession`: it uses a separate CTC model (parakeet-ctc-110m, about 100 MB) to find words from the word list in the audio, then rescores and rewrites Parakeet's result.

Why it isn't done:
- After rewriting there is only text, with no per-word timing. But Earshot relies on per-word timing to split one window between two speakers. It would have to be used only in single-speaker windows, or we would have to align the new text back to the old timing ourselves.
- It supports only English (the CTC model is English), so it doesn't help Japanese or Chinese.
- It needs one more model download, plus test audio with names to prove it really improves accuracy.

Apple SpeechAnalyzer's `contextualStrings` only affects the gray preview. Final text comes from Parakeet, so it adds little value.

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

## Subtitles when casting to a TV (AirPlay)

Current state (analysed 2026-10-01, **not tested**):

| Casting method | Do the subtitles reach the TV? |
|---|---|
| Sending the video itself (the AirPlay button in Safari, the Apple TV app, QuickTime) | **No**. The TV fetches and plays the stream itself, and the floating subtitles are a Mac window; the sound also plays on the TV, so the Mac may not hear it and live subtitles may not appear at all |
| Screen mirroring | Yes. The subtitle window floats on top, also over full-screen video (`.fullScreenAuxiliary`) |
| TV as an extended display | Yes, and it works best: drag both the video and the subtitles onto the TV's screen |

To verify: whether the process tap still captures audio once it plays on the TV (it should, as with AirPods), and whether the subtitle size suits a TV.

Subtitle files: players on Apple TV such as Infuse play videos from the Mac over the network and load the `.srt` beside them; QuickTime's AirPlay doesn't send external subtitles.

**A feature that could be added**: "video with subtitles" — burn the Chinese subtitles into the picture with ffmpeg and write a new video, so they show with any casting method and any player. Cost: re-encoding (a few to over ten minutes for an hour of video), and the subtitles can't be turned off.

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
