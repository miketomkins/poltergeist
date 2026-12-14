"""Synthetic test data only. No camera, desktop or connected device needed."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from tap_report import probe_summary, video_summary

START = "PG_PERF start\n"
STOP = "PG_PERF stop\n"
TAP = "PG_PERF tap ack_ms=1 enqueue_ms=4 release_ms=284 cancelled=0\n"
LOG = START + TAP * 100 + STOP
CSV = "tap,local_frames,remote_frames,outcome\n" + "".join(
    f"{i},2,{i},ok\n" for i in range(1, 101))


class TapTests(unittest.TestCase):
    def test_probe_counts_missing_and_cancelled_separately(self):
        log = START + TAP * 98 + TAP.replace("ack_ms=1", "ack_ms=-1") + TAP.replace(
            "cancelled=0", "cancelled=1") + STOP
        probe = probe_summary(log.splitlines())
        self.assertEqual(probe["cancelled"], 1)
        self.assertEqual(probe["incomplete"], 1)
        self.assertEqual(probe["missing_by_stage"]["ack_ms"], 1)
        self.assertEqual(probe["timings"]["ack_ms"]["samples"], 98)
        self.assertEqual(probe["timings"]["release_ms"]["samples"], 99)
        self.assertEqual(probe["timings"]["enqueue_ms"]["median"], 4)

    def test_reject_broken_session_and_invalid_values(self):
        for log in (TAP, START + TAP, START + STOP, LOG + LOG, LOG + TAP,
                    LOG.replace("ack_ms=1", "ack_ms=nan"),
                    LOG.replace("ack_ms=1", "ack_ms=-2"),
                    LOG.replace("release_ms=284", "ack_ms=2"),
                    LOG.replace("cancelled=0", "cancelled=2")):
            with self.assertRaises(ValueError):
                probe_summary(log.splitlines())

    def test_frame_intervals(self):
        video = video_summary(CSV.splitlines(), 200)
        self.assertEqual(video["visible_local_ms"]["median"], 10)
        self.assertEqual(video["visible_remote_success_ms"],
                         {"samples": 100, "median": 252.5, "p95": 475, "worst": 500})
        errors = CSV.replace(",2,1,ok", ",,,timeout").replace(",2,2,ok", ",0,,duplicate")
        video = video_summary(errors.splitlines(), 200)
        self.assertEqual(video["visible_remote_success_ms"]["samples"], 98)
        self.assertEqual(video["outcomes"]["duplicate"], 1)
        self.assertEqual(video["outcomes"]["timeout"], 1)
        self.assertEqual(video["local_unobserved"], 1)

    def test_unobserved_response_has_no_percentile(self):
        rows = [CSV.splitlines()[0]] + [f"{i},,,miss" for i in range(1, 101)]
        result = video_summary(rows, 240)
        self.assertIsNone(result["visible_remote_success_ms"]["p95"])
        self.assertIsNone(result["visible_local_ms"]["worst"])

    def test_reject_incomplete_or_inconsistent_video(self):
        for data, fps in [(CSV, 0), (CSV, float("nan")), (CSV, float("inf")),
                          (CSV.replace("1,2,1,ok", "1,2,1,miss"), 240),
                          (CSV.replace("1,2,1,ok", "1,2,,ok"), 240),
                          (CSV.replace("1,2,1,ok", "2,-1,1,ok"), 240),
                          (CSV.replace("1,2,1,ok", "1,-1,1,ok"), 240),
                          (CSV.replace("1,2,1,ok\n", ""), 240),
                          (CSV.replace("100,2,100,ok\n", ""), 240)]:
            with self.assertRaises(ValueError):
                video_summary(data.splitlines(), fps)

    def test_cli_keeps_trials_separate_and_never_echoes_logs(self):
        with tempfile.TemporaryDirectory() as folder:
            log, csv = Path(folder) / "trial.log", Path(folder) / "video.csv"
            command = [sys.executable, "-B", str(Path(__file__).with_name("tap_report.py")),
                       log, "--build", "abcd123"]
            log.write_text("private-sentinel\n" + LOG)
            csv.write_text(CSV)
            for mode in ("touch", "trackpad"):
                for route in ("lan", "tailscale"):
                    args = command + ["--mode", mode, "--route", route]
                    raw = subprocess.check_output(args, text=True)
                    self.assertNotIn("private-sentinel", raw)
                    self.assertNotIn(folder, raw)
                    result = json.loads(raw)
                    self.assertEqual((result["mode"], result["route"]), (mode, route))
                    self.assertIsNone(result["video"])
            with_video = args + ["--video", csv, "--fps", "240"]
            self.assertEqual(json.loads(subprocess.check_output(with_video, text=True))
                             ["video"]["outcomes"]["ok"], 100)
            csv.write_text("private-sentinel")
            error = subprocess.run(with_video, capture_output=True, text=True)
            self.assertNotEqual(error.returncode, 0)
            self.assertNotIn("private-sentinel", error.stdout + error.stderr)
            for count, key in ((99, "missing_records"), (101, "extra_records")):
                log.write_text(START + TAP * count + STOP)
                error = subprocess.run(args, capture_output=True, text=True)
                self.assertNotEqual(error.returncode, 0)
                self.assertEqual(json.loads(error.stdout)["probe"][key], 1)


if __name__ == "__main__":
    unittest.main()
