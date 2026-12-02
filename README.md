# Work Recorder

[日本語](README.ja.md) | English

**A macOS side-notch tool with two one-click buttons: lightweight screen recording (under 5MB MP4) and dual-track meeting/interview audio recording (your mic + system audio, under 10MB MP3) — automatically copied to your clipboard when finished.**

<!-- demo -->
<p align="center"><img src="docs/screenshot.png" width="220" alt="Two-button side notch for screen recording and audio recording"></p>

## Features

A slim black notch sits on the edge of your screen. Move your cursor to the edge and **two buttons** slide out. When you stop, the file is compressed locally and **copied straight to your clipboard — just press `Cmd+V`** into Slack, ChatGPT, Claude, Notion, or any transcription tool.

- **Top: Record (Screen Recording, under 5MB)**
  - Captures your screen and automatically compresses it into a lightweight MP4 under **5MB** (default target: 4.5MB), then copies the file to your clipboard.
  - Silent by default; hold `option` while clicking to include your microphone.
  - Shortcut: `ctrl + option + cmd + R`
- **Bottom: Audio (Meeting & Interview Recording, under 10MB, macOS 15+)**
  - Simultaneously captures **your microphone** and **system audio (the other party's voice in Zoom / Meet / Teams, etc.)** on separate tracks with synchronized timestamps, normalizes both levels, and mixes them cleanly.
  - Compresses up to **80 minutes at 16kbps MP3 under 10MB** (default target: 9.5MB) and copies it to your clipboard.
  - Longer sessions (>80 min) are automatically split into lossless MP3 parts under 10MB without lowering quality.
  - No virtual audio driver (like BlackHole) required.
  - Shortcut: `ctrl + option + cmd + A`
- **Built for daily use**
  - Long-press (or drag) the notch to move it anywhere vertically or snap it to the opposite screen edge; position is remembered.
  - `cmd + click` opens your recordings folder in Finder.
  - **100% local**: recording and compression happen on your Mac with zero network uploads.
  - UI automatically follows your macOS language (English / Japanese).

## Requirements

- **macOS 12+** (screen recording) / **macOS 15+** (dual-track mic + system audio recording)
  - Works on both Apple Silicon and Intel Macs
- [Homebrew](https://brew.sh) (installs Hammerspoon and ffmpeg)
- For the Audio button: Xcode Command Line Tools (`xcode-select --install` if `swiftc` is not installed)

## Install (one line)

```bash
git clone https://github.com/nick353/work-recorder.git ~/work-recorder && ~/work-recorder/install.sh
```

Safe to re-run anytime (it preserves your existing `~/.hammerspoon/init.lua` and only manages its own block).
Optional flags: `--no-open` (don't open System Settings), `--with-skill` (install optional AI skill), `--with-transcribe` (install optional Python faster-whisper environment).

Or ask Claude Code / Codex in this folder: *"set up this repository"* (follows [AGENTS.md](AGENTS.md)).

### Grant Permissions (first time only)

In **System Settings > Privacy & Security**, turn ON **Hammerspoon** for:
1. **Screen & System Audio Recording** — required for screen recording and capturing system audio (quit and reopen Hammerspoon after enabling)
2. **Microphone** — required for capturing your voice (macOS also prompts on first use)

Run `./doctor.sh` afterwards to verify everything is ready.

## Usage

See [docs/USAGE.md](docs/USAGE.md) for full details.

1. Move your cursor to the screen edge -> click **Record** (top) or **Audio** (bottom).
2. Click again to stop -> wait for the green checkmark & notification.
3. Press **`Cmd + V`** wherever you want to attach the file.

### Tips for clean meeting recordings
- Use **wired headphones**, or set **output = headphones / input = Mac built-in mic** for the cleanest separation.
- Using speakers can cause the other person's voice to bleed into your microphone (echo).
- Using a Bluetooth headset's built-in mic can drop Bluetooth audio into low-quality HFP mode.

## Configuration

`config.json` (created by `install.sh` from `config.example.json`; git-ignored):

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

| Key | Meaning |
|---|---|
| `recordings_dir` | Folder where recordings are saved |
| `max_size_mb` | Target size limit for screen recordings in MB (default `4.5`, under 5MB) |
| `audio_max_size_mb` | Target size limit per audio MP3 in MB (default `9.5`; auto-splits if exceeded) |
| `audio_bitrate_kbps` | Audio MP3 bitrate in kbps (default `16`, fits ~80 min under 10MB) |
| `default_voice` | Set `true` to include mic by default on screen recording (`option` for silent) |
| `show_clicks` | Highlight mouse clicks during screen recording |
| `ui_language` | `en`, `ja`, or `auto` (follow macOS) |

Reload Hammerspoon (`Reload Config` from the menu bar icon) after editing `config.json`.

## Uninstall

```bash
./uninstall.sh
```

Removes only the Hammerspoon lines added by Work Recorder. **Your saved recordings are never deleted.**

## How it works

| Part | Role |
|---|---|
| `hammerspoon/recorder.lua` | 2-button side-notch UI, drag & snap, start/stop, automatic clipboard copy & notifications |
| `scripts/rec-run.sh` | Runs macOS `screencapture -v` for screen recording |
| `scripts/ingest.sh` | Compresses recordings to lightweight MP4 under 5MB |
| `native/AudioCapture.swift` | macOS 15 `ScreenCaptureKit` dual-track audio recorder (incremental PCM flush prevents data loss on crash) |
| `scripts/audio-run.sh` | Auto-builds `AudioCapture.swift` and launches capture |
| `scripts/ingest-audio.sh` | Independently normalizes mic & system audio (`loudnorm`), mixes with limiter, encodes 16kbps MP3, and auto-splits if over limit |

## iOS Companion (`ios/`: ClipRec)

An Xcode project (`ios/ClipRec.xcodeproj`) for lightweight under-5MB iPhone screen recordings is also included. To build it for your own device, open it in Xcode and set your own **Development Team**, **Bundle Identifier**, and **App Group ID** under Signing & Capabilities (generic placeholder IDs `com.example.cliprec` are used in this repo).

## Privacy

- All recording and compression happens locally on your Mac. This tool makes no network requests.
- Once you paste a file into an external chat or AI service, that service receives it — be mindful of sensitive information on screen or in calls.

## Related

- [AI Usage Notch](https://github.com/nick353/ai-usage-notch) — a matching edge notch showing remaining usage limits for Claude, Codex, Gemini, and OpenCode.

## License

[MIT](LICENSE)
