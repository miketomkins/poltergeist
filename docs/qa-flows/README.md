# Agent QA flows

Short, written test flows that a coding agent (Hermes, Claude Code, Codex) runs in the iOS Simulator with [AXe](https://github.com/cameroncooke/AXe). Each flow ends with a verdict of **PASS** or **FAIL**, backed by screenshots and, for live sessions, the fake server's event log.

The flows find the bugs. Fixes go through the normal workflow: issue, branch, PR.

## Setup (once per run)

```sh
brew install cameroncooke/axe/axe            # once
U=$(xcrun simctl list devices booted -j | python3 -c 'import json,sys; print([d["udid"] for r in json.load(sys.stdin)["devices"].values() for d in r][0])')
xcodegen generate
xcodebuild -project Poltergeist.xcodeproj -scheme Poltergeist -destination "id=$U" \
  -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO build -quiet
xcrun simctl install $U build/dd/Build/Products/Debug-iphonesimulator/Poltergeist.app
xcrun simctl launch $U com.miketomkins.poltergeist
```

For flows that connect, start the fake VNC server in the background. It has no authentication, binds to 127.0.0.1 only, and logs every key, pointer and clipboard event as JSON lines:

```sh
python3 scripts/qa/fake_rfb.py 5901 /tmp/rfb-events.jsonl &
```

For the unauthenticated fixture, follow flow 02 to verify refusal before explicitly opting in on the disposable loopback entry. Use only synthetic test data. Flows 05 and 06 run it with a third argument, `vnc-auth`, so the server asks for a password and logs `auth-response` when one arrives.

Stop it when the run ends.

### Chaos modes

For connection-failure QA, add `--chaos=<mode>` to the fake server command. Chaos is opt-in: without this flag the server's protocol bytes and normal behavior are unchanged. Each fired mode records `{"event":"chaos","mode":"<mode>"}` in the JSON-lines log.

```sh
python3 scripts/qa/fake_rfb.py 5901 /tmp/rfb-events.jsonl --chaos=drop-after-frame &
```

| Mode | Server behavior |
|---|---|
| `drop-after-frame` | Closes the socket immediately after its first complete framebuffer update. |
| `midframe` | Sends a framebuffer-update header and roughly half its pixel data, then closes the socket. |
| `slow` | Waits two seconds before every full framebuffer update, then writes it in small chunks with short pauses. |
| `garbage` | Sends a complete first frame, then an invalid server-message type while keeping the socket open. |

The optional flag can be combined with the existing positional `vnc-auth` argument:

```sh
python3 scripts/qa/fake_rfb.py 5901 /tmp/rfb-events.jsonl vnc-auth --chaos=slow &
```

Run the server contract tests before relying on a mode:

```sh
python3 scripts/qa/test_fake_rfb.py
```

## Flow 02 in CI

The `qa-flow` CI job runs the core of flow 02 on every push and pull request with [`scripts/qa/ci_flow02.py`](../../scripts/qa/ci_flow02.py). It erases and boots an iPhone Simulator, builds and installs the app, starts `fake_rfb.py`, adds `127.0.0.1:5901` through the editor, connects, and checks from the event log:

- The default connection logs only `offered-none` then `closed` in `rfb-refusal.jsonl`. After explicit opt-in in Edit Computer, the session displays the unauthenticated badge.
- Tab on the modifier ring sends Tab down, Tab up.
- Command, then Tab, sends Command down, Tab down, Tab up, Command up.
- Ring taps send no pointer events.
- A single canvas tap sends mask `1`, then `0`, and never mask `4` (#17).
- Opening the screen while the editor sheet is still closing gives a live session, with no RFB `closed` event (#40). The job closes the sheet and taps the card's coordinates 0.1 s later in one `axe batch`, because the card can't be tapped by ID until the sheet is gone.

On failure the job uploads the event log, screenshots, the last accessibility snapshot and the xcodebuild log as the `qa-flow02-results` artifact. To run it locally (it **erases** the chosen simulator):

```sh
PG_QA_UDID=<udid> python3 scripts/qa/ci_flow02.py
```

`PG_QA_SKIP_BUILD=1` with `PG_QA_DERIVED_DATA=<path>` reuses an earlier build (unset it after a code change, or the run tests the old binary).

## Rules for the agent

- Tap by identifier: `axe tap --id <id> --wait-timeout 5 --udid $U`. Use a label only where the table below has no ID (system alerts, menu items).
- Inspect the screen with `axe describe-ui --udid $U`. `AXUniqueId` is the identifier.
- Take a screenshot at every **Check** step: `xcrun simctl io $U screenshot <run-dir>/<flow>-<step>.png`. Look at each one before writing a verdict.
- On a live session, assert from the event log, not from screenshots: keysyms with their down/up order, and pointer events.
- A single tap on the remote canvas should send a left click (pointer button mask 1, then 0). Before #17, every tap went out as a right click (mask 4).
- Report each flow as `PASS` or `FAIL: <step> expected <x>, saw <y>`, with its screenshots. File each real bug as its own `bug` issue.

## Identifier table

| Area | ID |
|---|---|
| Library toolbar | `library.new-screen`, `library.groups`, `library.display`, `library.ssh-keys` (in the display menu) |
| SSH keys | `keys.import`, `action.import-from-files` (empty state), `keys.key.<name-slug>`, `keys.import.error`, `keys.fingerprint`, `keys.share-public-key`, `keys.used-by`, `action.delete-key` |
| Terminal Sign-In (editor) | `picker.sign-in-with`, `picker.key`, `keys.fingerprint`, `keys.editor.error`, `action.manage-ssh-keys` |
| Empty library | `action.add-screen`, `action.how-to-turn-on-screen-sharing` |
| Saved screen (card or row) | `screen.<name-slug>` (for example `screen.fake-mac`) |
| Nearby Mac | `nearby.<name-slug>`, `nearby.<name-slug>.save` |
| Sheets | `sheet.close`, `sheet.confirm` |
| Text fields | `field.name`, `field.host`, `field.screen-port`, `field.ssh-port`, `field.username`, `field.password`, `field.ssh-username` |
| Pickers | `picker.operating-system`, `picker.group`, `picker.control-mode` |
| Toggles | `toggle.screen`, `toggle.terminal`, `toggle.observe-only`, `toggle.clipboard-sync`, `toggle.allow-unauthenticated`, `toggle.save-password` |
| Action rows | `action.remove-saved-password`, `action.remove-main-password`, `action.remove-separate-ssh-password`, `action.forget-trusted-key` |
| Unauthenticated session | `session.unauthenticated` |
| Screen Sharing notice | `transport.cancel`, `transport.continue` |
| Library recovery | `action.try-again` |
| Connecting overlay | `session.connecting.cancel` |
| Failed session | `session.ended.close`, `session.ended.retry` |
| Floating ring | `ring.move`, `ring.keyboard`, `ring.modifiers`, `ring.shortcuts`, `ring.options`, `ring.modifiers.close`, `ring.modifier.<shift/control/option/command>`, `ring.key.<tab/returnkey/delete/space>` |
| Terminal | `terminal.view`, `terminal.close`, `terminal.status`, `terminal.reconnect`, `terminal.ctrl`, `terminal.hide-keyboard`, `terminal.key.<escape/tab/up/down/left/right/pipe/tilde/slash>`; the ended state reuses `session.ended.close` |
| Docked toolbar | `toolbar.keyboard`, `toolbar.paste`, `toolbar.options`, `toolbar.modifier.<key>`, `toolbar.key.<key>` |

A slug is the name in lowercase, with each run of non-alphanumeric characters replaced by `-`. So "Mike’s Mac mini" becomes `mike-s-mac-mini`. All IDs are defined in `App/Shared/AccessibilityIDs.swift`.

## Flows

On first opening a saved Screen each launch, verify the host and port in the transport notice before choosing Continue on the isolated test network. Nearby shows this notice for each new session. Terminal uses its own key check. Sign-in prompts default to one-time use. Turn on Save Password only in flows that exercise persistence.

1. [01-add-screen.md](01-add-screen.md): editor validation and saving a screen
2. [02-connect-and-keys.md](02-connect-and-keys.md): connect to the fake server, ring modifiers and keys
3. [03-connection-failure.md](03-connection-failure.md): an unreachable host, the error screen, Retry and Close
4. [04-appearance-sweep.md](04-appearance-sweep.md): dark, light and the largest text size on the main screens
5. [05-address-change.md](05-address-change.md): the saved password is held back behind an alert when the host's address changed
6. [06-clipboard-sync.md](06-clipboard-sync.md): clipboard sync off sends nothing on its own; on, it never sends what was already on the clipboard
7. [07-terminal.md](07-terminal.md): terminal-only computer, host key trust before any password, key bar bytes, changed key, wrong password, background (needs `scripts/qa/fake_ssh.py`)

8. [08-trust-and-input.md](08-trust-and-input.md) covers saved login changes, Observe transitions, gesture sequences and transport release checks.
9. [09-app-switcher.md](09-app-switcher.md) covers app previews, login focus and returning to an active session.
10. [10-thumbnail-exit.md](10-thumbnail-exit.md) checks exit latency and stale preview handling.
12. [12-displays.md](12-displays.md) checks regional updates, pointer mapping, saved monitor choices and adaptive rendering.
13. [13-ssh-keys.md](13-ssh-keys.md): import an Ed25519 key from Files (wrong passphrase, unsupported and duplicate files, cancellation), fingerprint, share the public key, relaunch, rename and delete (needs a signed build).
