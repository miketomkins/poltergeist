"""Generated data only. No remote session, UI, or production logs required."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from summarize_probe import summarize

SOURCE = "PG_FIXTURE seconds=30 moves=1800 moves_per_second=60\n"
WINDOW = ("PG_PERF window seconds=1 regions=3 pixels=16588800 width=7680 height=2160 "
          "resized=0 draws=2 opportunities=1 stalls=1 draw_p95_ms=4\n")
IDLE = ("PG_PERF window seconds=1 regions=0 pixels=0 width=0 height=0 resized=0 "
        "draws=0 opportunities=0 stalls=0 draw_p95_ms=-1\n")


class ProbeTests(unittest.TestCase):
    def test_weighted_rate_keeps_idle_windows(self):
        summary = summarize([SOURCE, WINDOW, IDLE.replace("seconds=1", "seconds=2")])
        self.assertEqual(summary["regions_per_s"], 1)
        self.assertEqual(summary["pixels_per_s"], 5529600)
        self.assertEqual(summary["worst_window_draw_p95_ms"], 4)

    def test_reject_invalid_motion_capture(self):
        for line in ("", WINDOW * 10, WINDOW * 31, IDLE * 28,
                     WINDOW.replace("width=7680", "width=3840") * 28,
                     WINDOW.replace("resized=0", "resized=1") * 28,
                     WINDOW.replace("regions=3", "regions=nan") * 28,
                     WINDOW.replace("pixels=16588800", "pixels=-3") * 28,
                     WINDOW.replace("draw_p95_ms=4", "draw_p95_ms=-1") * 28,
                     WINDOW * 27 + IDLE.replace("pixels=0", "pixels=1"),
                     SOURCE + WINDOW * 28):
            with self.assertRaises(ValueError):
                summarize((SOURCE + line).splitlines(), (7680, 2160))

    def test_motion_requires_one_continuous_session(self):
        for boundary in ("PG_PERF stop\n", "PG_PERF start\n", "PG_PERF stop\nPG_PERF start\n"):
            lines = (SOURCE + WINDOW * 14 + boundary + WINDOW * 14).splitlines()
            with self.subTest(boundary=boundary):
                with self.assertRaises(ValueError):
                    summarize(lines, (7680, 2160))
                self.assertEqual(summarize(lines)["windows"], 28)
        single = (SOURCE + "PG_PERF start\n" + WINDOW * 28 + "PG_PERF stop\n").splitlines()
        self.assertEqual(summarize(single, (7680, 2160))["windows"], 28)

    def test_three_trial_report(self):
        with tempfile.TemporaryDirectory() as tmp:
            paths = [Path(tmp) / str(i) for i in range(3)]
            for i, path in enumerate(paths):
                path.write_text("private text\n" + SOURCE + WINDOW * (28 - i) + IDLE * i)
            command = [sys.executable, str(Path(__file__).with_name("summarize_probe.py")),
                       "--motion", *paths, "--build", "abcdabc", "--route", "lan",
                       "--workload", "drag", "--size", "7680x2160"]
            raw = subprocess.check_output(command, text=True)
            self.assertNotIn("private text", raw)
            self.assertNotIn(tmp, raw)
            report = json.loads(raw)
            self.assertIsNone(report["trials"][0]["visible_changes_per_s"])
            self.assertEqual(report["median"]["stalls"], 27)
            self.assertEqual(report["median"]["source_moves_per_s"], 60)
            raw = subprocess.check_output(command + ["--visible-changes", "560", "280", "84"], text=True)
            self.assertEqual(json.loads(raw)["median"]["visible_changes_per_s"], 10)
            paths[0].write_text("PG_PERF window seconds=private-sentinel\n")
            failed = subprocess.run(command, capture_output=True, text=True)
            self.assertNotEqual(failed.returncode, 0)
            self.assertNotIn("private-sentinel", failed.stderr + failed.stdout)


if __name__ == "__main__":
    unittest.main()
