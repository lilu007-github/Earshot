# Earshot for Windows design

[中文](DESIGN.md) | **English**

## Goals

As on the Mac: everything on the machine, no audio or text uploaded. The first milestone is only "watch a foreign-language video with bilingual subtitles" (the Mac version's Hibiki), because that is what Windows users ask for most and the product shape the Mac version has already proved.

## Why a Rust core with Tauri

Almost every layer of the Mac version leans on Apple's system features (speech recognition, translation, the on-device language model, Core ML), none of which exist on Windows, so the core is rewritten: sherpa-onnx for recognition (ONNX Runtime, CPU is enough), Opus-MT on CTranslate2 for translation, flexaudio's WASAPI loopback for capture. All three have Rust bindings and all three compile and run on the Mac, so the code is written and tested on the development Mac and compiled on Windows by GitHub Actions. The interface is Tauri 2: Rust drives a transparent, click-through subtitle window and a settings window directly, without learning another UI framework.

## The core crate's boundary

`earshot-core` depends on no audio, model or window library, only logic: how segments go from partial to final, when a sentence ends, how audio is chunked, how the transcript is kept and exported, how translation requests queue. Its tests run in seconds on any machine; the recognizer and the translator are two traits (`Recognizer`, `Translator`) implemented by the `engine` crate and faked in tests.

**A translation is accepted only for the text it translated**: a partial is rewritten every 100 ms, so by the time a translation returns the text may have changed; each job records the text it was given and `Transcript::set_translation` drops a result that no longer matches (the Mac version's `translationSource` idea).

**Sentence endpoints**: only finals are translated, so the longest sentence bounds the translation delay. The subtitle profile cuts at a 0.7 s pause or 8 s; dictation at 1.2 s or 20 s. sherpa-onnx's Rust config defaults all three rules to 0, and turning endpointing on without thresholds "produces words but never cuts", so `recognizer_rules` sets all three and the integration test must assert that an endpoint fires.

## Not done yet

The engine crate (recognition, translation, capture); the command line; the Tauri interface; model download and verification; the Windows installer and auto-update.
