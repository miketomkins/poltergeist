# 11 · Pointer and scrolling trials

Use synthetic desktops only. Run the [connection flow](02-connect-and-keys.md) first. Keep clipboard sync off. Record commit, device, OS, host, route, negotiated desktop size, zoom, refresh rate and control mode. Compare against 0.9.3 on the same equipment. Include one 4K display and both displays where available. Keep the renderer and encoding fixed.

Build and run the local fixture on the test Mac.

```sh
swiftc scripts/qa/motion_fixture.swift -o /tmp/pgmotion
/tmp/pgmotion input
```

The fixture covers the usable area of the main screen. Command-Q exits. Restart it for each trial. It counts only mouse-downs and scroll events inside its own window. Score out-of-window clicks and finger lifts separately using a local recording. Hold screen size and system scrolling preferences constant.

## Trackpad precision (#69)

In Cursor Mode select Trackpad. Open Options → Input Settings. With Pointer Acceleration off, hit the alternating 32-point targets 20 times. Repeat with acceleration on. Alternate the order for three pairs at Fit and again while zoomed. Record hits, misses, retries, finger lifts and seconds per run. Check small corrections, fast travel, tap-then-drag and clamping at every edge. Confirm switching to Touch or using a hardware pointer preserves absolute positioning. The fixed gain is 1.5. The trial curve runs from 0.75 to 2.25 based on view points per second.

## Scrolling (#71)

1. In both Touch and Trackpad, compare Scroll Momentum off and on. With the pointer over the fixture, aim for a vertical delta of +12 or −12 in one gesture. Restart between attempts. Run 10 slow passes and 10 fast flicks in each direction. Record final distance from goal, peak overshoot, unintended horizontal movement and retries. The display uses AppKit deltas. Check protocol wheel steps separately.
2. Run slow, fast and diagonal gestures against the fake server. Inspect pointer masks 8/16 for vertical and 32/64 for horizontal wheel presses, followed by releases. Off uses 12 points per step. On uses 16 points and adds at most four steps per axis during the next 180 ms. Hardware scroll uses 12 points without added momentum.
3. Reverse direction, start a new contact, switch modes, select Observe, background, close and reconnect during separate flicks. Check that old momentum stops and never resumes. Check pinch zoom, three-finger viewport movement and Observe panning in isolation. Require zero remote wheel presses for each. Reject extra clicks or stuck buttons. Repeat on iPhone and iPad.
4. Close the session and open a new one. Both options start off. Record missing trials as pending. Hold any default change until comparisons show improved control without new input errors.

Use the [tap protocol](../benchmarks.md) and [sustained session trials](../performance-trials.md) for separate measurements. Core tests exercise synthetic wheel sequences. They cannot verify UIKit recognition or physical overshoot.
