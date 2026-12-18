# 07 Terminal (SSH)

**Goal:** a terminal-only computer can be added, its key is trusted before any password is sent, keys reach the shell as the right bytes, and a changed key, a wrong password and backgrounding are handled.

**Setup:** start the scripted server (needs paramiko 5.1.0):

```sh
D=build/qa07; mkdir -p $D
uv run --no-project --with paramiko==5.1.0 python3 -I scripts/qa/fake_ssh.py 2222 $D/ssh.jsonl --host-key $D/keyA &
```

Every check below reads `$D/ssh.jsonl` (one JSON object per line: `listening`, `connected`, `auth` with `ok`, `env`, `pty`, `shell`, `resize`, `recv` with `hex`, `exit`, `closed`). It never logs the password itself.

1. Tap `library.new-screen`. Name `QA Linux`. Open `picker.operating-system` (tap the value side of the row) and choose **Linux**.
2. Turn `toggle.terminal` on, then `toggle.screen` off. **Check:** `field.screen-port` and `picker.control-mode` are gone, `field.ssh-port` shows `22`, and the footer mentions sshd.
3. Turn `toggle.terminal` off. **Check:** the footer reads "Turn on Screen, Terminal or both." and `sheet.confirm` is disabled. Turn it back on.
4. Fill `field.host` = `127.0.0.1`, `field.ssh-port` = `2222`, `field.username` = `qa`, `field.password` = `ghost`. Press Return (`axe key 40`) after each field so the keyboard doesn't cover the next one. Tap `sheet.confirm`.
5. **Check:** `screen.qa-linux` is in the library with a large terminal glyph. Its context menu has **Open Terminal** and no **Connect**.
6. Tap `screen.qa-linux`. **Check:** the alert "Trust This Computer?" shows the same `SHA256:` fingerprint as the log's `listening` line, and the log has **no** `auth` line yet.
7. Tap **Trust** (by frame; the connecting overlay also has a Cancel). **Check:** the log gains `auth ok:true`, `env LANG`, `pty term:xterm-256color`, `shell`; `terminal.status` reads "Connected".
8. Type `hello` and Return. **Check:** `recv` hex `68 65 6c 6c 6f 0d`.
9. Tap `terminal.key.escape`, `terminal.key.tab`, `terminal.key.up`, `.down`, `.left`, `.right`, `.pipe`, `.tilde`, `.slash`. **Check:** `1b`, `09`, `1b5b41`, `1b5b42`, `1b5b44`, `1b5b43`, `7c`, `7e`, `2f`.
10. Tap `terminal.ctrl` (**check:** its value is "On"), type `c`. **Check:** `recv 03` and `terminal.ctrl` is "Off" again. Type `c`: `recv 63`.
11. Tap `terminal.hide-keyboard`. **Check:** a `resize` line with more rows.
12. Tap `terminal.close`, then `screen.qa-linux` again. **Check:** no trust alert; `auth ok:true` straight away.
13. Background: `xcrun simctl launch $U com.apple.Preferences`, wait 30 s. **Check:** the log has `closed` *while the app is in the background*. Relaunch Poltergeist. **Check:** "Disconnected" with `terminal.reconnect`; tapping it connects with no trust alert.
14. Changed key: close the terminal, stop the server and restart it with `--host-key $D/keyB`. Tap `screen.qa-linux`. **Check:** "This Computer's Key Changed" (Close only), and the log has no `auth` line.
15. Edit `QA Linux`: tap `action.forget-trusted-key`, save. Tap the card. **Check:** the trust alert shows keyB's fingerprint; Trust connects.
16. Wrong password: restart the server with `--host-key $D/keyB --password changed`. Tap the card. **Check:** the sign-in sheet says the username or password was not accepted; the log has `auth ok:false`. Enable Save Password, then enter `changed` and press Return. **Check:** `auth ok:true`. Close and reopen: it connects without asking (the new password was saved).
17. A Mac with both: edit a screen, turn `toggle.terminal` on. **Check:** `field.screen-port`, `field.ssh-port` and `field.ssh-username` (now in the Terminal Sign-In group) are all shown; after saving the card has a small terminal badge and its menu shows **Connect** and **Open Terminal**.

### SSH key sign-in (#94)

Needs a signed build and a key imported with [flow 13](13-ssh-keys.md) (`QA Key`, from `$D/id_ed25519`). Restart the server keys-only with that key authorized: `fake_ssh.py 2222 $D/ssh.jsonl --host-key $D/keyB --keys-only --authorized-keys $D/id_ed25519.pub`.

18. Edit `QA Linux`. **Check:** `picker.sign-in-with` reads Password (entries saved before 0.11 load this way). Choose **SSH Key**. **Check:** `picker.key` reads "Choose…", `keys.editor.error` asks for a key and `sheet.confirm` is disabled. Choose `QA Key`. **Check:** `keys.fingerprint` matches `ssh-keygen -lf $D/id_ed25519.pub`; save is enabled. Save.
19. Tap `screen.qa-linux`. **Check:** connected; every new `auth` line has `method:"publickey"`, `ok:true` and the key's fingerprint, and none has `method:"password"`.
20. Restart the server with `--authorized-keys` pointing at an empty file. Tap the card. **Check:** "Key Not Accepted" (no sign-in sheet), and the log has `publickey ok:false` with no `password` line after it.
21. The Mac from step 17: choose SSH Key → `QA Key` there too. Open SSH Keys → `QA Key`. **Check:** `keys.used-by` lists both computers.
22. Delete `QA Key`. **Check:** the confirmation names both computers. Tap `screen.qa-linux`. **Check:** "SSH Key Missing" with no `connected` line in the log. Edit `QA Linux`. **Check:** `keys.editor.error` says the chosen key is no longer saved and `sheet.confirm` is disabled. Choose Password and save. **Check:** the password flow from step 12 works again.
23. Re-import `id_ed25519` (flow 13 step 7). **Check:** the Mac from step 21 shows `QA Key` again without being edited.
24. Repeat steps 18 and 22 with VoiceOver on (picker values and the error are read) and at the largest accessibility text size (the fingerprint wraps; nothing truncates).

**PASS** when every check holds. Stop the server afterwards.

Retry with a different synthetic username and an incorrect password. Cancel the retry prompt, then reconnect. Verify that any stored password is used only with the original saved username. Repeat by letting the prompt exceed the background grace period.
