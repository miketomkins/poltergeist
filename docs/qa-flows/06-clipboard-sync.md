# 06 Clipboard sync

**Goal:** with Clipboard Sync off (the default), nothing from the iPhone clipboard reaches the Mac unless the user sends it. With it on, text copied after connecting syncs, but text already on the clipboard is never sent on connect (#26).

Use `fake_rfb.py 5901 <log> vnc-auth`. Leave unauthenticated access off. At every password prompt, supply a disposable test value with Save Password off. This loopback fixture accepts any response. Use synthetic clipboard text only. It logs `cuttext` with the text each time the app sends clipboard text, so count those lines; screenshots can't show it. Put the iPhone clipboard in place from the Mac with `printf '<text>' | xcrun simctl pbcopy $U`.

The simulator denies the app's clipboard reads until the paste permission is granted, even for the paste button tapped through AXe. Once per simulator: Settings > Apps > Poltergeist > Paste from Other Apps > **Allow**. Changing it terminates the app.

1. Save a screen at `127.0.0.1:5901` (flow 01). In the editor, **check:** `toggle.clipboard-sync` is off. Turn on `toggle.observe-only` and **check:** `toggle.clipboard-sync` is disabled; turn Observe Only off again and save.
2. `printf 'EXISTING-1' | xcrun simctl pbcopy $U`, then tap the screen and wait 4 s. **Check:** the log has `connected` and no `cuttext`.
3. `printf 'LATER-2' | xcrun simctl pbcopy $U` while the session is open and wait 3 s. **Check:** still no `cuttext`.
4. Tap `toolbar.paste` in the docked bar (or Options > **Send Clipboard to Mac**, by label). **Check:** exactly one `cuttext` with `LATER-2`.
5. Close the connection. Edit the screen, turn on `toggle.clipboard-sync`, and save. **Check:** the screen's `clipboardSync` is `true` in `library.json`.
6. `printf 'EXISTING-3' | xcrun simctl pbcopy $U`, tap the screen and wait 4 s. **Check:** no `cuttext` with `EXISTING-3`.
7. `printf 'AFTER-4' | xcrun simctl pbcopy $U` and wait 3 s. **Check:** one `cuttext` with `AFTER-4`.
8. In Options > Interaction Mode, choose Observe. Copy `OBSERVE-5` locally and attempt clicks and keyboard input. Wait 3 s. **Check:** no new key, pointer or clipboard events. Zoom and pan locally. Return to Control, wait 3 s and verify `OBSERVE-5` was never sent. Copy `RESUMED-6` and verify exactly one matching clipboard event.
9. Stop the server.

**PASS** when every check holds. Repeat steps 6 and 7 a few times: the engine waits about a second after connecting before it reports clipboard changes, and a regression there shows up as an occasional `EXISTING` line.
