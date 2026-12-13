# 09 App switcher privacy

Use a clean simulator or test device with only synthetic accounts and fixture data. Run on iPhone and iPad. Record build, OS, device, orientation, surface, repetitions and verdict for each case. A simulator result cannot establish physical device behavior.

| Surface | Setup | Check on return |
| --- | --- | --- |
| Library and editor | Open a saved computer with a synthetic thumbnail, then edit its name without saving. | The same editor, unsaved name and insertion point remain. |
| Screen | Follow [flow 02](02-connect-and-keys.md). Open the keyboard over the remote screen. | The framebuffer and controls return. The fixture receives no unsolicited key or click. |
| Screen sign-in | Follow [flow 05](05-address-change.md) with a fresh entry. Type part of a dummy password without submitting. | The same field retains focus. No extra `auth-response` occurs. |
| Terminal | Follow [flow 07](07-terminal.md). Stop at the host key alert, then repeat with a connected shell and keyboard. | The alert is still pending or the same shell remains. No new `auth`, `shell` or `recv` occurs. |
| Terminal sign-in | Use the wrong-password setup from flow 07. Start editing the retry prompt. | Focus and edits remain. No new `auth` occurs. |

For each surface:

1. Note fixture connection counts and active input. Enter the app switcher, inspect the card, and return immediately. Repeat five times, including a cancelled switch and a switch through another app. Stay within the background grace interval on each return.
2. Inspect the settled preview after each switch. Only an opaque light or dark surface should be visible within the card. Fail on any desktop pixels, terminal characters, computer details, alerts, form content or keyboard suggestions. Keep private findings out of public logs.
3. Check the return behavior above. Confirm that no new connection appeared and no cover remains. Type one character to check focus and confirm exactly one intended edit or input.
4. Repeat in landscape and in a resized iPad window. Open and dismiss Control Center without leaving the app. Confirm that the cover clears on activation.
5. Separately exceed the background grace interval in a live session. Check the existing disconnection behavior and explicit reconnect control. The privacy cover must never initiate a connection.

Mark **PASS** only after checking both the actual switcher preview and the return behavior. Mark missing devices or unverified cases **pending**.
