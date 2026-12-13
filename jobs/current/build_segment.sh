#!/usr/bin/env bash
# Smoke-test segment: synthetic test pattern + sine tone, no assets needed.
# Honours SEG_INDEX/SEG_START/SEG_END/SEG_OUT from render_segment.sh.
set -euo pipefail

SEG_DUR="$(python3 -c "print(f'{$SEG_END - $SEG_START:.4f}')")"
# Different tone per segment so the merged audio proves segment order.
FREQ=$((440 + SEG_INDEX * 110))

ffmpeg -v error -y \
  -f lavfi -i "testsrc2=size=1080x1920:rate=30:duration=${SEG_DUR}" \
  -f lavfi -i "sine=frequency=${FREQ}:sample_rate=48000:duration=${SEG_DUR}" \
  -vf "drawtext=text='SMOKE SEG ${SEG_INDEX}':fontsize=96:fontcolor=white:borderw=4:x=(w-text_w)/2:y=(h-text_h)/2" \
  -c:v libx264 -pix_fmt yuv420p -r 30 -crf 20 -preset veryfast \
  -c:a aac -b:a 128k -shortest -movflags +faststart \
  "$SEG_OUT"

echo "Smoke segment $SEG_INDEX (${SEG_START}s-${SEG_END}s, ${FREQ}Hz) -> $SEG_OUT"
