<div align="center">

# Work Recorder

**Record your screen once. Turn it into an AI Skill — zero dependencies, under 5 MB MP4, instant `Cmd+V`, and a built-in MCP server for Claude Code & Cursor.**

*A 6px macOS screen-edge notch for instant `<5MB` screen clips, dual-track meeting audio without BlackHole, and AI workflow automation. 100% local.*

[![Website](https://img.shields.io/badge/Website-nick353.github.io-black?logo=githubpages)](https://nick353.github.io/work-recorder/)
[![CI](https://github.com/nick353/work-recorder/actions/workflows/ci.yml/badge.svg)](https://github.com/nick353/work-recorder/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/nick353/work-recorder?label=download&color=brightgreen)](https://github.com/nick353/work-recorder/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-13%2B%20%7C%20Audio%2015%2B-black?logo=apple)](https://github.com/nick353/work-recorder/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

[Website](https://nick353.github.io/work-recorder/) | [English](README.md) | [日本語](README.ja.md)

<br />

<img src="docs/demo.gif" width="780" alt="Hover the right edge, click Audio to record mic + system audio without BlackHole, stop, and press Cmd+V directly into Slack or Claude" />

</div>

---

## Why Work Recorder?

Stop fighting virtual audio drivers, 80MB `.mov` files rejected by Slack/GitHub, and hunting in Finder just to attach a clip.

| | Work Recorder | QuickTime + BlackHole | OBS Studio | Loom / Cloud Recorders |
|---|---|---|---|---|
| **Mic + System Audio (Zoom/Meet)** | **Built-in (ScreenCaptureKit, no driver)** | Complex Multi-Output setup | Manual routing | Requires subscription |
| **Auto-compress for chat & AI** | **<5MB MP4 & <10MB MP3/M4A (80 min)** | Huge `.mov` files | Huge `.mkv/.mp4` | Cloud link only |
| **Paste directly with `Cmd+V`** | **Automatic on stop** | Manual Finder drag | Manual Finder drag | Copy link |
| **100% Local & Free** | **Yes (zero network calls by default)** | Yes | Yes | Uploads to cloud |
| **Built-in MCP server & `SKILL.md` generator** | **Yes (5 MCP tools w/ inline frames)** | No | No | No |
| **Zero external dependencies** | **Yes (native Swift `AVFoundation` + `afconvert`)** | Yes | Heavy install | Electron/Browser |
| **Access speed** | **6px edge notch (1 click)** | Open app + configure | Open heavy studio UI | Menu bar / browser |

---

## Two Buttons, Zero Friction

Move your cursor to the screen edge and two buttons slide out:

1. **Top — Record (Screen Video, under 5MB MP4)**
   - Captures your screen (the Work Recorder notch itself is automatically hidden from the capture via `NSWindow.SharingType.none`) and auto-compresses under **5MB** (default 4.5MB) — small enough for GitHub PRs, Slack, Discord, ChatGPT, and Claude.
   - Silent by default; hold **`Option` + Click** to include your microphone (works natively even without `ffmpeg`).
   - Copies the finished `.mp4` straight to your clipboard → just press **`Cmd+V`**.
2. **Bottom — Audio (Meeting & Interview, under 10MB MP3/M4A, macOS 15+)**
   - Captures **your microphone** and **system audio (Zoom / Meet / Teams / YouTube)** simultaneously on separate synchronized tracks via macOS `ScreenCaptureKit`.
   - Independently normalizes both tracks + soft limiter so both sides sound clear and balanced.
   - Fits up to **~80 minutes in under 10MB** (MP3 with `ffmpeg`, or native Swift streaming mixer + `afconvert` M4A without `ffmpeg`); longer calls automatically split into <10MB parts (`_part1`, `_part2`, ...).
   - Incremental raw PCM flushing prevents losing long meetings even if your Mac sleeps or crashes.
   - Copies the finished file straight to your clipboard → press **`Cmd+V`** into Claude, ChatGPT, Notion, or Whisper.

---

## Install

### Option 1: Standalone Mac App (Recommended — Zero Dependencies)

Work Recorder v1.2+ bundles its own Universal Binary `video-shrinker` (`AVFoundation` video compression with adaptive FPS, native microphone capture, and fast streaming PCM audio mixer), `audio-capture` (`ScreenCaptureKit`), and macOS built-in `afconvert` — **no Homebrew, no `ffmpeg`, no Hammerspoon, and no Xcode required** for recording or compression. (If `ffmpeg` is installed, it is used automatically for MP3/x264; the optional MCP server uses Python 3 standard library.)

**Via Homebrew:**

```bash
brew install --cask nick353/tap/work-recorder
```

**Or download the `.dmg`:**
1. Grab **`Work-Recorder-1.2.0-universal.dmg`** from [GitHub Releases](https://github.com/nick353/work-recorder/releases/latest).
2. Drag **Work Recorder.app** into **Applications** and open it.
3. Click **Permissions & Quick Setup...** in the menu to grant **Screen & System Audio Recording** and **Microphone**.

> **Note on unsigned open-source macOS apps:** Homebrew removes quarantine automatically. If you download the `.dmg` directly on macOS 15 Sequoia+, run `xattr -cr "/Applications/Work Recorder.app"` once (or allow it in **System Settings → Privacy & Security**).
> **Privacy:** Work Recorder makes **zero network calls by default**. Update checks run only when you explicitly click **Check for Updates...** in the menu.

---

## Built-in MCP Server (Turn Any Recording into a Claude Code / Cursor Skill)

Right-click the screen-edge tab → **Copy MCP Config (Claude Code / Cursor)**, or add this to your MCP settings:

```json
{
  "mcpServers": {
    "work-recorder": {
      "command": "python3",
      "args": ["/Applications/Work Recorder.app/Contents/Resources/mcp/work_recorder_mcp.py"]
    }
  }
}
```

**5 zero-dependency MCP tools included:**
- `list_recordings` — Browse recent `<5MB` videos and `<10MB` meeting audio captures.
- `get_latest_recording` — Grab your latest capture with metadata and next-step guidance.
- `extract_keyframes` — Extract evenly spaced JPEG keyframes (`AVFoundation` or `ffmpeg`) and attach inline MCP `image` blocks so vision-capable clients (Claude Desktop, Claude Code, Cursor) can inspect UI steps frame by frame.
- `generate_skill_draft` — Output a ready-to-save `SKILL.md` for Claude Code, Cursor, or Codex.
- `generate_bug_report` — Format a concise GitHub Issue / Slack bug report referencing your capture.

### Option 2: Hammerspoon Script (Power Users)

```bash
git clone https://github.com/nick353/work-recorder.git ~/work-recorder && ~/work-recorder/install.sh
```

Optional flags: `--no-open`, `--with-skill` (install AI skill [skill/SKILL.md](skill/SKILL.md)), `--with-transcribe` (local `faster-whisper`).

---

## Controls

| Action | What happens |
|---|---|
| **Hover screen edge** | 2-button notch slides out |
| **Click Record / Audio** | Start recording → click again to stop, compress & auto-copy |
| **`Option` + Click Record** | Toggle microphone narration for screen capture |
| **`Cmd` + Click** | Open your recordings folder (`~/Movies/WorkRecorder`) in Finder |
| **Drag the notch** | Move vertically or snap to the opposite screen edge (remembered) |
| **Right-click / Menu bar icon** | Start/stop, re-copy last file, switch edges, edit `config.json` |

### Tips for Crystal-Clear Meeting Audio
- Use **wired headphones**, or set **output = headphones / input = Mac built-in mic** to avoid speaker echo and Bluetooth HFP quality drop.

---

## Configuration

Config file: `~/.config/work-recorder/config.json` (standalone app) or `<repo>/config.json` (Hammerspoon).

```json
{
  "recordings_dir": "~/Movies/WorkRecorder",
  "max_size_mb": 4.5,
  "audio_max_size_mb": 9.5,
  "audio_bitrate_kbps": 16,
  "default_voice": false,
  "show_clicks": true,
  "ui_language": "auto"
}
```

See [docs/USAGE.md](docs/USAGE.md) for full details.

---

## Architecture

| Component | Role |
|---|---|
| `macos/WorkRecorderApp.swift` | Standalone native macOS edge-notch app (Universal Binary) |
| `native/AudioCapture.swift` | macOS 15 `ScreenCaptureKit` dual-track PCM recorder (crash-safe incremental flush) |
| `scripts/rec-run.sh` & `scripts/ingest.sh` | Screen capture + adaptive <5MB H.264 MP4 compression |
| `scripts/audio-run.sh` & `scripts/ingest-audio.sh` | Dual-track `loudnorm` mix + <10MB MP3 encoding + lossless auto-split |
| `hammerspoon/recorder.lua` | Optional Hammerspoon frontend |
| `skill/SKILL.md` | Optional AI agent skill to turn recordings into repeatable procedures |
| `ios/` (*ClipRec*) | Optional iOS Broadcast Extension companion project (set your own Signing Team & Bundle ID in Xcode) |

---

## Privacy

- **100% local.** Work Recorder makes zero network requests. Everything is captured, normalized, and compressed locally on your Mac.

## Related

- **[AI Usage Notch](https://github.com/nick353/ai-usage-notch)** — A matching screen-edge notch showing live remaining quota % for Claude, Codex, Gemini, Cursor, GitHub Copilot, and OpenCode.

## License

[MIT](LICENSE)
