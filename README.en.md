# Earshot

[中文](README.md) | **English**

On-device live transcription and translation: turns conversations into text, tells who is speaking, translates into the language you need, and can speak what you say, translated, into a meeting. No audio or text leaves the computer.

## Platforms

| Platform | Folder | Notes |
|---|---|---|
| macOS | [`mac/`](mac/) | Swift / SwiftUI, using Apple's speech recognition, translation and on-device models. Features, building and testing: [mac/README.en.md](mac/README.en.md) |
| Windows | `windows/` | To be merged in, developed independently |

The two versions share no code (each uses its own platform's system features) and are developed in their own folders without affecting each other.

## Repository layout

```
mac/        The Mac version: code, tests, scripts, docs
windows/    The Windows version (to be merged)
shared/     Planned: things both use that aren't code (models list, test audio with expected results, prompts, feature docs)
```

## Working together

- Change only your own platform's folder; changes to `shared/` go through a pull request both look at.
- Work on branches and merge into `main` through pull requests.
- Docs are bilingual: each Chinese file has a `.en.md` English twin next to it with the same headings.
