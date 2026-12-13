"""Summarize one synthetic PG_PERF trial from stdin. No raw log lines are printed."""
import math
import statistics
import sys


def summarize(lines):
    taps = []
    windows = []
    for line in lines:
        _, marker, record = line.partition("PG_PERF ")
        if not marker:
            continue
        kind, _, fields = record.strip().partition(" ")
        if kind in ("tap", "window"):
            parsed = {k: float(v) for k, v in (field.split("=", 1) for field in fields.split())}
            (taps if kind == "tap" else windows).append(parsed)
    result = {"taps": len(taps), "windows": len(windows)}
    if windows:
        seconds = sum(w["seconds"] for w in windows)
        result["seconds"] = seconds
        for key in ("regions", "draws", "opportunities"):
            result[key + "_per_s"] = sum(w[key] for w in windows) / seconds
        result["stalls"] = sum(w["stalls"] for w in windows)
        result["worst_window_draw_p95_ms"] = max(w["draw_p95_ms"] for w in windows)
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


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sample = summarize(["unrelated line", "PG_PERF tap ack_ms=1 enqueue_ms=5 release_ms=285 cancelled=0",
                            "PG_PERF tap ack_ms=-1 enqueue_ms=-1 cancelled=1",
                            "PG_PERF window seconds=2 regions=12 draws=10 opportunities=8 stalls=1 draw_p95_ms=4"])
        assert sample["opportunities_per_s"] == 4 and sample["stalls"] == 1
        assert sample["ack_ms_missing_or_cancelled"] == 1 and sample["enqueue_ms_p95"] == 5
        assert sample["release_ms_p95"] == 285
        print("PASS")
    else:
        summary = summarize(sys.stdin)
        if not (summary["windows"] or summary["taps"]):
            sys.exit("No probe samples")
        for label, value in summary.items():
            print(f"{label} {value:g}")
