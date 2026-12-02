#!/bin/bash
# Work Recorder health check. Run after installing, or when something does not work. Each NG line says how to fix it.
#   ./doctor.sh
cd "$(dirname "$0")"
BASE="$(pwd)"
WR_BASE="$BASE"; . "$BASE/scripts/lang.sh"
PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
HS=/Applications/Hammerspoon.app/Contents/Frameworks/hs/hs
[ -x "$HS" ] || HS="$HOME/Applications/Hammerspoon.app/Contents/Frameworks/hs/hs"
BAD=0
ok() { printf 'OK %s\n' "$1"; }
ng() { printf 'NG %s\n   -> %s\n' "$1" "$2"; BAD=$((BAD + 1)); }
note() { printf -- '-  %s\n' "$1"; }
FIX="$(T "./install.sh を流す" "run ./install.sh")"

[ "$(uname)" = "Darwin" ] || ng "$(T "macOS ではない" "not macOS")" "$(T "macOS 専用です" "macOS only")"
MACV="$(sw_vers -productVersion 2>/dev/null || echo 0)"
MAC_MAJOR="${MACV%%.*}"
ok "macOS $MACV"
{ [ -d /Applications/Hammerspoon.app ] || [ -d "$HOME/Applications/Hammerspoon.app" ]; } && ok "$(T "Hammerspoon が入っている" "Hammerspoon is installed")" || ng "$(T "Hammerspoon が無い" "Hammerspoon is missing")" "$FIX"
command -v ffmpeg >/dev/null && ok "$(T "ffmpeg が入っている" "ffmpeg is installed")" || ng "$(T "ffmpeg が無い" "ffmpeg is missing")" "$FIX"
command -v ffprobe >/dev/null && ok "ffprobe" || ng "$(T "ffprobe が無い（ffmpeg と一緒に入る）" "ffprobe is missing (comes with ffmpeg)")" "brew install ffmpeg"
if [ "$MAC_MAJOR" -ge 15 ] 2>/dev/null; then
  if [ -x "$BASE/bin/audio-capture" ]; then
    ok "$(T "録音部品（bin/audio-capture）が準備済み" "audio-capture binary is ready")"
  elif command -v swiftc >/dev/null || [ -x /usr/bin/swiftc ]; then
    note "$(T "録音部品はまだ未ビルド（初回の録音または ./install.sh で自動作成されます）" "audio-capture will be built on first audio recording (or run ./install.sh)")"
  else
    ng "$(T "swiftc が無い（会議の録音ボタンに必要）" "swiftc is missing (needed for audio recording)")" "xcode-select --install"
  fi
else
  note "$(T "macOS 15 未満のため、会議・面接の音声録音ボタンは対象外です（画面録画は使えます）" "Dual audio recording requires macOS 15+ (screen recording works on macOS 12+)")"
fi
/usr/bin/grep -q "work-recorder" "$HOME/.hammerspoon/init.lua" 2>/dev/null && ok "$(T "Hammerspoon の設定にボタンが入っている" "button is registered in your Hammerspoon config")" || ng "$(T "Hammerspoon の設定に無い" "not registered in your Hammerspoon config")" "$FIX"

if ! pgrep -x Hammerspoon >/dev/null; then
  ng "$(T "Hammerspoon が動いていない" "Hammerspoon is not running")" "open -a Hammerspoon"
else
  ok "$(T "Hammerspoon が動いている" "Hammerspoon is running")"
  OUT="$("$HS" -t 15 -c 'return (WorkRecorder and "loaded" or "missing") .. " " .. tostring(hs.screenRecordingState()) .. " " .. tostring(hs.microphoneState and hs.microphoneState())' 2>/dev/null | tail -1)"
  if [ -z "$OUT" ]; then
    ng "$(T "Hammerspoon に問い合わせできない" "Cannot talk to Hammerspoon")" "$(T "Hammerspoon を終了して開き直す（初回は設定の画面が出たら閉じてよい）。それでも駄目なら ./install.sh" "Quit and reopen Hammerspoon (close its preferences window if it appears). If that fails, run ./install.sh")"
  else
    set -- $OUT
    [ "$1" = "loaded" ] && ok "$(T "2ボタンのサイドノッチが読み込まれている（画面の右端にマウスを寄せると出る）" "2-button side notch is loaded (move the mouse to the screen edge)")" || ng "$(T "ボタンが読み込まれていない" "button is not loaded")" "$(T "Hammerspoon のコンソールに出た誤りを見る。./install.sh で入れ直す" "check the Hammerspoon console for errors, then run ./install.sh")"
    [ "$2" = "true" ] && ok "$(T "画面収録の許可あり（画面録画・相手の声の録音に必要）" "Screen Recording permission granted (for screen + system audio)")" || ng "$(T "画面収録の許可が無い" "Screen Recording permission missing")" "$(T "システム設定 > プライバシーとセキュリティ > 画面収録 で Hammerspoon を入にし、Hammerspoon を開き直す" "System Settings > Privacy & Security > Screen Recording: enable Hammerspoon, then quit and reopen it")"
    [ "$3" = "true" ] && ok "$(T "マイクの許可あり（自分の声の録音に必要）" "Microphone permission granted (for your voice)")" || note "$(T "マイクの許可がまだ（初めて録音するときに聞かれる。システム設定 > マイク でも入にできる）" "Microphone permission not granted yet (macOS asks on first use, or enable in System Settings > Microphone)")"
  fi
fi
PYBIN="$(command -v python3 || echo /usr/bin/python3)"
DIR="$("$PYBIN" -c "import json,os; c=json.load(open('config.json')) if os.path.exists('config.json') else {}; print(os.path.expanduser(c.get('recordings_dir','~/Movies/WorkRecorder')))" 2>/dev/null)"
note "$(T "保存先フォルダ" "recordings folder"): ${DIR:-~/Movies/WorkRecorder}"
[ $BAD -eq 0 ] && echo "$(T "点検おわり: 問題なし" "Check finished: no problems")" || echo "$(T "点検おわり: 直す所" "Check finished: things to fix:") ${BAD}"
exit $BAD
