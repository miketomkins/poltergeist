"""Summarize synthetic PG_PERF trials. Never echo log contents."""
import argparse
import json
import math
import re
import statistics
import sys
from pathlib import Path


def numbers(fields):
    parsed = {}
    for field in fields.split():
        key, value = field.split("=", 1)
        if key in parsed or not math.isfinite(float(value)):
            raise ValueError
        parsed[key] = float(value)
    return parsed


def summarize(lines, framebuffer=None):
    taps = []
    windows = []
    fixture = None
    session_ended = False
    for line in lines:
        if framebuffer and "PG_FIXTURE " in line:
            if fixture is not None:
                raise ValueError
            fixture = numbers(line.partition("PG_FIXTURE ")[2])
            continue
        _, marker, record = line.partition("PG_PERF ")
        if not marker:
            continue
        kind, _, fields = record.strip().partition(" ")
        # Trimming may leave outer lifecycle markers. Never join windows across a reconnect.
        if framebuffer and windows and kind in ("start", "stop"):
            session_ended = True
        if kind in ("tap", "window"):
            if session_ended:
                raise ValueError
            parsed = numbers(fields)
            (taps if kind == "tap" else windows).append(parsed)
    result = {"taps": len(taps), "windows": len(windows)}
    if windows:
        if any(w["seconds"] <= 0 for w in windows):
            raise ValueError
        seconds = sum(w["seconds"] for w in windows)
        result["seconds"] = seconds
        counters = ["regions", "draws", "opportunities", "stalls"]
        if all("pixels" in w for w in windows):
            counters.append("pixels")
        for key in counters:
            if any(w[key] < 0 or not w[key].is_integer() for w in windows):
                raise ValueError
            total = sum(w[key] for w in windows)
            result[key + "_per_s"] = total / seconds
        result["stalls"] = sum(w["stalls"] for w in windows)
        result["worst_window_draw_p95_ms"] = max(w["draw_p95_ms"] for w in windows)
    if framebuffer:
        # Reject partial captures and mismatched workloads. Keep zero-update
        # windows in the denominator even though they carry no dimensions.
        if taps or not windows or not fixture or not 30 <= fixture["seconds"] < 31:
            raise ValueError
        if not 27 <= seconds <= fixture["seconds"]:
            raise ValueError
        if fixture["moves"] <= 0 or not fixture["moves"].is_integer():
            raise ValueError
        if "pixels_per_s" not in result or not result["regions_per_s"]:
            raise ValueError
        for w in windows:
            if not w["regions"] and w["pixels"]:
                raise ValueError
            if w["draws"] and w["draw_p95_ms"] < 0:
                raise ValueError
            if w["resized"] or (w["regions"] and (w["width"], w["height"]) != framebuffer):
                raise ValueError
        result["source_moves_per_s"] = fixture["moves"] / fixture["seconds"]
    if taps:
        result["cancelled"] = sum(t["cancelled"] for t in taps)
        for key in ("ack_ms", "enqueue_ms", "release_ms"):
            values = sorted(t[key] for t in taps if t.get(key, -1) >= 0 and not t["cancelled"])
            result[key + "_missing_or_cancelled"] = len(taps) - len(values)
            if values:
                result[key + "_median"] = statistics.median(values)
                result[key + "_p95"] = values[math.ceil(0.95 * len(values)) - 1]
                result[key + "_worst"] = values[-1]
    return result


def motion_report(paths, build, route, workload, size, visible=None):
    if not re.fullmatch(r"[0-9a-f]{7,40}", build) or not re.fullmatch(r"[1-9]\d{0,4}x[1-9]\d{0,4}", size):
        raise ValueError
    framebuffer = tuple(map(int, size.split("x")))
    if len({path.resolve() for path in paths}) != 3:
        raise ValueError
    trials = []
    for i, path in enumerate(paths):
        with path.open(encoding="utf-8") as stream:
            trial = summarize(stream, framebuffer)
        trial["visible_changes_per_s"] = None
        if visible is not None:
            if visible[i] < 0:
                raise ValueError
            trial["visible_changes_per_s"] = visible[i] / trial["seconds"]
        trials.append(trial)
    return {"build": build, "route": route, "workload": workload, "framebuffer": size,
            "trials": trials, "median": {k: statistics.median(t[k] for t in trials)
                                        for k in trials[0] if trials[0][k] is not None}}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--motion", nargs=3, type=Path, help="three trimmed trial logs")
    parser.add_argument("--build", help="app commit SHA")
    parser.add_argument("--route", choices=("lan", "tailscale", "remote"))
    parser.add_argument("--workload", choices=("drag", "small"))
    parser.add_argument("--size", help="negotiated framebuffer, e.g. 7680x2160")
    parser.add_argument("--visible-changes", type=int, nargs=3, help="video counts for sampled intervals")
    args = parser.parse_args()
    if args.self_test:
        sample = summarize(["unrelated line", "PG_PERF tap ack_ms=1 enqueue_ms=5 release_ms=285 cancelled=0",
                            "PG_PERF tap ack_ms=-1 enqueue_ms=-1 cancelled=1",
                            "PG_PERF window seconds=2 regions=12 draws=10 opportunities=8 stalls=1 draw_p95_ms=4"])
        assert sample["opportunities_per_s"] == 4 and sample["stalls"] == 1
        assert sample["ack_ms_missing_or_cancelled"] == 1 and sample["enqueue_ms_p95"] == 5
        assert sample["release_ms_p95"] == 285
        print("PASS")
    elif args.motion:
        if not all((args.build, args.route, args.workload, args.size)):
            parser.error("--motion needs --build, --route, --workload and --size")
        try:
            report = motion_report(args.motion, args.build, args.route, args.workload, args.size, args.visible_changes)
            print(json.dumps(report, indent=2, allow_nan=False))
        except (OSError, KeyError, ValueError, OverflowError):
            sys.exit("Invalid motion trial. Check metadata, source line, duration, dimensions and counters.")
    else:
        try:
            summary = summarize(sys.stdin)
        except (KeyError, ValueError, OverflowError):
            sys.exit("Invalid probe sample")
        if not (summary["windows"] or summary["taps"]):
            sys.exit("No probe samples")
        for label, value in summary.items():
            print(f"{label} {value:g}")
