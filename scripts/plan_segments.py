#!/usr/bin/env python3
"""Plan render segments from a job.json and emit a GitHub Actions matrix.

Usage:
    plan_segments.py <job.json> [--segments N]

Prints a JSON object: {"include": [ {index, start, end, start_frame,
end_frame}, ... ]} suitable for `strategy.matrix: ${{ fromJSON(...) }}`.
Also writes job meta (name/type/output) to $GITHUB_OUTPUT when available.
"""
import argparse
import json
import math
import os
import sys

MAX_SEGMENTS = 20  # free-plan concurrent job limit; more would just queue


def plan(job: dict, override: int | None) -> list[dict]:
    duration = float(job["duration"])
    fps = float(job.get("fps", 24))
    if override:
        n = override
    elif job.get("segments"):
        n = int(job["segments"])
    elif job.get("segment_seconds"):
        n = math.ceil(duration / float(job["segment_seconds"]))
    else:
        n = max(1, math.ceil(duration / 10))
    n = max(1, min(n, MAX_SEGMENTS))

    total_frames = int(round(duration * fps))
    # Split on frame boundaries so segments join seamlessly.
    bounds = [round(i * total_frames / n) for i in range(n + 1)]
    segments = []
    for i in range(n):
        sf, ef = bounds[i], bounds[i + 1]
        segments.append({
            "index": i,
            "start": round(sf / fps, 4),
            "end": round(ef / fps, 4),
            "start_frame": sf,
            "end_frame": ef,
        })
    return segments


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("job_json")
    ap.add_argument("--segments", type=int, default=0)
    args = ap.parse_args()

    with open(args.job_json, encoding="utf-8") as fh:
        job = json.load(fh)

    for key in ("name", "type", "duration"):
        if key not in job:
            print(f"job.json missing required key: {key}", file=sys.stderr)
            return 1
    if job["type"] not in ("ffmpeg", "threejs"):
        print(f"unknown job type: {job['type']}", file=sys.stderr)
        return 1

    segments = plan(job, args.segments or None)
    matrix = {"include": segments}
    print(json.dumps(matrix))

    gh_out = os.environ.get("GITHUB_OUTPUT")
    if gh_out:
        with open(gh_out, "a", encoding="utf-8") as fh:
            fh.write(f"matrix={json.dumps(matrix)}\n")
            fh.write(f"job_name={job['name']}\n")
            fh.write(f"job_type={job['type']}\n")
            fh.write(f"output={job.get('output', 'final.mp4')}\n")
            fh.write(f"segment_count={len(segments)}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
