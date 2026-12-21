# Changelog

All notable changes to Poltergeist are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Each heading is the app version (`MARKETING_VERSION`) shipped to TestFlight; the build number in TestFlight is the UTC time of the upload.

## [Unreleased]

## [0.11.0] - 2026-12-21

TestFlight build 0.11.0, build 202612211714 (internal testing only). Ships SSH key sign-in ([#92](https://github.com/miketomkins/poltergeist/issues/92)), key import ([#93](https://github.com/miketomkins/poltergeist/issues/93)) and per-computer Terminal sign-in choice ([#94](https://github.com/miketomkins/poltergeist/issues/94)).

### Added
- Sign in to SSH servers with an Ed25519 key. Each connection offers exactly one method, a rejected key never falls back to a password, and the server key is still checked first. ([#92](https://github.com/miketomkins/poltergeist/issues/92)).
- Import OpenSSH Ed25519 keys from Files, including passphrase-protected ones, under Library ⋯ → SSH Keys. Private keys stay in this device's Keychain; the library keeps names and public keys. Inspect the fingerprint, share the public key, rename and delete. Wrong passphrases, unsupported files, duplicates and failed saves leave existing keys untouched ([#93](https://github.com/miketomkins/poltergeist/issues/93)).
- Choose Password or SSH Key for each computer's Terminal under Edit Computer › Terminal Sign-In. Screen keeps its password. Older computers stay on Password. One key can serve several computers, and its detail page lists them. A deleted key blocks the connection and the editor's Save with an explanation instead of falling back to a password; importing it again restores every computer that used it ([#94](https://github.com/miketomkins/poltergeist/issues/94)).

## [0.10.0] - 2026-12-14

TestFlight build 0.10.0, build 202612150153 (internal testing only). Ships [#104](https://github.com/miketomkins/poltergeist/pull/104); the 0.10.0 input trials in [#102](https://github.com/miketomkins/poltergeist/pull/102) are not included.

### Added
- Choose a display, follow the trackpad cursor or split a combined desktop into equal halves. Saved computers remember the view. Request only the selected area where supported ([#42](https://github.com/miketomkins/poltergeist/issues/42)).
- Try optional local Adaptive Resolution during sustained motion. The Mac keeps its display settings and the app restores full detail at rest ([#72](https://github.com/miketomkins/poltergeist/issues/72)).

## [0.9.3] - 2026-12-13

TestFlight build 0.9.3, build 202612140045 (internal testing only). Includes the 0.9.2 changes from [#87](https://github.com/miketomkins/poltergeist/pull/87), which were never uploaded separately.

### Security
- Explain Screen Sharing limitations before connecting and offer cancellation ([#58](https://github.com/miketomkins/poltergeist/issues/58)).
- Cover app previews when leaving a session or sign-in sheet ([#64](https://github.com/miketomkins/poltergeist/issues/64)).
- Keep sign-ins one-time by default, report Keychain failures and allow separate removal of saved Terminal passwords ([#63](https://github.com/miketomkins/poltergeist/issues/63)).
- Refuse unauthenticated Screen Sharing by default. An explicit per-computer exception disables clipboard access and shows a warning during unauthenticated sessions ([#28](https://github.com/miketomkins/poltergeist/issues/28), [engine change](https://github.com/miketomkins/royalvnc/pull/2)).
- Review saved passwords when a destination or account changes. Duplicates start without credentials or trusted host details ([#57](https://github.com/miketomkins/poltergeist/issues/57)).
- Switching to Observe releases held controls and pauses clipboard sync. Returning to Control skips text copied while observing ([#59](https://github.com/miketomkins/poltergeist/issues/59)).

### Changed
- Preserve an unreadable library and its previews while offering recovery ([#61](https://github.com/miketomkins/poltergeist/issues/61)).
- Save previews in the background and clear old images when a saved destination changes ([#73](https://github.com/miketomkins/poltergeist/issues/73)).
- Check motion measurements against negotiated dimensions, including dual 4K ([#66](https://github.com/miketomkins/poltergeist/issues/66)).
- Give immediate tap feedback and send mouse-down on recognition. Trackpad mode retains the 280 ms release window for tap-then-drag ([#67](https://github.com/miketomkins/poltergeist/issues/67)).
- Add opt-in synthetic motion and tap measurements for development ([#66](https://github.com/miketomkins/poltergeist/issues/66), [#68](https://github.com/miketomkins/poltergeist/issues/68)).
- Declare the export-compliance answer again (standard encryption only, not distributed in France), so new TestFlight builds no longer wait as "Missing Compliance" ([#88](https://github.com/miketomkins/poltergeist/issues/88)).

## [0.9.1] - 2026-12-07

TestFlight build 0.9.1, build 202612080416.

### Changed
- The app no longer declares that it uses no non-exempt encryption: the SSH terminal encrypts its sessions, so export compliance is now answered in App Store Connect for each build ([#52](https://github.com/miketomkins/poltergeist/issues/52)).

### Added
- Terminal: open an SSH command line on a saved computer, including computers with no screen at all, such as a headless Linux box or Raspberry Pi. Each entry has Screen and Terminal switches (at least one on); a terminal-only card shows a `>_` tile and opens the terminal on tap, and a computer with both gets Open Terminal in its menu. The terminal has a key bar (esc, sticky ctrl, tab, repeating arrows, `|` `~` `/`), pinch to resize the text, and Reconnect after the app has been in the background. The first connection shows the computer's key fingerprint and sends no password until you trust it; a changed key blocks the connection, and Edit Computer can forget the trusted key. Password sign-in only for now ([#49](https://github.com/miketomkins/poltergeist/issues/49)).
- Clipboard Sync, a per-screen switch in the editor's Behavior group. It is off for new and existing screens: nothing from the iPhone clipboard goes to the Mac unless you use Send Clipboard to Mac (or the paste button), and text copied on the Mac is not written to the iPhone clipboard. Turned on, the clipboard syncs both ways as before ([#26](https://github.com/miketomkins/poltergeist/issues/26)).

### Security
- Whatever is already on the iPhone clipboard (a password, a one-time code) is no longer sent to the Mac when a session connects, even with Clipboard Sync on; only text copied after connecting is synced. This is an engine change in the fork, [miketomkins/royalvnc#1](https://github.com/miketomkins/royalvnc/pull/1), which also adds the one-off send used by Send Clipboard to Mac ([#26](https://github.com/miketomkins/poltergeist/issues/26)).

### Fixed
- A mouse or trackpad (for example a Logitech Combo Touch on iPad) now always shows a pointer in a live session. The iPad's own pointer is hidden only while the Mac's cursor is drawn in its place; before, it was hidden even when the Mac sent no cursor, so nothing showed where the pointer was ([#45](https://github.com/miketomkins/poltergeist/issues/45)).
- Opening a screen while the editor sheet is still closing (for example right after saving it) no longer ends the new session at once with "Disconnected" ([#40](https://github.com/miketomkins/poltergeist/issues/40)).

### Changed
- The VNC engine (RoyalVNCKit) now comes from Poltergeist's own fork, [miketomkins/royalvnc](https://github.com/miketomkins/royalvnc), pinned to the same revision as before, so engine security fixes can land there. No behavior change ([#27](https://github.com/miketomkins/poltergeist/issues/27)).

### CI
- The `core-tests` job also runs the new PoltergeistSSH package's tests against a scripted SSH server (`scripts/qa/fake_ssh.py`), and app builds pass `-skipPackagePluginValidation` for SwiftTerm's build-info plugin ([#49](https://github.com/miketomkins/poltergeist/issues/49)).
- A new `qa-flow` CI job runs the core of QA flow 02 in the iOS Simulator on every push and pull request. It checks the ring's keysym order, that ring taps send no clicks, and that a canvas tap is a left click ([#33](https://github.com/miketomkins/poltergeist/issues/33)).
- The `qa-flow` job also opens the screen while the editor sheet is still closing and expects a live session ([#40](https://github.com/miketomkins/poltergeist/issues/40)).

## [0.7.0] - 2026-12-06

TestFlight build 0.7.0, build 202612062125.

### Security
- Saved passwords now stay on this device (Keychain "this device only"), and passwords saved by earlier versions are moved over on launch. The library file and screen thumbnails are written with complete file protection, so they can't be read while the device is locked, and a failed library save is now logged instead of silently ignored ([#30](https://github.com/miketomkins/poltergeist/issues/30)).
- A saved password is no longer sent automatically when the saved host answers at a different address than at the last successful connection. Poltergeist asks first ("This Mac's Address Changed", with the old and new address); Cancel ends the connection without sending it. An unchanged address connects with no prompt ([#29](https://github.com/miketomkins/poltergeist/issues/29)).

### Documentation
- README and architecture notes no longer claim keystrokes are encrypted: only the login exchange is protected, and the session itself is plaintext without Tailscale ([#25](https://github.com/miketomkins/poltergeist/issues/25)).

## [0.5.4] - 2026-12-06

TestFlight build 0.5.4, build 202612061558.

### Fixed
- Connection errors now read as one plain sentence: refused ("Screen Sharing isn’t answering on port N…"), timed out, unreachable, unknown host, and a session the Mac ended. They no longer show raw network error codes ([#20](https://github.com/miketomkins/poltergeist/issues/20)).
- A failed or cancelled connection no longer marks the screen as connected: the card caption, connection count and Last Connected sort now update only when a session actually connects ([#19](https://github.com/miketomkins/poltergeist/issues/19)).
- Taps on the remote screen were sent as right-clicks on iOS 27, in both Touch and Trackpad mode ([#17](https://github.com/miketomkins/poltergeist/issues/17)).

### Added
- Agent QA: stable accessibility identifiers on the controls that Simulator automation drives (not spoken by VoiceOver), plus written QA flows in `docs/qa-flows/` and a fake VNC server in `scripts/qa/` so an AI agent can test the app end to end ([#16](https://github.com/miketomkins/poltergeist/issues/16)).
- Session ring rework: the ring is always on screen and shrinks and dims when idle (first touch only wakes it); modifier and editing keys swap into the ring in place; an Options menu holds clipboard, cursor mode, scaling (Fit, Fill, Actual Size), Control or Observe, toolbar style and Close Connection; a Shortcuts menu sends special keys, function keys and common macOS shortcuts; the ring can be dragged and remembers its position ([#7](https://github.com/miketomkins/poltergeist/issues/7)).
- Library card grid: each saved Mac shows its last frame (or a gradient if it has never connected), with a Grid/List layout and Name, Last Connected, Connection Count or Custom Order sorting that persist across launches. The connecting screen now shows the blurred last frame ([#6](https://github.com/miketomkins/poltergeist/issues/6)).

### Changed
- Library cards say "Just now" instead of "in 0s" right after connecting.
- Connecting screen shows the Mac's name, a progress ring, the connection status and a Cancel pill; empty states share one short pattern, and Screen Sharing setup moved to a help sheet ([#9](https://github.com/miketomkins/poltergeist/issues/9)).
- Connection editor and sign-in sheet restyled with grouped icon rows and round close and confirm buttons ([#8](https://github.com/miketomkins/poltergeist/issues/8)).

## [0.1.0] - 2026-12-03

First TestFlight build (0.1.0, build 202612040109).

### Added
- Library of saved screens with groups, plus Bonjour discovery of Macs on the local network.
- Remote session against the stock macOS Screen Sharing server: Touch and Trackpad modes, on-screen and hardware keyboard, modifier keys, plain text clipboard, observe-only.
- Floating radial toolbar with a docked fallback.
- App icon and logo.
