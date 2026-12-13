#!/usr/bin/env bash
# Merge segment_*.mp4 files into the final video and mux audio.
#
# Environment:
#   JOB_JSON   path to job.json
#   SEG_DIR    directory containing segment_*.mp4 (default: segments)
#   OUT_DIR    output directory (default: out)
set -euo pipefail

JOB_JSON="${JOB_JSON:?JOB_JSON not set}"
SEG_DIR="${SEG_DIR:-segments}"
OUT_DIR="${OUT_DIR:-out}"
mkdir -p "$OUT_DIR"

eval "$(python3 - "$JOB_JSON" <<'PY'
import json, shlex, sys
job = json.load(open(sys.argv[1], encoding="utf-8"))
def emit(k, v):
    print(f"{k}={shlex.quote(str(v))}")
emit("OUTPUT", job.get("output", "final.mp4"))
audio = job.get("audio", {})
emit("AUDIO_FILE", audio.get("file", ""))
emit("AUDIO_MODE", audio.get("mode", "merge"))
emit("LOUDNORM", "1" if audio.get("loudnorm") else "")
enc = job.get("encode", {})
emit("CRF", enc.get("crf", 18))
emit("PRESET", enc.get("preset", "medium"))
PY
)"

FINAL="$OUT_DIR/$OUTPUT"
LIST="$(mktemp)"
# Numeric sort so segment_010 comes after segment_009.
find "$SEG_DIR" -name 'segment_*.mp4' | sort -t_ -k2 -n \
  | while IFS= read -r f; do printf "file '%s'\n" "$(realpath "$f")"; done > "$LIST"
count="$(wc -l < "$LIST")"
[[ "$count" -gt 0 ]] || { echo "no segments found in $SEG_DIR" >&2; exit 1; }
echo "Merging $count segments -> $FINAL"
cat "$LIST"

audio_args=()
inputs=(-f concat -safe 0 -i "$LIST")
if [[ "$AUDIO_MODE" == "merge" && -n "$AUDIO_FILE" ]]; then
  inputs+=(-i "$AUDIO_FILE")
  afilter=""
  [[ -n "$LOUDNORM" ]] && afilter="loudnorm=I=-14:TP=-1.5:LRA=11"
  audio_args=(-map 0:v -map 1:a -c:a aac -b:a 192k -shortest)
  [[ -n "$afilter" ]] && audio_args+=(-af "$afilter")
elif [[ "$AUDIO_MODE" == "segment" ]]; then
  audio_args=(-c:a copy)
else
  audio_args=(-an)
fi

# Fast path: stream-copy concat (segments share codec params).
# Fall back to re-encode if copy fails (mismatched params).
if ! ffmpeg -v error -y "${inputs[@]}" -c:v copy "${audio_args[@]}" \
      -movflags +faststart "$FINAL"; then
  echo "Stream-copy concat failed; re-encoding." >&2
  ffmpeg -v error -y "${inputs[@]}" -c:v libx264 -pix_fmt yuv420p \
    -crf "$CRF" -preset "$PRESET" "${audio_args[@]}" \
    -movflags +faststart "$FINAL"
fi

ffprobe -v error -show_entries format=duration,size \
  -show_entries stream=codec_type,width,height -of compact "$FINAL"
echo "Final: $FINAL"
