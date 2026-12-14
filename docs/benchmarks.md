# Synthetic motion and input benchmarks

For #42, #66 and #68. Use one isolated test desktop, a synthetic account, a clean background and a physical phone. Disable notifications and clipboard sync. Keep real desktops, terminal output and identifying metadata out of recordings. The probe cannot detect synthetic content. Enable it only for this test.

## Prepare

Build the app in Release with a development signature. In the Xcode scheme's Run environment set `PG_PERF=synthetic` for the test launch only. Capture only console lines containing `PG_PERF `. Use one active session and one trial per log. Disconnect to flush the last tap and partial window. Remove the environment variable after testing.

On the test Mac running macOS 14 or newer, from the repo root:

```sh
swiftc scripts/qa/motion_fixture.swift -o /tmp/pgmotion
python3 scripts/qa/summarize_probe.py --self-test
python3 -B scripts/qa/test_summarize_probe.py
python3 -B scripts/qa/test_tap_report.py
```

## Motion

1. Connect and let the display settle. Run `/tmp/pgmotion drag` for a moving test window, then separately run `/tmp/pgmotion small` for a smaller window. Each ends after 30 seconds. Record the source move rate. An overloaded source can invalidate the comparison. The fixture moves its own window, with size capped to fit the screen.
2. Keep the probe windows covering the motion interval only. Record the actual sampled duration. The fixture and probe clocks are independent. Exclude start and end windows that straddle a transition and apply the same rule to both builds.
3. Repeat each workload three times per available negotiated framebuffer resolution at 1920×1080, 2560×1440 and 3840×2160. Record actual sizes, including any adjustments. Keep the phone zoom and route fixed.
4. Add a dual-4K run under the same conditions. Keep the moving window on the same display and record its size, arrangement and scaling. The negotiated desktop might be 7680×2160 side by side, 3840×4320 stacked, or a different size. Use the actual dimensions in `PG_PERF window` records with nonzero regions. A server exporting one monitor is a single-display run.
5. Save the complete interior probe windows and the corresponding single `PG_FIXTURE` output line together in each trial log. Retain idle windows. Run `python3 scripts/qa/summarize_probe.py < trial.log` for a single log, including older builds.

### Three-trial comparison

Run this command separately per build, resolution, route and workload, using the tested commit. This example assumes three side-by-side dual-4K drag trials. Supply `--visible-changes N1 N2 N3` only when you have counted distinct changes on video over the exact sampled intervals. Otherwise the JSON reports null for visible changes.

```sh
python3 scripts/qa/summarize_probe.py --motion trial1.log trial2.log trial3.log \
  --build "$(git rev-parse HEAD)" --route lan --workload drag --size 7680x2160
```

Use `lan`, `tailscale` or `remote` and `drag` or `small`. Check that the labels match all three trials, and do not combine hardware, OS or power configurations. The report includes individual trials and medians. Motion mode requires logs with pixel counters, a 30-second source run ending before 31 seconds, and at least 27 seconds of interior samples to allow trimming both partial edges. A resize or mismatch against the expected resolution invalidates the run. Record failed trials separately before repeating. A trial with no incoming regions cannot establish resolution and must be reported as failed.

Pixels per second sum decoded region areas, counting overlapping updates each time. This distinguishes many small updates from large refreshes. It cannot determine unique changed pixels, compressed bytes or decode time.

Regions are engine callbacks, not server frames. Draws count canvas updates. Opportunities count display ticks with one or more new draws since the prior tick, an upper-level proxy for displayed changes. Verify actual visible changes using high-speed video. Stalls count callback gaps over 1.5 display intervals, not network stalls. Draw p95 measures CPU work between draw hooks, excluding GPU completion. The summary reports the worst per-window p95, not a whole-trial percentile. A value of -1 means no sample.

## Input

Run `/tmp/pgmotion tap` on the synthetic Mac. Each mouse-down toggles the target color. Quit with Command-Q on that Mac. Use the same phone, OS, power state, framebuffer and zoom for both builds. Record **100 ordinary finger taps per row per build** in separate sessions. Use `tailscale` for a remote Tailscale path or `remote` for another protected remote route. Verify the route independently.

| Mode | LAN | Remote |
| --- | --- | --- |
| Touch | 100 | 100 |
| Trackpad | 100 | 100 |

Select the mode before connecting. Keep the target foregrounded. Touch inside it in Touch mode and position the pointer inside it in Trackpad mode. Leave at least two seconds between taps, allowing the previous response to settle. Use a separate run for double taps, drags, hardware pointers and intentional cancellation. Wait for the last response before disconnecting. Keep the entire probe log from `PG_PERF start` through `PG_PERF stop`.

### Record and score visible feedback locally

1. Mount a second camera so the finger, feedback ring and target on the phone display are visible together. Use a known constant capture rate, preferably 240 fps. Check for dropped frames and use the original capture rate even when playback is slower. Keep recordings local.
2. Step through the recording. Set frame zero for each attempt to the first frame showing finger separation. Record frame offsets to the first visible local ring and first changed remote target color **on the phone**. A same-frame response is 0. Leave an obscured or missing local response blank. At 240 fps one frame is about 4.17 ms. Include that uncertainty when comparing runs.
3. Create a CSV with one row per physical attempt numbered 1–100. Count a single intended change within two seconds as `ok`. Use `timeout` for no change by that deadline, `miss` for a known miss, `duplicate` for multiple changes, `unintended` for another action and `unclear` when the recording cannot establish the outcome. Leave remote frames blank for every outcome except `ok`. Check pointer events separately when rapid changes could cancel each other between video frames.

Example of the first three rows of a synthetic scoring file

```csv
tap,local_frames,remote_frames,outcome
1,2,18,ok
2,3,,timeout
3,,,unclear
```

Run once per mode, route and build. Use the SHA of the installed build and the actual camera rate.

```sh
python3 -B scripts/qa/tap_report.py touch-lan.log --build "$(git rev-parse HEAD)" \
  --mode touch --route lan --video touch-lan.csv --fps 240
```

Omit both video options for a probe-only diagnostic. The JSON then reports `video` as null. A count other than 100 probe records prints diagnostics and exits unsuccessfully. Preserve the failed run and investigate. Counts alone cannot prove alignment because the log has no video frame IDs. Verify the operator-supplied build, mode and route labels separately.

### Interpret the timings

The probe uses `CACurrentMediaTime` from the recognizer's finger-up callback to animation scheduling, mouse-down enqueue and mouse-up enqueue. Touch queues both events synchronously. Trackpad can hold the release for dragging. These hooks exclude earlier OS input delay and cannot confirm display presentation, network delivery or a successful click.

Each stage reports sample count, median, nearest-rank p95 and worst in milliseconds. Cancelled records are excluded. A missing stage reduces only that stage's sample count. The video report converts frame offsets to milliseconds and summarizes observed local feedback independently of remote success. Only successful actions contribute to visible remote latency. Report the outcome counts alongside the timings. Probe errors and video errors can describe the same attempt, so keep them separate. Use the [performance standards](performance-standards.md) to compare baseline and candidate under matched conditions.

## Results to attach

- Commit, engine revision, build type, device and OS, remote hardware, framebuffer, route class, thermal state and synthetic workload.
- Per motion trial, source moves per second, incoming regions per second, draws per second, display opportunities per second, visible changes per second, stalls and worst window draw p95.
- Per tap trial, sample count, median, p95, maximum, missing and cancelled samples, video timings and incorrect actions.
- Compare baseline and candidate under identical conditions. Mark unavailable measurements explicitly. No physical-device results are implied by the fixture or its self-test.
