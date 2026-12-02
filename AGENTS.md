# Instructions for AI agents (Claude Code, Codex, ...)

If you are asked to "set up", "install" or "set up this repository", follow the steps below **to the end**.
Always finish by showing the user the usage guide (`docs/USAGE.md`, or `docs/USAGE.ja.md` for Japanese speakers).
Talk to the user in their language.

## What this is
A macOS edge-notch tool with two buttons:
1. **Record (top)**: screen-records and automatically compresses to a lightweight MP4 under 5MB, then copies it to the clipboard.
2. **Audio (bottom, macOS 15+)**: records both microphone and system audio (meeting/interview voices), normalizes and mixes them into a 16kbps MP3 under 10MB (auto-splitting past ~80 min), and copies it to the clipboard.

Parts: Hammerspoon (the 2-button edge notch), macOS `screencapture` (screen recording), Swift `ScreenCaptureKit` binary `bin/audio-capture` (dual audio recording on macOS 15+), ffmpeg (compression & mixing).

## Setup steps
1. **Check**: it must be macOS (12+ for screen recording, 15+ for dual audio recording). If `brew` is missing, ask the user to run the one-liner from https://brew.sh in Terminal (it needs their password, so do not run it yourself). Continue once done.
2. **Install**: run `./install.sh` in this folder. It is safe to re-run.
   - Installs Hammerspoon and ffmpeg if missing.
   - Builds `bin/audio-capture` from `native/AudioCapture.swift` on macOS 15+ (if `swiftc` is missing, tell the user to run `xcode-select --install`).
   - Never deletes an existing `~/.hammerspoon/init.lua`; it only adds/replaces the block between `-- >>> work-recorder >>>` and `-- <<< work-recorder <<<`.
3. **Permissions (the user does this)**: you cannot change System Settings. In System Settings > Privacy & Security, ask the user to turn ON "Hammerspoon" for:
   - **Screen & System Audio Recording** (required for screen recording and capturing the other party's voice). Afterwards quit and reopen Hammerspoon.
   - **Microphone** (required for capturing the user's voice; macOS also asks on first use).
   Wait until the user says it is done.
4. **Check**: run `./doctor.sh`. Fix each NG line using the hint it prints (ask the user when it needs their action). Repeat until there are no NG lines. If Hammerspoon cannot be queried, ask the user to quit and reopen it.
5. **Try it (recommended)**: ask the user to move the mouse to the screen edge, confirm the 2-button notch appears, and test a short recording/audio capture to verify clipboard copy (`Cmd+V`).
6. **Finish by showing the usage guide**: show the contents of `docs/USAGE.md` (or `docs/USAGE.ja.md`) in the user's language.

## Rules
- The user changes System Settings / security settings; you only open the settings pane.
- Never upload recordings to any outside service. Never delete them.
- If something fails, say exactly where it stopped and run `./doctor.sh` to find what to fix.
- Do not run `hs.reload()` or restart Hammerspoon without telling the user (it interrupts a recording in progress).
