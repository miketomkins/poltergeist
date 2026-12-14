"""Summarize one isolated hour of synthetic Screen Sharing. Output only statistics."""
import argparse
import csv
import json
import math
from pathlib import Path
import sys

from summarize_probe import numbers

THERMAL = ("nominal", "fair", "serious", "critical")


def resource_summary(lines):
    rows = csv.reader(lines, strict=True)
    if next(rows, None) != ["minute", "memory_mib", "thermal", "battery_pct"]:
        raise ValueError
    memory, battery, thermal = [], [], []
    for minute, footprint, state, charge in rows:
        if int(minute) != len(memory) or state not in THERMAL:
            raise ValueError
        value, level = float(footprint), float(charge)
        if not math.isfinite(value) or value <= 0 or not 0 <= level <= 100:
            raise ValueError
        memory.append(value)
        thermal.append(state)
        battery.append(level)
    if len(memory) != 61:
        raise ValueError
    return {
        "sampled_peak_mib": max(memory), "ending_mib": memory[-1],
        "growth_mib": memory[-1] - memory[0],
        "battery_change_points": battery[-1] - battery[0],
        "thermal_samples": {state: thermal.count(state) for state in THERMAL},
        "ending_thermal": thermal[-1],
    }


def probe_windows(lines):
    started = stopped = False
    size = None
    elapsed = 0.0
    for line in lines:
        _, marker, record = line.partition("PG_PERF ")
        if not marker:
            continue
        kind, _, fields = record.strip().partition(" ")
        if stopped:
            raise ValueError
        if kind == "start" and not started:
            started = True
        elif not started:
            raise ValueError
        elif kind == "stop":
            stopped = True
        elif kind == "window":
            w = numbers(fields)
            for key in ("regions", "draws", "opportunities", "stalls", "width", "height"):
                if not w[key].is_integer() or w[key] < 0:
                    raise ValueError
            if w["seconds"] <= 0 or w["resized"]:
                raise ValueError
            if w["regions"]:
                current = int(w["width"]), int(w["height"])
                if min(current) == 0 or (size and current != size):
                    raise ValueError
                size = current
            end = elapsed + w["seconds"]
            yield elapsed, end, w
            elapsed = end
        elif kind != "tap":
            raise ValueError
    if not stopped or not size or not 3600 <= elapsed <= 3610:
        raise ValueError


def interval(windows, start, end):
    # Counts cannot be apportioned across a boundary without timestamps for each event.
    selected = [w for left, right, w in windows if left >= start and right <= end]
    seconds = sum(w["seconds"] for w in selected)
    if seconds < 597:
        raise ValueError
    result = {"seconds": seconds, "windows": len(selected)}
    for name in ("regions", "draws", "opportunities", "stalls"):
        result[name + "_per_s"] = sum(w[name] for w in selected) / seconds
    return result


def session_report(log, resources, visible=None):
    windows = list(probe_windows(log))
    active = next(w for _, _, w in windows if w["regions"])
    first = interval(windows, 0, 600)
    last = interval(windows, 3000, 3600)
    for period in (first, last):
        period["visible_changes_per_s"] = None
    if visible is not None:
        if len(visible) != 2 or min(visible) < 0:
            raise ValueError
        for period, count in zip((first, last), visible):
            period["visible_changes_per_s"] = count / 600
    return {
        "framebuffer": f"{int(active['width'])}x{int(active['height'])}",
        "logged_seconds": windows[-1][1], "first_10_min": first, "last_10_min": last,
        "opportunities_per_s_change": last["opportunities_per_s"] - first["opportunities_per_s"],
        "resources": resource_summary(resources),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("resources", type=Path)
    parser.add_argument("--visible-changes", nargs=2, type=int, metavar=("FIRST", "LAST"))
    args = parser.parse_args()
    try:
        with args.log.open(encoding="utf-8") as log, args.resources.open(encoding="utf-8", newline="") as samples:
            print(json.dumps(session_report(log, samples, args.visible_changes), indent=2, allow_nan=False))
    except (OSError, csv.Error, KeyError, ValueError, OverflowError):
        sys.exit("Invalid hour. Check lifecycle, duration, framebuffer, counters and resource samples.")
