"""Summarize one synthetic 100-tap trial for one build, input mode and route."""
import argparse
from collections import Counter
import csv
import json
import math
from pathlib import Path
import re
import statistics
import sys

from summarize_probe import numbers

ATTEMPTS = 100
STAGES = ("ack_ms", "enqueue_ms", "release_ms")
OUTCOMES = ("ok", "miss", "timeout", "duplicate", "unintended", "unclear")


def latency(samples):
    values = sorted(samples)
    return {
        "samples": len(values),
        "median": statistics.median(values) if values else None,
        "p95": values[math.ceil(0.95 * len(values)) - 1] if values else None,
        "worst": values[-1] if values else None,
    }


def probe_summary(lines):
    taps = []
    started = stopped = False
    for line in lines:
        _, marker, record = line.partition("PG_PERF ")
        if not marker:
            continue
        kind, _, fields = record.strip().partition(" ")
        if stopped or (not started and kind != "start"):
            raise ValueError
        if kind == "start":
            if started:
                raise ValueError
            started = True
        elif kind == "stop":
            stopped = True
        elif kind == "tap":
            tap = numbers(fields)
            if tap.keys() != {*STAGES, "cancelled"} or tap["cancelled"] not in (0, 1):
                raise ValueError
            if any(tap[key] < 0 and tap[key] != -1 for key in STAGES):
                raise ValueError
            taps.append(tap)
    if not stopped or not taps:
        raise ValueError
    active = [t for t in taps if not t["cancelled"]]
    return {
        "records": len(taps),
        "missing_records": max(0, ATTEMPTS - len(taps)),
        "extra_records": max(0, len(taps) - ATTEMPTS),
        "cancelled": len(taps) - len(active),
        "incomplete": sum(any(t[k] == -1 for k in STAGES) for t in active),
        "missing_by_stage": {k: sum(t[k] == -1 for t in active) for k in STAGES},
        "timings": {k: latency(t[k] for t in active if t[k] >= 0) for k in STAGES},
    }


def video_summary(lines, fps):
    if not math.isfinite(fps) or fps <= 0:
        raise ValueError
    rows = csv.reader(lines, strict=True)
    if next(rows, None) != ["tap", "local_frames", "remote_frames", "outcome"]:
        raise ValueError
    local, remote = [], []
    counts = Counter()
    for index, (tap, ack, response, outcome) in enumerate(rows, 1):
        if tap != str(index) or outcome not in OUTCOMES:
            raise ValueError
        if any(field and not field.isdecimal() for field in (ack, response)):
            raise ValueError
        if bool(response) != (outcome == "ok"):
            raise ValueError
        counts[outcome] += 1
        if ack:
            local.append(int(ack) * 1000 / fps)
        if response:
            remote.append(int(response) * 1000 / fps)
    if sum(counts.values()) != ATTEMPTS:
        raise ValueError
    return {
        "fps": fps,
        "outcomes": {key: counts[key] for key in OUTCOMES},
        "local_unobserved": ATTEMPTS - len(local),
        "visible_local_ms": latency(local),
        "visible_remote_success_ms": latency(remote),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("--build", required=True, help="tested commit SHA")
    parser.add_argument("--mode", required=True, choices=("touch", "trackpad"))
    parser.add_argument("--route", required=True, choices=("lan", "tailscale", "remote"))
    parser.add_argument("--video", type=Path, help="CSV of frame counts from a local recording")
    parser.add_argument("--fps", type=float, help="camera capture frame rate")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{7,40}", args.build):
        parser.error("expected a commit SHA")
    if (args.video is None) != (args.fps is None):
        parser.error("supply --video and --fps together")
    try:
        with args.log.open(encoding="utf-8") as stream:
            probe = probe_summary(stream)
        video = None
        if args.video:
            with args.video.open(encoding="utf-8", newline="") as stream:
                video = video_summary(stream, args.fps)
        report = {"build": args.build, "mode": args.mode, "route": args.route,
                  "expected_attempts": ATTEMPTS, "probe": probe, "video": video}
        print(json.dumps(report, indent=2, allow_nan=False))
    except (OSError, ValueError, OverflowError, csv.Error):
        sys.exit("Invalid tap trial. Check session boundaries, timing fields and video annotations.")
    if probe["records"] != ATTEMPTS:
        sys.exit("Probe count differs from 100 attempts. Investigate before comparing timings.")


if __name__ == "__main__":
    main()
