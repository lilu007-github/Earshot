# Earshot

On-device live transcription and translation, with a Mac version and a Windows version developed
independently in one repository.

## Layout

- `mac/`: the Swift / SwiftUI app. Its rules, architecture and commands are in `mac/CLAUDE.md`; run its
  commands from `mac/`.
- `windows/`: the Windows app (a Rust workspace, in development), with its own rules in `windows/CLAUDE.md`; run its
  commands from `windows/`.
- `shared/` (planned): things both use that aren't code — the models list, test audio with expected results,
  prompts, feature docs.

## Rules for the whole repository

1. **Stay in your platform's folder.** A change for one platform never touches the other's folder. Changes to
   `shared/` go through a pull request both developers review.
2. **One feature per commit, and push after every commit** (details in each platform's CLAUDE.md).
3. **Docs are bilingual**: each Chinese file has an English twin next to it (`README.md` / `README.en.md`) with
   the same headings. Update both in the same commit. The exception is the top-level README: one file with
   English first (GitHub shows it, and readers of the public repository are mostly English-speaking) and the
   Chinese after it, under `# 中文`, with the same sections.
