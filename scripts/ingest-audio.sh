#!/bin/bash
# 自分の声（mic.pcm）と相手の声（sys.pcm）の音量をそろえて混ぜ、
# 80分まで標準の通話品質（16k MP3）で10MB以内に軽量化する。
# 10MB（目安9.5MB）を超える超長時間（約80分超）は音質を落とさず自動で分割する。
#   ingest-audio.sh <一時フォルダ> <出力MP3ベースパス(拡張子なし可)> [--max-mb 9.5] [--bitrate 16]
# 成功時は標準出力の最終行に:
#   OK<TAB><先頭出力MP3パス><TAB><先頭バイト数><TAB><総秒数><TAB><分割数>
set -u
TMP_DIR="$1"; shift
OUT_BASE="$1"; shift
OUT_BASE="${OUT_BASE%.mp3}"
MAX_MB="9.5"
BITRATE="16"
while [ $# -gt 0 ]; do
  case "$1" in
    --max-mb) MAX_MB="${2:-9.5}"; shift 2 ;;
    --bitrate) BITRATE="${2:-16}"; shift 2 ;;
    *) shift ;;
  esac
done

PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
PYBIN="$(command -v python3 || echo /usr/bin/python3)"
OUT_DIR="$(dirname "$OUT_BASE")"
LOG="$OUT_DIR/.last-audio-ingest.log"
log() { echo "[$(date '+%F %T')] $*" >>"$LOG"; }
: >"$LOG"
log "音声変換開始: tmp=$TMP_DIR out=$OUT_BASE max_mb=$MAX_MB bitrate=${BITRATE}k"
if [ -f "$TMP_DIR/capture.log" ]; then
  cat "$TMP_DIR/capture.log" >>"$LOG"
fi

SYS="$TMP_DIR/sys.pcm"
MIC="$TMP_DIR/mic.pcm"
HAS_SYS=0
HAS_MIC=0
[ -s "$SYS" ] && [ "$(stat -f%z "$SYS" 2>/dev/null || echo 0)" -ge 9600 ] && HAS_SYS=1
[ -s "$MIC" ] && [ "$(stat -f%z "$MIC" 2>/dev/null || echo 0)" -ge 9600 ] && HAS_MIC=1

if [ "$HAS_SYS" = 0 ] && [ "$HAS_MIC" = 0 ]; then
  log "音声データが空です"
  echo "録音データが空でした（画面収録とマイクの許可を確認してください）" >&2
  exit 1
fi

# 入力ピーク確認（完全無音のトラックを loudnorm しても安全だが、完全無音なら無駄な処理を省く）
SYS_PEAK=1
MIC_PEAK=1
if [ -f "$TMP_DIR/capture_meta.json" ]; then
  SYS_PEAK=$("$PYBIN" -c "import json,sys; d=json.load(open(sys.argv[1])); print(int(d.get('sys_peak',1)))" "$TMP_DIR/capture_meta.json" 2>/dev/null || echo 1)
  MIC_PEAK=$("$PYBIN" -c "import json,sys; d=json.load(open(sys.argv[1])); print(int(d.get('mic_peak',1)))" "$TMP_DIR/capture_meta.json" 2>/dev/null || echo 1)
fi
log "トラック状況: has_sys=$HAS_SYS(peak=$SYS_PEAK) has_mic=$HAS_MIC(peak=$MIC_PEAK)"

# フィルター構築:
# 自分と相手を別々に低域カット＋音量正規化（loudnormは静音部のファン音を持ち上げにくい）し、
# 合算後にソフトリミッターで音割れを防ぐ。
IN_ARGS=()
FILTER=""
if [ "$HAS_SYS" = 1 ] && [ "$HAS_MIC" = 1 ]; then
  IN_ARGS=(-f s16le -ar 48000 -ac 1 -i "$SYS" -f s16le -ar 48000 -ac 1 -i "$MIC")
  if [ "$SYS_PEAK" -gt 0 ] && [ "$MIC_PEAK" -gt 0 ]; then
    FILTER="[0:a]highpass=f=80,loudnorm=I=-18:TP=-2:LRA=11[s];[1:a]highpass=f=80,loudnorm=I=-18:TP=-2:LRA=11[m];[s][m]amix=inputs=2:duration=longest:dropout_transition=0:normalize=0,alimiter=limit=0.95[out]"
  elif [ "$MIC_PEAK" -gt 0 ]; then
    # システム音が完全無音でも長さ維持のため amix で合成（相手側はそのまま）
    FILTER="[1:a]highpass=f=80,loudnorm=I=-18:TP=-2:LRA=11[m];[0:a][m]amix=inputs=2:duration=longest:dropout_transition=0:normalize=0,alimiter=limit=0.95[out]"
  elif [ "$SYS_PEAK" -gt 0 ]; then
    FILTER="[0:a]highpass=f=80,loudnorm=I=-18:TP=-2:LRA=11[s];[s][1:a]amix=inputs=2:duration=longest:dropout_transition=0:normalize=0,alimiter=limit=0.95[out]"
  else
    FILTER="[0:a][1:a]amix=inputs=2:duration=longest:dropout_transition=0:normalize=0[out]"
  fi
elif [ "$HAS_MIC" = 1 ]; then
  IN_ARGS=(-f s16le -ar 48000 -ac 1 -i "$MIC")
  FILTER="[0:a]highpass=f=80,loudnorm=I=-18:TP=-2:LRA=11,alimiter=limit=0.95[out]"
else
  IN_ARGS=(-f s16le -ar 48000 -ac 1 -i "$SYS")
  FILTER="[0:a]highpass=f=80,loudnorm=I=-18:TP=-2:LRA=11,alimiter=limit=0.95[out]"
fi

TMP_MP3="$TMP_DIR/out.mp3"
log "MP3変換実行: bitrate=${BITRATE}k"
if ! nice -n 15 ffmpeg -nostdin -y -loglevel error "${IN_ARGS[@]}" \
    -filter_complex "$FILTER" -map "[out]" \
    -ac 1 -ar 22050 -c:a libmp3lame -b:a "${BITRATE}k" "$TMP_MP3" 2>>"$LOG"; then
  log "loudnorm付き変換に失敗。シンプルな合成で再試行"
  if [ "$HAS_SYS" = 1 ] && [ "$HAS_MIC" = 1 ]; then
    FALLBACK_FILTER="[0:a][1:a]amix=inputs=2:duration=longest:dropout_transition=0:normalize=0,alimiter=limit=0.95[out]"
  else
    FALLBACK_FILTER="[0:a]anull[out]"
  fi
  if ! nice -n 15 ffmpeg -nostdin -y -loglevel error "${IN_ARGS[@]}" \
      -filter_complex "$FALLBACK_FILTER" -map "[out]" \
      -ac 1 -ar 22050 -c:a libmp3lame -b:a "${BITRATE}k" "$TMP_MP3" 2>>"$LOG"; then
    echo "音声の軽量化に失敗しました（詳細: $LOG）" >&2
    exit 1
  fi
fi

BYTES=$(stat -f%z "$TMP_MP3" 2>/dev/null || echo 0)
DUR=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$TMP_MP3" 2>/dev/null | cut -d. -f1)
DUR=${DUR:-0}
LIMIT_BYTES=$("$PYBIN" -c "import sys; print(int(float(sys.argv[1]) * 1024 * 1024))" "$MAX_MB" 2>/dev/null || echo 9961472)
log "変換完了: bytes=$BYTES dur=${DUR}s limit=$LIMIT_BYTES"

mkdir -p "$OUT_DIR"
PARTS=1
FINAL_FIRST="${OUT_BASE}.mp3"

if [ "$BYTES" -le "$LIMIT_BYTES" ]; then
  mv -f "$TMP_MP3" "$FINAL_FIRST"
  FIRST_BYTES="$BYTES"
else
  # 上限超過時は音質を落とさず上限の約90%単位の秒数で無劣化分割する（16k MP3・9.5MBなら約72分ごと）
  SEG_SEC=$("$PYBIN" -c "
import sys
b = max(1, int(sys.argv[1]))
d = max(1, int(sys.argv[2]))
lim = max(1, int(sys.argv[3]))
bps = b / d
print(max(2, int((lim * 0.90) / bps)))
" "$BYTES" "$DUR" "$LIMIT_BYTES" 2>/dev/null || echo 4300)
  log "上限超過のため自動分割を実行（${SEG_SEC}秒単位）"
  SEG_DIR="$TMP_DIR/parts"
  mkdir -p "$SEG_DIR"
  if nice -n 15 ffmpeg -nostdin -y -loglevel error -i "$TMP_MP3" \
      -f segment -segment_time "$SEG_SEC" -c copy -reset_timestamps 1 \
      "$SEG_DIR/part_%02d.mp3" 2>>"$LOG"; then
    IDX=0
    for pf in "$SEG_DIR"/part_*.mp3; do
      [ -f "$pf" ] || continue
      IDX=$((IDX + 1))
      DEST="${OUT_BASE}_part${IDX}.mp3"
      mv -f "$pf" "$DEST"
      if [ "$IDX" -eq 1 ]; then
        FINAL_FIRST="$DEST"
        FIRST_BYTES=$(stat -f%z "$DEST" 2>/dev/null || echo 0)
      fi
    done
    PARTS="$IDX"
    if [ "$PARTS" -eq 0 ]; then
      mv -f "$TMP_MP3" "$FINAL_FIRST"
      FIRST_BYTES="$BYTES"
      PARTS=1
    fi
  else
    mv -f "$TMP_MP3" "$FINAL_FIRST"
    FIRST_BYTES="$BYTES"
    PARTS=1
  fi
fi

rm -rf "$TMP_DIR"
log "完了: first=$FINAL_FIRST bytes=$FIRST_BYTES dur=${DUR}s parts=$PARTS"
printf 'OK\t%s\t%s\t%s\t%s\n' "$FINAL_FIRST" "$FIRST_BYTES" "$DUR" "$PARTS"
