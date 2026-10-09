# Installing Earshot

[中文](INSTALL.md) | **English**

## Requirements

- macOS 26 (Tahoe) or later on Apple silicon (M1 or later).
- Disk space: the app is small, but models download the first time they're needed, about 0.7–2.5 GB depending on the languages you use.

## Install

Earshot and Hibiki come as two installers; install the one you want, or both: **Earshot** is the full app (meeting notes, translation, Speak to Meeting); **Hibiki** is the simple app for subtitling videos.

1. Double-click `Earshot-<version>.dmg` or `Hibiki-<version>.dmg` to open it.
2. Drag the app inside onto the **Applications** folder next to it.
3. Eject the DMG (the eject button next to it in the Finder sidebar).

## Opening it the first time

This build isn't notarized by Apple, so the first time you open it macOS says it can't verify the developer, or that Apple can't check it for malicious software. Allow it once and it opens normally after that (Earshot below; Hibiki is the same):

1. Double-click Earshot in Applications; when the warning appears, click Done (not Move to Trash).
2. Open System Settings → Privacy & Security, scroll down to Security, click Open Anyway on the Earshot line, and enter your password.
3. Double-click Earshot again and click Open.

Or run one command in Terminal instead of those three steps (for Hibiki, replace Earshot with Hibiki):

```sh
xattr -dr com.apple.quarantine /Applications/Earshot.app
```

## Permissions

The first time you open Earshot, a setup assistant walks you through choosing your usual language, allowing permissions, and downloading translation language packs and models (you can open it again from Help → Setup Assistant). Permissions can also wait until you first start recording, when macOS asks for two; allow both:

- **Microphone**: to hear you.
- **System audio recording**: to hear what the Mac plays (the other side of a meeting, call, or video).

If you denied one by mistake, turn it on under System Settings → Privacy & Security, in Microphone and in Screen & System Audio Recording.

## Model downloads

Each feature downloads its models the first time you use it, showing progress, and needs the internet then; afterwards it works offline. In mainland China the mirror hf-mirror.com is used automatically, the other source is tried if one fails, and you can choose in Settings → Models & Storage → Download Models From:

- First recording: the speaker-separation model, about 250 MB, plus the recognition model for your language, about 450–610 MB.
- First use of Speak to Meeting: the natural voice, about 700 MB.

Earshot and Hibiki share the same models, so with both installed they download once. Translation uses the translation built into macOS: download the languages, such as Chinese and English, under System Settings → General → Language & Region → Translation Languages.

## Speak to Meeting (optional, Earshot only)

For the other side of a call or meeting to hear your words translated, install the free virtual microphone BlackHole:

1. Install it: in Earshot's Speak to Meeting menu choose "Install BlackHole (Needed to Speak to Meetings)…"; Earshot downloads the official installer (first from Earshot's releases page, reachable from mainland China, then from the developer's site) and installs it directly; you only enter your password once when macOS asks, and it is ready right away. The setup assistant offers this step too. Or run `brew install blackhole-2ch` yourself, or download the 2ch version from https://existential.audio/blackhole/.
2. In the rare case BlackHole still doesn't appear in the device list, **restart your Mac**.
3. In the Speak to Meeting menu of Earshot's menu bar icon, turn on Speak My Words Translated; choose BlackHole as the microphone in your meeting app, or turn on Make It the System Microphone.

## Uninstall

1. Drag Earshot or Hibiki from Applications to the Trash.
2. To delete their data as well, delete these folders (the models are shared, so delete them only when you use neither app):
   - Earshot's transcripts and recordings: `~/Library/Application Support/Earshot`
   - Hibiki's transcripts: `~/Library/Application Support/Earshot Subtitles`
   - Recognition models: `~/Library/Application Support/FluidAudio`
   - Natural voice: `~/.cache/fluidaudio`
