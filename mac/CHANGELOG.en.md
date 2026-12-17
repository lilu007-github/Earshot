# Changelog

[中文](CHANGELOG.md) | **English**

## Unreleased

- **Properties on notes-folder Markdown**: each file now starts with properties Obsidian can sort and filter by (title, date, minutes, languages, speakers, source link, tag earshot). Export → Markdown is unchanged.
- **More accurate Korean**: with Korean set, the final text now comes from Apple's own recognition instead of SenseVoice. Measured on 24 sentences per language, SenseVoice repeated syllables in noise, 11.8% errors; now 3.9%–6.8%, clean speech from 3.4% to 1.4%, phone quality from 4.5% to 2.3%. English is still recorded as English. Automatic is unchanged.
- **Fixed: Japanese kana with Korean or Chinese set**: when the recognizer took a sentence for another language, it used to write it in that language ("フロンタウンスはそのだ" with Korean set); it is now read again in the chosen language. English is still recorded as English.
- **Docs: network use**: the README gains "Network use", listing when Earshot goes online, where to and what it sends (model downloads, the update check, installing BlackHole, optional Claude; audio never). A test checks that every address in the code is in the list, so adding one without listing it fails. The idea comes from Cicada (backlog "Competitor: Cicada", item 2).
- **Internal: accuracy measured**: `./scripts/test.sh --benchmark` gives the test conversations (clean and with noise) to Apple's recognizer alone and to Earshot and compares error rates. 24 meeting sentences per language, run clean, with noise and at phone quality. Findings: for clear speech Apple alone is already accurate and on average no worse than Earshot; Earshot is better at English and Mandarin and gives punctuated sentences, clearly worse at Korean (11.8% against 3.1% in noise), and with Japanese set drops a short opening sentence (design doc, "Accuracy measured").
- **Subtitles hidden from screen sharing**: when you share your screen in a meeting, record it or take a screenshot, the floating subtitles and the meeting prompt are left out by default and the floating recording bar always, so the other side doesn't see you reading translations. To include the subtitles (recording a demo with them, say), turn on "Show Subtitles When Sharing the Screen" in Settings → Subtitles or Hibiki. The idea comes from Cicada (backlog "Competitor: Cicada", item 1).
- **Start no longer waits for the models**: Earshot and Hibiki load the next recording's models in the background after launch, and the new language's when it changes, so they are ready when Start is pressed. The compiling after a system update moves to just after launch instead of the start of a meeting (a recording started right after launch still waits for it). Only models already downloaded are loaded.
- **Says why loading is slow**: after a macOS update the models compile again for a few minutes, and the status line used to sit at "Loading language detection…" looking stuck; after 10 seconds it now says "Preparing the speech models for this Mac. After a macOS update this takes a few minutes, once". Hibiki too.
- **Fix: switching to a microphone with another sample rate while recording crashed the app**: from the built-in microphone to a USB one or AirPods, say. Capture installed its tap in the old microphone's format and the system ended the app; it now uses the new microphone's own format.
- **Less waiting after Start**: Apple's speech model, the recognizer and the speaker model used to load one after another; now they load at the same time, so Start waits for the slowest instead of the sum.
- **Fix: no system audio at all when the output device also records**: with BlackHole, a USB interface or a headset with a microphone as the default output, each IO cycle of the aggregate device lists the device's own input streams first and the tap's after them; Earshot wrapped the whole list in the tap's format, which fails, and dropped every cycle without a word, so system audio stayed silent. Now only the tap's own buffers, the last ones, are taken. The integration test plays a 440 Hz tone with BlackHole as the output device and hears 440 Hz back.
- **Fix: the other side of a Zoom call recorded fast and chopped up**: a call app may move the output device to another sample rate (32 kHz this time); system audio then arrives at the new rate, but the Core Audio tap still reports the 48 kHz it was created at, so Earshot treated the audio as 48 kHz: the other side spoke one and a half times too fast at a higher pitch, padded with silence to keep the clock, and both the transcript and the exported recording were garbage while the microphone side was fine. The rate now comes from the aggregate device, which follows the output device, and a rate change rebuilds the capture just as a device change does. A recording already damaged can be stretched back (LESSONS #58).
- **Hibiki says why nothing is translated**: when a translation failed (most often a missing macOS translation language pack), Hibiki's window showed nothing, just the original without a translation; now it shows the reason the way Earshot's status bar does, with an “Open Translation Languages” button for missing packs, and the message stays after Stop.
- **A Japanese interface**: 日本語 joins the interface languages (chosen under "Interface Language" in the menu bar, taking effect after a relaunch, or following the system language). The 636 strings are a machine first pass not yet checked by a native speaker; awkward wording is worth reporting. The idea comes from AudioScript's eight interface languages (BACKLOG, "Ideas worth borrowing from AudioScript" item 6).
- **Internal: a model catalog**: every model's purpose, size, source and license lives in `ModelCatalog`; the sizes in the setup assistant and progress messages come from it, and tests check that the third-party notices and both READMEs cover each model, so a new model without its notice fails the tests. The idea comes from AudioScript's model catalog file (BACKLOG, "Ideas worth borrowing from AudioScript" item 7).
- **A hint when the wrong language is chosen**: with Chinese, Korean or Cantonese chosen and the recognizer hearing another language three sentences in a row (Chinese chosen for an English video, say), the status bar says "Sounds like English, but the language is set to 中文. Stop and choose English or Automatic." English and Japanese use Parakeet, which detects no language, so they get no hint; Automatic decides sentence by sentence anyway. The idea comes from AudioScript's language-mismatch event (BACKLOG, "Ideas worth borrowing from AudioScript" item 4).
- **Lock Subtitles**: new in the menu bar, Settings → Subtitles and Hibiki; locked subtitles let clicks pass through to the video under them, so a player's controls stay reachable; dragging and resizing are off while locked. The setting is remembered. The idea comes from AudioScript's locked mode (BACKLOG, "Ideas worth borrowing from AudioScript" item 3).
- **Says why no computer audio arrives**: when another app has been playing sound for 20 seconds and Earshot heard none of it (usually the "System Audio Recording" permission, which macOS gives no way to query), the status bar names the app ("if you can hear it, check the permission") with a button to the privacy settings, in Hibiki too; meeting and call apps don't count, since they play silence while nobody speaks; after "Allow" in the setup assistant, "Check Again" while something plays ticks the box when sound arrives and points at the permission when it doesn't. Before, the level meter just stayed still and no subtitles came, with nothing saying why.
- **Internal: Swift 6 language mode**: the compiler now checks for data races between threads. A place that would have crashed after the switch (the microphone callback of "record my voice") is fixed on the way; nothing else changes for users.
- **How long a video with subtitles takes**: measured at about a sixth of the video's length (10 minutes for an hour), now said in the Export menu and in Hibiki, which used to say only "a few minutes".

## 0.16 (2026-10-21)

- **Version 0.16**: What's New shows "Videos with subtitles in the picture" and "Safer with Codex".
- **Safer with Codex**: a transcript can carry instructions (say, of a video someone prepared). Codex couldn't write files, but it could read any file on this Mac, run commands, search the web and use the computer-use plugin installed in your Codex; a real test had it read a file outside its folder and make a search. Now Earshot turns all of that off when it calls Codex, so it only answers; the same test can't read, run or search anything. Your own Codex settings are unchanged.
- **Video with subtitles**: AirPlay from QuickTime or Safari sends no subtitle files, so a TV showed none. Now a transcribed video can be saved from the Export menu as "Video with Subtitles" (original, translation or bilingual): a copy as .mp4 with the subtitles drawn into the picture, which shows them however you cast it and in any player. In Hibiki, tick "Also Make a Copy with the Subtitles in the Picture" to make it along with the subtitle files. It re-encodes the whole video, which takes minutes for a long one, with progress in the status line and Cancel; the drawn subtitles can't be turned off.

## 0.15 (2026-10-20)

- **Version 0.15**: What's New lists turning sources on or off while recording.
- **Turn the microphone and system audio on or off while recording**: this used to need a stop, and a friend asked why nothing could be clicked. Clicking the Microphone or System Audio button in the toolbar (or the switch in its menu) now starts or stops that source at once, without stopping the recording; turning one off finishes the sentence being said first. The last source on can't be turned off. Capturing one app only still needs a stop.

## 0.14 (2026-10-20)

- **Version 0.14**: What's New lists fewer of your own words sent back.
- **Echo removal times the sentence that matches**: when the other side sent back the first sentence of a paragraph you went on with, the time difference was taken from your last sentence, came out negative, and the copy stayed in the transcript; it is now taken from the sentence that matches. A system-audio copy split in two is timed from its first half, so the speakers echoing into the microphone is no longer taken for the other side sending your words back.

## 0.13 (2026-10-19)

- **Version 0.13**: What's New lists the floating recording bar and one Earshot window.
- **The speaking coach is hidden for now**: the right panel no longer has a Coach tab. It asks the on-device model to answer in a fixed format and parses that, and small models often get the format wrong, leaving only "unreadable answer". Feedback already saved in transcripts stays in the files. To try it, run `defaults write com.luli.Earshot previewFeatures -bool YES` as above.
- **"Polish What I Say in English" is hidden for now**: it rewrites what you are about to say into a meeting with the on-device model and hasn't been tried on real calls, where a wrong rewrite is worse than an unpolished sentence. The toggle is gone from the Speak to Meeting menu, and it no longer takes effect if it was turned on earlier. To try it, run `defaults write com.luli.Earshot previewFeatures -bool YES` in Terminal and reopen Earshot.
- **Fix: Claude Code saying it got no input on a busy Mac**: handing it the text could be held up by other work until Claude Code gave up; it now happens on its own thread.
- **Queued sentences aren't said after stopping, and one stuck translation no longer holds up the rest**: turning off Speak to Meeting or Read the Other Side to Me, or stopping, used to cancel only the newest sentence, so ones queued before could still be said; now they all go. A sentence whose translation isn't ready after 30 seconds (stuck on a language pack download, say) used to hold up everything after it; it is now skipped.
- **Fix: "Open Earshot" opened another window**: clicking "Open Earshot" on the floating recording bar while recording (or "Open Earshot Window" in the menu bar) opened a second, identical main window when one was already open. There is now one main window, which these bring forward; ⌘N no longer opens another. Hibiki likewise.
- **Floating recording bar** (as in Otter): while recording, a small bar at the top right shows a red dot and the time, with buttons to pause/resume, stop and open Earshot. On a call you needn't switch back to the Earshot window, and clicking the bar doesn't take focus from the call window; it shows over full-screen apps too and can be dragged elsewhere, keeping its place. Paused, it says so and the time stands still; the menu bar and status bar times now leave out paused time too. It can be turned off in Settings → General.
- **Settings say where models actually download from**: after one download source failed and Earshot switched to the other, Settings → Models & Storage still showed the original choice; it now says in orange "Downloading from hf-mirror.com until Earshot restarts". The caption also says Automatic goes by this Mac's region setting, not where it is.
- **Claude Code / Codex timeouts say so**: when an AI tool didn't answer within 4 minutes, the message used to be "codex failed:" plus the tool's last line of output, which didn't say it had timed out; it now reads "codex didn't answer within 240 seconds." A tool that ignores the request to quit is killed 5 seconds later along with the programs it started, so nothing waits forever.

## 0.12 (2026-10-19)

- **Version 0.12**: What's New lists toolbar buttons that say what they do and subtitles with only the translation.
- **Toolbar buttons always show their names**: names under the icons used to show only on the first launch; from the second, only icons were left, and a tester couldn't tell what the Subtitles and Translate buttons do. Names now show every launch; choosing Icon Only or Text Only with a right-click on the toolbar is remembered.
- **The floating subtitles say how to show only the translation**: a tester couldn't find how to hide the English. When the floating subtitles first appear, a hint above them reads "Point here to hide the original, change the size, or close"; it goes once the pointer has rested on them.

## 0.11 (2026-10-16)

- **Version 0.11**: What's New lists being heard on calls, subtitles that clear by themselves, no missing transcripts and links that need permission.
- **Web pages can no longer turn on the microphone through earshot:// links**: any page could open `earshot://start` to start recording quietly, `stop` to cut off a meeting being transcribed, or `note` to write into the notes. These (start, stop, toggle, pause, note) now need "Allow Links to Control Recording" in Settings → General, off by default; turn it on to control recording from Shortcuts, Raycast or a Stream Deck. A blocked link shows in the status bar. highlight and subtitles work as before.
- **Speak to Meeting: speaks on time without headphones too**: deciding whether you've finished used to count anyone the microphone heard, so the other side's voice from the speakers, or Earshot reading aloud, kept your words waiting. Now only whoever said the sentence counts; once they stop, it is spoken.
- **Reading the other side aloud no longer reads your own words back**: when their microphone sends your words back, that copy shows up on system audio, and with "Read the Other Side to Me" on you used to hear your own sentence translated back to you before echo removal dropped it. Such a sentence is now not read, nor is a paragraph removed before its turn.
- **Transcripts that can't be read no longer vanish quietly**: a transcript file that failed to read (a summary written in an older format, say) used to drop out of the list, looking lost. Now only the part that can't be read (the summary, a paragraph) is skipped and the transcript opens, with the original file copied to `Transcripts/Originals/` before it is first saved over; a file that can't be read at all is left as it is, and the status bar says "N transcripts couldn't be opened" with "Show Files" to find them. Files also record their format version, so an older Earshot won't open and overwrite a transcript written by a newer one.
- **Speak to Meeting: when you speak the other side's language, they hear your own voice**: with Polish off nothing used to be sent, so they heard silence (on an English call to a clinic, the receptionist kept saying they couldn't hear). Now as soon as Earshot recognizes you're speaking their language, your voice goes straight through; the sentence that showed it is said once in the speaking voice. Back in Chinese, translation resumes. The menu shows "Sending your own voice".
- **Subtitles clear when nobody is talking**: the last sentence used to stay on screen until someone said the next one. Now, with nobody speaking, it stays long enough to read (3 s plus a little per character, at most 10 s) and then clears; it stays while someone is still talking or its translation is on the way.
- **On a call, your words sent back by the other side keep only your own copy**: when their microphone hears you (in the same room, or their speaker loud), each of your sentences appears again on system audio. Earshot now compares which came first: the later copy on system audio is dropped as echo, and your own words stay, translated and said to them as usual. Echo removal used to delete only the microphone's copy, which with correct times would have deleted your own words.
- **Fix: after system audio dropped out for a while, every later time was early**: system audio can stop for a few seconds (as a call connects, say), and every later sentence used to be dated early (12 s in one test), so the other side's words came before yours and playback from a timestamp was off. Missing time is now filled with silence, so both sources' times and recordings match the clock.
- **Speak to Meeting no longer takes its own voice for new speech**: with the other side's phone or computer in the same room playing aloud, the microphone heard the English Earshot said to them, wrote it in the transcript as a new speaker, and mixed it into your next sentence, which was said to them again ("所以工作了" was said as "So I worked. Hello, my second."). Now microphone text nearly the same as a translation or the introduction said in the last 15 s is neither transcribed nor translated, and its gray preview isn't shown.

## 0.10 (2026-10-12)

- **Version 0.10**: What's New lists the folded summary and calmer floating subtitles.
- **Summary folded by default** (as in Otter): the summary card starts with its title and first two lines and opens with a click, remembering the choice.
- **"This Is Me" on a speaker**: right-click a speaker's name and choose "This Is Me" to mark them as you (and no one else); the speaking coach reviews that speaker by default.
- **The newest subtitle sentence keeps its Chinese**: in the second or two between a sentence being recognized and its proper translation, the subtitles show that sentence's rough translation, replaced as soon as the proper one arrives, instead of falling back to the previous sentence's Chinese.
- **Floating subtitles show only the newest sentence**: when one person talked on, the subtitles piled up the whole paragraph and its translation, falling ever further behind the picture; now they show the newest sentence (with the one before if it is very short) and what is being recognized.
- **Backlog: a floating recording bar**: like Otter's, always on top, showing the recording state and time, with pause, resume, and stop, never taking focus.
- **Fix: a Codex model the ChatGPT account can't use failed every request**: a chosen model missing from Codex's list (Codex keeps it to what the account can use) now gives way to Codex's own setting and is marked "(not available)" in Settings; the error reads as a sentence ("this model isn't available with your ChatGPT account; choose another") instead of cut-off JSON, and never carries transcript text.
- **A choice of Codex model**: for AI features on a ChatGPT subscription, the Codex model still defaults to your own Codex settings, and Settings → AI can pick one from Codex's model list.
- **Automatic chooses only among your languages, no more stray Japanese**: a friend's "哈喽哈喽" at the start of a recording came out as Japanese "ハのーハの". Automatic now chooses by default between the system language and English (Chinese and English on a Chinese system), and a sentence guessed as another language is read again in yours (measured: "哈喽哈喽" became "hello哈喽", and "嗯嗯" no longer becomes "うんうん"). "Automatic Detects" in the language menu, Settings, and the setup assistant picks the languages; Hibiki still detects all of them.

## 0.9 (2026-10-08)

- **Version 0.9**: What's New lists BlackHole in one step and a simpler voice menu.
- **Safer BlackHole install**: as administrator, the installer is first copied where only the system can write and checked again, and only that copy is installed, so nothing can swap the package midway; it doesn't install while recording (the audio service restarts) and says to stop first.
- **One-click BlackHole: click, password, ready**: no more stepping through the Installer wizard; Earshot downloads, installs, and restarts the audio service, so you only enter your password once in macOS's prompt and no restart is needed; the setup assistant can install it too.
- **The voice menu offers three choices**: natural woman's voice, natural man's voice, and the system voice (the best one installed), instead of listing every system voice on the Mac; the natural voices say when they haven't been downloaded yet. A friend heard one voice whatever they picked (Kokoro hadn't finished downloading, so everything fell back to the same compact voice) while the menu promised forty.

## 0.8 (2026-10-08)

- **Version 0.8**: What's New lists installing BlackHole without a VPN.
- **Installing BlackHole without a VPN**: BlackHole's site is abroad and may be unreachable from mainland China; Earshot's releases now carry an unmodified copy of the installer (with the GPL license and the source location), which the one-click install tries first before the developer's site, with the same checksum either way.

## 0.7 (2026-10-08)

- **Version 0.7**: What's New lists this version's highlights (nothing lost, more accurate transcripts, clear about where things go, steadier subtitles and notes, Speak to Meeting).
- **Backlog: timing unit tests also fail under load**: added to item 10 of "Left over from the second code review".
- **Where a question is processed, said before asking**: under the question box, Ask All Transcripts, and the speaking coach, a line says whether Apple Intelligence answers on this Mac or the request goes to Claude or ChatGPT (content leaves this Mac).
- **Fix: subtitles were written when translation stalled**: when Hibiki's translation made no progress for 60 seconds, the files were written anyway with untranslated lines in the original; now none are written and the error says how many lines are untranslated, so you can try again.
- **Fix: failed deletes looked like they worked**: a transcript that couldn't be deleted used to vanish from the list and return at the next launch, and old recordings that couldn't be removed were forgotten while their audio stayed on disk. Now they stay, and the status bar says why.
- **Fix: transcripts overwrote each other in the notes folder**: two transcripts from the same minute (files imported together) wrote one Markdown file, and deleting one removed the other's copy. File names now include the start of the transcript's ID, so each has its own.
- **Backlog: what the second code review left open**: the product decisions (earshot:// consent, Codex's sandbox), the structural refactors, and the small items are written up in docs/BACKLOG.en.md.

- **Fix: undoing a speaker rename left the new name in the voice library**: undo now puts the voice library back too, and redo restores it.

- **Failures on the audio path are no longer silent**: a speaker-separation error, a recording file that can't be written, or a failed format conversion used to be swallowed, with the run shown as recording while nothing arrived; each is now logged once (visible in Export Diagnostics), as is a commit point that fell behind the two minutes of kept audio.

- **Fix: after Automatic switched the preview language, already-finalized words came back in the grey preview**: the new preview's time offset is read at the moment it is swapped in, not a few hundred milliseconds earlier; stopping the old preview is locked against the capture thread, and a failed start no longer leaves a task waiting for results that never come.

- **Global shortcuts: ⌘-only combinations are refused, and one another app owns is flagged**: recording ⌘C used to take ⌘C away from every app; a shortcut that failed to register showed no sign, and Settings now says "Taken by another app".

- **Fix: the on-device speaking coach could skip a stretch of "the last 1800 characters"**: a line that didn't fit was skipped while older ones were kept; it now stops at the first line that doesn't fit.

- **Doc corrections**: the design doc's Goals now name the five languages and the optional-AI exception; the Codex section says its read-only sandbox can still read local files and that transcript text in prompts is an injection channel; "translations run concurrently" is replaced by what actually happens.

- **Fix: with automatic language detection, a short first sentence of an imported file was taken for English**: imports now start from the language the window shows instead of always English.

- **Fix: after a translation failure, every new sentence retried every untranslated paragraph**: with a language pack missing, each sentence of a long meeting fired hundreds of failing requests. Retries now pause for 30 s; changing a translation setting or opening another transcript retries at once.

- **Interface text is no longer glued together**: the menu bar's "Recording · language · time", the "(n of m)" after import progress, and the ellipsis in the export menu are whole translation keys now; the Chinese interface used to assemble them in English word order.

- **Update check tidy-ups**: "is the latest version" leaves the status bar after a few seconds instead of staying all session; only https download links into GitHub are offered; the Check for Updates menu item is no longer disabled by What's New having no items.

- **Fix: the first characters of a note sent by an earshot://note link went into the system log**: the log now records the command name only.

- **Fix: quitting in the middle of the first-run setup made it never come back on its own**: it now returns at the next launch; existing users who never saw it are left alone.

- **Fix: after switching the translation language, exports and the notes-folder copy mixed old and new translations**: exports now show only translations in the current target, like the window.

- **Fix: after reopening a transcript, playback could start up to a second off**: saved times were whole seconds only; they now keep fractions of a second, and older files still load.

- **Fix: spaces inside English within Japanese ("iPhone 16 Pro") were dropped**: the Japanese recognition path trimmed the space before every token, running the English together; the spaces between English words are now kept, as on the Chinese path.

- **Fix: Install BlackHole from the menu bar showed no progress or failure, and a second click downloaded twice**: the progress now lives in the store, so reopening the menu shows it, and a failure appears in the status bar with Try Again.

- **Fix: a microphone or system-audio restart that failed mid-recording went silent**: after a USB microphone was unplugged, say, the run kept "recording" with a frozen preview until auto-stop. It now retries once and, failing that, the status bar says to stop and start again.

- **Fix: with several read-aloud sentences queued, the last ones' echo was sent back to the other side as your words**: the 15 s echo window counted from when a sentence was queued, so one that waited long had expired by the time it played. It now counts from when it finished playing.

- **The publish script can no longer ship a stale installer**: `publish-release.sh` now refuses a DMG older than the current build, uncommitted changes, and an unpushed HEAD.

- **Fix: switching the voice mid-call, or reading the other side aloud while speaking to the meeting, could load the natural voice twice or synthesize two sentences at once**: each language's Kokoro model is now loaded once and synthesizes one sentence at a time.

- **Fix: the speaker-separation model was loaded once per source on every Start**: with both the microphone and system audio on it was loaded and compiled twice, slowing the start, and the setup assistant's Download could collide with a load in progress. It is now loaded once like the other models (`LoadOnce`).

- **Fix: with an AI key entered only for polishing, the speaking coach and Ask All Transcripts still sent transcripts to the AI**: like summaries and questions, they now use the AI only while "Summaries and Questions" is on, and the on-device model otherwise. The Settings text says what the switch covers.

- **Fix: after merging two speakers, a new voice mid-recording shared a number and colour with someone**: new live speakers were numbered by counting speakers, so a number freed by a merge was handed out again. Every new speaker now takes the highest number in use plus one.
- **Fix (Hibiki): after one video's translation failed, every later video failed at once with the same message**: the error belonged to the previous transcript and wasn't cleared on import. Each import now starts clean.

- **Fix: after a crash, BlackHole stayed the system microphone for good when the microphone to restore was away (AirPods in their case)**: the note is now kept until that microphone is back, and cleared only when the user has picked another one.

- **Fix: with automatic language detection, a short sentence on the microphone took the language of what the computer had just played**: both pipelines shared one detector, so "short sentences keep the previous language" crossed sources. The microphone and the system audio now each have their own detector, still sharing the models.

- **Fix: Chinese, Korean, and Cantonese paragraphs were stamped half a sentence late**: SenseVoice gives no word times, and the paragraph time was the window's middle, so a 12 s sentence started 6 s late in SRT subtitles and playback. It now starts where the window starts; English and Japanese paragraphs start at their first word's beginning too (it was the first word's middle).

- **Fix: words said over someone else's "mm-hm" were lost**: until that interjection ended, the cut rules cut again at its start after every cut, giving windows a few milliseconds long that were all skipped as silence. A turn already going on at the cut no longer counts as a change of speaker.

- **Fix: a sentence still being translated was spoken after Speak to Meeting was turned off**: turning it off or stopping now drops what hasn't been said yet, and a stopped output no longer restarts its engine.

- **Fix: ⌘Q while recording neither saved nor stopped**: quitting now stops the recording first (finalizing the last sentence and closing the recording files) and then saves; when not recording, a save still waiting its second happens at once. The last second of text used to be lost, and that run's audio files could be unplayable.

- **Fix: a deleted last paragraph or cleared notes came back after switching transcripts or relaunching**: empty transcripts were never saved, so one that had been saved and was then emptied kept its old file. A transcript already on disk is now saved when emptied too.

## 0.6 (2026-10-08)

- **Check for updates**: once a day Earshot looks for a new version and offers it at the bottom of the window; the Help menu checks right away, and Settings can turn it off. Packaging writes the update feed, and `publish-release.sh` publishes the installers to a public releases repository (works once that repository exists).
- **One-click BlackHole install**: choose Install BlackHole in the Speak to Meeting menu, and Earshot downloads the installer from the developer, checks it, and opens it; no more Terminal commands.
- **Tests: the system default microphone is no longer left on BlackHole**: the simulated-call test sets the default input to BlackHole for a while; it now waits for the simulated call to exit before switching back, and when the default was already BlackHole at the start, it goes back to the built-in microphone.
- **Switch microphones while recording**: put on or take off headphones mid-call and choose the other microphone in the menu without stopping; the transcript and speaker numbers carry on.
- **Notes: hotword boosting isn't worth it on a real meeting**: measured, the defaults change many ordinary words and tighter settings change almost nothing, so it isn't shipped (LESSONS #42).
- **Model downloads: a mainland China mirror and automatic fallback**: in mainland China models download from hf-mirror.com (Hugging Face is slow or blocked there); if one source fails the other is tried, and when both fail the error says it is a network problem and what to do. Settings → Models & Storage can choose the source.
- **Add custom words from the transcript**: right-click a paragraph, choose "Always Correct a Word…", pick the misheard word from its English words and type the right one; the open transcript is corrected at once, and later ones too.

- **What's New**: the first launch after an update shows this version's highlights (also in the Help menu), so new and old builds are easy to tell apart; the version is now 0.6.
- **"Read Translations Aloud" in the Translate menu**: the switch that reads what others say, translated, was only in the Speak to Meeting menu, where a friend couldn't find it; it is now in the Translate button's menu, the menu bar, and the setup assistant too.
- **First-run setup assistant**: on a new user's first launch, after the welcome sheet, five steps that each check first and act only when needed: the usual and translation languages, microphone and system audio permission, Apple's translation language packs downloaded right in Earshot, models downloaded ahead, and whether Apple Intelligence is available. It is in the Help menu any time.
- **Backlog: too hard to set up**: notes on a friend's verdict, a comparison with Transync AI (why it is easy to start), and the first-run setup assistant plus later work (a bundled virtual audio device, notarization, low latency).
- **Automatic language: short sentences no longer jump languages**: short "uh" and "yeah" in an English meeting were often taken for Japanese or Cantonese (34 in a 32-minute meeting); they now keep the previous sentence's language, leaving 4, and whole sentences in another language still switch.
- **No automatic summary without Apple Intelligence**: with no Apple Intelligence and no Claude or ChatGPT set up, no summary is attempted after recording stops; Settings explains why and what to do under "Summarize When Recording Stops".
- **Apple Intelligence unavailable, explained**: when summaries, questions, and similar can't use Apple's on-device model, they no longer show a code like "deviceNotEligible" but the reason and what to do: on a Mac or in a region without it (such as mainland China), use Claude or ChatGPT; if it is off, turn it on in System Settings; if it is downloading, try again later.
- **Clearer notice when translation language packs are missing**: without Apple's translation language packs, the bottom of the window shows this first, with an "Open Translation Languages" button that goes straight to System Settings; it clears once they are downloaded. A summary error used to hide it.
- **Fix: English ran together and wasn't translated with the language set to Chinese**: English heard with Chinese selected (an English video, say) used to be treated as Chinese, with no spaces between words and no translation. Sentences recognized as English are now handled as English, and English words inside Chinese keep their spaces.
- **Backlog: changing language and microphones while recording**: notes on a friend's feedback, the hard parts (words lost while a model loads, speaker numbers, recording segments), and the suggestion to start with changing the microphone.
- **Speak to Meeting: on or off while recording**: when a call needs translation halfway through, turn on "Speak My Words Translated" from the toolbar or menu bar without stopping; changing the output device, voice, or language mid-recording takes effect at once.
- **Greyed-out controls explain why while recording**: language, microphone, system audio, and import can't change during a recording; their tooltips say to stop first, and the menu bar menu and the top of Settings say so too.
- **Fix: Earshot crashed when a command-line tool exited without reading its input**: with Claude Code or Codex, a tool that exited early (not signed in, an error) made the system end Earshot as it wrote the prompt (more likely with long transcripts); now it just reports the failure.
- **Speak to Meeting: recording disclosure, optional audio for calls**: the introduction adds "this call is being transcribed (and recorded)", since Washington, California, and other places require every party to know; the new "Save Audio of Calls" switch keeps only the text of calls when off; Settings reminds you to follow local law.
- **Third-party notices**: the Help menu (in both Earshot and Hibiki) and each DMG include third-party notices crediting the libraries and models used (FluidAudio, Parakeet, Sortformer, SenseVoice, WeSpeaker, pyannote, Kokoro), with their licenses.
- **Backlog: what commercialization requires**: a checklist of open-source notices, call-recording consent (all-party states such as Washington), Transcribe from Link, using subscriptions, trademarks, employment contracts, a privacy policy, a company and payments, and the Apple account.
- **Stripped symbols when packaging**: the shipped binary no longer carries function and type names (about 50,000), so it is harder to reverse-engineer, and it shrinks from 23 MB to 15 MB; `build/Earshot.dSYM` keeps them for reading crash reports.
- **Ready for notarization**: with `EARSHOT_DEVELOPER_ID` and `EARSHOT_NOTARY_PROFILE` set, packaging signs with a Developer ID (hardened runtime, microphone and calendar entitlements), sends each DMG to Apple to notarize, and staples it; with a developer account, installing becomes the usual drag and open.
- **DMG installers**: `./scripts/make-dmg.sh --build` makes `build/Earshot-<version>.dmg` and `build/Hibiki-<version>.dmg`, one per app, each with the app, a link to Applications, and install notes in Chinese and English, ready to send to someone (they allow it once in System Settings the first time).
- **Speak to Meeting: read the other side to me**: optional (off by default). What the other side says is translated and read in your headphones or speakers, for calls when you aren't looking at the screen; without headphones, the microphone picking it up doesn't send it back to them.
- **Backlog: call translation competitors and whether it can make money**: notes on the real customer-service call, call translation apps, Live Translation in Apple's Phone app (the other side hears translated speech too; reviews report latency from near real time to 5–10 s), where Earshot stands, the money judgment, and steps for a cheap validation.
- **Speak to Meeting: introduction**: "Say Introduction" in the menu says, in the other side's language, "I'm a real person using a live translator, so you'll hear me a few seconds after I speak." On a call, the other side no longer takes the delay and silence for a robot or a dropped line.
- **Backlog: optional cloud recognition**: notes on how the Otter desktop app is built, and the plan to compare accuracy with Otter and cloud services first and add optional cloud recognition only if the gap is clear; and what the cloud means for Mac / Windows.
- **Docs: Kokoro's size**: the natural voice for Speak to Meeting takes about 700 MB with its voice packs, not 120 MB.
- **Fix: Hibiki looked like it was downloading the models again**: when a model is already on disk (shared with Earshot), the loading message just says "Loading…" instead of "the first run downloads about 460 MB".
- **Click the speaker to hear what was said to the meeting**: under a paragraph, the speaker in front of what the other side heard now plays it on this Mac (it used to be just a mark that did nothing).
- **Export the recording**: "Recording (Audio)" in the Export menu saves a transcript's recordings as one .m4a: you (microphone) and the other side (computer audio, such as a phone call taken on the Mac) mixed together, with several Start/Stop runs one after another.
- **Repository layout: the Mac version moved into `mac/`**: to make room for the Windows version, the Mac code, tests, scripts and docs moved into `mac/` (history kept); build and test commands run in `mac/`, and the repository root holds only the overview.
- **Speak to Meeting: Polish What I Say in English**: when you already speak the language the other side hears, turn this on in the menu and Apple Intelligence on this Mac rewrites it in correct, natural language before it is said, keeping questions as questions and the meaning unchanged; about as fast as translating.
- **README: WeChat tested**: Speak to Meeting works in WeChat calls.
- **Fix: your own voice went unrecorded once a WeChat call connected**: when another app started a call, the system quietly moved Earshot's microphone to the default device (BlackHole with "Make It the System Microphone" on), so Earshot recorded silence and the other side heard no translation. A microphone moved away is now put back at once.
- **README: apps that work with Speak to Meeting**: how to use each call and meeting app, and which have been tested.
- **Speak to Meeting: Make It the System Microphone**: for apps without a microphone setting, such as WeChat. While speaking into a meeting the system microphone becomes BlackHole, taken back if AirPods connect meanwhile, and the original microphone returns afterwards (also on the next launch after a crash).
- **Fix: stopping right after starting hung**: stopping a few seconds in, with nobody speaking, no longer leaves Earshot on "Finishing…"; the recording is saved as usual.
- **Speak to Meeting works with WeChat**: on Automatic, the microphone is never a virtual device such as BlackHole, so BlackHole can be the system default input for WeChat while Earshot still hears you through the built-in microphone.
- **Faster Speak to Meeting**: about 0.6 s less from the end of a sentence to the other side hearing it (playback starts after about 2.5–2.8 s): diarization tells when you've finished, its own translation sessions no longer queue, and translation starts during the wait.
- **Fix: silence after a sentence recognized as "그."**: windows without sound are no longer sent to recognition, so no made-up word appears or gets spoken to the meeting.
- **Fix: the other side stopped hearing translations once the meeting app connected**: when the audio hardware reconfigures (FaceTime starting to use BlackHole, AirPods switching to call mode), Speak to Meeting recovers instead of getting stuck.
- **A male voice for Speak to Meeting**: under Voice, choose "Natural Voice, Female" or "Natural Voice, Male" (English, Mandarin, Japanese).
- **Speak to Meeting reworked**: it waits until you finish a sentence and translates and speaks it whole instead of chopping it at every pause; it uses the on-device Kokoro natural voice (English, Mandarin, Japanese) instead of a robotic one; sentences are synthesized whole before playing, which removes clicks and stutters. Fixed a crash a dozen seconds into recording that lost everything recorded. The two recording pipelines no longer load the same model twice, and Parakeet transcribes one sentence at a time.
- **A clearer toolbar**: buttons show their names; Start/Stop moved to the left as a prominent button; buttons that don't fit go into "»" instead of being cut off; right-click the toolbar to customize it.
- **Hibiki (the simple subtitles app)**: a second app packaged from the same code that only does subtitles for foreign-language video: the video language is detected (English, Japanese, Mandarin, Korean, Cantonese) or chosen, and subtitles are in Chinese by default or English or Japanese; click Start Subtitles and subtitles float over video playing in any app; it also makes language-named and bilingual subtitle files (such as .zh.srt and .ja-zh.srt) for video files, which players load automatically.
- **Sync to a notes folder**: choose a folder in Settings → Models & Storage (Obsidian, iCloud Drive…) and every transcript is kept there as an up-to-date Markdown file.
- **Ask All Transcripts** (⌥⌘A): ask about every transcript at once; answers name the transcript and time, and sources open with a click.
- **Code cleanup**: `TranscriptStore` (over 1,500 lines) is split by area into 8 extension files; behaviour is unchanged.
- **English docs**: the README, changelog, design doc, lessons, and backlog now have English versions (`.en.md`) with a language switch at the top; a test checks that both languages have the same sections.

## 0.5 (2026-10-01)

- **Transcribe from a link**: paste a YouTube or other video link (⇧⌘O or drag it into the window). The audio is downloaded, then transcribed and translated on your Mac. You can play it back and export bilingual subtitles. Requires yt-dlp.
- **Speaking coach**: the **Coach** tab in the right panel reviews your spoken English (or other language): grammar fixes, more natural ways to say things, words you may have mispronounced (such as sink → think), and pronunciation tips.
- **Subtitles keep earlier sentences**: Settings → Subtitles → Earlier Sentences shows the previous one or two sentences, dimmed, above the current subtitle.
- **Recording time in the menu bar**: while recording, a timer appears next to the icon, and the icon changes to a pause symbol when paused (can be turned off in Settings).
- **Korean and Cantonese**: you can choose Korean or Cantonese, and Automatic can tell Cantonese from Mandarin. Both use the already downloaded SenseVoice, so they take no extra space. Cantonese is translated into Chinese via English.
- **Use your Claude or ChatGPT subscription**: in Settings → AI you can choose "Claude Code (Claude subscription)" or "Codex (ChatGPT subscription)" instead of an API key. Translation polishing, summaries, and Ask all go through the command-line tool you are already signed in to, at no extra cost. A "Test" button checks whether it works.

## 0.4 (2026-10-01)

### Claude (optional, off by default)
- **Polish translations with Claude**: enter your own Anthropic API key (stored in the Keychain). When each paragraph ends, it is sent to Claude with the text before it and replaced with a smoother translation that keeps names consistent.
- **Summaries and answers from Claude**: no Apple Intelligence needed, and long transcripts are read in one go.

### Recording
- **Pause / Resume**: nothing is transcribed or recorded while paused, and speaker numbers stay the same after you resume.
- **Level meters**: while recording, the status bar shows microphone and computer audio levels, so you can see at a glance whether sound is coming in.
- **Link control**: `earshot://start`, `stop`, `toggle`, `pause`, `highlight`, `subtitles`, `note?text=…`, for Shortcuts, Raycast, and Stream Deck.
- **Speaker names in subtitles**: once a speaker has a name (renamed or recognized by voice), the name appears after the dot in the subtitles.

### Review
- **Chapters**: recordings over 10 minutes are split into chapters in the summary, each with a short heading. Click it to jump there.
- **Speaker timeline**: a colored timeline above the transcript shows who spoke when. Click to jump there.
- **Read aloud**: right-click a paragraph to read the original or translation aloud, a bit slower, good for shadowing and pronunciation practice.
- **PDF export**; Word, PDF, and Markdown all include chapters.
- **Export all**: Settings → Models & Storage → Export All as Markdown, one file per transcript, handy for backups.
- **Keyboard shortcut list** (Help menu); the menu bar menu shows the global shortcuts you have changed.

### Fixes
- Crash when taking speaker clips from a recording that was shorter than the transcript (computer audio had reconnected mid-recording).
- From the second transcript on, people were no longer recognized live while recording.
- Correcting a speaker's name saved two voiceprints for the same person, after which that person was no longer recognized.
- Status showed idle while recognizing people after an import, and batch imports could skip files.
- Paragraphs were wrongly marked as polished when Claude's reply couldn't be understood.
- The "Auto stop" notice stayed after switching transcripts; after splitting a paragraph, the first part had a duration of 0; shortcuts could be duplicated; failed Keychain saves showed no message; changing the type while a summary was being written was ignored.

## 0.3 (2026-10-01)

### People and meetings
- **Recognize people by voice**: rename a speaker once, and Earshot recognizes that person in later recordings (it stores only a voiceprint, not audio). You can view and forget people in Settings → Audio.
- **Notes**: write your own notes in the right panel while recording. They are saved, exported, and searched with the transcript, and Summary and Ask take them into account.
- **Calendar naming** (optional): name transcripts after the meeting in progress in your calendar, and pick invitees directly as speaker names.
- **What did I miss?**: summarize the last 5 minutes in one click.
- **Recording timer and auto stop**: the status bar and menu bar show the recording time; after 15 minutes with no speech, recording stops automatically (adjustable).
- **Record a single app's audio**: computer audio can be limited to Zoom (or any running app) to avoid music and notification sounds.

### Summaries and learning
- **Automatic summary**: a summary is written automatically when you stop recording or an import finishes. You can turn this off in Settings.
- **Summary types**: General, Meeting, Lecture or Class, Interview, each with a different focus.
- **Summaries in the translation language**: when translating into English, the summary is in English too.
- **Speaking Stats**: click the speaking time bar to see each person's number of turns, word count, longest turn, number of questions, and filler word frequency.
- **Vocabulary Notebook** (⌥⌘V): vocabulary from all summaries in one window, with source sentences. Searchable, and exportable as CSV for flashcards.

### Editing and organizing
- **Undo / Redo**: editing text, changing speakers, merging, renaming, highlighting, and deleting can all be undone with ⌘Z.
- **Split and merge paragraphs**: add a blank line while editing to split into two paragraphs; right-click "Merge with Previous Paragraph".
- **Custom Words**: list names and terms that are always misrecognized. They are fixed automatically when text is finalized, and the fixes can also be applied to existing transcripts.
- **Transcript list groups and stars**: grouped by Today, Yesterday, Previous 7 Days, Previous 30 Days, and by month; starred transcripts stay at the top.
- **Step through search results**: the status bar shows the number of matches, and ⌘G / ⇧⌘G jumps to the next / previous one.
- **Batch import**: drag in several audio or video files at once. They are transcribed one after another, each as its own transcript.
- **Export WebVTT subtitles, plain text, and Word documents**; **Share** (AirDrop, Mail, Notes).

### Interface and settings
- **Open at Login**, **Hide Dock icon** (keeps only the menu bar icon).
- **Custom global shortcuts**: record new key combinations in Settings → General.
- **Subtitle appearance**: background darkness, maximum number of lines, and whether to show speaker color dots.
- **Auto-delete old recordings**: set how many days to keep recordings; the transcript text is kept.
- **More compact toolbar**: translation language and Copy Text moved into menus; microphone and app selection in Settings are now pop-up menus.

## 0.2 (2026-10-01)

### Meetings
- **Speak to Meeting**: translates what you say into English (or Japanese, Chinese) and speaks it with the system voice into the virtual microphone BlackHole. Zoom and similar apps use it as a microphone, so the other side hears the translation. What was spoken is noted under the paragraph. Requires BlackHole and a restart of your Mac.
- **Meeting alerts**: when Zoom, Teams, FaceTime, Tencent Meeting, WeChat, and so on start using the microphone, a notice appears at the top right without taking focus. One click starts transcribing. When the meeting ends, it reminds you to stop.
- **Recognize "Me"**: register a sample of your own voice, and what you say into the microphone is always labeled with your name.
- **Highlights**: while recording, press ⌃⌥H in any app to highlight the paragraph just spoken. You can show highlights only.
- **Speaking time share**: above the transcript, each person's share of speaking time is shown.

### Transcription
- **Import files**: drag audio or video files into the window (or press ⌘O) to transcribe offline, with the same speaker separation and automatic language detection.
- **Recording playback**: audio is saved while recording. Click a paragraph's timestamp to play from there. The playback bar supports skipping forward and back, scrubbing, and 1–2× speed, and the paragraph being played is highlighted.
- **Editing**: fix text (the translation is redone automatically), move a paragraph to another speaker or a new speaker, merge speakers, delete paragraphs, rename transcripts.
- **Smoother long recordings**: paragraphs are split automatically after about 600 characters or 90 seconds. Clean results are cached, so processing after each sentence in a 3-hour transcript dropped from about 0.5 seconds to 4 milliseconds.

### Translation and AI
- **Choice of translation target**: Chinese (default), English, Japanese.
- **Action items in summaries**: who will do what, and when.
- **Ask**: ask questions about the transcript in the right panel. The on-device LLM answers based only on what was said and includes timestamps.

### Interface
- **App icon**.
- **Chinese interface**: the interface follows the system language, or you can choose Chinese for Earshot only from the menu bar menu (useful when your system is in English).
- **Settings window (⌘,)**: General, Audio, Speak to Meeting, Subtitles, Models & Storage (view and delete downloaded models).
- **Welcome page**: introduces the main features on first launch.
- **Model download progress**: shows the download percentage the first time you use a language.
- **Diagnostics report**: Help → Export Diagnostics, to help track down problems (no transcript content).

### Fixes
- When a paragraph was changed or grew while being translated, the new text is no longer left untranslated.

## 0.1 (2026-09-30)

First version: live transcription (microphone and computer audio), speaker separation, Parakeet final recognition, English / Japanese / Chinese and automatic language detection, translation into Chinese, floating subtitles, Clean mode, Chinese summaries, search, Markdown and SRT export, menu bar and global shortcuts, AirPods support, echo removal for speaker playback, stable code signing.
