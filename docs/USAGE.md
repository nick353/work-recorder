## How to use Work Recorder

[日本語](USAGE.ja.md)

A two-button edge notch for **lightweight screen recordings (under 5MB MP4)** and **meeting/interview audio recordings (your voice + system audio, under 10MB MP3)**, automatically copied to your clipboard for instant `Cmd+V`.

### 1. Screen Recording (top red button)
- Move the cursor to the **right edge** of your screen to reveal the black notch.
- Click the top **Record** button to start recording (silent by default).
- Click again to stop. It automatically compresses to an **MP4 under 5MB** and copies it to your clipboard.
- Once the green checkmark appears, just press **`Cmd + V`** in Slack, ChatGPT, Claude, etc.
- Hold **option** while clicking to include microphone audio.
- Shortcut: **ctrl + option + cmd + R**.

### 2. Meeting / Interview Audio Recording (bottom blue mic button, macOS 15+)
- Click the bottom **Audio** button to record both **your microphone** and **system audio (the other party's voice in Zoom / Meet / Teams, etc.)**.
- Click again to stop. Both tracks are normalized, mixed, compressed into a **16kbps MP3 under 10MB (up to ~80 minutes)**, and copied to your clipboard.
- Press **`Cmd + V`** to drop it straight into your transcription or notes tool.
- Recordings over ~80 minutes are automatically split into lossless MP3 parts under 10MB (part 1 is copied automatically; click the notification to reveal all parts).
- Shortcut: **ctrl + option + cmd + A**.
- **Tip for best audio**: Use wired headphones, or set output = headphones and input = Mac built-in mic. Avoid playing the call over speakers (causes echo).

### 3. Move the notch / open saved files
- **Press and hold** (or drag) the notch to move it vertically or snap it to the opposite edge. Position is remembered.
- **Cmd + click** opens the recordings folder (default `~/Movies/WorkRecorder`) in Finder.

### 4. Troubleshooting
- Nothing saved -> In **System Settings > Privacy & Security**, enable **Hammerspoon** for **Screen & System Audio Recording** and **Microphone**, then quit and reopen Hammerspoon.
- Health check: run `./doctor.sh` in this folder to see what needs fixing.
- Uninstall: `./uninstall.sh` (saved recordings are never deleted).
