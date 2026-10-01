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
