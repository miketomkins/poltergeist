# 02 Connect and send keys

**Goal:** a session connects, ring keys and modifiers send the right keysyms, and taps on the controls never leak through to the Mac as clicks.

Needs `scripts/qa/fake_rfb.py 5901 <log>` running and a saved screen at `127.0.0.1:5901` (from flow 01, or add one).

**Authentication check (#28).** Use only this disposable loopback fixture. Leave `toggle.allow-unauthenticated` off. Connect and verify the error explains that authentication is required. Check that the log shows `offered-none` then `closed`, without `security-choice`, `connected` or input events. Close the error. Long-press the card, choose Edit and turn on `toggle.allow-unauthenticated` under Behavior. Save.

**Ring timing (read first).** The ring goes idle 4 s after the last touch. Its items shrink to 22 pt, and the **first tap on an idle ring only wakes it**: the item's action doesn't run. `axe describe-ui` and `axe tap --id` each take 1–3 s, so a step can easily cross the idle threshold. For any keystroke sequence:
1. Read the item frames once while the ring is awake (items are 44 pt).
2. Then send the wake tap and the item taps as back-to-back coordinate taps (`axe tap -x -y`), about 0.3 s apart, with no `describe-ui` in between.

A tap that lands after the ring has shrunk hits the canvas and shows up in the log as a pointer event. That is a harness timing error, not an app bug.

The main ring holds `ring.keyboard`, `ring.modifiers`, `ring.shortcuts` and `ring.options`. Tapping `ring.modifiers` opens the modifier ring, which holds `ring.modifier.*`, the edit keys `ring.key.tab/returnkey/delete/space`, and `ring.modifiers.close` at the centre.

1. Tap the screen's card. **Check:** the session shows the fake desktop (a gradient with a light window and a dark window), and both `ring.move` and `session.unauthenticated` exist. Verify the badge persists after the ring goes idle and clipboard actions are unavailable.
2. Open the modifier ring. Tap `ring.key.tab`.
   **Check:** the log gains a key down `0xff09`, then a key up, and **no** pointer events.
3. Tap `ring.modifier.command`, then `ring.key.tab`, in one burst.
   **Check:** the order is Command down (`0xffeb`), Tab down, Tab up, Command up. A single tap latches the modifier for one key only.
4. Tap `ring.modifier.shift` twice, so its value reads `Locked`. Tap `ring.key.space` twice.
   **Check:** the log shows Shift down/up around each Space (`0xffe1`, `0x20`), and the Shift value is still `Locked`. Tap Shift once more and check that its value reads `Off`.
5. Tap `ring.modifiers.close`. Tap `ring.options`, then the menu item **Close Connection** (by label; menu items have no IDs). **Check:** you are back in the library, the card caption is a relative time, and the log ends with `closed`.
6. **Check:** across the whole flow, every key down has a matching key up, and steps 2–5 logged no pointer events.
7. Reconnect. Single-tap the canvas away from the ring (`axe tap -x -y`). **Check:** the log shows a pointer event with mask `1`, then mask `0` (a left click), with no mask `4`. This is the regression check for #17.

**PASS** when every check holds.
