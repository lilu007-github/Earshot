# Earshot for Windows

Live transcription and translation of what the computer plays, as floating bilingual subtitles, all on the
machine. The first milestone is the Windows counterpart of the Mac app's simple edition (Hibiki): system audio
in, "original + translation" subtitles out, subtitle files for a video. The full Earshot (speakers, history,
summaries, Speak to Meeting) comes after that.

The Mac app's design (`../mac/docs/DESIGN.md`) is the product reference; this folder shares no code with it.

## Commands

Run from `windows/`. Rust comes from rustup (`brew install rustup` on the Mac, `rustup default stable`).

```sh
cargo run -p earshot-cli -- fetch-models     # once: both recognizers into the models folder
python3 scripts/convert-mt-models.py         # once, developer only: Opus-MT to CTranslate2 (needs ctranslate2, transformers, sentencepiece, torch, protobuf)
cargo test                                   # every crate's tests (needs CMake for CTranslate2)
cargo fmt --all && cargo clippy --all-targets -- -D warnings
cargo run -p earshot-cli -- transcribe file.wav --translate
```

The core is developed and tested on the Mac; GitHub Actions (`.github/workflows/windows.yml` at the repository
root) builds and tests the workspace on Windows for every push that touches `windows/`. Check the run with
`gh run list --workflow windows.yml` after pushing; a red run is a bug to fix before the next feature.

## Layout

- `core/` (`earshot-core`): platform-independent logic, pure Rust, no Windows or audio dependencies.
  `segment` (partial/final sentences with stable ids), `endpoint` (when a sentence ends; sherpa-onnx rule
  values, which default to zero and must be set), `chunker` (100 ms chunks), `transcript` (segments, translations
  matched to the text they translated, SRT and Markdown exports), `translate` (the `Translator` trait and a
  bounded oldest-dropping job queue), `asr` (the `Recognizer` trait).
- `engine/` (`earshot-engine`): sherpa-onnx streaming recognition with a SenseVoice second pass per sentence
  (`offline.rs`), CTranslate2 translation (Opus-MT, two tokenizers, direction by script), flexaudio capture (WASAPI loopback on Windows, Core Audio process tap on the
  Mac, so it runs on the development machine too). Integration tests use the Mac's audio fixtures
  (`../mac/Tests/EarshotTests/Fixtures`) and skip when the models aren't downloaded.
- `cli/` (`earshot-cli`): `transcribe FILE.wav` and `listen`, both with `--translate`, `subtitles VIDEO` and
  `fetch-models`, for trying things without a window.
- `app/` (`earshot-app`): the Tauri 2 shell, no Node toolchain (plain HTML / JS pages using the global API):
  `session.rs` orchestrates capture → recognizer → transcript → translation queue → `snapshot` events; `main.rs`
  holds the commands; `ui/` the two pages; `tauri.conf.json` the two windows. `cargo run -p earshot-app` runs it on
  the Mac too. `cargo tauri icon`/`build` need `cargo install tauri-cli --version '^2'`.

## Rules

Same spirit as `../mac/CLAUDE.md`:

1. Tests for every change; `cargo test`, `cargo fmt` and `cargo clippy` clean before every commit.
2. One feature per commit, pushed after each commit, with the docs it needs in the same commit.
3. Docs are bilingual: `README.md` / `README.en.md`, `CHANGELOG.md` / `CHANGELOG.en.md`, `docs/DESIGN.md` /
   `docs/DESIGN.en.md`, same headings in both. `README.md` lists every crate and source file.
4. Never log or send transcript text anywhere; everything stays on the machine.
5. User-visible text is written in English in the code; Chinese translations go in one strings table (to come
   with the app crate).
6. Licences: every model and library this uses must allow commercial use and is listed with its licence in
   `README.md`; nothing under a non-commercial licence (NLLB-200, for one) goes in.

## Known traps (collected before writing a line, from the AudioScript project's notes and our own reading)

- sherpa-onnx's Rust `OnlineRecognizerConfig` defaults the three endpoint rules to 0: the recognizer then
  produces words but never ends a sentence, which looks like success. `EndpointConfig::recognizer_rules` sets
  all three; a test must assert that an endpoint fires, not only that words come out.
- On Windows, a thread created after CTranslate2 / MKL have initialized can hang in the loader lock. Create
  worker threads at startup, before the first translation, and warm the translator up once at launch.
- Only int8 the encoder and joiner of the streaming model; keep the decoder fp32.
- A Tauri window that must float over other apps' full-screen windows needs platform work; on Windows
  `alwaysOnTop` is enough except over exclusive full-screen games.
