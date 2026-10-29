# Earshot for Windows

[中文](README.md) | **English**

> This is the Windows version; its code lives in the repository's `windows/` folder. For the repository overview (including the Mac version) see [the README one level up](../README.en.md).

**Status: in development (started 2026-10-29); it runs, nothing released yet.** The first milestone is the Windows counterpart of the Mac app's simple edition, Hibiki: listen to what the computer plays, show "original + translation" bilingual subtitles in a floating window, write subtitle files for a video file, all on the machine. The full Earshot's features (speakers, history, summaries, Speak to Meeting) come after that.

## Technology choices

| Layer | Choice | Licence | Why |
|---|---|---|---|
| Core language | Rust | — | Capture, recognition and translation are native libraries; one codebase is developed and tested on the Mac and runs on Windows |
| Capturing computer audio | flexaudio (WASAPI loopback on Windows, Core Audio process tap on the Mac) | MIT | No virtual sound card to install; runs on the Mac too, so the development machine can test it |
| Recognition | Two stages: sherpa-onnx's streaming Zipformer (zh/en) for the partial and the sentence end, SenseVoiceSmall (zh, en, ja, ko, yue) rereading each finished sentence for the final | Apache-2.0; SenseVoice under the FunASR Model Open Source License (attribution, as on the Mac) | Streaming, offline, CPU is enough; after the reread all five languages come out as punctuated sentences |
| Translation | Opus-MT on CTranslate2 (zh↔en, int8) | MIT / models Apache-2.0 (en→zh), CC-BY-4.0 (zh→en, attribution to Helsinki-NLP required) | Offline translation on the machine; no NLLB-200 (non-commercial licence) |
| Interface | Tauri 2 (transparent click-through subtitle window, settings, tray) | MIT / Apache-2.0 | Small, driven directly from Rust |
| Decoding a video's sound | symphonia (MP4/AAC, MKV, MP3, WAV, OGG) + rubato resampling | MPL-2.0 (file-level weak copyleft, fine used unmodified) / MIT | Pure Rust, no ffmpeg |

The choices draw on the practice of the open-source [AudioScript](https://github.com/niyongsheng/AudioScript) project (MIT) and the Windows traps it recorded (see CLAUDE.md); the code is our own.

## Layout

```
core/      earshot-core: platform-independent logic, pure Rust, with tests
engine/    earshot-engine: sherpa-onnx streaming recognition, flexaudio capture, CTranslate2 translation
cli/       earshot-cli: a command line that transcribes WAV files and listens live, for trying settings
scripts/   convert-mt-models.py converts Opus-MT to CTranslate2 (developer tool)
app/       earshot-app: the Tauri interface, a transparent always-on-top subtitle window plus a control window (no Node toolchain; the pages are plain HTML / JS)
docs/      design docs
```

Files in `core/src`:

```
lib.rs          Crate overview and the sample-rate constant (16 kHz mono)
segment.rs      Segments: a "partial" that is rewritten while a sentence is spoken, then a frozen "final", with one id throughout
endpoint.rs     When a sentence ends: subtitle and dictation profiles, converted to sherpa-onnx's three rules (which default to 0 and must be set)
chunker.rs      Cuts captured audio of any length into 100 ms chunks
asr.rs          The recognizer interface (feed audio, get the segments that changed)
transcript.rs   The transcript: partials replaced in place, finals frozen, a translation accepted only for the text it translated; SRT (original / translation / bilingual) and Markdown exports
subtitle_files.rs Subtitle file naming (Movie.zh.srt, Movie.en-zh.srt) and contents
text.rs         Restores normal casing to the model's all-capitals English
translate.rs    The translator interface and a bounded queue (drops the oldest when the translation thread falls behind)
```

Files in `engine/src`:

```
lib.rs          Crate overview
download.rs     Downloads the models on first run: the recognizers streamed from GitHub through bzip2 and tar keeping only the needed files, the translation models from the releases repository with their SHA-256 checked, all into a temporary folder renamed on success
capture.rs      Captures computer audio or the microphone with flexaudio (WASAPI loopback on Windows, Core Audio process tap on the Mac); a worker thread polls and hands each chunk to the caller; notices a refused permission and silence while the source is active
models.rs       Where models live (EARSHOT_MODEL_DIR or the user's cache); which files make up the streaming model (int8 encoder and joiner, fp32 decoder)
streaming.rs    sherpa-onnx streaming recognition: fed in 100 ms chunks, the partial rewritten after each, a final when the endpoint rules end the sentence
offline.rs      The second pass: SenseVoice rereads the audio of each sentence the streaming model cut and replaces the final's text (`TwoStageRecognizer`)
media.rs        Decodes a video or audio file's sound with symphonia, mixes to mono, resamples to 16 kHz with rubato
subtitles.rs    Subtitle files for a file: decode, both recognition stages, translate the sentences not in the target language, write two SRTs
translation.rs  Opus-MT Chinese ↔ English (CTranslate2 int8): Marian's two tokenizers, direction by script, the translation thread
wav.rs          Reads 16 kHz WAV files (for tests and the command line)
```

Files in `app`:

```
src/main.rs      Tauri entry and commands: start / stop, source, translation on or off, lock and show the subtitle window, export SRT, subtitle files for chosen videos; the tray menu (start / stop, show the window, show / hide subtitles, quit); closing the control window only hides it
capabilities/default.json  Both windows' permissions: the core API and the file dialog
src/session.rs   One session: capture thread → 100 ms chunks → recognizer thread → transcript → both windows; finals go to the translation queue, whose thread is created at startup
tauri.conf.json  Two windows: main (controls) and overlay (transparent, borderless, always on top, not in the taskbar)
ui/index.html, main.js      The control window: start / stop, source, translation, show / lock subtitles, subtitle style (text size, original shown or not, background, how many sentences), the latest sentences, copy as SRT; "Choose Video Files" makes subtitle files for each with progress; on first run, the recognizer download with its progress
ui/overlay.html, overlay.js The subtitle window: the newest sentences, the partial dimmer, the translation larger, styled by "style" events from the control window; drag to move
ui/style.css                Styles for both windows
icons/           Icons (source.png is a placeholder; `cargo tauri icon` makes the rest)
```

`engine/tests/streaming.rs` really recognizes the English and Chinese conversations among the Mac version's test audio (`../mac/Tests/EarshotTests/Fixtures`), `engine/tests/two_stage.rs` recognizes the English, Chinese, Japanese, Korean and Cantonese ones with both stages, `engine/tests/translation.rs` really translates two sentences, `engine/tests/subtitles.rs` makes Chinese and bilingual subtitle files for the Mac version's MP4 test video; all skip when the models aren't there. `cli/src/main.rs` is the command line.

## Building and testing

```sh
cd windows
cargo run -p earshot-cli -- fetch-models     # once: downloads both recognizers and both translation models (about 1.7 GB of archives, about 460 MB kept) into ~/Library/Caches/earshot-windows/models
cargo test
cargo fmt --all && cargo clippy --all-targets -- -D warnings
cargo run -p earshot-cli -- transcribe ../mac/Tests/EarshotTests/Fixtures/conversation.wav [--srt] [--pause-ms 500] [--max-ms 8000]
cargo run -p earshot-cli -- listen [--mic] [--seconds 30]   # live recognition of computer audio (or the microphone): partials rewritten on the line, finals kept
cargo run -p earshot-cli -- transcribe FILE.wav --translate   # either command takes --translate: each final gets its Chinese ↔ English translation under it
cargo run -p earshot-cli -- fetch-models                      # downloads both recognizers (the interface offers it on first run too)
cargo run -p earshot-cli -- transcribe FILE.wav --streaming-only   # the streaming model alone, no second pass, for comparison
cargo run -p earshot-cli -- subtitles VIDEO.mp4 [--into zh|en]  # writes Movie.zh.srt and Movie.en-zh.srt beside the video
cargo run -p earshot-app                                      # the interface: control window + subtitle window (runs on the Mac too, for development)
cargo tauri build                                            # in app/: packages an installer (.msi / .exe on Windows)
```

The first build downloads sherpa-onnx's prebuilt static library (needs access to GitHub) and compiles CTranslate2 from source (needs CMake and a C++ compiler, `brew install cmake`). On the Mac a 25-second conversation is recognized in about 1.3 seconds.

The translation models are our conversions, hosted in the `models-mt-1` release of the releases repository (`lilu007-github/Earshot-releases`; the release notes carry the licences and SHA-256s); `fetch-models` and the interface download and verify them together with the recognizers. To convert them again, run `python3 scripts/convert-mt-models.py` with a Python that has ctranslate2, transformers, sentencepiece, torch and protobuf, which gives `opus-mt-en-zh-ct2` and `opus-mt-zh-en-ct2` (82 MB each); pack them as .tar.gz, upload them to a new release and replace the SHA-256s in `models.rs`.

The core is developed and tested on the Mac; after a push, GitHub Actions (`.github/workflows/windows.yml` at the repository root) compiles and tests it on Windows and, when the tests pass, builds an installer (MSI and an NSIS .exe) as the run's `earshot-windows-installer` artifact, downloadable from the run's page for a try on a Windows machine. `gh run list --workflow windows.yml` shows the results, `gh run download <id> -n earshot-windows-installer` fetches the installer.

## Docs

- [CHANGELOG.en.md](CHANGELOG.en.md): what changed in each version.
- [docs/DESIGN.en.md](docs/DESIGN.en.md): design and trade-offs.
- The Mac version's design doc `../mac/docs/DESIGN.en.md` is the product reference.
