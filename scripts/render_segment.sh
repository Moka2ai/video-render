#!/usr/bin/env bash
# Render ONE segment of a job on a GitHub Actions runner.
#
# Environment (set by render.yml):
#   JOB_JSON      path to job.json, relative to repo root
#   SEG_INDEX     segment number (0-based)
#   SEG_START     segment start, seconds
#   SEG_END       segment end, seconds
#   SEG_START_FRAME / SEG_END_FRAME   frame range [start, end)
#   OUT_DIR       directory for the segment output (default: out)
#
# Output: $OUT_DIR/segment_<NNN>.mp4  (video-only unless audio_mode=segment)
#
# Job types:
#   ffmpeg  - either job.ffmpeg.script (a project build script that honours
#             the SEG_* env vars and writes $SEG_OUT), or a simple slice of
#             job.ffmpeg.input with optional job.ffmpeg.filter.
#   threejs - runs `node <entry>` inside job.threejs.dir with the SEG_* env
#             vars; the entry must render frames [SEG_START_FRAME,
#             SEG_END_FRAME) and write the segment mp4 to $SEG_OUT.
set -euo pipefail

JOB_JSON="${JOB_JSON:?JOB_JSON not set}"
SEG_INDEX="${SEG_INDEX:?SEG_INDEX not set}"
SEG_START="${SEG_START:?SEG_START not set}"
SEG_END="${SEG_END:?SEG_END not set}"
OUT_DIR="${OUT_DIR:-out}"
mkdir -p "$OUT_DIR"

# Warm the pip/npm caches so setup-python/setup-node post steps can save
# them. Their cache-save fails the whole job if the cache dir never existed
# (pip/npm never ran) — that killed smoke run #2 after segments uploaded.
# Harmless if pip/npm are missing; never fails the render.
mkdir -p ~/.cache/pip ~/.npm 2>/dev/null || true
if command -v python3 >/dev/null 2>&1; then
  python3 -m pip install -q --disable-pip-version-check packaging \
    >/dev/null 2>&1 || true
  mkdir -p "$(python3 -m pip cache dir 2>/dev/null || echo ~/.cache/pip)" \
    2>/dev/null || true
fi
printf -v SEG_OUT '%s/segment_%03d.mp4' "$OUT_DIR" "$SEG_INDEX"
export SEG_OUT SEG_START SEG_END SEG_INDEX
export SEG_START_FRAME="${SEG_START_FRAME:-0}"
export SEG_END_FRAME="${SEG_END_FRAME:-0}"

# Read job fields with python (always present on runners).
eval "$(python3 - "$JOB_JSON" <<'PY'
import json, shlex, sys
job = json.load(open(sys.argv[1], encoding="utf-8"))
def emit(k, v):
    print(f"{k}={shlex.quote(str(v))}")
emit("JOB_TYPE", job["type"])
emit("FPS", job.get("fps", 24))
emit("WIDTH", job.get("width", 1080))
emit("HEIGHT", job.get("height", 1920))
enc = job.get("encode", {})
emit("CRF", enc.get("crf", 18))
emit("PRESET", enc.get("preset", "medium"))
ff = job.get("ffmpeg", {})
emit("FF_SCRIPT", ff.get("script", ""))
emit("FF_INPUT", ff.get("input", ""))
emit("FF_FILTER", ff.get("filter", ""))
tj = job.get("threejs", {})
emit("TJ_DIR", tj.get("dir", ""))
emit("TJ_ENTRY", tj.get("entry", "capture.mjs"))
emit("AUDIO_MODE", job.get("audio", {}).get("mode", "merge"))
PY
)"

SEG_DUR="$(python3 -c "print(f'{$SEG_END - $SEG_START:.4f}')")"
echo "Segment $SEG_INDEX: ${SEG_START}s -> ${SEG_END}s (${SEG_DUR}s), type=$JOB_TYPE"

encode_args=(-c:v libx264 -pix_fmt yuv420p -r "$FPS"
             -crf "$CRF" -preset "$PRESET" -movflags +faststart)

case "$JOB_TYPE" in
  ffmpeg)
    if [[ -n "$FF_SCRIPT" ]]; then
      # Project build script: full control (phonk edits, captions, ...).
      # It must write the finished segment to $SEG_OUT using SEG_* vars.
      bash "$FF_SCRIPT"
    elif [[ -n "$FF_INPUT" ]]; then
      # Simple slice (+ optional filter) of one input video.
      filter_args=()
      [[ -n "$FF_FILTER" ]] && filter_args=(-vf "$FF_FILTER")
      audio_args=(-an)
      [[ "$AUDIO_MODE" == "segment" ]] && audio_args=(-c:a aac -b:a 192k)
      ffmpeg -v error -y -ss "$SEG_START" -t "$SEG_DUR" -i "$FF_INPUT" \
        "${filter_args[@]}" "${encode_args[@]}" "${audio_args[@]}" "$SEG_OUT"
    else
      echo "ffmpeg job needs ffmpeg.script or ffmpeg.input" >&2; exit 1
    fi
    ;;
  threejs)
    [[ -n "$TJ_DIR" ]] || { echo "threejs job needs threejs.dir" >&2; exit 1; }
    # The capture entry reads SEG_START_FRAME/SEG_END_FRAME/SEG_OUT from env.
    (cd "$TJ_DIR" && node "$TJ_ENTRY")
    ;;
  *)
    echo "unknown job type: $JOB_TYPE" >&2; exit 1 ;;
esac

[[ -s "$SEG_OUT" ]] || { echo "segment output missing: $SEG_OUT" >&2; exit 1; }
ffprobe -v error -show_entries format=duration,size -of compact "$SEG_OUT"
echo "Done: $SEG_OUT"
