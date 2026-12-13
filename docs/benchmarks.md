# Synthetic motion and input benchmarks

For #42, #66 and #68. Use one isolated test desktop, a synthetic account, a clean background and a physical phone. Disable notifications and clipboard sync. Keep real desktops, terminal output and identifying metadata out of recordings. The probe cannot detect synthetic content. Enable it only for this test.

## Prepare

Build the app in Release with a development signature. In the Xcode scheme's Run environment set `PG_PERF=synthetic` for the test launch only. Capture only console lines containing `PG_PERF `. Use one active session and one trial per log. Disconnect to flush the last tap and partial window. Remove the environment variable after testing.

On the test Mac running macOS 14 or newer, from the repo root:

```sh
swiftc scripts/qa/motion_fixture.swift -o /tmp/pgmotion
python3 scripts/qa/summarize_probe.py --self-test
```

## Motion

1. Connect and let the display settle. Run `/tmp/pgmotion drag` for a moving test window, then separately run `/tmp/pgmotion small` for a smaller window. Each ends after 30 seconds. Record the source move rate. An overloaded source can invalidate the comparison. The fixture moves its own window, with size capped to fit the screen.
2. Keep the probe windows covering the motion interval only. Record the actual sampled duration. The fixture and probe clocks are independent. Exclude start and end windows that straddle a transition and apply the same rule to both builds.
3. Repeat each workload three times per available negotiated framebuffer resolution at 1920×1080, 2560×1440 and 3840×2160. Record actual sizes, including any adjustments. Keep the phone zoom and route fixed.
4. Run `python3 scripts/qa/summarize_probe.py < trial.log` and report each trial separately.

Regions are engine callbacks, not server frames. Draws count canvas updates. Opportunities count display ticks with one or more new draws since the prior tick, an upper-level proxy for displayed changes. Verify actual visible changes using high-speed video. Stalls count callback gaps over 1.5 display intervals, not network stalls. Draw p95 measures CPU work between draw hooks, excluding GPU completion. The summary reports the worst per-window p95, not a whole-trial percentile. A value of -1 means no sample.

## Input

Run `/tmp/pgmotion tap` on the test Mac. Each mouse-down toggles the target color. Quit the fixture with Command-Q on the Mac. Record 100 isolated taps at least one second apart in each mode on LAN and again over a remote route. Aim inside the target, including with the remote pointer in Trackpad mode. Keep the fixture active. Test double taps, drags and cancellation separately.

Summarize each mode and route independently. Probe tap times are milliseconds from the app's finger-up hook to local acknowledgment and the enqueue of mouse-down and mouse-up separately (Touch enqueues both in one synchronous call), measured with CACurrentMediaTime. Missing or cancelled stages stay separate. These timings exclude physical display delay. Film the finger and device together at a known frame rate. Count video frames from release to visible local feedback and to the first remote color change, then multiply by 1000 and divide by frames per second. Record missing, duplicate or unintended actions manually. Match video count against probe count and investigate gaps before interpreting percentiles.

## Results to attach

- Commit, engine revision, build type, device and OS, remote hardware, framebuffer, route class, thermal state and synthetic workload.
- Per motion trial, source moves per second, incoming regions per second, draws per second, display opportunities per second, visible changes per second, stalls and worst window draw p95.
- Per tap trial, sample count, median, p95, maximum, missing and cancelled samples, video timings and incorrect actions.
- Compare baseline and candidate under identical conditions. Mark unavailable measurements explicitly. No physical-device results are implied by the fixture or its self-test.
