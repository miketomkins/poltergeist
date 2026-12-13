# 03 Connection failure

**Goal:** an unreachable Mac fails cleanly, with a readable error, a Retry that works, and a Close that goes back to the library.

1. Make sure nothing is listening on port 5999. Add a screen `QA Dead` at `127.0.0.1:5999`.
2. Tap `screen.qa-dead`. A refused port fails within about a second, so the overlay may already be gone by the time you look; step 5 covers the overlay.
3. Wait up to 15 s. **Check:** the failed-session view shows a title, the message "Screen Sharing isn’t answering on port 5999. Check that it’s turned on and the port is right." (no `NWError` or error code), `session.ended.retry`, and `session.ended.close`. For other causes: `nonexistent-host.invalid` gives "Couldn’t find …", `10.255.255.1` gives "… didn’t respond …" after about 17 s, and killing the fake server mid-session gives "The remote computer ended the session."
4. Start `scripts/qa/fake_rfb.py 5999 <log> vnc-auth`, then tap `session.ended.retry`. Enter a disposable test password with Save Password off. **Check:** the session connects and shows the fake desktop.
5. Disconnect (`ring.options` → **Close Connection**). Add `QA Slow` at `10.255.255.1` (a non-routable address, so the connect hangs). Tap it. **Check:** `session.connecting.cancel` appears. Tap it. **Check:** you are back in the library, no error view flashes, and the card still reads "Never connected".
6. Connect once more, let it fail, and tap `session.ended.close`. **Check:** you are back in the library.
7. Clean up: delete `QA Dead` and `QA Slow`.

**PASS** when every check holds.
