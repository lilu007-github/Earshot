# Earshot for Windows design

[中文](DESIGN.md) | **English**

## Goals

As on the Mac: everything on the machine, no audio or text uploaded. The first milestone is only "watch a foreign-language video with bilingual subtitles" (the Mac version's Hibiki), because that is what Windows users ask for most and the product shape the Mac version has already proved.

## Why a Rust core with Tauri

Almost every layer of the Mac version leans on Apple's system features (speech recognition, translation, the on-device language model, Core ML), none of which exist on Windows, so the core is rewritten: sherpa-onnx for recognition (ONNX Runtime, CPU is enough), Opus-MT on CTranslate2 for translation, flexaudio's WASAPI loopback for capture. All three have Rust bindings and all three compile and run on the Mac, so the code is written and tested on the development Mac and compiled on Windows by GitHub Actions. The interface is Tauri 2: Rust drives a transparent, click-through subtitle window and a settings window directly, without learning another UI framework.

## The core crate's boundary

`earshot-core` depends on no audio, model or window library, only logic: how segments go from partial to final, when a sentence ends, how audio is chunked, how the transcript is kept and exported, how translation requests queue. Its tests run in seconds on any machine; the recognizer and the translator are two traits (`Recognizer`, `Translator`) implemented by the `engine` crate and faked in tests.

**A translation is accepted only for the text it translated**: a partial is rewritten every 100 ms, so by the time a translation returns the text may have changed; each job records the text it was given and `Transcript::set_translation` drops a result that no longer matches (the Mac version's `translationSource` idea).

**Sentence endpoints**: only finals are translated, so the longest sentence bounds the translation delay. The subtitle profile cuts at a 0.5 s pause or 8 s (the 0.7 s first chosen never fired on the test conversation, every cut came from the 8 s limit; breaths in conversation are around half a second); dictation at 1.2 s or 20 s. sherpa-onnx's Rust config defaults all three rules to 0, and turning endpointing on without thresholds "produces words but never cuts", so `recognizer_rules` sets all three and the integration test must assert that an endpoint fires.

## Recognition: sherpa-onnx streaming Zipformer

`earshot-engine`'s `StreamingRecognizer` implements `Recognizer`: each 100 ms chunk goes to sherpa-onnx's `OnlineRecognizer`, which decodes while `is_ready`; after decoding, `is_endpoint` decides whether the current text becomes a final (then `reset`) or stays the partial (not resent while unchanged). Times come from the number of samples fed. The bundled model is k2-fsa's small bilingual zh/en streaming Zipformer (2023-02-16, Apache-2.0): int8 encoder and joiner (a third of the size, as accurate), fp32 decoder (quantization hurts it out of proportion), picked by file name in `StreamingModelFiles::discover`. Models stay out of the repository; `scripts/fetch-models.sh` downloads them into the user's cache, and `models_dir` can be overridden with `EARSHOT_MODEL_DIR`. The model writes English in capitals; `text::restore_case` restores sentence case. On the Mac a 25-second conversation is recognized in 1.3 s, so live-subtitle latency comes from the endpoint decision, not the computation.

## Capture: flexaudio

`earshot-engine::capture::Capture::start` opens one source with flexaudio (`SystemLoopback` excluding this process, or `Mic`), asking for 16 kHz mono; the library resamples. A worker thread polls `poll_chunk` and hands each chunk unchanged to the caller's callback (which should only queue it; recognition runs on another thread), checks `terminal_error` when there is none (idling silently would make "capture died" look like "nothing playing"), then sleeps 5 ms. Two kinds of the library's events become notices: a refused permission, and "silent while the source is active" (on Windows and the Mac a refused permission can look like that; the Mac design doc's "A refused permission looks like silence" has the details). Dropping the `Capture` stops it. flexaudio rather than cpal because the main case is capturing what the computer plays, which cpal can't do without a virtual sound card.

## Translation: Opus-MT on CTranslate2

Helsinki-NLP's Opus-MT zh→en and en→zh Marian models, converted to int8 with CTranslate2's converter (82 MB per direction) by `scripts/convert-mt-models.py`, which also exports Marian's two SentencePiece vocabularies as HF tokenizer.json files, because ct2rs's `sentencepiece` feature clashes with the darts-clone symbols inside sherpa-onnx's static library (a trap AudioScript recorded) and only `tokenizers` can be used. `MarianTokenizer` encodes with the source vocabulary and appends `</s>` (Marian needs it to know where the sentence ends) and decodes with the target one. The direction follows the sentence's script (`text::is_mostly_chinese`), so mixed Chinese and English each get translated the right way. Translation runs on a thread created at startup (`translation::spawn_worker`) that takes jobs from the bounded queue; on Windows a thread created after CTranslate2 / MKL initialized can hang in the loader lock, so the thread must exist first. Why CTranslate2: sherpa-onnx links ONNX Runtime statically and a second copy can't go in the same program, while CTranslate2 brings its own runtime. Accelerate + ruy on the Mac; ruy alone on Windows for now, MKL being faster but a large download, pending a speed measurement on a real machine.

## Downloading models

Models stay out of the installer. The recognizer lives on k2-fsa's GitHub release page (`download::streaming_model_url`); its archive unpacks to 500 MB of which the app uses four files (60 MB), so `download::install` streams the HTTP response through bzip2 and tar, picking as it goes (`is_wanted`) and discarding the rest, into a `<model>.downloading` folder renamed only once all four are there, so a broken download leaves no fake model. Progress is reported in bytes received; the interface refreshes once per MB. The translation models are our own conversions and need hosting in the releases repository before they have a download source, which is still to do; without them the app recognizes as usual and the status line says translation is unavailable.

## The interface: Tauri 2, two windows

`earshot-app` is a Tauri 2 app without a Node toolchain: the pages are plain HTML / JS and reach Rust's commands and events through the global API (`withGlobalTauri`). Two windows are declared in `tauri.conf.json`: `main`, the controls; `overlay`, the subtitles, transparent, borderless, always on top, out of the taskbar, never focused. The Rust side's source of truth is `session::Session`: `start` spawns the capture thread (flexaudio) → 100 ms chunks over a channel to the recognizer thread → which writes segments into the `Transcript` and pushes finals to the translation queue → on every change the newest 4 segments and the status line become a `Snapshot` sent to both windows as a `snapshot` event (partials at most ten a second, finals at once). The translation thread is created and warmed up at launch (on Windows a thread created after CTranslate2 initialized can hang in the loader lock); results go through `set_translation`, which checks the text, before a snapshot is sent. The subtitle window shows the newest sentences (two by default), the partial dimmer, the translation larger than the original; the style (text size, original shown or not, background, sentence count) is set in the control window, kept in its localStorage, broadcast as a `style` event on every change, and requested with `style-wanted` when the subtitle window opens; it drags by its background (`startDragging`); "Lock subtitles" calls `set_ignore_cursor_events` so clicks reach the video. Staying above other apps' full-screen windows is `alwaysOnTop`'s job on Windows (exclusive full-screen games excepted); on the Mac it only needs to be visible during development. Models load in the background at launch, so the first Start doesn't wait.

## Not done yet

Hosting the translation models in the releases repository; verifying downloads (sha256); tray, global hot keys, start at login, keep running when the window closes; subtitle style settings; subtitle files for a video file; installer and auto-update; the Tauri interface; model verification; the Windows installer and auto-update.
