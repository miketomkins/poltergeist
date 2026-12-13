# Measuring responsiveness

Measure three distinct waits. A finger can get immediate local feedback while the Mac still takes time to respond. Never count a local animation as confirmation that a remote action succeeded.

## Initial goals

Use a physical reference phone, a release build, a quiet Mac and a local Wi-Fi connection. Report the 95th percentile for timed actions. These are candidate targets pending baseline measurements.

| Measurement | Start and finish | Goal |
| --- | --- | --- |
| Tap feedback | Finger up to first visible local acknowledgment | Under 50 ms |
| Click delivery to engine | Finger up to input enqueue, including gesture arbitration | Under 100 ms for an ordinary single tap |
| Remote response | Finger up to first visible changed remote test control | Under 150 ms on the reference LAN |
| Saved connection | Card tap to first usable desktop frame with saved credentials | Under 2 s |
| Window drag | Distinct remote updates presented per second during steady motion | Median of 30/s at 1080p and 15/s at 4K |

Report timeouts, errors, accidental clicks and duplicate input separately. A fast failed connection or a click sent to the wrong target fails the task.

## Reproduce the baseline

1. Record build SHA, engine revision, device and OS, remote hardware, actual framebuffer pixels, connection route and power state. Use synthetic content. Keep identifiers and network addresses out of reports.
2. Repeat the [original motion study](https://github.com/miketomkins/poltergeist/issues/42) at 1920×1080, 2560×1440 and 3840×2160 where available. Verify the negotiated size. Changing only the phone's zoom leaves the pixel workload unchanged.
3. Run three 30-second trials per resolution with the same moving window and small animation. Check the source motion rate. Count incoming updates, displayed changes, changed area and stalls. Separate decode time from main-thread drawing time.
4. Run at least 100 ordinary taps per input mode and 20 saved connections. Record sample counts, median, p95 and maximum. Use monotonic timestamps for local intervals and high-frame-rate video of a synthetic target for visible end-to-end latency. Label estimates and unavailable measurements.
5. Exercise double-click, drag, right-click, pinch, ring wake and hardware pointer input. Check the fake server's event order for missing, extra or leaked clicks.
6. Repeat the affected scenarios over a remote Tailscale route and on an older supported device. Report each environment separately. For sustained changes, compare peak memory, thermal state and battery use over an hour.

## Record a comparison

Copy this table into the issue or PR. Keep conditions fixed between runs and vary one factor at a time.

| Build and conditions | Task | Samples | Median | p95 | Worst | Input errors or failures |
| --- | --- | --- | --- | --- | --- | --- |
| Baseline | | | | | | |
| Candidate | | | | | | |

Explain the trade-off and link the test procedure. Repeat surprising results before attributing a cause. Investigate reproducible regressions before merging. The initial targets guide prioritization until measurements establish reliable release thresholds.
