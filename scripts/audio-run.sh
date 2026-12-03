#!/bin/bash
# 会議・面接用の音声録音（自分の声＋相手の声）を止めの合図まで動かす中継。
#   audio-run.sh <一時フォルダ> [--max-sec 10800]
set -u
DIR="$1"; shift
MAX_SEC=10800
while [ $# -gt 0 ]; do
  case "$1" in
    --max-sec) MAX_SEC="${2:-10800}"; shift 2 ;;
    *) shift ;;
  esac
done

PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
BASE="$(cd "$(dirname "$0")/.." && pwd)"
BIN="${WORKREC_AUDIO_BIN:-$BASE/bin/audio-capture}"
SRC="$BASE/native/AudioCapture.swift"

if [ ! -x "$BIN" ] || { [ -f "$SRC" ] && [ "$SRC" -nt "$BIN" ]; }; then
  SWIFTC="$(command -v swiftc || echo /usr/bin/swiftc)"
  if [ ! -x "$SWIFTC" ]; then
    echo "swiftc が見つかりません（xcode-select --install で入れてください）" >&2
    exit 1
  fi
  mkdir -p "$BASE/bin"
  if ! "$SWIFTC" -O -parse-as-library "$SRC" \
      -framework ScreenCaptureKit -framework AVFoundation -framework CoreMedia \
      -o "$BIN" 2>>"$DIR/capture.log"; then
    echo "音声録音ツールの準備に失敗しました" >&2
    exit 1
  fi
fi

exec "$BIN" "$DIR" --max-sec "$MAX_SEC" 2>>"$DIR/capture.log"
