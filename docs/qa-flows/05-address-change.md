# 05 Saved password and a changed address

**Goal:** the saved password is sent with no prompt when the host is where it was last time, and held back behind an alert when the host's address changed (#29).

Needs the fake server with VNC authentication: `python3 scripts/qa/fake_rfb.py 5901 <log> vnc-auth`. It logs `auth-response` each time the app sends a password, so the log tells you if one was sent. Count those lines; screenshots can't show it.

The Keychain needs a signed app. A build with `CODE_SIGNING_ALLOWED=NO` can't save passwords, so build this flow ad-hoc signed: add `CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual` to the `xcodebuild` line in the README setup, instead of `CODE_SIGNING_ALLOWED=NO`.

The library file is `$(xcrun simctl get_app_container $U com.miketomkins.poltergeist data)/Library/Application Support/Poltergeist/library.json`. Back it up first, and restore it at the end.

1. Save a screen at `127.0.0.1:5901` (flow 01) and tap it. In the sign-in sheet, type a password into `field.password` with `toggle.save-password` on, then tap `sheet.confirm`.
   **Check:** the session connects (`ring.move` exists), the log has one `auth-response`, and the screen's `knownAddresses` in `library.json` is `["127.0.0.1"]`.
2. Terminate the app, relaunch, and tap the screen again.
   **Check:** it connects with no sheet and no alert, and the log gains one `auth-response` (the saved password).
3. Terminate the app. In `library.json`, set the screen's `knownAddresses` to `["100.71.4.12"]` (the Mac "moved"). Relaunch and tap the screen.
   **Check:** an alert reads "This Mac's Address Changed", with "Fake Mac was at 100.71.4.12 and is now at 127.0.0.1." It has **Send Password** and **Cancel**. The log gained **no** `auth-response`.
4. Tap **Cancel** (by label). **Check:** the failed screen says the connection was cancelled because the address changed and the saved password was not sent. The log still has no new `auth-response`.
5. Tap `session.ended.retry`. **Check:** the alert appears again. Tap **Send Password**. **Check:** the session connects, the log gains one `auth-response`, and `knownAddresses` is back to `["127.0.0.1"]`.
6. Stop the server and restore `library.json`.

**PASS** when every check holds.
