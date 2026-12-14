#!/usr/bin/env python3
"""Non-interactive driver for the core of docs/qa-flows/02-connect-and-keys.md.

Builds the app for an iPhone Simulator, adds a screen for scripts/qa/fake_rfb.py through the
real editor, connects, then checks from the fake server's RFB event log that:

  * a failed first save leaves the draft editable and a retry saves it;
  * malformed library recovery restores a legacy entry without overwriting the original;
  * cancelling the transport notice makes no server contact;
  * a None-only server is refused by default and marked after explicit opt-in (#28);
  * selecting the right display requests its pixels and taps land on the right screen;
  * Tab on the modifier ring sends exactly Tab down, Tab up;
  * Command then Tab sends Command down, Tab down, Tab up, Command up;
  * taps on the ring never reach the Mac as pointer events;
  * a single tap on the canvas is a left click (mask 1 then 0), never mask 4 (#17);
  * opening the screen while the editor sheet is still closing gives a live session (#40).

Needs Xcode, XcodeGen and AXe (https://github.com/cameroncooke/AXe) on PATH.
Exits non-zero with a FAIL line on any mismatch. Results (RFB log, screenshots, accessibility
snapshots, xcodebuild log) go to PG_QA_RESULTS_DIR (default build/qa-flow02).

Environment:
  PG_QA_UDID           simulator to use (default: first available single-display iPhone)
  PG_QA_RESULTS_DIR    where results are written
  PG_QA_DERIVED_DATA   xcodebuild derived data path
  PG_QA_SKIP_BUILD=1   reuse the app already in PG_QA_DERIVED_DATA
"""
import json
import os
import signal
import socket
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RESULTS = Path(os.environ.get("PG_QA_RESULTS_DIR", ROOT / "build" / "qa-flow02"))
DERIVED = Path(os.environ.get("PG_QA_DERIVED_DATA", ROOT / "build" / "qa-flow02-derived-data"))
BUNDLE_ID = "com.miketomkins.poltergeist"
PORT = 5901
SCREEN_ID = "screen.fake-mac"
# The ring goes idle 4 s after the last touch and its items shrink from 44 pt to 22 pt.
ITEM_SIZE = 44.0
AWAKE_MIN_WIDTH = 40
IDLE_AFTER = 5.0
# Wait after the wake tap for the ring's spring animation (~0.32 s response) to settle.
WAKE_SETTLE = 0.7
# Spacing for coordinate-tap bursts (docs/qa-flows/02, "Ring timing").
BURST_GAP = 0.3

RESULTS.mkdir(parents=True, exist_ok=True)
RFB_LOG = RESULTS / "rfb-events.jsonl"
BUILD_LOG = RESULTS / "xcodebuild.log"
_snapshots = 0


class Fail(Exception):
    pass


def log(message):
    print(f"[flow02 {time.strftime('%H:%M:%S')}] {message}", flush=True)


def run(cmd, **kwargs):
    return subprocess.run(cmd, check=True, text=True, **kwargs)


def pick_udid():
    if os.environ.get("PG_QA_UDID"):
        return os.environ["PG_QA_UDID"]
    listing = json.loads(run(["xcrun", "simctl", "list", "-j", "devices", "available"],
                             capture_output=True).stdout)
    for runtime, devices in sorted(listing["devices"].items(), reverse=True):
        if "iOS" not in runtime:
            continue
        for device in devices:
            # Foldables expose two displays to AXe; this flow has one coordinate space.
            if (device.get("deviceTypeIdentifier", "").startswith(
                    "com.apple.CoreSimulator.SimDeviceType.iPhone-")
                    and "Duo" not in device["name"]):
                return device["udid"]
    raise Fail("no available single-display iPhone Simulator found")


UDID = None


def axe(*args, capture=False):
    result = subprocess.run(["axe", *args, "--udid", UDID], text=True,
                            capture_output=True)
    if result.returncode != 0:
        raise Fail(f"axe {' '.join(args)} failed: {result.stderr.strip() or result.stdout.strip()}")
    return result.stdout if capture else None


def screenshot(name):
    subprocess.run(["xcrun", "simctl", "io", UDID, "screenshot", str(RESULTS / f"{name}.png")],
                   capture_output=True)


def snapshot():
    """Returns {identifier: (cx, cy, width)} plus all labels from one describe-ui call."""
    global _snapshots
    raw = axe("describe-ui", capture=True)
    _snapshots += 1
    (RESULTS / "ui-last.json").write_text(raw)
    ids, labels = {}, set()

    def walk(node):
        if isinstance(node, dict):
            ident = node.get("AXUniqueId")
            frame = node.get("frame") or {}
            if ident and all(k in frame for k in ("x", "y", "width", "height")):
                ids.setdefault(ident, (float(frame["x"]) + float(frame["width"]) / 2,
                                       float(frame["y"]) + float(frame["height"]) / 2,
                                       float(frame["width"])))
            if node.get("AXLabel"):
                labels.add(node["AXLabel"])
            for child in node.values():
                walk(child)
        elif isinstance(node, list):
            for child in node:
                walk(child)

    walk(json.loads(raw))
    return ids, labels


def wait_until(predicate, what, timeout=30):
    deadline = time.monotonic() + timeout
    while True:
        ids, labels = snapshot()
        if predicate(ids, labels):
            return ids
        if labels & {"Disconnected", "Connection Failed"}:
            raise Fail(f"session ended while waiting for {what}")
        if time.monotonic() > deadline:
            raise Fail(f"timed out after {timeout}s waiting for {what}")
        time.sleep(0.5)


def tap_id(ident, timeout=15):
    axe("tap", "--id", ident, "--wait-timeout", str(timeout))


def tap_xy(point):
    axe("tap", "-x", f"{point[0]:.1f}", "-y", f"{point[1]:.1f}")


def rfb_events():
    if not RFB_LOG.exists():
        return []
    return [json.loads(line) for line in RFB_LOG.read_text().splitlines() if line.strip()]


def build_and_launch():
    subprocess.run(["xcrun", "simctl", "shutdown", UDID], capture_output=True)
    run(["xcrun", "simctl", "erase", UDID])
    run(["xcrun", "simctl", "boot", UDID])
    run(["xcrun", "simctl", "bootstatus", UDID, "-b"], capture_output=True)
    app = DERIVED / "Build" / "Products" / "Debug-iphonesimulator" / "Poltergeist.app"
    if os.environ.get("PG_QA_SKIP_BUILD") != "1":
        run(["xcodegen", "generate"], cwd=ROOT, capture_output=True)
        log("building (log: xcodebuild.log)")
        with open(BUILD_LOG, "w") as out:
            result = subprocess.run(
                ["xcodebuild", "-project", str(ROOT / "Poltergeist.xcodeproj"),
                 "-scheme", "Poltergeist", "-destination", f"platform=iOS Simulator,id={UDID}",
                 "-derivedDataPath", str(DERIVED), "-skipPackagePluginValidation",
                 # The real editor reads the simulator Keychain. Sign locally with no team identity.
                 "CODE_SIGN_IDENTITY=-", "CODE_SIGN_STYLE=Manual", "build"],
                stdout=out, stderr=subprocess.STDOUT)
        if result.returncode != 0:
            raise Fail("xcodebuild failed; see xcodebuild.log")
    if not app.is_dir():
        raise Fail(f"built app not found at {app}")
    run(["xcrun", "simctl", "install", UDID, str(app)])
    run(["xcrun", "simctl", "launch", UDID, BUNDLE_ID], capture_output=True)


def start_fake_server():
    RFB_LOG.unlink(missing_ok=True)
    out = open(RESULTS / "fake-rfb.log", "w")
    proc = subprocess.Popen([sys.executable, str(ROOT / "scripts" / "qa" / "fake_rfb.py"),
                             str(PORT), str(RFB_LOG), "--dual"], stdout=out, stderr=subprocess.STDOUT)
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        try:
            socket.create_connection(("127.0.0.1", PORT), timeout=1).close()
            # That probe was a client too; its handshake attempt is logged as closed. Start the
            # log fresh so only the app's events are asserted.
            time.sleep(0.3)
            RFB_LOG.unlink(missing_ok=True)
            return proc
        except OSError:
            time.sleep(0.2)
    proc.kill()
    raise Fail(f"fake RFB server did not listen on {PORT}")


def library_file():
    container = run(["xcrun", "simctl", "get_app_container", UDID, BUNDLE_ID, "data"],
                    capture_output=True).stdout.strip()
    if not container or not Path(container).is_absolute():
        raise Fail("missing simulator data container")
    return Path(container) / "Library/Application Support/Poltergeist/library.json"


def add_screen():
    tap_id("library.new-screen")
    wait_until(lambda ids, _: "field.name" in ids, "the screen editor")
    tap_id("field.name")
    axe("type", "Fake Mac")
    tap_id("field.host")
    axe("type", "127.0.0.1")
    tap_id("field.screen-port")
    # The Port field starts as 5900 and a centred tap puts the caret before the text.
    for _ in range(4):
        axe("key", "76")
    for _ in range(4):
        axe("key", "42")
    axe("type", str(PORT))
    screenshot("editor")
    # Block the first atomic write on the newly erased simulator. Never move or
    # overwrite an existing file. The same draft must save after the retry.
    library = library_file()
    library.mkdir(parents=True, exist_ok=False)
    marker = library / "fixture"
    marker.touch()
    try:
        tap_id("sheet.confirm")
        wait_until(lambda _, labels: any("try Save again" in label for label in labels),
                   "actionable storage failure")
        screenshot("save-retry")
        axe("tap", "--label", "OK", "--wait-timeout", "10")
        wait_until(lambda ids, labels: "sheet.confirm" in ids and "Computer Settings" not in labels,
                   "the original draft after failed save")
    finally:
        marker.unlink()
        library.rmdir()
    tap_id("sheet.confirm")
    wait_until(lambda ids, _: "sheet.confirm" not in ids and SCREEN_ID in ids,
               "the editor to close and the new screen card")
    time.sleep(1.0)


def check_library_recovery():
    """Exercise a legacy saved entry and retry on the disposable Simulator only."""
    run(["xcrun", "simctl", "terminate", UDID, BUNDLE_ID])
    library = library_file()
    snapshot = json.loads(library.read_text())
    if len(snapshot["screens"]) != 1 or snapshot["screens"][0]["host"] != "127.0.0.1":
        raise Fail("expected the isolated loopback fixture")
    snapshot["screens"][0].pop("allowsUnauthenticated", None)
    malformed = b'{"screens":['
    library.write_bytes(malformed)
    try:
        run(["xcrun", "simctl", "launch", UDID, BUNDLE_ID], capture_output=True)
        ids = wait_until(lambda ids, _: "action.try-again" in ids, "library recovery")
        if "library.new-screen" in ids or library.read_bytes() != malformed:
            raise Fail("malformed library was writable or replaced")
        screenshot("library-recovery")
    finally:
        library.write_text(json.dumps(snapshot))
    tap_id("action.try-again")
    wait_until(lambda ids, _: SCREEN_ID in ids, "the restored legacy screen")


def check_default_refusal():
    """A generic network error is insufficient. Require an offer, then no selection."""
    controls = {"transport.cancel", "transport.continue"}
    for action in ("cancel", "continue"):
        tap_id(SCREEN_ID)
        wait_until(lambda ids, _: controls <= ids.keys(), "the Screen Sharing notice")
        if rfb_events():
            raise Fail("server contacted before acknowledging the transport notice")
        if action == "cancel":
            screenshot("transport-notice")
            tap_id("transport.cancel")
            wait_until(lambda ids, _: SCREEN_ID in ids and not controls.intersection(ids),
                       "the library after cancellation")
            time.sleep(1.0)
            if rfb_events():
                raise Fail("cancelling the transport notice contacted the server")
    tap_id("transport.continue")
    wait_until(lambda ids, labels: "session.ended.close" in ids
               and any("without a password" in label for label in labels),
               "an explanation of the default refusal of None")
    screenshot("refused-none")
    deadline = time.monotonic() + 3
    events = [e["event"] for e in rfb_events()]
    while events == ["offered-none"] and time.monotonic() < deadline:
        time.sleep(0.1)
        events = [e["event"] for e in rfb_events()]
    if events != ["offered-none", "closed"]:
        raise Fail(f"expected the None offer to be refused before selection, got {events}")
    # Preserve the refusal evidence separately from the live session closure checks.
    RFB_LOG.replace(RESULTS / "rfb-refusal.jsonl")
    tap_id("session.ended.close")
    time.sleep(1.0)
    wait_until(lambda ids, _: SCREEN_ID in ids, "the library after refusal")


def allow_fixture():
    """Opt in only on the disposable loopback screen, using the real editor."""
    axe("tap", "--id", SCREEN_ID, "--hold", "1.2")
    axe("tap", "--label", "Edit", "--wait-timeout", "10")
    wait_until(lambda ids, _: "sheet.confirm" in ids, "Edit Computer")
    # Edit opens with no keyboard. Scroll to Behavior using the same coordinate
    # space as drive(), including on compact phones where a single swipe can fall short.
    width, height = display_size()
    toggle = "toggle.allow-unauthenticated"
    for _ in range(5):
        ids, labels = snapshot()
        if "Computer Settings" in labels:
            raise Fail("editor reported a settings error. Check simulator signing and Keychain access")
        if toggle in ids and 0.2 * height < ids[toggle][1] < height - 35:
            break
        x = str(round(width * 0.4))
        axe("swipe", "--start-x", x, "--start-y", str(round(height * 0.78)),
            "--end-x", x, "--end-y", str(round(height * 0.32)), "--duration", "0.5")
    else:
        raise Fail("could not reveal the fixture opt-in switch")
    tap_id(toggle)
    screenshot("fixture-opt-in")
    tap_id("sheet.confirm")
    wait_until(lambda ids, _: "sheet.confirm" not in ids and SCREEN_ID in ids, "edited screen")
    time.sleep(1.0)


def open_while_sheet_closes():
    """Regression check for #40: opens the screen while the editor sheet is still closing.

    SwiftUI then reports a disappear and an appear for the session view a few milliseconds
    apart, which used to end the new session at once ("Disconnected", RFB `closed` right
    after `pixelformat`). The card is only tappable by ID once the sheet is gone, so read its
    frame first, then close the sheet and tap the card by coordinates in one AXe batch.
    """
    ids, _ = snapshot()
    if SCREEN_ID not in ids:
        raise Fail(f"{SCREEN_ID} missing from the library")
    card_x, card_y, _ = ids[SCREEN_ID]
    tap_id("library.new-screen")
    wait_until(lambda ids, _: "sheet.close" in ids, "the screen editor")
    time.sleep(1.0)  # let the sheet finish sliding in before reading its close button
    ids = wait_until(lambda ids, _: "sheet.close" in ids, "the screen editor")
    close_x, close_y, _ = ids["sheet.close"]
    # The card tap must land inside the ~0.3 s dismissal animation.
    axe("batch", "--step", f"tap -x {close_x:.1f} -y {close_y:.1f}", "--step", "sleep 0.1",
        "--step", f"tap -x {card_x:.1f} -y {card_y:.1f}")


_last_touch = 0.0


def idle_ring_points(needed):
    """Waits until the ring is idle, reads its frames once and returns the awake centre of
    each needed item.

    describe-ui can take several seconds on a hosted runner, longer than the ring stays
    awake, so frames read "while awake" are stale by the time a tap lands. Instead let the
    ring go idle on purpose (no touches for > 4 s), read the shrunken frames, and scale each
    item's offset from the ring centre back to full size. The next burst then starts with a
    wake tap on the centre, which on an idle ring only wakes it.
    """
    widths = []
    for _ in range(3):
        wait = IDLE_AFTER - (time.monotonic() - _last_touch)
        if wait > 0:
            time.sleep(wait)
        ids, _ = snapshot()
        centre_id = "ring.move" if "ring.move" in ids else "ring.modifiers.close"
        if centre_id not in ids or any(n not in ids for n in needed):
            raise Fail(f"ring items missing: wanted {needed} around {centre_id}")
        widths = [ids[n][2] for n in needed]
        if all(w < AWAKE_MIN_WIDTH for w in widths):
            cx, cy, _ = ids[centre_id]
            points = {}
            for n in needed:
                x, y, w = ids[n]
                scale = ITEM_SIZE / w
                points[n] = (cx + (x - cx) * scale, cy + (y - cy) * scale)
            return (cx, cy), points
    raise Fail(f"the ring never went idle; item widths {widths}")


def burst(centre, points):
    """One AXe process: wake the idle ring, then tap each point with BURST_GAP between."""
    global _last_touch
    steps = [f"tap -x {centre[0]:.1f} -y {centre[1]:.1f}", f"sleep {WAKE_SETTLE}"]
    for i, p in enumerate(points):
        if i:
            steps.append(f"sleep {BURST_GAP}")
        steps.append(f"tap -x {p[0]:.1f} -y {p[1]:.1f}")
    args = ["batch"]
    for step in steps:
        args += ["--step", step]
    axe(*args)
    _last_touch = time.monotonic()


def display_size():
    width, height = 402.0, 874.0
    raw = json.loads((RESULTS / "ui-last.json").read_text())
    top = raw[0] if isinstance(raw, list) and raw else raw
    frame = top.get("frame") if isinstance(top, dict) else None
    if frame:
        width, height = float(frame["width"]), float(frame["height"])
    return width, height


def drive():
    global _last_touch
    connect_start = time.monotonic()
    wait_until(lambda ids, _: {"ring.move", "ring.modifiers", "session.unauthenticated"} <= ids.keys(),
               "the session ring and unauthenticated badge", timeout=45)
    _last_touch = time.monotonic()  # the ring wakes itself when it appears
    log(f"connected in {time.monotonic() - connect_start:.1f}s")
    screenshot("connected")
    if any(e["event"] == "closed" for e in rfb_events()):
        raise Fail("the app closed the RFB connection right after connecting")

    # Use the actual menu. No launch overrides or synthetic shortcuts in the app.
    centre, points = idle_ring_points(["ring.options"])
    burst(centre, [points["ring.options"]])
    axe("tap", "--label", "Displays", "--wait-timeout", "15")
    axe("tap", "--label", "Display 2", "--wait-timeout", "15")
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        if any(e["event"] == "raw" and e["x"] == 720 and e["width"] == 720 for e in rfb_events()):
            break
        time.sleep(0.25)
    else:
        raise Fail("server did not deliver the selected display")
    screenshot("display-2")
    _last_touch = time.monotonic()

    # Open the modifier ring.
    centre, points = idle_ring_points(["ring.modifiers"])
    burst(centre, [points["ring.modifiers"]])

    # Tab, then Command (latched for one key) + Tab.
    centre, points = idle_ring_points(["ring.key.tab", "ring.modifier.command"])
    tab, command = points["ring.key.tab"], points["ring.modifier.command"]
    burst(centre, [tab, command, tab])
    time.sleep(0.8)
    screenshot("after-keys")
    ring_pointers = [e for e in rfb_events() if e["event"] == "pointer"]
    if ring_pointers:
        raise Fail(f"ring taps leaked to the Mac as pointer events: {ring_pointers}")

    # Canvas regression check (#17): a single finger tap away from the ring is a left click.
    width, height = display_size()
    tap_xy((width * 0.3, height * 0.45))
    time.sleep(1.0)
    screenshot("canvas-tap")


def check_log():
    events = rfb_events()
    if [e["type"] for e in events if e["event"] == "security-choice"] != [1]:
        raise Fail("expected exactly one explicit None selection after opt-in")
    if any(e["event"] == "cuttext" for e in events):
        raise Fail("clipboard text reached the unauthenticated fixture")
    keys = [(e["down"], e["keysym"]) for e in events if e["event"] == "key"]
    pointers = [e for e in events if e["event"] == "pointer"]
    expected_keys = [(True, "0xff09"), (False, "0xff09"),
                     (True, "0xffeb"), (True, "0xff09"), (False, "0xff09"), (False, "0xffeb")]
    if keys != expected_keys:
        raise Fail(f"keysym order mismatch:\n  expected {expected_keys}\n  got      {keys}")
    requests = [e for e in events if e["event"] == "request"]
    for incremental in (False, True):
        if not any(e["incremental"] == incremental and
                   (e["x"], e["y"], e["width"], e["height"]) == (720, 0, 720, 900) for e in requests):
            raise Fail("missing snapshot or incremental request for display 2")
    if any(not (720 <= e["x"] < 1440 and 0 <= e["y"] < 900) for e in pointers):
        raise Fail("canvas tap landed outside display 2")
    masks = [e["mask"] for e in pointers]
    if masks != [1, 0]:
        raise Fail(f"canvas tap must send exactly mask 1 then 0 (never 4); got {masks}")
    if any(e["event"] == "closed" for e in events):
        raise Fail("the RFB connection closed during the flow")


def main():
    global UDID
    started = time.monotonic()
    server = None
    try:
        UDID = pick_udid()
        log(f"simulator {UDID}")
        build_and_launch()
        server = start_fake_server()
        add_screen()
        check_library_recovery()
        check_default_refusal()
        allow_fixture()
        open_while_sheet_closes()
        drive()
        check_log()
        log(f"PASS: flow 02 core assertions ({time.monotonic() - started:.0f}s, "
            f"{_snapshots} UI snapshots)")
        return 0
    except (Fail, subprocess.CalledProcessError) as error:
        screenshot("failure")
        print(f"FAIL: {error}", file=sys.stderr)
        print(f"Results: {RESULTS}", file=sys.stderr)
        return 1
    finally:
        if server:
            server.send_signal(signal.SIGTERM)
            try:
                server.wait(timeout=5)
            except subprocess.TimeoutExpired:
                server.kill()


if __name__ == "__main__":
    sys.exit(main())
