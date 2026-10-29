# Changelog

[中文](CHANGELOG.md) | **English**

## Unreleased

- **Chinese ↔ English translation** (2026-10-29): `earshot-engine` runs Opus-MT on CTranslate2 (int8, 82 MB per direction), choosing the direction from each sentence's script; translation runs on its own thread from a queue. Both `earshot-cli` commands take `--translate`. The models come from `scripts/convert-mt-models.py` and are not yet hosted for download.
- **Capturing computer audio** (2026-10-29): `earshot-engine` captures what the computer plays, or the microphone, with flexaudio (WASAPI loopback on Windows, Core Audio process tap on the Mac), delivering 16 kHz mono; `earshot-cli listen` recognizes live. Opening system-audio capture works on the Mac (a 48 kHz device).
- **Streaming recognition** (2026-10-29): `earshot-engine` runs the bundled bilingual zh/en streaming Zipformer with sherpa-onnx (int8 encoder and joiner, fp32 decoder), endpoint rules ending sentences; `earshot-cli transcribe` transcribes WAV files and lets endpoint settings be tried; an integration test really recognizes the Mac version's English and Chinese test conversations. Pauses in a conversation turned out shorter than 0.7 s, so the subtitle profile's sentence-ending pause is now 0.5 s. The model's all-capitals English gets normal casing back.
- **The Windows version begins** (2026-10-29): a Rust workspace and the platform-independent core crate `earshot-core`: segments (partial / final with one id), sentence endpoint settings (subtitle and dictation profiles, converted to sherpa-onnx's rules), 100 ms chunking, the transcript (a translation is accepted only for the text it translated; SRT and Markdown exports), and the translation job queue (bounded, oldest dropped). 17 tests. GitHub Actions compiles and tests it on Windows.
