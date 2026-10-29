# Changelog

[中文](CHANGELOG.md) | **English**

## Unreleased

- **The Windows version begins** (2026-10-29): a Rust workspace and the platform-independent core crate `earshot-core`: segments (partial / final with one id), sentence endpoint settings (subtitle and dictation profiles, converted to sherpa-onnx's rules), 100 ms chunking, the transcript (a translation is accepted only for the text it translated; SRT and Markdown exports), and the translation job queue (bounded, oldest dropped). 17 tests. GitHub Actions compiles and tests it on Windows.
