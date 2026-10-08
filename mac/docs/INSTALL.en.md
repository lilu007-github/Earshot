# Installing Earshot

[中文](INSTALL.md) | **English**

## Requirements

- macOS 26 (Tahoe) or later on Apple silicon (M1 or later).
- Disk space: the app is small, but models download the first time they're needed, about 0.7–2.5 GB depending on the languages you use.

## Install

1. Double-click `Earshot-<version>.dmg` to open it.
2. Drag **Earshot** onto the **Applications** folder next to it. **Hibiki** is the simple app for subtitling videos; drag it over too if you want it.
3. Eject the DMG (the eject button next to it in the Finder sidebar).

## Opening it the first time

This build isn't notarized by Apple, so the first time you open it macOS says it can't verify the developer, or that Apple can't check it for malicious software. Allow it once and it opens normally after that:

1. Double-click Earshot in Applications; when the warning appears, click Done (not Move to Trash).
2. Open System Settings → Privacy & Security, scroll down to Security, click Open Anyway on the Earshot line, and enter your password.
3. Double-click Earshot again and click Open.

Or run one command in Terminal instead of those three steps:

```sh
xattr -dr com.apple.quarantine /Applications/Earshot.app /Applications/Hibiki.app
```

## Permissions

The first time you start recording, macOS asks for two permissions; allow both:

- **Microphone**: to hear you.
- **System audio recording**: to hear what the Mac plays (the other side of a meeting, call, or video).

If you denied one by mistake, turn it on under System Settings → Privacy & Security, in Microphone and in Screen & System Audio Recording.

## Model downloads

Each feature downloads its models the first time you use it, showing progress, and needs the internet then; afterwards it works offline:

- First recording: the speaker-separation model, about 250 MB, plus the recognition model for your language, about 450–610 MB.
- First use of Speak to Meeting: the natural voice, about 700 MB.

Translation uses the translation built into macOS: download the languages, such as Chinese and English, under System Settings → General → Language & Region → Translation Languages.

## Speak to Meeting (optional)

For the other side of a call or meeting to hear your words translated, install the free virtual microphone BlackHole:

1. Install it: with Homebrew, run `brew install blackhole-2ch`; otherwise download the 2ch version from https://existential.audio/blackhole/ and install it.
2. **Restart your Mac**.
3. In the Speak to Meeting menu of Earshot's menu bar icon, turn on Speak My Words Translated; choose BlackHole as the microphone in your meeting app, or turn on Make It the System Microphone.

## Uninstall

1. Drag Earshot and Hibiki from Applications to the Trash.
2. To delete their data as well, delete these folders:
   - Transcripts and recordings: `~/Library/Application Support/Earshot`
   - Recognition models: `~/Library/Application Support/FluidAudio`
   - Natural voice: `~/.cache/fluidaudio`
