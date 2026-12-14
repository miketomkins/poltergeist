# Screen Sharing performance trials

**Decision pending device evidence.** Keep the existing renderer and default encoding. These procedures and the offline report contain no device results. Follow [measurement standards](performance-standards.md) and [synthetic fixture setup](benchmarks.md). Use synthetic accounts and scenes only. Disable notifications and clipboard sync. Keep logs, traces and videos local and publish only sanitized numbers.

Record app SHA, engine revision, OS, device model, Mac model, negotiated framebuffer dimensions, zoom, route, power mode, brightness and display refresh rate. For each comparison alternate baseline and candidate order. Keep the server, source move rate and workload fixed. Separate LAN and remote Tailscale runs, current and older supported devices, and each resolution. For short motion trials run three 30-second repetitions per workload at each available 1080p, 1440p, 4K and dual-4K size. Record unavailable combinations and failures.

## Encoding study (#70, #14)

[RemoteSession](../App/Session/RemoteSession.swift) requests 24-bit color with default encodings. Verify actual pixel format and rectangle encodings using aggregate server counters. A preferred setting alone cannot establish negotiation. Repeat each row with a fixed high-contrast card showing 100 seeded characters at 9, 11 and 13 points, then with the small and drag workloads.

| Trial | Change from baseline | Record per route |
| --- | --- | --- |
| Default | None | Actual depth, encoding mix, incoming bytes/s and decode p95 |
| Depth | One mutually supported alternate depth | Same metrics, plus color artifacts and transcription errors per size |
| Encoding | One mutually supported alternate encoding at default depth | Same metrics and errors, including any server fallback |

Use a development-only harness with the pinned engine. Sample incoming byte deltas at the same transport boundary and measure decoder duration around actual decoding. Mark missing counters unavailable. Count distinct visible changes from video. Have a reader transcribe each card at fixed zoom before comparing against the answer key. Record missing glyphs and wrong characters separately.

For #14, recommend an option only if repeated measurements show a benefit with acceptable legibility and no input or connection regression. Document unsupported pairs and restrict fallback to the existing default settings with the same authentication policy. Leave the option off if results are mixed or negotiation cannot be verified.

## Scheduling and drawing (#72, #42)

Publish the baseline before selecting a renderer. The [engine delegate](../App/Session/RemoteSession.swift) unions dirty regions and schedules main-queue callbacks at most about 60 times/s. The [canvas](../App/Session/FramebufferView.swift) replaces the layer contents on updates. The probe's display link measures opportunities and does not schedule those updates.

| Development trial | Schedule | Surface |
| --- | --- | --- |
| Baseline | Existing delayed callback | Whole image |
| Scheduling only | Display link, latest pending update per tick | Whole image |
| Drawing only | Existing delayed callback | Apply dirty regions to retained surface |

Use the same numbered animation and large drag. Record throughput, distinct visible changes/s from video, stalls, footprint and p95 main-thread update duration from individual trace intervals. A maximum of per-window p95 values cannot establish whole-run p95. Check cursor travel over high-contrast edges, resize both directions, disconnect during an update and reconnect to a different numbered scene. Reject stale pixels, tearing, misaligned cursor, retained surfaces after teardown or repeatable regressions. Advance only independently measured improvements. Do not combine experimental changes in the first comparison.

## One-hour session (#74)

1. Start a cool, unplugged device with fixed brightness. Capture one full synthetic probe log from `PG_PERF start` through `PG_PERF stop`. Use the same profiling method on both builds. Align time zero with session start.
2. Repeat six identical ten-minute cycles. Idle for two minutes, scroll the same synthetic list for four minutes at a fixed cadence and move the same window for four minutes. Use the same sequence in every cycle. Check visible changes by recording the display externally during minutes 0–10 and 50–60. Disconnect at 60 minutes, allowing up to ten seconds for teardown.
3. Use the profiling trace for process physical footprint and device measurements for system thermal state and remaining charge. Supply a CSV with header `minute,memory_mib,thermal,battery_pct` and one row at each minute 0 through 60 inclusive. Example row `0,182.5,nominal,90`. Thermal states are `nominal`, `fair`, `serious` and `critical`. Battery values range from 0 to 100. These measurements are external to the probe. Report unavailable data separately and avoid estimating missing samples.
4. Run the following commands from the repository root. Optional video counts cover each full 600-second interval. Omit them when unavailable.

```sh
python3 -B scripts/qa/test_session_report.py
python3 -B scripts/qa/session_report.py hour.log resources.csv
```

Append `--visible-changes FIRST LAST` with integer counts from video. The tool reports null when those counts are missing. It compares elapsed-time-weighted rates over complete probe windows within the two intervals, including idle time. It requires at least 597 seconds of coverage per interval, one stable framebuffer and one uninterrupted session. Check log timestamps externally for dropped records. The minute-sampled peak can miss spikes, so include the trace peak and thermal transitions separately. Negative battery change means charge fell.

5. After the hour, perform ten connect/disconnect cycles on the same synthetic host. Record footprint and live counts of sessions, framebuffers and display links before the cycles and 30 seconds after each close. Inspect retained instances in the memory graph. Repeat any suspected leak after a cold launch.
6. Compare first and last rates, thermal transitions, battery change, peak and ending memory and teardown counts on both devices. Hold a candidate for reproducible slowdowns, unexplained growth or retained sessions. Record the affected build, reproduction, evidence gaps and follow-up decision. A single run cannot establish causation.
