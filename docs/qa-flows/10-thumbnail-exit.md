# Session exit and preview freshness (#73)

Use a dedicated installation with 50 synthetic saved computers, an isolated desktop showing a numbered color card, and a verified 3840×2160 framebuffer. Never record a real desktop. Compare the baseline and candidate with identical device, OS, build configuration, route, card layout, animation settings and power state.

1. Warm the library cache, open one computer and wait for the numbered card. Close the session. As soon as the library appears, tap the add button. Cancel the editor. Check that the saved card updates without reopening the library. A failed connection that never receives a frame should preserve the previous image.
2. Record the finger and display together at a known frame rate. Measure from release on Close to the first visible response to the add button. Report this as a proxy for time to an interactive library, including any delayed tap or missed action. Repeat for 50 successful exits per build after five warmups. Keep failed trials and retry counts separate. Report the 48th smallest of 50 durations for p95, plus the median and maximum. Include commit, build, hardware, route and sample count. Report simulator and physical results separately.
3. Repeat while reconnecting immediately to a different numbered card on the same computer. After the second close, check that the latest card remains visible after relaunch. Repeat with deletion immediately after closing. Confirm the entry and preview file stay absent after relaunch.
4. Compare card orientation, aspect ratio, color and readability on iPhone and iPad, including the blurred connecting overlay. Repeat at dual 4K where available and record negotiated dimensions separately.

5. After closing, change the saved host or Screen port while the preview is pending. Verify the old image does not appear for the new destination, including after relaunch. A failed edit should retain the original card.

Run `swift test --package-path Packages/PoltergeistCore --filter ThumbnailCaptureTests` for deterministic checks of mutable pixels, delayed completion, reconnect and deletion. These tests do not measure interaction latency.
