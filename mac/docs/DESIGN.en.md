# Design

[中文](DESIGN.md) | **English**

## Goals

A live transcription tool for the Mac (English, Japanese, Chinese, Korean, Cantonese; it began with English and Japanese), with a core experience modeled on Otter.ai:

1. See the words as soon as someone speaks.
2. Accurate text, close to a human-edited transcript.
3. Know who is speaking.
4. Transcribe audio playing on the computer, not just the microphone.

Extra constraints: everything runs on the device, no API key, no audio uploads. The one exception is the optional AI features (Claude through the API, or the user's Claude Code / Codex subscription tools), off by default and sending text only, never audio.

## How Otter does it (reference)

Otter has not published a detailed architecture. From public information plus inference, it looks roughly like this:

```
Get audio                →  Upload to cloud    →  Live recognition + speaker separation  →  Post-processing
Mic / system audio          Streamed audio        In-house long multi-speaker model,        Corrected transcript,
or a meeting bot joins                            voiceprints                               summary, key points
```

- The desktop app requires macOS 12.3 or later, the version where ScreenCaptureKit became available, so it most likely uses that API to capture system audio.
- Live captions come from "a fast model gives a rough draft", corrected after recording. This is the usual approach for this kind of product.

Earshot copies this structure, replacing each layer with something that runs on the device.

## Architecture

```
MicrophoneCapture ─┐                       ┌─ LiveTranscriber (Apple SpeechAnalyzer)
                   ├─ AVAudioPCMBuffer ──→ │     → gray live preview
SystemAudioCapture ┘   one per source      │
                       SourcePipeline      └─ PCMConverter → 16 kHz Float32
                                                 → SpeakerTracker (Sortformer speaker separation, keeps the last 2 minutes of audio)

Every 150 ms, check the part Sortformer has confirmed:
  pause or speaker change found → cut at the quietest point nearby → send this segment to Parakeet
  → assign each word to a speaker by time → merge into paragraphs → TranscriptStore → UI + autosave
Apple's results are only used for the preview: anything before the finalized time is removed from the preview.
```

### The two audio sources are independent

The microphone and the system audio each have a full pipeline: their own Apple recognizer, their own Sortformer, their own speaker numbers. A speaker is identified by `SpeakerKey(run, source, slot)`:

- `source`: slot 0 on the microphone and slot 0 on system audio are two different people.
- `run`: every Start redoes speaker separation, so slot 0 from the last run and slot 0 from this run are not necessarily the same person.

### Two-stage recognition: fast preview + accurate final text

| Stage | Model | Role | Latency |
|---|---|---|---|
| Preview | Apple SpeechAnalyzer (`timeIndexedProgressiveTranscription`) | Words appear one by one | Under 1 second |
| Final | Parakeet TDT 0.6B (v2 for English, the Japanese version for Japanese) | Recognizes a cut sentence, gives each word's time | About 1–2 seconds after speaking |

Why not use Parakeet for everything: it recognizes whole segments and cannot output words while someone is still speaking. Why not use Apple for everything: it is not accurate enough. In testing it heard "small talk" as "small dog".

### Speaker separation: Sortformer

An end-to-end streaming model from NVIDIA. For every 80 ms it outputs the probability that each of 4 "speaker slots" is speaking, with no separate segmentation and clustering step. We use FluidAudio's `SortformerConfig.balancedV2`, with about 1 second of latency.

During selection, several models were compared on the same male/female conversation. See [LESSONS](LESSONS.en.md#5-speaker-separation-choosing-a-model) for the results.

### Final text: how a sentence is cut out

This is the most error-prone part and has been reworked twice. See [LESSONS](LESSONS.en.md#6-repeated-and-dropped-words-at-sentence-boundaries) and [#12](LESSONS.en.md#12-apple-finalizes-japanese-only-every-10-seconds). The current approach (`SentenceAligner.nextCut`):

1. Only look at speech intervals in the part Sortformer has already confirmed (about 1 second behind real time). Intervals shorter than 0.25 seconds are treated as noise and ignored.
2. From the previous cut point, find the first "end of sentence":
   - a pause of at least 0.3 seconds (the gap before the next speech, or confirmed silence);
   - a different person starts speaking: only someone whose turn begins more than 0.2 s after the previous cut. A turn already going on at the cut (an "mm-hm" said over the sentence) was cut for once and isn't cut for again; it used to be cut at its start after every cut, giving windows a few milliseconds long until it ended, and the words said over it were lost;
   - the same person has spoken for 12 seconds straight (Parakeet handles at most about 15 seconds at a time).
3. Near that position, take the lowest-energy 20 ms as the cut point.
4. The sentence's audio is `[previous cut point, this cut point]`. **Audio of adjacent sentences does not overlap**, so no word is read twice.
5. Silence with nobody speaking is skipped. But if Apple heard words in that stretch (quiet speech Sortformer missed), it is still recognized — provided there is sound there at all (`SentenceAligner.isSilent`): a punctuation mark Apple left at the end of a sentence once sent complete silence to recognition, and SenseVoice made up a "그." (LESSONS #36).
6. Parakeet recognizes the segment and returns timed subwords, which are joined into words. Japanese has no spaces, so each token is its own piece.
6. Each word takes its midpoint time and is checked against the speaker intervals. If it falls in none, the nearest interval within 1 second is used. If there is still none, it inherits from the neighboring words. A single word sandwiched inside the same person's speech is treated as a misassignment and given to that person.
7. Consecutive words from the same speaker are merged into one paragraph.

After finalizing, a few text fixes are applied (all in `SentenceAligner`):

- If the sentence lacks ending punctuation and its last word (last character for Japanese) matches Apple's, borrow Apple's ending punctuation.
- English: a standalone lowercase `i` / `i'm` is capitalized. When a sentence is split into two segments ("just" + "Small talk."), the start of the second is lowercased when they are joined.
- Japanese and Chinese: half-width `?` `!` become full-width, duplicated punctuation like `？。` is removed, and spaces are removed. English inside ("iPhone 16 Pro") keeps the spaces between its words and its half-width marks: removing every space used to run English together ("howarewegoing"). This holds on both paths: SenseVoice text arrives with its spaces, and Parakeet's Japanese tokens keep the marker that a token began a word through `words(from:)` (trimming it there once ran "iPhone 16 Pro" together).

### Preview

In Apple's final results, every word (every character for Japanese) has a time, so words before the finalized time are simply removed. Non-final results only have one overall time range, so where they cross the cut point, leading characters are trimmed in proportion to time. Proportional trimming is approximate and occasionally keeps or drops a character or two too many. This only affects the gray preview.

### Languages

`TranscriptionLanguage` collects the differences between languages: Apple locale, final model, whether words are separated by spaces, ending punctuation, and whether to translate. Each paragraph records its own language when saved (`spokenLanguage`). Clean mode processes each paragraph in its own language, and different languages are never merged into one paragraph. Old files lack this field and are read as English.

Final recognizers (`SpeechRecognizing`):

| Language | Final model | Notes |
|---|---|---|
| English, Japanese | Parakeet (`ParakeetRecognizer`) | Every word has a time, so two speakers in one segment can be split apart |
| Chinese, Korean, Cantonese | SenseVoice (`SenseVoiceRecognizer`) | No per-character times. The whole segment is one unit: the paragraph starts where the window starts, and the speaker is whoever is talking at the window's middle (windows are already cut at speaker changes). The paragraph time used to be the middle too, so a 12 s Chinese sentence was stamped 6 s late, and subtitles and playback with it |
| Automatic | `AutomaticRecognizer` | SenseVoice first detects each sentence's language. English and Japanese are then re-recognized by Parakeet (more accurate, with per-word times). Chinese uses SenseVoice's result directly |

- SenseVoice adds no punctuation by default (`woitn`). Text-norm 14 (`withitn`) is needed to get "，？。".
- In Automatic mode, the English or Japanese Parakeet model is downloaded only when that language is first heard. Until it is ready, SenseVoice's result is used. Unsupported languages (such as French) are treated as the most recent supported language.
- The microphone and system audio pipelines share the same models (`ModelLibrary`). Each model is loaded once (`LoadOnce`, one per model): a second request that arrives while the first is loading waits for it instead of loading another copy. Sortformer once skipped this: every Start loaded and compiled it once per source, and the setup assistant's Download could start a second load over the first. Parakeet transcribes one sentence at a time (`ParakeetRecognizer.queue`), because it awaits between model calls, so two sentences at once would interleave and share its reused internal buffers (LESSONS #34). SenseVoice doesn't await mid-transcription, so it never interleaves.
- **Download source** (`ModelSource`): every model downloads from Hugging Face, which is slow or unreachable from mainland China (where a friend testing the app lives). FluidAudio can change the host (`ModelRegistry.baseURL`), and hf-mirror.com serves the same files at the same paths, so Automatic uses the mirror when the system region is mainland China and Hugging Face elsewhere; Settings can choose either. FluidAudio already resumes and retries downloads; Earshot adds a layer on top (`ModelLibrary.withFallback`): if loading fails from one host it tries the other once and keeps it for the rest of the run, and when both fail the error says to check the connection or change the source rather than listing download errors. Outside China the mirror redirects to huggingface.co, so choosing it abroad still works, just no faster.
- **Korean and Cantonese** both use SenseVoice, with no new model. SenseVoice reports the language itself (`ko`, `yue`), so Automatic mode can tell Cantonese from Mandarin. Korean separates words with spaces, but SenseVoice splits off particles and endings ("시간 을", "괜찮 아요"). Cleanup reattaches standalone particles and endings to the previous word. Apple's preview uses `ko-KR` and `yue-CN`, and the system downloads the speech pack on first use.
- **English heard with a fixed language**: with the language set to Chinese (or Korean, Cantonese), every window used to be recorded as that language. A friend watching an English video with Chinese selected got English recorded as Chinese: words run together, and no translation (Chinese isn't translated into Chinese). Now a window SenseVoice calls English whose text is mostly Latin letters is recorded as English (`SenseVoiceRecognizer.language`); SenseVoice's guess alone isn't enough, since it sometimes calls Chinese English.
- Apple Translation cannot translate Cantonese directly into Simplified Chinese. When `AppleTranslator` hits an unsupported language pair, it automatically pivots through English (Cantonese → English → Chinese). Translation targets (also the summary language) are still only Chinese, English, and Japanese (`translationTargets`). The summary prompts are only written for these three.
- Test audio: the only Korean voice usable on this Mac is the female voice Yuna (none of the male voices installed properly; they produce empty output). A second speaker was simulated with a lower-pitched Yuna, and Sortformer could separate them. Cantonese has only one voice (Sinji), so only recognition and language detection were tested.
- **Short sentences keep the previous language**: SenseVoice can't tell the language of a sentence under 1.5 s, one English word, or up to three Chinese, Japanese, or Korean characters: in a 32-minute English meeting, 34 "uh", "yeah", and "mm" came out as Japanese "うん", "そうです", or Cantonese "哎呀". Such short sentences now keep the previous sentence's language (`AutomaticRecognizer.language`) and are read again by that language's model, so an English "yeah" comes back as English; the same meeting has 4 left. Whole sentences in another language still switch (the mixed-language test recording is still right). "The previous sentence" is the previous one from the same source: the microphone and the system audio each have their own `AutomaticRecognizer` (`TranscriptStore.recognizers`), still sharing the models. With one shared by both pipelines, an "mm" on the microphone took the language of the English sentence the computer had just played.
- **Choosing only among the user's languages** (`automaticLanguages`): SenseVoice guesses among five languages, and short words at the very start go wrong most: a friend's recording began with "哈喽哈喽" written as Japanese "ハのーハの", the following "嗯" kept it and became "うん", and a "Japanese language pack needed" notice appeared. With the system's Mandarin voice, "哈喽哈喽", "哈喽", and "嗯嗯" were all guessed as Japanese. Most people speak one or two languages, so Automatic chooses by default between the system language and English (Chinese systems: Chinese and English; Japanese systems: Japanese and English; other systems: all five), adjustable under "Automatic Detects" in the language menu, Settings, and the setup assistant. A guess outside them counts as no guess (`allowedGuess`), so the sentence keeps the previous language; when a guess is overruled (outside the set, or a short sentence keeping the previous language), the text SenseVoice wrote is in the wrong language, so a SenseVoice told to read the chosen language reads it again (`senseVoiceManager(language:)`; language ids: Chinese 3, English 4, Cantonese 7, Japanese 11, Korean 12), while English and Japanese still go to Parakeet. The language-bound managers share the automatic one's loaded models, so nothing loads twice (LESSONS #33). Measured: "哈喽哈喽" became "hello哈喽" and "嗯嗯" stayed "嗯嗯". The cost: a language not ticked, spoken clearly (a whole Japanese sentence on a Chinese system), is still taken for a ticked one and comes out wrong, which is why the switches sit in the language menu. Hibiki subtitles videos in any language and keeps all five.
- Apple's gray preview can only use one language. In Automatic mode, when two sentences in a row are detected as another language, `SourcePipeline` swaps in a new `LiveTranscriber` and continues the preview on the same timeline (the new recognizer's times plus the length of audio received at the switch, `LiveTranscriber.timeOffset`, read at the moment of the swap: starting the analyzer takes hundreds of milliseconds of audio, and an offset read before the start put the new preview that much too early, so already-committed words reappeared in the grey text). The old transcriber's `append` and `stop` share a lock, since the capture thread may still be feeding it while it is stopped.
- On stop, `LiveTranscriber.stop()` lets Apple's analyzer finish and then waits for the results stream to end, but for at most 3 seconds before cancelling: stopping a few seconds in with nobody speaking once left the stream open forever and Stop hung (LESSONS #38).
- Chinese paragraphs are no longer translated into Chinese (`isTranslated == false`).

Models download on demand: when a language or Automatic is selected, its models are downloaded on the first Start.

### Capturing system audio: Core Audio process tap

Uses `CATapDescription` + `AudioHardwareCreateProcessTap`, available since macOS 14.2, to build a private aggregate device. Its IO callback receives the mixed audio of all processes.

The aggregate device uses the current output device as its clock. When the output device changes (putting on or taking off AirPods, picking another speaker in Control Center), the old device stops sending audio. So `SystemAudioCapture` watches for changes to the system default output device (`AudioDeviceObserver`, coalescing a burst of notifications into one). On a change, it tears down the old aggregate device and rebuilds it on the new device. A Bluetooth device that just connected may not be ready yet, so after a failure it retries once 1 second later; if the retry fails too, `onFailure` tells the store and the status bar says system audio stopped (it used to go quiet with no sign).

### Importing files

`FileTranscriber` uses `AVAssetReader` to decode the audio track of any file AVFoundation can read (including video) and converts it straight to 16 kHz mono. Unlike live recording, the whole audio is available from the start:

1. Run speaker separation on the whole file first (Sortformer `processComplete`).
2. Cut sentences with the same `SentenceAligner.nextCut` rules as live (`FileTranscriber.windows`), with the whole file as the confirmed range. Cut at the quietest point near a pause or speaker change, and skip silence.
3. Hand each window to the recognizer (selected language or automatic detection, which starts out assuming the language shown in the window, `TranscriptStore.language`: a short first sentence can't be detected and keeps the language before it, and assuming English read a Chinese file's "你好" with the English model), then assign words to speakers and merge.

The result goes into a new transcript. `name` is the file name and `sourceFile` records the original file. Progress shows in the status bar and can be canceled (`Task.isCancelled` is checked between windows). The whole audio is held in memory: about 230 MB per hour.

### Transcribing from a link

Uses yt-dlp (installed by the user, `brew install yt-dlp`) to download only the audio and convert it to m4a with ffmpeg: `--no-playlist --format bestaudio/best --extract-audio --audio-format m4a`. The download goes into the new transcript's own audio folder (the transcript ID is generated first), so playback works and the audio is deleted with the transcript. If the download fails or is canceled, the folder is deleted. Progress uses `--progress-template` so each line prints "[earshot] 42.5%". The result uses `--print after_move:%(title)s<TAB>%(filepath)s` to get the title and file path. As with calling Claude Code / Codex, common install directories must be added to PATH, or an app opened from Finder cannot find ffmpeg. After downloading, it takes the same path as importing a file. The transcript is named after the video title, the original link is stored in `sourceLink` and written into Markdown exports, and a right-click can open the original video.

### Paragraphs

Consecutive final text from the same speaker goes into one paragraph until: the speaker changes, the language changes, a pause exceeds 10 seconds, or the paragraph exceeds about 600 characters or 90 seconds. The last two are for readability, and also because translation works per paragraph: every new sentence means retranslating the whole paragraph, so long paragraphs make translation slower and slower.

### Speaking stats

Clicking the talking-time bar shows stats for each person: turns (consecutive paragraphs count as one), words (words for English, characters for Chinese and Japanese, chosen by the person's main language), longest turn, question marks, and fillers. Fillers are counted with the same word list and rules as Clean mode (Japanese "あの" only counts when followed by a pause), so the number Clean removes is the number shown in the stats.

There is no real speaking rate. A paragraph only records its start time and the start time of its last sentence, not each sentence's end time, so a "words per minute" figure would be wrong and is not shown. Talking time reuses the share bar's estimate (from character count and each language's average speaking rate).

### Editing

All edits happen on `TranscriptSession` (pure data operations, easy to test). `TranscriptStore` handles saving and retranslating: after text changes, translation is redone automatically because `translationSource` no longer matches. Clearing the text deletes the paragraph. A speaker can only be changed to an existing speaker, or to a new one (same run, same source, with a slot number that avoids Sortformer's 0–3). Merging speakers moves all paragraphs over and then deletes the original speaker. A new speaker, added by hand or found by diarization mid-recording, takes the highest number in use plus one (`nextSpeakerNumber`): live speakers used to be numbered by counting, so a number freed by a merge was handed out again and two people shared a number and colour.

**Splitting and merging**: a blank line while editing text splits the paragraph. The later parts keep the same speaker, and their start times are distributed by character count between this paragraph and the next. "Merge with Previous Paragraph" appends the text to the end of the previous paragraph (keeping its speaker and start time). On undo, paragraphs created by a split are deleted too: `performEdit` records paragraphs that newly appear in the change as "did not exist".

**Undo**: each edit first snapshots the paragraphs and speakers it will touch ("does not exist" is recorded too), then registers with the window's `UndoManager`. Undo puts those paragraphs back; redo does the reverse. Only the changed parts are recorded, not the whole transcript, so undo during recording does not wipe out newly transcribed paragraphs. Renaming a speaker also changes the voice library (the voice moves to the new name and a voiceprint is learned under it), so that rename registers a second undo in the same group that puts the library back (`VoiceLibrary.restore`); otherwise the next recording still labelled the voice with the undone name.

### Custom Words

Names and terms the speech models don't know (especially pinyin of Chinese names) get written as similar-sounding English words. Neither Parakeet nor SenseVoice has a ready-made "hotword" interface, so text replacement is done after finalizing: before each sentence enters the transcript, and before the gray preview is shown, the list from Settings is applied.

Right-clicking a paragraph and choosing "Always Correct a Word…" adds one right there (`addCorrection`): the word can be picked from the paragraph's English words (`WordReplacements.candidates`; Chinese has no spaces to split on, so it is typed), correcting the same word again updates its entry, and the open transcript is corrected at once, as are later ones. In a friend's meeting Qualcomm came out eight different ways, too many to add one by one in Settings.

- All entries are combined into **one** regex for a single pass, with longer entries first so they match first. Replaced text is not replaced again by other entries (with entry-by-entry replacement, "new york → New York" would then be changed again by "york → X").
- Case-insensitive. English words must have non-letter, non-digit characters on both sides, so "Ann" does not change "Anna". Chinese and Japanese have no spaces and match anywhere.
- "Apply to Open Transcript" uses the same snapshot undo as editing.

### Interface Language

- Text in code is written in English and serves as the translation key. The Chinese translations live in `Resources/zh-Hans.lproj/Localizable.strings`, copied into the app by `build.sh`. SwiftUI's `Text("…")` and similar look up the table automatically. Text generated in code, such as status messages and errors, uses `String(localized:)`.
- A conditional (`cond ? "Stop" : "Start"`) or string concatenation produces a plain string that SwiftUI does not look up, so these become `LocalizedStringKey`, `if/else`, or a full sentence with interpolation. Interpolation keys: `%@` for strings, `%lld` for integers, and a literal `%` is written `%%`.
- Translation files only take effect when the main program is an .app bundle (subsidiary bundles follow the main program's language). `swift test` has no translations, so tests see English.
- macOS picks the interface by system language. "Interface Language" writes `AppleLanguages` into Earshot's own preferences, taking effect after the app restarts (it restarts automatically when not recording).
- Controls that can't change while recording (language, microphone, system audio, import, the whole Settings window) are greyed out. Their tooltips then say "Stop recording to change…", and the menu bar menu and the top of Settings each have a line saying so; otherwise a first-time user thinks the app is broken (a friend trying it asked why nothing could be clicked).
- `LocalizationTests` scans the source for interface text, makes sure all of it has a Chinese translation, and checks that each translation's placeholders match the original.

### Saving audio and playback

- While recording, each source is also saved to an AAC file (16 kHz mono, 24 kbps, about 14 MB per hour). `SourcePipeline` hands converted samples to `AudioFileRecorder`, which writes them on a background queue. Files are named "run-source", and `TranscriptSession.recordings` records each file's run, source, and start time (an optional field; old files still load).
- Playback: a paragraph plays the file of its run and source, at offset = paragraph start time − file start time (`PlaybackLocator`). Imported transcripts play the original file. `PlaybackController` uses `AVPlayer` and updates the position every 0.2 seconds, using it to find, highlight, and scroll to the paragraph being played.
- A failed delete is no longer treated as success: a transcript whose file can't be removed stays in the list and the status bar says why (it used to vanish and come back at the next launch); when old recordings are cleaned up, ones that can't be removed stay listed in their transcript (the record used to be cleared while the audio stayed on disk). A file already gone counts as removed.
- Deleting a transcript also deletes its recordings folder.

### Speak to Meeting (spoken translation)

The user speaks Chinese, and the other side in Zoom hears English. macOS does not let ordinary programs pose as a microphone, so it relies on the virtual audio device BlackHole: Earshot sends speech to BlackHole's output, and Zoom uses BlackHole as its microphone.

Without BlackHole, the Speak to Meeting menu offers "Install BlackHole" (`BlackHoleInstaller`): it downloads a pinned version of the installer (0.7.1), first from a mirror in Earshot's public releases repository (`blackhole-0.7.1`), then from the developer's site, checks it against the same SHA-256 Homebrew uses, which either source must match, and then installs it directly: `osascript` "with administrator privileges" runs `installer -pkg … -target /` and restarts the audio service (`killall coreaudiod`), so the user enters their password once in macOS's prompt and BlackHole appears in the device list right away, with no Installer wizard and no restart. A friend asked whether the app could install it automatically: installing a system audio driver always needs an administrator password, a macOS rule no app can skip. The download sits in the user-writable temporary folder, where anything running as the user could swap it between Earshot's checksum and the administrator's install; so the administrator first copies it into a temporary folder only root can write, checks that copy's SHA-256 again, installs exactly that copy, and removes it (pointed out in earshot-92's review). Restarting the audio service would cut off a recording in progress, so it doesn't install while recording; the button says to stop first. Closing the prompt changes nothing; if the direct install fails, it falls back to opening Apple's Installer as before. The setup assistant's permissions page offers it too (optional). The progress (`TranscriptStore.blackHoleInstall`) lives in the store, not in the menu item: a menu's items are thrown away when it closes, so from the menu bar "Downloading…" and a failed download or checksum were never seen, and a second click downloaded again and opened a second Installer. A failure also shows in the status bar with Try Again. Users used to have to type `brew install` in Terminal, one of the steps behind a friend's "the initial setup is a bit complicated". BlackHole isn't bundled inside Earshot's app. The mirror exists because a friend in mainland China said installing BlackHole seemed to need a VPN: the developer's site is abroad and may be slow or unreachable. The mirror is redistribution, which GPL-3.0 allows with the license and an offer of the source: that release carries the unmodified installer (still signed by the developer and notarized by Apple), the full GPL license text, the source location (ExistentialAudio/BlackHole on GitHub, v0.7.1), and the checksum; it is marked not latest, so GitHub doesn't treat it as the newest release and break the `latest.json` the update check reads. Recent BlackHole versions usually appear without a restart; a restart is suggested only if it doesn't.

An integration test (`BlackHoleIntegrationTests`, run only when BlackHole and ffmpeg are installed) checks the whole path: `SpeechOutput` speaks English into BlackHole, another process (ffmpeg, standing in for the meeting app) records BlackHole, and Parakeet transcribes it, giving back exactly what was said — one sentence with the system voice, and two in a row, whole and in order, with Kokoro. At first the test recorded BlackHole with AVAudioEngine inside Earshot's own process while that process was also playing into BlackHole; the recording side often failed to start and the test was flaky. Recording from a separate process is reliable and closer to real use.

- **Whole utterances**: finalized pieces from the microphone (limited to the user when a voice profile exists) collect in `UtteranceCollector` until the user stops — diarization hears no new speech after the last sentence and no new piece comes for 0.4 seconds — and are then translated into the selected language (English by default) and spoken in one go; at 160 characters it speaks early, and a change of language speaks what came before first. At first every piece was translated and spoken the moment it was finalized, so every breath the user took cut a sentence up and the other side heard a string of half-sentences (LESSONS #32).
- **Natural voice**: by default Kokoro (FluidAudio's 82M-parameter neural voice, on-device; English, Mandarin, Japanese), downloaded (about 700 MB with its voice packs) and warmed up in the background the first time. Until it is ready, for other languages, or when the user picked a system voice in Settings, the system voice (`AVSpeechSynthesizer`) speaks. macOS ships only "compact" system voices, which sound mechanical; better ones have to be downloaded in System Settings. The picker offers three things: the natural woman's voice, the natural man's voice, and "System Voice" (the best installed one for the language, `SpeechOutput.voices(for:).first`), with the natural ones marked "not downloaded yet" until Kokoro is on disk (`Storage.hasKokoro`, or `naturalVoiceIsReady` while the output runs). It used to list every system voice for the language, forty-odd in English including novelty ones: a friend whose Kokoro download hadn't finished heard the same compact voice whatever they picked and asked why a list promised forty. A system voice chosen by identifier before is read as "System Voice".
- **A woman's or a man's voice**: the natural voice can be a woman's or a man's (`NaturalVoice`), so the other side hears a voice like the speaker's. The female voices are Kokoro's defaults for each language (`af_heart`, `zf_001`, `jf_alpha`); the male ones are `am_michael`, `zm_009`, and `jm_kumo`. The male voices were picked by pitch (about 100–130 Hz, against 200–275 Hz for the female ones), and the Mandarin candidates were also read back by SenseVoice, choosing one it got word for word. Voice packs other than the default are downloaded the first time they are used (each is small); until then the system voice speaks.
- **Whole-sentence playback**: each sentence is synthesized completely, resampled to 48 kHz in one pass with an 8 ms fade at each end, and played as one buffer; the next starts when it has played (a serial task in `SpeechOutput`). Previously the system voice streamed small chunks to the player as it synthesized, and chunk and sentence boundaries clicked and stuttered.
- The output device is by default a device whose name contains BlackHole, then any virtual device, never the speakers by default. When audio hardware changes (AirPods connect, another app reconfigures audio), AVAudioEngine stops and may fall back to the default output — playing the translation on the Mac's speakers instead of into the meeting. So `SpeechOutput` observes `AVAudioEngineConfigurationChange` and also checks before every sentence; if the device isn't BlackHole or the engine has stopped, it sets it back and restarts. A configuration change always rebuilds it: the players are stopped first, dropping sentences scheduled before the engine stopped, and the output node is reconnected, because the sample rate may have changed; without that, speech plays garbled at the old rate. This happens on a dedicated serial queue, not inside the notification callback. Each sentence is waited for at most its length plus 2 seconds, so even if the "played" notification never comes because the engine stopped, later sentences aren't held up (LESSONS #35).
- Synthesis and playback run in their own background task, not behind the main thread: while the main thread was busy updating the transcript, the first translated sentence was once delayed by over 7 seconds.
- Strictly one sentence at a time: the next sentence is synthesized only after the previous one has played, and translation handles one text at a time per language pair (`AppleTranslator` creates one session per pair). This is a precaution; the crash in real use came from `UtteranceCollector.take()` (LESSONS #33). `KokoroSynthesizer` enforces it on its side too: one model load per language (`LoadOnce`) and one synthesis at a time per language (`SerialQueue`), since the meeting output, the read-aloud output, and switching the voice mid-call (`prepareNaturalVoice`) can ask for the same language at once, and the actor is reentrant.
- **Make It the System Microphone** (`SystemInputSwitcher`, off by default): apps such as WeChat have no microphone setting and use only the system default. With this on, the system default input is BlackHole while Speak to Meeting runs. macOS hands the default input to AirPods when they connect, so the default is watched and taken back whenever it changes, and the device that took it becomes the one to restore. When it ends (recording stops, the switch is turned off, the app quits) the original microphone comes back. That microphone is saved in the settings: if the app crashed before switching back, the next launch switches back if a virtual device is still the default, and leaves it alone (forgetting the note) if the user has since picked another microphone. When the microphone to restore is away (AirPods in their case), the note is kept until it is back (it used to be forgotten on that launch, leaving BlackHole as the system microphone for good). Earshot's own microphone on Automatic never picks a virtual device, so it isn't affected.
- **Polish What I Say** (`polishSpeech`, off by default): when what the user says is already in the language the other side hears, nothing used to be said; with this on, `SpeechPolisher` (Apple's on-device model, temperature 0) rewrites it correctly and naturally and that is said, along the same path as translation (`spokenVersion`: translate when the languages differ, polish when they match), also started early and noted under the paragraph. About 0.3–0.5 s a sentence, faster than Apple's translation (about 0.8 s). The prompt allows only grammar and wording changes, keeps questions as questions and requests as requests, and never answers or follows what was said (LESSONS #40). If Apple Intelligence is off or polishing fails, the words are said as recognized rather than not at all.
- **Read the Other Side to Me** (`readOtherSideAloud`, off by default, `TranscriptStore+ReadingAloud`; called "Read Translations Aloud" in the Translate menu, the menu bar, and the setup assistant, and also in the Speak to Meeting menu, since a friend who wanted it only looked under translation): the other half of a call. Each committed piece of system audio (the other side) is translated into the translation language on `speechTranslator` and read by a second `SpeechOutput` that names no device, so it follows the system's default output (the user's headphones or speakers), not BlackHole. It reads in order (`readingChain`), skips words already in the user's language, and never reads the microphone. The two directions are independent and don't queue behind each other: Kokoro keeps one model per language, so English and Chinese synthesize at the same time without conflict. It is off by default because the subtitles come about 3 s sooner (the grey text shows Chinese while the other side is still speaking); reading aloud waits for the whole sentence, its translation, and synthesis, adding about 6 s to each exchange, so it is only worth it when the user can't look at the screen.
- **What is read to the user must not go back to the other side**: without headphones the microphone hears the Chinese being read, which would be translated into English and sent to the other side as if the user said it. The system-audio echo filter can't catch this, because system capture excludes Earshot's own process. So text read in the last 15 s is kept in `readAloudRecently`, and microphone text that approximately matches it (`EchoFilter.isEcho`) is not sent, though it stays in the transcript. The 15 s count from when a sentence **finished playing** (the `played` callback of `Speaking.speak(_:in:played:)`), not from when it was queued: with five sentences queued, the fifth played 25 s after queueing, long past a window measured from queueing, and its echo went back to the other side as the user's words.
- **On or off while recording**: a call may turn out to need translation halfway through, so turning on "Speak My Words Translated" mid-recording starts it at once (`startSpeechOutput`) and turning it off stops it (`stopSpeechOutput`), dropping the utterance still being translated: the chain of pending sentences (`speakingChain`) is cancelled, each sentence checks before speaking that the output it was queued for is still the current one, and a stopped `SpeechOutput` refuses to speak or restart its engine (a sentence still rendering once found the engine stopped, started it again on BlackHole, and the other side heard it after the switch was off); changing the Send To device mid-recording restarts the output, and voice and language changes take effect at once. The microphone's capture callback is fixed when recording starts, so "Also Send My Own Voice" no longer keeps the `SpeechOutput` from the start but reads the current one from `PassThroughSlot` (locked) each time. Language, microphone, and system audio still need a stop, because they rebuild the recognition pipeline (the backlog notes how that could change).
- Translation starts as soon as each utterance is complete, without waiting for earlier ones to be spoken (one request at a time per language pair inside `AppleTranslator`), but speech is in order: each utterance waits for the previous one to finish (`speakingChain`).
- Speech already in the target language is not synthesized. "Also Send My Own Voice" can be turned on to mix in the microphone at a lower volume, so English parts get through too. It helps on phone calls as well: while the user speaks Chinese the other side otherwise hears only silence and assumes the line dropped (in a real call with customer service they kept asking "can you hear me?").
- **Introduction** (`sayIntroduction`): "Say Introduction" in the menu says a fixed sentence in the other side's language: I'm a real person using a live translator, so you'll hear me a few seconds late; this call is being transcribed ("recorded and transcribed" while this run's audio is saved, `isSavingAudio`). In a real call with customer service, the delay and silence made the agent suspect a robot. It goes straight to `speaker`, with no translation and not behind `speakingChain`, so it is said almost at once; it is available only while Speak to Meeting is running.
- **Consent to record calls**: in all-party-consent places such as Washington (RCW 9.73.030) and California, everyone must know a call is recorded or transcribed. So the introduction discloses transcription and recording (and the recording holds that disclosure as evidence); with "Save Audio of Calls" (`saveAudioWhenSpeaking`, on by default) off, recordings made with Speak to Meeting on keep only the text (`savesAudioThisRun`), and other recordings are unaffected; the Speak to Meeting settings footer reminds users to follow local law. Earshot can tell a call only from Speak to Meeting being on; transcribing a call without it counts as an ordinary recording.
- What was said aloud is saved in the paragraph's `spokenTranslation` and displayed, making translation errors easy to spot. Clicking the speaker in front of it reads it aloud on this Mac with the system voice (`ReadAloud`); its language isn't saved, so `NLLanguageRecognizer` tells it from the text.
- System audio capture excludes Earshot's own process, or the synthesized English would be transcribed as someone else's words.
- Latency: about 2.5–2.8 seconds from the end of a sentence to it starting to play into BlackHole, plus the meeting app's transport (about half a second to a second for FaceTime). Of that, diarization confirming the pause and the sentence being finalized takes about 1.1–1.4 s, confirming the user has finished 0.45 s, translation about 0.8 s (but it starts when the sentence is finalized, alongside the confirmation), and Kokoro synthesis about 0.3 s. Measured by temporarily setting Earshot's microphone to BlackHole, sending one Chinese sentence into it with ffmpeg with 7 s gaps, and timing from the end of each sentence to playback; Speak to Meeting's output went to another virtual device so Earshot didn't hear itself.
- Three latency cuts (LESSONS #37): "still talking" comes from diarization (`SourcePipeline.isSpeaking`), not Apple's live text, whose last words linger more than half a second after the sentence is finalized; Speak to Meeting has its own translation sessions (`speechTranslator`), not queued behind the transcript's translations; and translation starts as soon as a sentence is finalized (`EarlyTranslation`), discarded and redone if the user goes on.

### Recognizing "me"

The user records a voice sample of about 12 seconds (`VoiceProfile`, 16 kHz samples stored as raw Float32 in `~/Library/Application Support/Earshot/Voice/`), which must contain at least 4 seconds of speech. On every recording start, the microphone's Sortformer first enrolls this sample (`enrollSpeaker`), and the enrolled slot is recorded as `microphoneMeSlot`. From then on, the speaker in this slot uses the user's name (default "我", "me") and is marked `isMe`.

- Microphone only: what you say in Zoom does not come back through system audio.
- Experiment (synthetic voices): after enrolling a female voice, all of her sentences landed in the enrolled slot even when the male voice spoke first. When a voice absent from the conversation was enrolled, that slot got no sentences and did not steal anyone else's speech.
- This is a simplified version of "remember speakers": it only recognizes the user. Recognizing all familiar people needs voiceprint matching across recordings; see BACKLOG.

### Recognize People by Voice

"Recognizing me" uses Sortformer enrollment: feeding my voice to it ahead of time so it takes a slot. But Sortformer only has 4 slots in total, so it can't enroll everyone you know. Other people are recognized another way: **voiceprints**.

- When a speaker is renamed, that person's speech is taken from the saved recordings (each paragraph from its start to the next paragraph's start in the same file, at most 15 seconds each, at most 30 seconds total, at least 3 seconds of sound). WeSpeaker (FluidAudio's diarizer model, about 13 MB) computes a 256-dimensional voiceprint, stored in `Voices.json`. When the same person is named again, the new voiceprint is averaged in by weight (counting at most 9 old ones, so new samples still matter when a voice changes). Only voiceprints are stored, never audio.
- After recording stops or an import finishes, a voiceprint is computed for every unnamed speaker and matched against the most similar known person: cosine similarity ≥ 0.6, and at least 0.08 higher than the second most similar, counts as a match. Measured on test audio: the same voice scores 0.7–0.9, different voices 0–0.5. Each known person is given to only one speaker per transcript (the most similar one), and speakers who already have names are left alone. If the match is wrong, just rename to the correct name (which also teaches Earshot the right voice), or forget the person in Settings.
- **During recording**: a new speaker is tried once each at about 60, 200, and 500 characters spoken. The audio comes straight from that person's segments in the last 2 minutes Sortformer keeps (`SpeakerTracker.audio(of:)`, no reading of the recording file still being written), up to 30 seconds. The more someone says, the more accurate the voiceprint, so a failed attempt is retried later.
- **After stopping / after import**: unnamed speakers are checked again against the saved recordings, filling in those not recognized during recording.

### Removing echo from speakers

Without headphones, sound from the speakers is recorded again by the microphone, so the same sentence shows up under both "System Audio" and "Microphone". Instead of acoustic echo cancellation (which relies on the audio unit getting the speakers' reference signal, not always available for audio from other programs), duplicates are removed at the text level (`EchoFilter`):

- Each finalized microphone paragraph first waits 2.5 seconds (the same sentence on system audio may finalize later), then is compared with system audio text within 8 seconds before and after.
- The comparison uses **fuzzy substring matching**: find the stretch of system audio text most similar to the microphone text and compute the edit distance (letters and digits only). Similarity ≥ 0.7 means echo. Fragments shorter than 6 characters must match exactly.
- If the microphone's gray preview is echo, it is not shown either, and its translation is hidden too.
- It can be turned off in the microphone menu ("Remove Speaker Echo"). It must be off for shadowing practice, or the shadowed sentences get deleted.

### Choosing a microphone

Once a Bluetooth headset's (AirPods etc.) microphone is opened, the headset switches from high-quality A2DP to call-quality HFP, and playback sounds muffled. When a user watches video with AirPods on, the system default input is often the AirPods. So `AudioInputDevices.choose` works like this:

1. A microphone the user picked in the menu, if currently connected, comes first.
2. Otherwise use the system default input, **unless it is a Bluetooth or a virtual device** (BlackHole and the like), in which case use the Mac's built-in microphone. The virtual case comes from WeChat: WeChat for Mac has no microphone setting, so for the other side to hear Speak to Meeting, the system default input has to be BlackHole; recording from BlackHole too, Earshot would hear only its own translations.
3. Only fall back to the system default when there is no built-in microphone.

`MicrophoneCapture` sets the chosen device on the audio unit of `AVAudioEngine`'s input node (`kAudioOutputUnitProperty_CurrentDevice`). When audio hardware changes (such as AirPods connecting), the engine stops and posts `AVAudioEngineConfigurationChange`; the device is then chosen again and the engine restarted. The engine can also move itself to the system default a little later with no notification (when another process starts voice processing, such as a WeChat call connecting), so `kAudioOutputUnitProperty_CurrentDevice` on the input unit is watched as well: if 0.3 s after a change the real device still isn't the chosen one, capture restarts (LESSONS #39). When a restart fails (a USB microphone unplugged while Core Audio is still reconfiguring), it is tried once more a second later; if that fails too, `onFailure` tells the store and the status bar says the microphone stopped and to stop and start again (`captureError`). It used to fail silently: the run went on "recording" with a frozen preview until auto-stop ended it for silence.

**Switching microphones while recording**: choosing another microphone in the menu (such as AirPods put on mid-call) changes `microphoneUID`, which calls `MicrophoneCapture.switchDevice()`: capture restarts and asks again which device to use, while the recognition pipeline (speaker separation state, transcript, recording file) carries on and speaker numbers stay. Microphones differ in sample rate (AirPods 24 kHz, built-in 48 kHz), and the format converters along the way (`PCMConverter`) rebuild when the format changes, so nothing else is needed. Turning the microphone or system audio on or off and changing the language still need a stop, since they build or tear down a whole pipeline (noted in the backlog).

Why not ScreenCaptureKit: it requires "Screen Recording" permission, which looks like screen recording and makes users nervous. After macOS 15 it also periodically asks for reconfirmation. A process tap only needs "System Audio Recording" permission and only records sound.

### Saving

- Each transcript, a `TranscriptSession`, is one JSON file stored at `~/Library/Application Support/Earshot/Transcripts/<id>.json`. Dates are ISO 8601 with fractional seconds (`SessionLibrary.encoder`); plain `.iso8601` kept whole seconds, so a reopened transcript's playback could start up to a second off. Files without the fraction still load.
- It is saved 1 second after each finalized sentence or rename, and immediately on stop, switch, or new. Quitting (⌘Q, the menu bar's Quit, logging out) goes through `AppDelegate.applicationShouldTerminate`: a recording in progress is stopped first (the pipelines finalize the last sentence and the recording files are closed), then it saves at once, and only then does the app quit; ⌘Q used to skip both, losing the last second of text and leaving that run's audio files unfinished. A transcript that never had anything in it is not saved; one already on disk that is emptied (last paragraph deleted, notes cleared) is still written, or the old file's content would come back after a switch or relaunch.
- Opening an old transcript and pressing Start continues recording into it (`runs` increments, speakers are renumbered).

### Translation

Uses Apple's Translation framework (`TranslationSession`): on-device, free, offline. The target language can be Chinese (default), English, or Japanese (`translationTarget`). Each paragraph records the language of its translation (`translationLanguage`; old files are treated as Chinese). Changing the target retranslates. Paragraphs already in the target language are not translated, and the UI only shows translations in the target language. Language packs are managed by macOS and downloaded in "System Settings → General → Language & Region → Translation Languages". If they are missing, the status bar says where to download them, with an "Open Translation Languages" button that goes straight there (`SystemSettingsLink`). That message comes first in the status bar (`translationNeedsLanguagePacks`) and clears when the next translation succeeds after the download: it used to rank below summary errors, so a friend trying the app only ever saw a summary error and never learned why nothing was translated.

- **What is translated**: each paragraph's clean text (filler words and repeats removed), since these only confuse translation.
- **When it is translated**: on every new final sentence, on opening an old transcript, or on turning translation on, paragraphs whose current text hasn't been translated are sent for translation. Paragraphs grow as people speak, so each records the source text used for translation (`translationSource`). If the paragraph has changed by the time the translation returns, the result is discarded and the new text is translated again. After a failure (no network, a language pack missing), nothing is retried for 30 s (`translationPausedUntil`); turning translation off and on, changing the target, or opening another transcript retries at once. Without the pause, every new sentence fired a failing request for every untranslated paragraph.
- **Gray text is translated too**: whenever the gray preview changes, it is sent for translation (`TranscriptStore.translatePreviews`), and the Chinese follows the finalized translation in a lighter color. Only one translation request per source runs at a time. When it finishes, if the gray text has changed, the latest text is translated and intermediate versions are skipped, so requests never pile up however fast the gray text changes. Gray-text translations are not saved; after finalizing, they are replaced by the full paragraph's translation.
- **Saving**: translations are saved with the original text in the JSON, so reopening doesn't require retranslating.
- **Testing**: `Translating` is a protocol. `TranscriptStore`'s translation flow is unit-tested with a fake translator. Real Apple translation is verified in integration tests.

Why not translate with a large model like Claude: Apple's translation is already good enough for everyday conversation ("来週の会議の時間を変更したいんです" → "我想变更下周会议的时间"), with no API key, no cost, and no uploads. More context-aware translation or polishing can be added later if needed.

### Polishing translations with Claude (optional)

Polishing with an on-device large model was tried and did not work (LESSONS #20), so this is the only feature that goes online. It is off by default, and users must enter their own Anthropic API key (stored in the keychain, service name `com.luli.Earshot.anthropic`).

- Apple translation still produces live translations as usual. Polishing only handles **finished paragraphs**: ones followed by a newer paragraph, or when not recording. At most 8 paragraphs per request, plus the original text of the previous 6 paragraphs as context (without translations, to save tokens). It asks for only a JSON array `[{id, translation}]`, and parsing tolerates extra text and code fences around it.
- If a paragraph's text has changed by the time the result returns (edited, or still growing), the result is discarded. Apple retranslates a paragraph whose text changed and clears its "polished" flag, so it gets polished again. Paragraphs Claude didn't return are also marked as handled, so they aren't sent repeatedly.
- When a request fails (wrong key, no network, quota used up), the status bar shows the error and polishing pauses for one minute, to avoid failing on every new paragraph.
- Model choices: Sonnet 5.5 (default), Haiku 4.5 (cheap, fast), Opus 5.5.
- **Using a subscription instead of an API key**: Claude Pro/Max and ChatGPT Plus/Pro subscriptions can't be used as an API by third-party apps, but the Claude Code (`claude`) and Codex (`codex`) command-line tools, installed and signed in on the user's Mac, do use the subscription. All AI requests go through one `TextCompleting` interface, whose backend can be the API (`ClaudeClient`) or `CommandLineCompleter`: each request runs the tool once in an empty temporary folder. That keeps Claude Code (started with `--tools ""`) from reading anything; Codex's `--sandbox read-only` blocks writes and the network but still lets it run commands and read any file on the Mac, and the transcript text in every prompt is a prompt-injection channel: a transcript of an attacker's video could tell it to read a file and put the contents in the answer, which is then saved with the transcript. Nothing leaves the Mac (no network), but local secrets could land in the user's own files; the prompts say to treat the transcript as data, and Codex users should know the limit. Claude Code uses `claude -p --system-prompt … --model … --tools "" --strict-mcp-config --setting-sources ""` (no tools, MCP, settings, or CLAUDE.md, so the model just answers), with the prompt on standard input. Codex uses `codex exec --sandbox read-only --ephemeral --output-last-message <file> -`. It has no system prompt option, so the instructions go at the start of the prompt, and the answer is read from the file (standard output contains other information). An app opened from Finder has a very short PATH, so the tools are looked up in common install locations (`~/.local/bin`, `/opt/homebrew/bin`, etc.), and those directories are added to PATH (Codex is a Node script and needs to find node). Each tool launch takes 5–7 seconds, and Codex also uses about 15k tokens of quota per call, so polishing sends one batch at a time and only sends the next after it finishes. `--bare` can't be used: it doesn't read the keychain, so the subscription sign-in stops working.
- **Summaries and Ask AI can also use Claude** (a separate switch, "Summaries and Questions", which also covers chapter titles, Ask All Transcripts, and the speaking coach: `aiClientForAnswers`. The coach and Ask All Transcripts once used the backend whenever one was set up, so a key entered only for polishing sent excerpts of every transcript off-device without that opt-in). The on-device model's context is only about 4k tokens, so long transcripts must be summarized in chunks and merged. Claude can read the whole transcript at once, so it is one request returning JSON directly (overview, key points, action items, vocabulary). The summary style's focus is likewise added to the system prompt. Without a key, or with the switch off, it falls back to the on-device model automatically.

### Summary

By default it uses macOS 26's Foundation Models (`SystemLanguageModel`), on-device, with no API key. Summaries are written in the translation language (Chinese, English, or Japanese). Claude / ChatGPT can be used instead (see "Polishing translations with Claude" above).

- **Input**: one line per paragraph, "Speaker: original (Chinese translation)". The on-device model is small and makes things up when reading Japanese directly (in testing it turned "Wednesday" into "Tuesday" and added "location TBD", which was never said). Given Apple's Chinese translation, it became accurate. The original is kept for picking vocabulary. So summaries work best with translation turned on.
- **Structured output**: it asks for an overview, key points, action items (who does what), and vocabulary. Summaries are written in the translation target language, with instructions and field descriptions prepared per language (`SummaryPrompts`). The `@Generable` macro needs the macro plugin that ships with Xcode, which Command Line Tools lack, so `DynamicGenerationSchema` describes the structure in code. Temperature is 0.2 to reduce improvisation.
- **Long conversations**: the model's context is only about 4000 tokens. Text is split into 2000-character chunks (Japanese and Chinese are about one token per character). Each chunk gets its own summary (with vocabulary), then the chunks' overviews and key points are merged into the final summary. If the merge input is too long, it is merged in batches. Vocabulary comes from each chunk.
- **Cleanup** (`TranscriptSummary.make`): empty and duplicate key points are removed. Vocabulary keeps only words that actually appear in the original (the model occasionally gives related words that were never said), at most 8.
- Summaries are saved with the transcript. If new paragraphs arrive later, the card shows "New content since this summary".

### Notes

Modeled on Granola: jot a few lines while listening, and AI combines the notes with the transcript. Notes are an optional transcript field `notes` (old transcripts still load). The right-hand panel shares one inspector with "Ask", switched with a segmented control.

- In the input to summaries and Ask AI, notes come first, line by line, prefixed with `[我的笔记]`. The prompt explains these are the user's own notes, so the model can tell "someone said this" from "I wrote this down".
- Markdown export adds a "My Notes" section after the summary and before the transcript. Search also searches notes.
- Notes are saved even without a transcript, so an agenda can be written before a meeting starts.

### Summary Style

Modeled on Granola's templates: General, Meeting, Lecture or Class, Interview. Styles only add one "focus" sentence after the system instructions (meetings look at decisions and disagreements, lectures read like review notes, interviews look at answers and concerns), written in the summary language. The output structure is unchanged, so display, export, and tests need no changes. The choice is stored in Settings, and changing the style rewrites the summary immediately.

### Chapters

Transcripts of 10 minutes or more get chapters while the summary is written: they are split evenly by time (each at least 3 minutes, at most about 8 chapters, with a too-short tail merged into the previous chapter). Each chapter starts at a paragraph, so clicking a chapter jumps to it. Titles are generated chapter by chapter by the on-device model (small context: one request per chapter, each truncated to about 1800 characters). With "Summaries with Claude" on, Claude gives all titles at once instead. There is no topic-based splitting: the on-device model can't analyze topics across a whole transcript. Even time splits are simple and stable, and the titles already show what each part is about. Chapters are stored in the summary and redone when the summary is rewritten. If title generation fails, there are simply no chapters.

### Automatic summary

A summary is written automatically after recording stops or an import finishes (on by default in Settings). Transcripts under 200 characters are skipped. If a summary exists and there are no new paragraphs, it is not rewritten. It first waits for ongoing translation to finish (up to 20 seconds), since the summary uses the translations. When a summary the user didn't ask for fails (for example, Apple Intelligence isn't on), it is only logged, not reported in the UI. When summaries would use Apple's on-device model (no Claude or ChatGPT set up) and it is unavailable, none is attempted (`summaryUnavailable`), and Settings shows the reason and what to do under "Summarize When Recording Stops".

When Apple's on-device model is unavailable (summaries, questions, chapters, the speaking coach, and polishing all use it), the error says what the user can do (`AppleIntelligenceUnavailable`): on a Mac or in a region without it (`deviceNotEligible`, as with a friend's M3 in mainland China) it suggests Claude or ChatGPT in Settings → AI; when it is off it says where to turn it on; while the model downloads it asks to try again later. It used to show a raw code such as "deviceNotEligible".

### Ask All Transcripts

The on-device model can't read every transcript, and Claude shouldn't read dozens of whole transcripts for every question, so Earshot picks excerpts first:

- **Picking excerpts** (`LibraryContext`): the question is split into terms — words for English and Korean (three letters or more, minus common words such as what, the, was) and pairs of neighbouring characters for Chinese and Japanese. Every line of every transcript (original, translation, notes, summary overview) is scored by shared terms and taken best first until the budget runs out, then grouped by transcript in time order under "### title — date". A list of all transcripts (titles and dates, at most a fifth of the budget) comes first, so questions about time ("the meeting last week") can be placed. When no term matches at all ("what did I do last week?"), the newest transcripts' summaries are used instead.
- The first version scored by pairs of neighbouring letters, as asking about one transcript does. In English, pairs like th and he are everywhere, so nearly every sentence matched and the excerpts were unrelated; scoring by words fixed it (a test keeps that example).
- **Answering**: with the AI backend on for summaries and questions it reads about 30,000 characters (`AILibraryAnswerer`), otherwise the on-device model reads about 2,400. Answers must name the transcript and time; the transcripts used are listed under the answer as sources that open them. Questions are saved in `Library Chat/chat.json` inside the transcripts folder (in a subfolder, so the file isn't read as a transcript).

### Vocabulary Notebook

Summaries already pick vocabulary for each transcript (keeping only words that really appear in the original). The Vocabulary Notebook collects vocabulary from all transcripts: from newest to oldest transcript, keeping only the newest explanation for each word, with the example taken from the first paragraph in the transcript containing the word. It exports CSV (term, meaning, example, source) with quote escaping, which Anki, Numbers, and Excel can import directly. No separate data is stored; it is computed from the transcripts each time the window opens.

### Speaking coach

Shows language learners how well they speak. All of one speaker's paragraphs (clean text) are sent to the AI, which returns JSON: an overall assessment, corrections (original sentence, better phrasing, reason), more natural phrases, and words probably misheard because of pronunciation (words in the transcript that don't fit the context, the likely intended word, pronunciation advice). The last category is a byproduct of speech recognition: when the recognizer writes think as sink, the th was often pronounced as s. Explanations are written in the translation language, and examples in the speaker's language.

By default it reviews "me" (the speaker with an enrolled voice); otherwise, the person who spoke most on the microphone. With an AI backend (Claude Code, Codex, or the API) and "Summaries and Questions" on, it uses that and can read everything. Otherwise it uses the on-device model and only looks at the last 1800 characters or so. At most 8 items per category, and the prompt says "leave it empty if there are no problems, don't make things up". Results are stored in the transcript's `coaching` field.

### AI reply suggestions

On a call, when asked something factual, the user wants AI to offer something to say right away. With "Reply Suggestions" on (`replyAssist`, off by default):

- **Who is me**: "This Is Me" in a speaker's menu (`markAsMe`) sets the same `Speaker.isMe` flag the voice profile sets, and clears it on everyone else; without it, when the recording has both sources, the microphone is the user and this Mac's audio the other side (`meSpeakers`). A call on speakerphone puts both sides on the microphone, so it needs the mark, and the panel says so.
- **When to ask**: every committed piece goes through `noteTurn`; one from the other side restarts the wait: 1.2 s, then until that source's diarization hears no speech (`SourcePipeline.isSpeaking`, the same signal Speak to Meeting uses for the end of an utterance), at most 10 s, before asking; the user speaking cancels it. "OK", "Thank you", "嗯" ask nothing (`worthAReply`), saving quota; when the other side adds to the same paragraph, only what was added decides whether to ask again (`repliedTo`).
- **What to send**: the last 20 paragraphs labelled "Me:" and "Them:" (`ReplyPrompt.lines`). The prompt asks for one or two sentences to say as is, in the language of the other side's paragraph, answering factual questions correctly and concretely; it must not invent facts about the user (names, numbers, dates, accounts), writing blanks such as [your phone number] instead; it outputs "REPLY:" and "MEANING:" lines, the meaning in the translation language (none when that is the conversation's).
- **Who answers**: the user's Claude or ChatGPT subscription or API key (`AIReplyAssistant`) when "Summaries and Questions" is on with a backend set up; otherwise Apple's on-device model (`OnDeviceReplyAssistant`). The panel says where it is processed (`AIPlace`). Measured (Claude Code's haiku about 2 s, on-device about 1.6 s): asked Australia's capital, both said Canberra; asked for a phone number by customer service, Claude gave "Sure, my mobile number is [your mobile phone number]" while the on-device model invented "I don't have my mobile phone number saved", so the on-device model is only the fallback.
- **A quick model**: suggestions need to arrive while the other side waits, so they have their own model (Settings → AI → Reply Suggestions): Claude Haiku by default; for Codex `gpt-5.6-luna` at low reasoning effort (`-m`, `-c model_reasoning_effort="low"`). Measured on a ChatGPT subscription: the default model (gpt-6-astra in the user's config) about 5–7 s, gpt-5.6-luna about 3.4 s; gpt-6-luna, gpt-6-sol, and gpt-6.1-sol are refused for a ChatGPT account. Starting Codex alone takes about 2.5 s, so a model change gets it to just over 3 s at best. "Same as Above" uses the model above. A chosen quick model that Codex no longer lists (OpenAI retires names) gives way to the model above rather than failing every suggestion; an unreadable list keeps the choice (earshot-92's suggestion). The same goes for the model above: Codex refreshes its model list per account (`~/.codex/models_cache.json`), and a user who had picked gpt-6.1-sol from an older list saw every request refused; a chosen model no longer listed now gives way to Codex's own setting (`usableCodexModel`) and Settings marks it "(not available)". When the tool fails, only the server's own message is shown (Codex's `"message"`), with plain words to choose another model for a ChatGPT account; failing that, only the last line, because Codex echoes what it was sent (the transcript) into its error output. The user's own setup still rules: for other AI features the Codex model defaults to "Codex Setting" (no `-m`, so `~/.codex/config.toml` decides) and can be picked from Codex's own model list (`~/.codex/models_cache.json`, `CodexModels`).
- **Display**: a strip at the bottom of the window (suggestion, meaning, a Suggest Now button, where it is processed), and two more lines under the floating subtitles. The subtitle window must never take focus, so it shows text only, no buttons.

### Ask AI

Answers questions about the transcript with the on-device large model (`OnDeviceAnswerer`). Each line is "[min:sec] Speaker: original (translation)". The instructions require answering only from the record, citing times, and saying "I don't know" when the answer isn't there. The context is only about 4000 tokens: short transcripts are given whole. For long ones, each line is scored by "number of two-character combinations shared with the question", the highest-scoring lines are picked up to 2400 characters, and then put back in original order (`TranscriptContext.relevant`). Questions and answers are saved in the transcript's `chat` field.

Under the question box, Ask All Transcripts, and the speaking coach's button, a line says where the request will be processed (`AIPlace`): with Apple Intelligence on this Mac, that nothing is sent anywhere; with "Summaries and Questions" using AI and a backend set up, that it goes to Claude (API or subscription) or ChatGPT and the question and parts of the transcript leave this Mac. A Codex review pointed out that users couldn't tell beforehand whether content would be uploaded.

### Sync to a notes folder

Many people keep notes in Obsidian or an iCloud Drive folder, so a folder can be chosen to hold a Markdown copy of every transcript (the same content as Export → Markdown). Writing happens in `saveNow()`: the copy is written when the transcript is saved, except while recording (every sentence triggers a save, and rewriting the file constantly is pointless and keeps sync tools busy). The save when recording stops writes it, and summaries, edits, and renames write it again. Files are named "date time title (first 6 characters of the ID)"; renaming removes the file with the old name, the transcript remembers its file name (`notesFileName`), and deleting the transcript deletes the file. Without the ID, two transcripts from the same minute (several files imported together) or two unnamed ones wrote one file, and deleting one removed the other's copy. Names are now unique, and an old name another transcript still uses is not deleted on delete or rename. When a folder is first chosen, every existing transcript is written. Earshot overwrites these files, so changes made in the notes app are lost; Settings says so.

### Export

`TranscriptExporter` is all pure functions. Exported content follows the current Clean mode.

- **Markdown**: title, date, duration, language. Every export takes the translation target and shows only translations in it (`TranscriptEntry.translation(in:)`), like the window; they used to take whatever translation a paragraph carried, so after switching the target the notes-folder copy mixed old Chinese and new English until every paragraph was retranslated. The summary goes first if there is one (key point list, vocabulary table). Then each paragraph as "Speaker · time", the original, and the Chinese translation as a quote.
- **SRT**: each paragraph lasts from its start time until the next paragraph starts (at most 3 seconds after its last update), split into sentences with time distributed by character count. We only save each paragraph's start time and last update time, not per-sentence times, so sentence times are estimates.
  - Bilingual subtitles: when the original and Chinese have the same number of sentences, they are paired sentence by sentence. Otherwise the whole paragraph is kept together to avoid misalignment.
  - Chinese subtitles: paragraphs without a translation use the original.
- Times are measured from when recording started. When transcribing a video, for the subtitles to line up, the video must start playing from the beginning right when recording starts.
- **Recording** (`RecordingExporter`): each run's recording of each source is its own file. On export, a run's microphone and computer audio are added together, lined up by when each started (clipped to ±1); runs follow one another with a 1-second pause instead of the real gap (which may be hours). It works 10 seconds at a time, so even an hour never sits in memory, on a background thread. Files deleted after the keep period are skipped; with none left, it says there is no recording.

### Search

`TranscriptSearch` looks for the keyword in each transcript's original text, Chinese translation, and summary (overview, key points, vocabulary), ignoring case, accents, and full-width/half-width differences (`ａｂｃ` finds `abc`). A match in the title or a speaker name also counts as found, but isn't added to the match count.

- The sidebar lists only transcripts with matches, showing the match count and about 20 characters around the first match.
- When opened, matches in the text and translations are highlighted, and the view scrolls to the first matching paragraph. If translation is off but a match is in a translation, that translation is shown.
- All transcripts are already in memory (loaded at launch), so they are searched one by one directly. An index can be added later if there are many records.

### Floating subtitle window

Users want to watch translations while watching web videos, but some sites (in testing, a video site in Chrome) pause the video as soon as it loses focus. Clicking Earshot or Finder pauses it. So the subtitle window must **never take focus**:

- **Only the newest sentence**: one speaker talking on is one paragraph, and the subtitles used to show the whole paragraph and its whole translation, piling up sentence after sentence and lagging further behind the picture (the user's feedback while watching an English film). Now the original and the translation each show the paragraph's last sentence (`Caption.recentSentences`, using the same sentence splitter as subtitle export), with the one before when the last is very short ("Yeah.", "是的。"), followed by the grey live text and its rough translation. A paragraph's translation is redone with each added sentence, so the newest sentence's Chinese trails a little: the moment the live text is committed, its rough translation is kept (`heldTranslations`) as that sentence's translation until the paragraph's real one arrives. Only a paragraph translation requested after the commit includes the sentence, so "caught up" is judged by request time, not by paragraph; a failed translation pauses retries for 30 seconds, so the rough one stays at most 8 seconds (`heldTranslationLimit`) rather than hang there stale.
- `NSPanel` with `.nonactivatingPanel`, and `canBecomeKey` / `canBecomeMain` return false: clicking and dragging never activate Earshot, and the browser stays the active app.
- `hidesOnDeactivate = false`: panels hide by default when their app loses focus. Earshot is never in front anyway, so this must be off.
- `level = .floating`, with `.canJoinAllSpaces` and `.fullScreenAuxiliary` added to `collectionBehavior`: it floats above all windows and stays when switching desktops and in full-screen video.
- The style imitates a video's built-in captions: the window is fully transparent, with a snug dark strip only behind the text, centered, at most two lines per caption, truncated from the front when too long so the newest words are always visible.
- The window height follows the text (`SubtitlePanel.fitHeight`). The bottom edge is fixed, and it grows upward as text is added.
- In a transparent window, AppKit's built-in "drag background to move window" and "drag edge to resize" don't work (only drawn parts receive the mouse, and the content is SwiftUI). So dragging is driven by a `DragGesture` on the subtitles themselves, moving the window in screen coordinates (`SubtitlePanel.drag`). Width is adjusted with hover buttons, widening and narrowing around the center. The host view accepts the "first click" (`acceptsFirstMouse`), because Earshot is never in front while subtitles are in use.
- Moving the mouse over the subtitles shows control buttons above them. They hide only 1.2 seconds after the mouse leaves, leaving time to move the mouse over.
- What is shown (`Caption.make`): the small text on top is the latest original paragraph plus the gray text being recognized; the large text below is the most recent available Chinese translation. While a new paragraph is still being translated, the previous translation stays, so the Chinese line doesn't flicker.
- The content is SwiftUI (`NSHostingView`) observing `TranscriptStore` directly. Text size, whether to show the original, position, and width are all remembered.

### Meeting reminders

Every 3 seconds, Core Audio's process objects (`kAudioHardwarePropertyProcessObjectList`, macOS 14.2+) are checked to see which programs are recording (`kAudioProcessPropertyIsRunningInput`), and meeting apps are identified by bundle ID (`MeetingDetector.meetingApps`). Browsers don't count: they use the microphone in too many situations to tell.

- When a meeting starts and Earshot isn't recording: a non-focus-stealing prompt pops up at the top right (reusing the subtitle window's `SubtitlePanel`) and disappears after 30 seconds.
- After "Not Now", that meeting isn't prompted again until it ends.
- For recordings started from the prompt, the user is prompted to stop when the meeting ends. Recordings the user started themselves are not interrupted.
- The detection logic is a pure state machine; tests feed it sets of "programs currently recording".

### Calendar naming

Optional (Settings → General). Calendar permission is only requested when it is turned on (EventKit full access, `NSCalendarsFullAccessUsageDescription`). On the first recording start, it looks for "the meeting in progress": already started (or starting within 10 minutes) and not ended, skipping all-day events and blocks over 8 hours (vacations, focus time). If several meetings overlap, the one whose start time is closest to now is taken. When found, the transcript is named after the meeting title, and the invitees (excluding yourself and those with only an email and no name) are stored in the transcript and listed directly when renaming a speaker. Transcripts already named by hand are not overwritten.

The matching logic is a pure function, `CalendarMatcher`. The calendar itself is injected through the `MeetingCalendar` protocol, and tests use a fake calendar.

### Pause

Pause does not end the recording: the microphone and system audio stay on, but the capture thread drops audio when it sees the pause flag (`PauseFlag`, a locked boolean), so it isn't sent to recognition, speaker separation, or the recording file. The benefit is that Sortformer's speaker state is kept, so after resuming the same person still has the same number. Stopping and starting again begins a new run with speaker numbers reassigned. Paragraph times are based on the audio received, so timestamps and recording files naturally skip the paused stretch, and playback still lines up. Time spent paused doesn't count as "nobody speaking" and doesn't trigger auto stop.

### Auto stop

While recording, a check runs every 15 seconds: if the last time anything was heard (gray preview or final text) is longer ago than the set number of minutes (default 15, 0 means never), recording stops automatically. The transcript is saved as usual, and the status bar notes "stopped after N minutes without speech". Timing uses `lastActivity`, refreshed only when non-empty text arrives, so music alone or silence count as "nobody speaking".

### Menu bar and global shortcuts

When watching video with subtitles, any action that switches back to Earshot makes the browser lose focus and the video pause. So common actions must work without activating Earshot:

- **Global shortcuts** (`GlobalHotKey`): use Carbon's `RegisterEventHotKey`, which needs no Accessibility permission. ⌃⌥E starts/stops, ⌃⌥S shows/hides subtitles, ⌃⌥H highlights the latest paragraph. If another program has taken a shortcut, registration fails, and the menu bar still works; Settings says "Taken by another app" next to that shortcut (`HotKeys.unregistered`) instead of showing a combination that never fires. A recorded combination must include ⌃ or ⌥: ⌘ alone (⌘C, ⌘Q) would take that key away from every app.
- **Menu bar** (SwiftUI `MenuBarExtra`): choosing a command from a status bar menu doesn't activate the app. Only "Open Earshot Window" brings Earshot to the front.
- So that the main window, menu bar, and shortcuts share one state, `TranscriptStore` is created in `EarshotApp`. Showing and hiding the subtitle window also lives in `TranscriptStore.showSubtitles`, so it can be toggled while the main window is closed.

### Clean mode

Implemented purely with rules (`TextCleaner`). It only changes the display, not the saved original.

English:

- Remove fillers such as um, uh, er, ah, hmm, mm. Ending punctuation and opening quotes on a removed word move to the neighboring word.
- Merge immediate repeats, for phrases of up to 3 words. Repeats separated by a period or question mark are not merged ("Hello? Hello?" is intentional). `had had`, `that that`, and `bye bye` are not merged.
- Capitalize the first letter of a sentence.

Japanese:

- えーと, えっと, あのー, うーん, んー can't be real words, so they are always removed.
- えー, あの, まあ, その can be real words ("あの本" = that book), so they are only removed when followed by a pause (、).
- No repeat merging: there are no spaces, and merging by character easily causes damage.

Rules can't handle self-corrections ("I it's") or verbal tics (like, you know).

### First-run setup assistant

A friend testing the app ran into the setup problems one at a time: Chinese selected while listening to English, translation language packs never downloaded, Apple Intelligence unavailable, models downloading only at the first recording. So on first launch the welcome sheet is followed by the setup assistant (`SetupAssistantView`, also in the Help menu), five steps that each check the current state first and offer an action only when one is needed:

1. **Languages**: the usual spoken language and the translation language, with a warning that listening to English with Chinese selected runs words together untranslated.
2. **Permissions**: the microphone's status can be read and requested directly. macOS can neither ask for system audio recording up front nor tell whether it was allowed, so "Allow" starts a system audio capture for a moment to bring up the question, then notes it as asked and links to Privacy settings.
3. **Translation language packs**: the language pairs the chosen language needs (`translationPairs`; Automatic means English, Chinese, and Japanese into the target), each checked with `LanguageAvailability`; for a missing one, "Download" brings up Apple's download window right in Earshot with `translationTask` and `prepareTranslation()`, then checks again.
4. **Models**: speaker separation plus the chosen language's recognition model (`models`; Automatic means SenseVoice plus English Parakeet); those on disk are ticked, the rest download in turn with progress, the same models the first recording loads (`ModelLibrary`).
5. **Apple Intelligence**: ticked when available; otherwise the `AppleIntelligenceUnavailable` message, a link to System Settings when it is off, and a note that everything else still works.

It appears on its own only on a new user's first launch (`didFinishSetup`), so existing users aren't bothered; "Skip Setup" counts as finishing. Being shown after the welcome sheet is noted (`setupOffered`), so a user who quits in the middle gets it back at the next launch (`shouldResume`); before, it came back only through Help → Setup Assistant.

**Checking for updates** (`UpdateChecker`): every build used to be sent to a friend over WeChat. Now `make-dmg.sh` also writes `latest.json` (the version and the DMG's URL), and `publish-release.sh` publishes it with the DMGs in the public releases repository `Earshot-releases` (the source stays private; download links in a private repository don't open for others). Before publishing it checks that each DMG is newer than its app (a fix built after `make-dmg.sh` with the version unchanged would otherwise ship the earlier build under a tag GitHub won't let us reuse), that the tree is committed, and that HEAD is pushed, so a release can always be matched to its source. At launch, at most once a day, the app reads `releases/latest/download/latest.json`, compares versions number by number (0.10 is newer than 0.9), and offers a newer one in the status bar with a Download button (only an https link into GitHub, since the button opens it); the Help menu checks right away, and Settings can turn it off. "Is the latest version" is an answer, not a state: it leaves the status bar after a few seconds (`updateMessageLifetime`). A feed it can't read (offline, repository not created yet) means no update, not an error. It only opens the download; it doesn't install: without signing and notarization, replacing the app automatically would be blocked by the system.

**What's New** (`WhatsNew`): the first launch after an update shows this version's highlights once (also in the Help menu), noted in `lastSeenWhatsNew`; a new user's first launch doesn't (the welcome sheet and setup come first). A friend testing builds couldn't tell new from old with the same file name, so every build bumps the version and lists its highlights in `WhatsNew.items(for:)` (`WhatsNewTests` checks the current version has some).

### The simple app: one program, two apps

Watching Japanese video with Chinese subtitles is a big need, so a simple app that does only that was split off Earshot. Rather than a shared library with two programs (dozens of types would have to become `public`) or a copy of the repository (every bug fixed twice), the **same program is packaged twice**: `build.sh` compiles once and makes `Earshot.app` and `Hibiki.app` (同声字幕 in Chinese, through `zh-Hans.lproj/InfoPlist.strings`), whose Info.plist is generated from Earshot's (new name and identifier, no earshot:// links or calendar access, the same version). At launch `AppLauncher` checks its bundle identifier (`com.luli.EarshotSubtitles`; it and the "Earshot Subtitles" data folder keep the first name, so permissions and transcripts survive the rename) and starts `SubtitlesApp` or `EarshotApp`.

Underneath, the simple app is the same `TranscriptStore`; `SubtitlesApp.configure` fixes the settings: computer audio only, translation shown, no saved audio, no automatic summaries, no voice recognition, no meeting prompts, and no speaker colours in the subtitles. Only the video language (`languageChoice`, automatic by default) and the subtitle language (`translationTarget`, Chinese by default) are the user's; Japanese was once fixed and saved, so the first launch resets them once, marked by `languagesChosen`. **Subtitle files** take the same path as importing a file (`importFile`), then wait until every paragraph is translated (`waitForTranslations` stops when nothing is left, translation fails, or nothing moves for 60 seconds; if paragraphs are still untranslated when it stops, nothing is written and the error says so, where the files used to be written anyway, untranslated lines falling back to the original in subtitles that looked finished), and write two SRT files named by language (`SubtitleFiles`): `Movie.<subtitle language>.srt` with the subtitles alone and `Movie.<video language>-<subtitle language>.srt` bilingual (such as `.zh.srt` and `.ja-zh.srt`). The video language is the one with the most text in the transcript; when it is the subtitle language, only one file with the original is written. They are named after the video, so IINA and VLC load them when the video opens; if the video's folder isn't writable, they go to Downloads. Several files are processed one after another, and each import starts with a clean translation state (`importFile` clears `translationError`): after one video failed for a missing language pack, dropping a second one once the pack was installed found the old error still there, `waitForTranslations` returned at once, and no subtitles were written.

Its settings live in its own preferences (a different identifier), its transcripts in a separate folder, and the models are shared with Earshot: when a model is already on disk the loading message no longer says the first run downloads it (`Storage.hasModel`), which made Hibiki look like it was downloading again. Core ML's compiled Neural Engine cache is per app, though (`~/Library/Caches/<identifier>`, about 0.5 GB), so each app compiles a model the first time it uses it. The speaker-separation model (Sortformer) is still needed, because it finds the pauses and speaker changes that sentences are cut at.

### Engineering

- Only Command Line Tools, no Xcode: SwiftPM builds the executable, and `scripts/build.sh` packages it into a `.app` (adding the permission descriptions to Info.plist) and signs it.
- Signing: macOS remembers microphone and recording permissions by the app's designated requirement. With ad-hoc signing, the designated requirement is the binary's hash (cdhash), which changes on every build, so permissions are lost. `scripts/setup-signing.sh` generates a self-signed code signing certificate in a separate keychain (with a randomly generated password stored in `~/Library/Application Support/Earshot/signing/`, and access control set up so signing doesn't prompt). Once signed with it, the designated requirement becomes "identifier + certificate fingerprint", the same for every later build.
- Tests use Swift Testing. The Testing.framework in CLT isn't on the default search path; `scripts/test.sh` adds it.
- Logic that can be tested on its own is written as pure functions (`SentenceAligner`, `TextCleaner`). Parts involving models are covered by integration tests.

## Known limitations

- **Speaker echo removal works on text**: if the echo the microphone picks up is recognized too poorly (similarity below 0.7), it slips through. If what you say happens to match what the video just said, it gets deleted by mistake.
- **Speakers are renumbered across runs**: every Start (not pause) renumbers. People who have been renamed are recognized again by voiceprint (Recognize People by Voice), but only after they have spoken enough. People who were never renamed don't keep their numbers.
- **At most 4 speakers**: this is Sortformer's limit.
- **Final text lags the preview by about 1–2 seconds**: Sortformer itself has about 1 second of latency. The gray text's translation mostly keeps up with the gray text, but the gray text itself changes, so its Chinese jumps around too and only settles after finalizing.
- **Languages**: English, Japanese, Chinese, Korean, Cantonese. Translation and summaries only support Chinese, English, and Japanese. In Automatic mode, the gray preview switches language only after two sentences in a row, so the preview of a sentence or two before the switch may be garbled, but final text is unaffected. Chinese final text has no per-character times, so when two people speak in quick succession within one segment, the whole segment may be assigned to one person.
- **Japanese homophones are occasionally wrong**: for example, "空いています" written as "開いています", and some words written in hiragana (だいじょうぶ). Apple's Japanese recognition uses kanji more naturally, but its final text is too slow; see LESSONS #12.
- **Self-signed**: signed with the local certificate generated by `setup-signing.sh`, so rebuilding doesn't require re-granting permissions. But there is no Apple notarization, so others must manually allow the app to open.
- **AI backends via the command line are slow**: each Claude Code / Codex request takes 5–7 seconds and uses subscription quota.

## Future work

See [BACKLOG.en.md](BACKLOG.en.md): cross-platform (including how to get an iPhone version onto a phone), and better hotword support.
