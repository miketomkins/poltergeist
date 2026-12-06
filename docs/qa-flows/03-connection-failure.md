# 03 Connection failure

**Goal:** an unreachable Mac fails cleanly, with a readable error, a Retry that works, and a Close that goes back to the library.

1. Make sure nothing is listening on port 5999. Add a screen `QA Dead` at `127.0.0.1:5999`.
2. Tap `screen.qa-dead`. A refused port fails within about a second, so the overlay may already be gone by the time you look; step 5 covers the overlay.
3. Wait up to 15 s. **Check:** the failed-session view shows a title, a message in plain language (not a raw error code or an empty string), `session.ended.retry`, and `session.ended.close`.
4. Start `scripts/qa/fake_rfb.py 5999 <log>`, then tap `session.ended.retry`. **Check:** the session connects and shows the fake desktop.
5. Disconnect (`ring.options` → **Close Connection**). Add `QA Slow` at `10.255.255.1` (a non-routable address, so the connect hangs). Tap it. **Check:** `session.connecting.cancel` appears. Tap it. **Check:** you are back in the library, no error view flashes, and the card still reads "Never connected".
6. Connect once more, let it fail, and tap `session.ended.close`. **Check:** you are back in the library.
7. Clean up: delete `QA Dead` and `QA Slow`.

**PASS** when every check holds.
