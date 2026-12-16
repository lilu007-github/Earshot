# Earshot

[中文](README.md) | **English**

**Earshot is an on-device meeting transcriber and translator for macOS and Windows: it listens to the microphone and to the computer's own audio, labels who is speaking, and translates live, without sending audio or text off the machine.**

It handles English, Japanese, Mandarin, Korean and Cantonese, including several languages in one conversation. The Mac app is in use and handed out to testers; the Windows version is in development.

## What it does

- **Live transcript of both sides of a call.** The microphone and system audio (Zoom, Teams, FaceTime, a browser tab) are captured separately, so "me" and "them" never mix. A grey preview appears as people speak, and each sentence is finalized about a second after it ends.
- **Who said what.** Speakers are separated by voice and numbered; the user's enrolled voice is always "Me", and people named once are recognized in later recordings from a stored voiceprint, not audio.
- **Live translation** into Chinese, English or Japanese under every paragraph, plus floating subtitles that never take focus from the video or call underneath.
- **Speak to Meeting.** What the user says is translated and spoken into a virtual microphone with an on-device neural voice, so the other side of a call hears it in their language.
- **After the meeting.** Playback from any paragraph, editing with undo, summaries and action items from the on-device language model, questions across all transcripts, and export to Markdown, Word, PDF and subtitle files.
- **Hibiki**, a second app built from the same code: foreign-language video in, subtitles out, live or as subtitle files.

## Architecture

```
 microphone ─┐                      ┌─ Apple SpeechAnalyzer ── grey live preview
             ├─ one pipeline each ──┤
 system audio┘  (Core Audio tap)    ├─ Sortformer diarization ─┐
                                    └─ 16 kHz audio buffer ─────┤
                                                                ▼
                                    commit loop: cut at a pause or a change of speaker,
                                    re-recognize the sentence with Parakeet (en, ja) or
                                    SenseVoice (zh, ko, yue, language detection)
                                                                ▼
                                    transcript ── Apple Translation ── subtitles, export, summary
```

Each audio source has its own pipeline: a fast preview from Apple's speech recognizer, streaming speaker diarization, and a commit loop that finalizes one sentence at a time with a more accurate model. Sentences are cut where diarization sees a pause or a new speaker, not where Apple's recognizer says a result is final, because in Japanese those "final" results can run past ten seconds and span several speakers.

## Key decisions

- **Everything on the device.** Meetings are private by nature, and many users can't send them to a cloud service. Running locally also means no per-minute cost, no account, and it works offline. The price is model downloads (up to 1.8 GB with every language), a recent Mac (macOS 26, Apple Silicon), and doing work the cloud would do for free, such as keeping several Core ML models loaded and fed in real time. Optional AI features (polishing translations, summaries with Claude or ChatGPT) are off by default, and the app shows when one sends text off the Mac.
- **Two passes instead of one model.** Users want words on screen immediately, and the most accurate models are not streaming. A cheap streaming recognizer gives the preview, and a stronger one re-reads each finished sentence, so the transcript is both live and accurate.
- **Each platform uses its own strengths, with no shared code.** On the Mac: Core Audio process taps (no virtual sound card to install), Apple's SpeechAnalyzer and Translation frameworks, and Core ML models on the Neural Engine through FluidAudio. On Windows none of that exists, so the Windows version is a Rust core with WASAPI loopback capture, sherpa-onnx for recognition and Opus-MT on CTranslate2 for translation, with a Tauri interface. A shared core would have meant the lowest common denominator on both. The Rust core is developed and tested on the Mac, and GitHub Actions builds and tests it on Windows and packages the installer.
- **Licences checked before a model is adopted.** Every model and library is chosen for a licence that allows commercial use (NLLB-200 was rejected for its non-commercial licence). A model catalog in the code lists each one with its source and licence, and a test fails if the third-party notices or READMEs miss one.

## Engineering practice

- **Tests with every change.** The Mac app has about 16,000 lines of Swift and 10,000 lines of tests: more than 650 unit tests, plus integration tests that run the real models over synthesized multilingual conversations and play audio through a virtual device (BlackHole) to test capture end to end. Every bug fix comes with the test that would have caught it.
- **Real-world failures turned into fixes and written down.** Examples from the [lessons log](mac/docs/LESSONS.en.md) (58 entries): a Zoom call switched the output device to 32 kHz while the Core Audio tap kept reporting 48 kHz, so the other side was recorded fast and chopped (diagnosed from the recording, repaired, then fixed by following the device's rate); two simultaneous loads of one Core ML model corrupted memory (every model now loads once through a single gate); dropped capture buffers shifted every later timestamp (capture now carries host times and fills gaps with silence).
- **Design decisions in writing.** [DESIGN](mac/docs/DESIGN.en.md) explains how each part works and why, with measurements; [BACKLOG](mac/docs/BACKLOG.en.md) and the changelogs track what is done and deferred. All docs are kept in English and Chinese.
- **Built with an AI pair programmer.** Development uses Claude Code; the architecture, trade-offs and test strategy are the author's, and the instructions it works under are in the repository (`CLAUDE.md`).

## Build and run

Mac (macOS 26 or later on Apple Silicon, Swift 6 toolchain; Xcode or the Command Line Tools):

```sh
cd mac
./scripts/setup-signing.sh   # once: a local signing identity, so macOS remembers permissions
./scripts/build.sh           # builds build/Earshot.app and build/Hibiki.app
open build/Earshot.app
./scripts/test.sh            # unit tests; add --integration for the real-model tests
```

Windows (Rust; develops on macOS too):

```sh
cd windows
cargo run -p earshot-cli -- fetch-models   # once: recognition and translation models
cargo test
cargo run -p earshot-app                   # the interface
```

Details: [mac/README.en.md](mac/README.en.md), [windows/README.en.md](windows/README.en.md).

## Status

| | Status |
|---|---|
| macOS | Version 0.16, in daily use and handed out to testers as DMGs with an update check. Locally signed, not yet notarized. |
| Windows | In development since 2026-10-29. Live subtitles with Chinese–English translation and subtitle files for videos work; CI builds the installer. Not yet released. |

## Repository layout

```
mac/        The Mac app: Swift / SwiftUI code, tests, scripts, docs
windows/    The Windows app: Rust workspace (core, engine, cli, Tauri app), docs
```

The two versions share no code and are developed in their own folders. Every Chinese document has an English twin next to it (`.en.md`) with the same headings.

## Acknowledgments

Earshot builds on [FluidAudio](https://github.com/FluidInference/FluidAudio) (Parakeet, Sortformer, SenseVoice and Kokoro on Core ML), [SenseVoice](https://github.com/FunAudioLLM/SenseVoice), [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx), [WeSpeaker](https://github.com/wenet-e2e/wespeaker) and [BlackHole](https://github.com/ExistentialAudio/BlackHole). Full notices: [mac/Resources/ThirdPartyNotices.txt](mac/Resources/ThirdPartyNotices.txt).
