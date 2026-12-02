#!/bin/bash
# Work Recorder installer. Safe to run again (re-install / repair).
#   ./install.sh [--no-open] [--with-skill] [--with-transcribe]
#     --no-open          do not open System Settings
#     --with-skill       also install the optional AI skill (Claude Code / Codex)
#     --with-transcribe  also install optional local Python tools (Pillow + faster-whisper)
set -u
cd "$(dirname "$0")"
BASE="$(pwd)"
WR_BASE="$BASE"; . "$BASE/scripts/lang.sh"
TRANSCRIBE=0; SKILL=0; OPEN=1
for a in "$@"; do
  case "$a" in
    --with-transcribe) TRANSCRIBE=1 ;;
    --no-transcribe) TRANSCRIBE=0 ;;
    --with-skill) SKILL=1 ;;
    --no-skill) SKILL=0 ;;
    --no-open) OPEN=0 ;;
    -h|--help) sed -n '2,6p' "$0"; exit 0 ;;
    *) echo "$(T "知らない引数" "Unknown argument"): $a"; exit 64 ;;
  esac
done
PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
ok() { printf '  OK  %s\n' "$1"; }
ng() { printf '  NG  %s\n' "$1"; }
note() { printf '  --  %s\n' "$1"; }
step() { printf '\n== %s\n' "$1"; }

step "1. $(T "この Mac で動くか" "Is this Mac supported?")"
[ "$(uname)" = "Darwin" ] || { ng "$(T "macOS 専用です" "macOS only")"; exit 1; }
MACV="$(sw_vers -productVersion)"
MAC_MAJOR="${MACV%%.*}"
[ "$MAC_MAJOR" -ge 12 ] 2>/dev/null || { ng "macOS 12 $(T "以降が必要です（今は" "or later is required (this is") $MACV$(T "）" ")")"; exit 1; }
ok "macOS $MACV"
if [ "$MAC_MAJOR" -lt 15 ] 2>/dev/null; then
  note "$(T "画面録画は使えます。会議・面接の音声録音ボタン（相手の声＋自分の声）には macOS 15 以降が必要です" "Screen recording works. Dual audio recording (mic + system audio) requires macOS 15 or later.")"
fi

step "2. Homebrew"
if ! command -v brew >/dev/null; then
  ng "$(T "Homebrew がありません。https://brew.sh の1行をターミナルで流してから、もう一度 ./install.sh を流してください（Mac のパスワードが要るので本人が流します）" "Homebrew is missing. Run the one-liner from https://brew.sh in Terminal (it asks for your Mac password, so you run it), then run ./install.sh again.")"
  exit 2
fi
ok "$(brew --version | head -1)"

step "3. $(T "Hammerspoon（端のボタン）と ffmpeg（動画・音声の軽量化）" "Hammerspoon (edge notch button) and ffmpeg (video/audio compression)")"
if [ ! -d /Applications/Hammerspoon.app ] && [ ! -d "$HOME/Applications/Hammerspoon.app" ]; then
  brew install --cask hammerspoon || { ng "$(T "Hammerspoon を入れられませんでした" "Could not install Hammerspoon")"; exit 3; }
fi
ok "Hammerspoon"
if ! command -v ffmpeg >/dev/null || ! command -v ffprobe >/dev/null; then
  brew install ffmpeg || { ng "$(T "ffmpeg を入れられませんでした" "Could not install ffmpeg")"; exit 3; }
fi
ok "ffmpeg"

step "4. $(T "会議・面接の録音部品（macOS 15 以降）と設定ファイル" "Audio capture binary (macOS 15+) and config file")"
chmod +x install.sh uninstall.sh doctor.sh scripts/*.sh scripts/*.py 2>/dev/null || true
if [ "$MAC_MAJOR" -ge 15 ] 2>/dev/null; then
  SWIFTC="$(command -v swiftc || echo /usr/bin/swiftc)"
  if [ -x "$SWIFTC" ]; then
    mkdir -p "$BASE/bin"
    if [ ! -x "$BASE/bin/audio-capture" ] || [ "$BASE/native/AudioCapture.swift" -nt "$BASE/bin/audio-capture" ]; then
      if "$SWIFTC" -O -parse-as-library "$BASE/native/AudioCapture.swift" \
          -framework ScreenCaptureKit -framework AVFoundation -framework CoreMedia \
          -o "$BASE/bin/audio-capture"; then
        ok "$(T "録音部品をビルドしました" "Built audio-capture binary"): $BASE/bin/audio-capture"
      else
        ng "$(T "録音部品のビルドに失敗しました（画面録画は使えます）" "Failed to build audio-capture (screen recording still works)")"
      fi
    else
      ok "$(T "録音部品は準備済み" "audio-capture binary is up to date")"
    fi
  else
    note "$(T "swiftc が無いので録音部品のビルドを飛ばしました（xcode-select --install のあとに ./install.sh を再実行してください）" "swiftc not found; skipping audio-capture build (run: xcode-select --install, then re-run ./install.sh)")"
  fi
fi

if [ ! -f config.json ]; then
  cp config.example.json config.json
  ok "$(T "設定を作った" "created config") $BASE/config.json"
else
  ok "$(T "設定はそのまま使う" "keeping existing config") $BASE/config.json"
fi

if [ "$TRANSCRIBE" = 1 ]; then
  step "$(T "追加: ローカル文字起こし環境（--with-transcribe）" "Optional: local transcription environment (--with-transcribe)")"
  PYBIN="$(command -v python3 || true)"
  if [ -n "$PYBIN" ] && "$PYBIN" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' 2>/dev/null; then
    [ -x .venv/bin/python ] || "$PYBIN" -m venv .venv
    .venv/bin/python -m pip install -q --upgrade pip >/dev/null 2>&1
    .venv/bin/python -m pip install -q pillow faster-whisper && ok "Pillow + faster-whisper" || ng "$(T "追加ツールの導入に失敗しました" "Failed to install optional Python tools")"
  else
    ng "$(T "Python 3.9 以降が必要です" "Python 3.9+ is required")"
  fi
fi

step "5. $(T "Hammerspoon の設定に、ボタンを読む数行を足す（今の設定は消さない）" "Add a few lines to your Hammerspoon config (existing config is kept)")"
mkdir -p "$HOME/.hammerspoon"
INIT="$HOME/.hammerspoon/init.lua"
touch "$INIT"
TMP="$(mktemp)"
awk '/^-- >>> work-recorder >>>/{skip=1} !skip{print} /^-- <<< work-recorder <<</{skip=0}' "$INIT" > "$TMP"
cat >> "$TMP" <<EOT
-- >>> work-recorder >>>
-- Work Recorder button. To remove: $BASE/uninstall.sh
hs.autoLaunch(true)          -- start Hammerspoon at login (keeps the button available)
require("hs.ipc")            -- lets doctor.sh / scripts query the state
WorkRecorder = dofile([==[$BASE/hammerspoon/recorder.lua]==])
-- <<< work-recorder <<<
EOT
mv "$TMP" "$INIT"
ok "$INIT"

if [ "$SKILL" = 1 ]; then
  step "$(T "追加: AI 用スキル（--with-skill）" "Optional: AI skill (--with-skill)")"
  for dest in "$HOME/.claude/skills/work-recorder" "$HOME/.codex/skills/work-recorder"; do
    parent="$(dirname "$(dirname "$dest")")"
    if [ -d "$parent" ] || [ "$dest" = "$HOME/.claude/skills/work-recorder" ]; then
      mkdir -p "$dest"
      sed "s|{{BASE}}|$BASE|g" skill/SKILL.md > "$dest/SKILL.md"
      ok "$dest/SKILL.md"
    fi
  done
fi

step "6. $(T "Hammerspoon を起動・読み直す" "Start / reload Hammerspoon")"
HS=/Applications/Hammerspoon.app/Contents/Frameworks/hs/hs
[ -x "$HS" ] || HS="$HOME/Applications/Hammerspoon.app/Contents/Frameworks/hs/hs"
if pgrep -x Hammerspoon >/dev/null; then
  ( "$HS" -t 5 -c 'hs.reload()' >/dev/null 2>&1 & )
  sleep 3
else
  open -a Hammerspoon
  sleep 4
fi
ok "Hammerspoon"

step "7. $(T "権限（本人がスイッチを入れる。台本や AI からは入れられない）" "Permissions (you flip these switches yourself; scripts and AI cannot)")"
if [ "$WR_JA" = 1 ]; then
cat <<'EOT'
  システム設定 > プライバシーとセキュリティ で、次の2つ（または3つ）の「Hammerspoon」を入にしてください。
    1) 画面収録（画面とシステムオーディオの録音）… 画面録画と「相手の声」の録音に必須
    2) マイク … 自分の声の録音に必須（初めて録音を押したときにも聞かれます）
  ※ 画面収録を入にしたら、Hammerspoon を一度終了して開き直してください（メニューの Quit → 開き直す）。
EOT
else
cat <<'EOT'
  In System Settings > Privacy & Security, turn ON "Hammerspoon" for:
    1) Screen & System Audio Recording  - required for screen recording and capturing system audio (the other party's voice)
    2) Microphone  - required for capturing your voice (macOS also asks on first use)
  After enabling Screen Recording, quit Hammerspoon once (menu: Quit) and open it again.
EOT
fi
if [ "$OPEN" = 1 ]; then
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
fi

step "$(T "できあがり" "Done")"
echo "  $(T "権限を入れたら ./doctor.sh で点検できます。" "After granting permissions, run ./doctor.sh to verify everything.")"
echo
if [ "$WR_JA" = 1 ]; then cat docs/USAGE.ja.md; else cat docs/USAGE.md; fi
