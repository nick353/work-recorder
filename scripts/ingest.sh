#!/bin/bash
# 画面録画を 50MB 未満（既定 45MB 以内）の軽量 MP4 に変換し、一時ファイルを片付ける。
#   ingest.sh <一時フォルダ> <出力MP4パス> [--no-voice] [--max-mb 45]
# 成功時は標準出力の最終行に:
#   OK<TAB><出力MP4パス><TAB><バイト数><TAB><秒数>
set -u
TMP_DIR="$1"; shift
OUT_MP4="$1"; shift
VOICE=1
MAX_MB=4.5
while [ $# -gt 0 ]; do
  case "$1" in
    --no-voice) VOICE=0; shift ;;
    --max-mb) MAX_MB="${2:-45}"; shift 2 ;;
    *) shift ;;
  esac
done

PATH="/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:$PATH"
BASE="$(cd "$(dirname "$0")/.." && pwd)"
PY="$BASE/.venv/bin/python"
[ -x "$PY" ] || PY="$(command -v python3 || true)"
OUT_DIR="$(dirname "$OUT_MP4")"
LOG="$OUT_DIR/.last-ingest.log"

log() { echo "[$(date '+%F %T')] $*" >>"$LOG"; }
: >"$LOG"
log "変換開始: tmp=$TMP_DIR out=$OUT_MP4 voice=$VOICE max_mb=$MAX_MB"

RAW="$TMP_DIR/raw.mov"
if [ ! -s "$RAW" ]; then
  log "raw.mov が無い"
  echo "録画ファイル（raw.mov）が見つかりませんでした" >&2
  exit 1
fi

# Zero-dependency fallback: if ffmpeg is not installed (or WORKREC_FORCE_NATIVE=1),
# use the bundled native macOS AVFoundation video-shrinker binary.
SHRINKER="${WORKREC_VIDEO_SHRINKER:-$BASE/bin/video-shrinker}"
if { ! command -v ffmpeg >/dev/null 2>&1 || [ "${WORKREC_FORCE_NATIVE:-0}" = "1" ]; } && [ -x "$SHRINKER" ]; then
  log "ffmpeg 未検出のため内蔵 video-shrinker を使用: $SHRINKER"
  mkdir -p "$OUT_DIR"
  NATIVE_ARGS=(compress "$RAW" "$OUT_MP4" --max-mb "$MAX_MB")
  if [ "$VOICE" = 1 ] && [ -s "$TMP_DIR/voice.m4a" ]; then
    NATIVE_ARGS+=(--audio "$TMP_DIR/voice.m4a")
  fi
  if NATIVE_OUT=$("$SHRINKER" "${NATIVE_ARGS[@]}" 2>>"$LOG"); then
    log "内蔵圧縮完了: $NATIVE_OUT"
    rm -rf "$TMP_DIR"
    printf '%s\n' "$NATIVE_OUT"
    exit 0
  fi
  log "内蔵 video-shrinker に失敗"
  echo "動画の軽量化に失敗しました（詳細: $LOG）" >&2
  exit 1
fi

if ! command -v ffmpeg >/dev/null 2>&1; then
  echo "ffmpeg または内蔵 video-shrinker が見つかりませんでした" >&2
  exit 1
fi

# 録画の長さ（秒）を取得
VD=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$RAW" 2>>"$LOG" | head -n 1)
VD=${VD:-0}

# 音声の準備（voice.m4a が有効なときだけ合わせる）
IN=(-i "$RAW")
MAP=(-map 0:v:0)
AUDIO_KBPS=0
HAS_VOICE=0
if [ "$VOICE" = 1 ] && [ -s "$TMP_DIR/voice.m4a" ]; then
  AD=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$TMP_DIR/voice.m4a" 2>>"$LOG" | head -n 1)
  if [ -n "${AD:-}" ]; then
    HAS_VOICE=1
    # 長尺（30分超）は音声ビットレートを 32k に抑えて映像枠を広く残す
    if [ -n "$PY" ]; then
      read -r SKIP AUDIO_KBPS <<PYEOF
$("$PY" -c "
vd = float('${VD}' or 0)
ad = float('${AD}' or 0)
skip = max(0.0, round(ad - vd, 2))
ab = 32 if vd > 1800 else 64
print(skip, ab)
")
PYEOF
    else
      SKIP="0"
      AUDIO_KBPS=64
    fi
    log "音声同期: raw=${VD}s voice=${AD}s skip=${SKIP}s audio=${AUDIO_KBPS}k"
    IN+=(-ss "$SKIP" -i "$TMP_DIR/voice.m4a")
    MAP+=(-map 1:a:0)
  fi
fi

# 目標上限（MAX_MB）から 1パス目の最適パラメータを計算
if [ -n "$PY" ]; then
  read -r MAX_VK MAX_W FPS CRF LIMIT_BYTES <<PYEOF
$("$PY" -c "
max_mb = max(1.0, float('${MAX_MB}' or 4.5))
limit_bytes = int(max_mb * 1024 * 1024)
vd = max(1.0, float('${VD}' or 1))
ab = int('${AUDIO_KBPS}' or 0)
# コンテナ等の余裕を見て上限の 90% を目標総ビット数にする
target_kbps = (limit_bytes * 8 * 0.90) / (vd * 1000.0)
avail_vk = max(120, int(target_kbps - ab))
max_vk = min(3500, avail_vk)
if avail_vk >= 1200:
    max_w, fps, crf = 1920, 15, 23
elif avail_vk >= 600:
    max_w, fps, crf = 1440, 12, 26
elif avail_vk >= 300:
    max_w, fps, crf = 1280, 10, 28
else:
    max_w, fps, crf = 960, 6, 31
print(max_vk, max_w, fps, crf, limit_bytes)
")
PYEOF
else
  MAX_VK=2000; MAX_W=1440; FPS=15; CRF=28; LIMIT_BYTES=4718592
fi

AUDIO_ARGS=(-an)
if [ "$HAS_VOICE" = 1 ]; then
  AUDIO_ARGS=(-c:a aac -b:a "${AUDIO_KBPS}k" -ac 1 -shortest)
fi

TMP_OUT="$TMP_DIR/out.mp4"
log "1パス目: max_vk=${MAX_VK}k max_w=${MAX_W} fps=${FPS} crf=${CRF} limit=${LIMIT_BYTES}"
if ! nice -n 15 ffmpeg -nostdin -y -loglevel error "${IN[@]}" "${MAP[@]}" \
    -vf "fps=${FPS},scale='trunc(min(${MAX_W},iw)/2)*2':-2" \
    -c:v libx264 -preset veryfast -crf "$CRF" -maxrate "${MAX_VK}k" -bufsize "$((MAX_VK * 2))k" \
    -pix_fmt yuv420p "${AUDIO_ARGS[@]}" -movflags +faststart "$TMP_OUT" 2>>"$LOG"; then
  # 音声トラックが壊れていた場合のみ映像だけで救う
  if [ "$HAS_VOICE" = 1 ]; then
    log "音声付きで失敗。映像のみで再試行"
    if ! nice -n 15 ffmpeg -nostdin -y -loglevel error -i "$RAW" -map 0:v:0 \
        -vf "fps=${FPS},scale='trunc(min(${MAX_W},iw)/2)*2':-2" \
        -c:v libx264 -preset veryfast -crf "$CRF" -maxrate "${MAX_VK}k" -bufsize "$((MAX_VK * 2))k" \
        -pix_fmt yuv420p -an -movflags +faststart "$TMP_OUT" 2>>"$LOG"; then
      echo "動画の軽量化に失敗しました（詳細: $LOG）" >&2
      exit 1
    fi
    HAS_VOICE=0
    AUDIO_KBPS=0
    AUDIO_ARGS=(-an)
    IN=(-i "$RAW")
    MAP=(-map 0:v:0)
  else
    echo "動画の軽量化に失敗しました（詳細: $LOG）" >&2
    exit 1
  fi
fi

BYTES=$(stat -f%z "$TMP_OUT" 2>/dev/null || echo 0)
log "1パス目完了: bytes=${BYTES} limit=${LIMIT_BYTES}"

# 安全ネット: 万が一 MAX_MB を超えていたら、確実に収まるビットレートで再圧縮（最大2回）
ATTEMPT=0
while [ "$BYTES" -gt "$LIMIT_BYTES" ] && [ "$ATTEMPT" -lt 2 ]; do
  ATTEMPT=$((ATTEMPT + 1))
  if [ "$ATTEMPT" -eq 1 ]; then
    RETRY_W=960; RETRY_FPS=8; SAFETY=0.82
  else
    RETRY_W=720; RETRY_FPS=5; SAFETY=0.72
  fi
  if [ -n "$PY" ]; then
    RETRY_VK=$("$PY" -c "
vd = max(1.0, float('${VD}' or 1))
limit_b = int('${LIMIT_BYTES}')
ab = int('${AUDIO_KBPS}' or 0)
target_kbps = (limit_b * 8 * ${SAFETY}) / (vd * 1000.0)
print(max(80, int(target_kbps - ab)))
")
  else
    RETRY_VK=300
  fi
  TMP_OUT2="$TMP_DIR/out_retry_${ATTEMPT}.mp4"
  log "再圧縮(${ATTEMPT}): vk=${RETRY_VK}k w=${RETRY_W} fps=${RETRY_FPS}"
  if nice -n 15 ffmpeg -nostdin -y -loglevel error "${IN[@]}" "${MAP[@]}" \
      -vf "fps=${RETRY_FPS},scale='trunc(min(${RETRY_W},iw)/2)*2':-2" \
      -c:v libx264 -preset veryfast -b:v "${RETRY_VK}k" -maxrate "${RETRY_VK}k" -bufsize "$((RETRY_VK * 2))k" \
      -pix_fmt yuv420p "${AUDIO_ARGS[@]}" -movflags +faststart "$TMP_OUT2" 2>>"$LOG"; then
    mv -f "$TMP_OUT2" "$TMP_OUT"
    BYTES=$(stat -f%z "$TMP_OUT" 2>/dev/null || echo 0)
    log "再圧縮(${ATTEMPT})完了: bytes=${BYTES}"
  else
    log "再圧縮(${ATTEMPT})失敗"
    break
  fi
done

mkdir -p "$OUT_DIR"
mv -f "$TMP_OUT" "$OUT_MP4"
DUR=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$OUT_MP4" 2>/dev/null | cut -d. -f1)
DUR=${DUR:-0}
rm -rf "$TMP_DIR"
log "完了: out=$OUT_MP4 bytes=$BYTES dur=${DUR}s"
printf 'OK\t%s\t%s\t%s\n' "$OUT_MP4" "$BYTES" "$DUR"
