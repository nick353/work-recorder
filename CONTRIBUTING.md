# Contributing to Work Recorder

Thanks for contributing to Work Recorder!

## Project layout

- `macos/WorkRecorderApp.swift` — Standalone native macOS edge-notch app (Swift + AppKit).
- `native/AudioCapture.swift` — macOS 15 `ScreenCaptureKit` dual-track audio recorder (mic + system audio without BlackHole).
- `scripts/rec-run.sh` & `scripts/ingest.sh` — Screen capture and <5MB MP4 compression.
- `scripts/audio-run.sh` & `scripts/ingest-audio.sh` — Dual-track audio capture, independent `loudnorm`, <10MB MP3 compression & lossless auto-splitting.
- `hammerspoon/recorder.lua` — Optional Hammerspoon edge-notch frontend.
- `tests/test_scripts.py` — Syntax, ledger, and real `ffmpeg` audio/video compression tests.
- `scripts/build-app.sh` — Builds Universal Binary `Work Recorder.app` + `.dmg`.

## Running tests locally

```bash
python3 -m unittest discover -s tests -v
```

## Building the Mac app locally

```bash
SKIP_DMG=1 bash scripts/build-app.sh 1.0.0
```

## Privacy & safety guidelines

- All capture and encoding must stay 100% local with zero network requests.
- Never commit personal signing configs (`ios/ExportOptions.plist`), `config.json`, or recordings.
