# 01 Add a screen

**Goal:** the editor won't save an invalid screen, and does save a valid one.

1. Launch the app. Tap `library.new-screen`, or `action.add-screen` if the library is empty.
2. **Check:** the editor sheet is open and `sheet.confirm` is disabled (`enabled: false` in `describe-ui`).
3. Tap `field.name` and type `QA Mac`. **Check:** `sheet.confirm` is still disabled, because there is no host yet.
4. Tap `field.host` and type `127.0.0.1`. Tap `field.screen-port`, clear it, and type `99999`.
   The port field is pre-filled with `5900`, and a tap at its frame centre puts the cursor *before* the text. To clear it, send forward delete (`axe key 76`) a few times, then backspace (`axe key 42`). An empty field reports its placeholder (`5900`) as its `AXValue`.
5. **Check:** the port is rejected. Either `sheet.confirm` is disabled, or saving shows an error. It must not save.
6. Clear the port and type `5901`. **Check:** `sheet.confirm` is enabled.
7. Tap `sheet.confirm`. **Check:** the sheet closes and `screen.qa-mac` is in the library.
8. Open the screen's context menu (`axe tap --id screen.qa-mac --hold 1.2`), choose **Edit** (`axe tap --label Edit`), change the name to `QA Mac 2`, and tap `sheet.confirm`. **Check:** `screen.qa-mac-2` exists and `screen.qa-mac` doesn't.
9. Clean up: long-press it, choose **Delete**, and confirm. **Check:** it's gone.

**PASS** when every check holds.
