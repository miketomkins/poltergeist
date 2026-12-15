# Display selection and adaptive resolution

Start with a synthetic desktop. Disable clipboard sync and notifications. Keep the physical monitor settings fixed throughout. Record the build, engine revision, platform, actual framebuffer dimensions, orientation and network route. Follow the [benchmark procedure](../benchmarks.md).

## Session controls

Open Options → Displays from either toolbar. All Displays shows the entire desktop. When the server reports distinct monitor rectangles, choose Display 1 or Display 2. Numbers follow the server's order. Without separate rectangles, use Split Desktop → Left and Right or Top and Bottom, then reopen Displays and pick a half. Equal halves are a manual approximation and cannot describe unequal monitors.

In Trackpad mode, Follow Trackpad Cursor follows movement sent by this client. It cannot observe the Mac's local mouse. A gap keeps the last valid display until the pointer reaches another. Use All Displays to recover any offscreen windows. A saved computer remembers its selection. Nearby sessions never persist it.

Request Selected Area Only starts on. If a server mishandles partial updates, switch this off to keep the crop while requesting the entire desktop. A server may still deliver pixels outside a selected area. Cropping is not a privacy barrier. Initial login and resizing can require a complete frame.

Adaptive Resolution starts off. When enabled, the app samples large, frequent updates at a lower local resolution and restores native detail about 200 ms after motion stops. Small or slow updates stay sharp. A costly sample switches back to full quality for three seconds. The option changes neither VNC wire resolution nor the Mac's display settings.

## Verification

1. Run flow 02 on a designated disposable simulator. Its dual fixture reports two 720 × 900 monitors. Require a fresh right-display request at x=720, subsequent incremental requests for the same area and a left click within that rectangle. Check that toolbar actions send no clicks. For a manual test use the fake server with and without `--dual`.
2. On iPad and iPhone, switch between each monitor and All Displays without reconnecting. Move a numbered window on the hidden monitor and return. Verify the new image appears even when the display stops moving. Check edges, letterbox taps, rotation, Fit, Fill, pinch, hardware hover, scroll and drag. Ensure no stuck button on manual switching, and no click or scroll in Observe.
3. Compare horizontal, vertical, offset and unequal arrangements. In Trackpad mode drag across a boundary using Follow. Unplug a test display or change layout on an isolated test host. Verify a missing monitor falls back to All Displays, stale frames disappear, and reopening a saved computer restores its available selection. Verify the saved preview contains only the selected view.
4. Compare All Displays, one display with full requests and one display with regional requests. Repeat three times for each workload with adaptive rendering off then on. Move content on just the hidden display, then just the visible display. Record received bytes, decoded region area, p95 draw time, visible changes, text legibility at rest and time to first usable frame. Check for blank regions, stale copies, flicker and bad pointer mapping. Report unsupported cases separately.
5. A simulator or local policy test cannot establish a bandwidth or latency improvement on macOS. Keep performance claims pending until paired hardware measurements are available.
