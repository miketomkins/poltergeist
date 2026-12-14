"""Synthetic sustained-session fixtures. No device or network required."""
import io
import unittest

from session_report import session_report, resource_summary

START = "PG_PERF start\n"
STOP = "PG_PERF stop\n"
WINDOW = ("PG_PERF window seconds=1 regions=3 width=1920 height=1080 pixels=14400 "
          "resized=0 draws=2 opportunities=2 stalls=0 draw_p95_ms=1\n")
IDLE = ("PG_PERF window seconds=1 regions=0 width=0 height=0 pixels=0 "
        "resized=0 draws=0 opportunities=0 stalls=0 draw_p95_ms=-1\n")
LOG = START + WINDOW * 3000 + IDLE * 300 + WINDOW * 300 + STOP
SAMPLES = "minute,memory_mib,thermal,battery_pct\n" + "".join(
    f"{i},{500 if i == 30 else 200 + i},{'fair' if i >= 50 else 'nominal'},{90 - i // 5}\n"
    for i in range(61)
)


class SessionTests(unittest.TestCase):
    def test_includes_idle_and_keeps_visible_evidence_separate(self):
        report = session_report(io.StringIO(LOG), io.StringIO(SAMPLES), [600, 120])
        self.assertEqual(report["first_10_min"]["opportunities_per_s"], 2)
        self.assertEqual(report["last_10_min"]["visible_changes_per_s"], 0.2)
        self.assertEqual(report["opportunities_per_s_change"], -1)
        resources = report["resources"]
        self.assertEqual(resources["sampled_peak_mib"], 500)
        self.assertEqual(resources["ending_mib"], 260)
        self.assertEqual(resources["thermal_samples"]["fair"], 11)
        self.assertEqual(resources["battery_change_points"], -12)

    def test_uses_elapsed_time_and_excludes_straddling_windows(self):
        log = LOG.replace("seconds=1 ", "seconds=1.5 ", 1)
        report = session_report(io.StringIO(log), io.StringIO(SAMPLES))
        self.assertEqual(report["first_10_min"]["seconds"], 599.5)
        self.assertEqual(report["last_10_min"]["seconds"], 599)
        self.assertIsNone(report["first_10_min"]["visible_changes_per_s"])

    def test_rejects_invalid_capture(self):
        for change in (STOP + START + WINDOW, WINDOW.replace("1920", "3840"),
                       WINDOW.replace("resized=0", "resized=1"), "",
                       WINDOW.replace("stalls=0", "stalls=nan")):
            with self.assertRaises(ValueError):
                session_report(io.StringIO(LOG.replace(WINDOW, change, 1)), io.StringIO(SAMPLES))

    def test_rejects_missing_duplicate_or_invalid_resources(self):
        for samples in (SAMPLES.splitlines()[:-1], SAMPLES.replace("10,210", "9,210").splitlines(),
                        SAMPLES.replace("500", "nan").splitlines(),
                        SAMPLES.replace("nominal", "unknown").splitlines()):
            with self.assertRaises(ValueError):
                resource_summary(samples)


if __name__ == "__main__":
    unittest.main()
