#!/bin/bash
# video-distill: one command from video URL (or local file) to timestamped transcript.
# Subtitles first; whisper transcription only when no subtitles exist.
set -euo pipefail
cd "$(dirname "$0")"

usage() {
  cat <<'EOF'
Usage: ./distill.sh <video-url | local-audio-or-video-file>

Bilibili / YouTube / any yt-dlp-supported site. Subtitles (zh/ai-zh/en)
are used when available; otherwise audio is transcribed locally with
faster-whisper (GPU float16 if CUDA is usable, else CPU int8).

Output: out/<date>-<title>/{audio.*, transcript.md, meta.json}
transcript.md lines look like: [mm:ss] text

Environment:
  WHISPER_MODEL   model name or local path (default: large-v3-turbo;
                  use "small" on CPU-only machines for speed)
  WHISPER_DEVICE  cuda | cpu (default: auto-detect)
  WHISPER_LANG    language code, empty = auto (default: zh)
  OUT_DIR         output root (default: ./out)
  PYTHON          python with faster-whisper installed (default: ./.venv/bin/python if present, else python3)

Examples:
  ./distill.sh https://www.bilibili.com/video/BV1zZHEeaEwU/
  WHISPER_MODEL=small ./distill.sh ./lecture.mp4
EOF
}

case "${1:-}" in
  -h|--help|"") usage; [ -n "${1:-}" ] && exit 0 || exit 2 ;;
esac

INPUT="$1"
OUT_ROOT="${OUT_DIR:-out}"
if [ -n "${PYTHON:-}" ]; then
  PY="$PYTHON"
elif [ -x ".venv/bin/python" ]; then
  PY=".venv/bin/python"
else
  PY="python3"
fi
# pip-installed CUDA libs (nvidia-cublas-cu12 / nvidia-cudnn-cu12) if present.
# Look in ./.venv and in the venv that $PY belongs to (PYTHON may point at an
# existing venv elsewhere; its CUDA libs must be found too).
PY_BIN=$(command -v "$PY" 2>/dev/null || printf '%s' "$PY")
case "$PY_BIN" in /*) ;; *) PY_BIN="$PWD/$PY_BIN" ;; esac
PY_ROOT=$(dirname "$(dirname "$PY_BIN")")
for d in "$PWD"/.venv/lib/python*/site-packages/nvidia/cublas/lib \
         "$PWD"/.venv/lib/python*/site-packages/nvidia/cudnn/lib \
         "$PY_ROOT"/lib/python*/site-packages/nvidia/cublas/lib \
         "$PY_ROOT"/lib/python*/site-packages/nvidia/cudnn/lib; do
  [ -d "$d" ] && LD_LIBRARY_PATH="$d:${LD_LIBRARY_PATH:-}"
done
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"

T_START=$(date +%s)
DATE=$(date +%F)

if [ -f "$INPUT" ]; then
  TITLE="$(basename "$INPUT" | sed 's/\.[^.]*$//')"
  DURATION=0; VID=""; EXTRACTOR="local-file"; SOURCE_URL="$INPUT"
  SLUG=$(printf '%s' "$TITLE" | "$PY" -c '
import re,sys
s=re.sub(r"[^\w\u4e00-\u9fff]+","-",sys.stdin.read().strip()).strip("-")
print(s[:40] or "untitled")')
  DIR="$OUT_ROOT/${DATE}-${SLUG}"
  mkdir -p "$DIR"
  cp "$INPUT" "$DIR/audio.${INPUT##*.}"
  AUDIO_FILE=$(ls "$DIR"/audio.* | head -1)
  SUB_FILE=""
else
  command -v yt-dlp >/dev/null || { echo "yt-dlp not found; see README install steps" >&2; exit 1; }
  META_JSON=$(yt-dlp -j --no-playlist --no-warnings "$INPUT")
  IFS=$'\t' read -r TITLE DURATION VID EXTRACTOR <<<"$(printf '%s' "$META_JSON" | "$PY" -c '
import json,sys
d=json.load(sys.stdin)
title=(d.get("title") or "untitled").replace("\n"," ").replace("\t"," ")
print("\t".join([title, str(int(d.get("duration") or 0)), d.get("id") or "", d.get("extractor_key") or d.get("extractor") or ""]))
')"
  SOURCE_URL="$INPUT"
  SLUG=$(printf '%s' "$TITLE" | "$PY" -c '
import re,sys
s=re.sub(r"[^\w\u4e00-\u9fff]+","-",sys.stdin.read().strip()).strip("-")
print(s[:40] or "untitled")')
  DIR="$OUT_ROOT/${DATE}-${SLUG}"
  mkdir -p "$DIR"

  # subtitles first
  T0=$(date +%s)
  yt-dlp --no-playlist --no-warnings --skip-download \
    --write-subs --write-auto-subs \
    --sub-langs "zh.*,ai-zh,en.*" --sub-format "srt/vtt/best" \
    -o "$DIR/sub.%(ext)s" "$INPUT" >/dev/null 2>&1 || true
  SUB_FILE=$(ls "$DIR"/sub.*.srt "$DIR"/sub.*.vtt 2>/dev/null | head -1 || true)
  echo "subtitle_check_s=$(( $(date +%s) - T0 )) found=${SUB_FILE:-none}"

  T0=$(date +%s)
  yt-dlp --no-playlist --no-warnings -f "bestaudio/best" \
    -o "$DIR/audio.%(ext)s" "$INPUT" >/dev/null
  AUDIO_FILE=$(ls "$DIR"/audio.* | head -1)
  echo "audio_download_s=$(( $(date +%s) - T0 )) file=$AUDIO_FILE"
fi

echo "title=$TITLE"
echo "duration_s=$DURATION"
echo "dir=$PWD/$DIR"

T0=$(date +%s)
if [ -n "${SUB_FILE:-}" ]; then
  SOURCE="subtitle"
  "$PY" - "$SUB_FILE" "$DIR/transcript.md" <<'PY'
import re, sys
src, out = sys.argv[1], sys.argv[2]
text = open(src, encoding="utf-8", errors="ignore").read()
lines, cur_ts = [], None
def ts(h, m, s):
    h, m, s = int(h or 0), int(m), int(s)
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m:02d}:{s:02d}"
for raw in text.splitlines():
    line = raw.strip()
    m = re.match(r"(?:(\d+):)?(\d+):(\d+)[.,]\d+\s*-->", line)
    if m:
        cur_ts = ts(*m.groups()); continue
    if not line or line.isdigit() or line.startswith(("WEBVTT", "Kind:", "Language:")):
        continue
    line = re.sub(r"<[^>]+>", "", line)
    if cur_ts and line:
        if not lines or lines[-1] != f"[{cur_ts}] {line}":
            lines.append(f"[{cur_ts}] {line}")
open(out, "w", encoding="utf-8").write("\n".join(lines) + "\n")
print(f"subtitle_lines={len(lines)}")
PY
else
  SOURCE="whisper:$(basename "${WHISPER_MODEL:-large-v3-turbo}")"
  "$PY" transcribe.py "$AUDIO_FILE" "$DIR/transcript.md" "${WHISPER_MODEL:-large-v3-turbo}"
fi
echo "transcript_s=$(( $(date +%s) - T0 )) source=$SOURCE"

"$PY" - "$DIR/meta.json" "$TITLE" "$DURATION" "$SOURCE_URL" "$VID" "$EXTRACTOR" "$DATE" "$SOURCE" <<'PY'
import json, sys
out, title, dur, url, vid, extractor, date, source = sys.argv[1:9]
json.dump({
    "title": title, "duration_s": int(dur), "source_url": url,
    "video_id": vid, "extractor": extractor, "date": date,
    "transcript_source": source,
}, open(out, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
PY

echo "total_s=$(( $(date +%s) - T_START ))"
echo "out=$PWD/$DIR"
ls -lh "$DIR"
echo "Next: feed $DIR/transcript.md to your LLM with prompts/four-layer-distill.md"
