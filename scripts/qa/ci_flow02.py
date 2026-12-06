#!/usr/bin/env python3
"""Non-interactive driver for the core of docs/qa-flows/02-connect-and-keys.md.

Builds the app for an iPhone Simulator, adds a screen for scripts/qa/fake_rfb.py through the
real editor, connects, then checks from the fake server's RFB event log that:

  * Tab on the modifier ring sends exactly Tab down, Tab up;
  * Command then Tab sends Command down, Tab down, Tab up, Command up;
  * taps on the ring never reach the Mac as pointer events;
  * a single tap on the canvas is a left click (mask 1 then 0), never mask 4 (#17).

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
AWAKE_MIN_WIDTH = 40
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
                 "-derivedDataPath", str(DERIVED), "CODE_SIGNING_ALLOWED=NO", "build"],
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
                             str(PORT), str(RFB_LOG)], stdout=out, stderr=subprocess.STDOUT)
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


def add_screen():
    tap_id("library.new-screen")
    wait_until(lambda ids, _: "field.name" in ids, "the screen editor")
    tap_id("field.name")
    axe("type", "Fake Mac")
    tap_id("field.host")
    axe("type", "127.0.0.1")
    tap_id("field.port")
    # The Port field starts as 5900 and a centred tap puts the caret before the text.
    for _ in range(4):
        axe("key", "76")
    for _ in range(4):
        axe("key", "42")
    axe("type", str(PORT))
    screenshot("editor")
    tap_id("sheet.confirm")
    # Opening the screen while the editor sheet is still dismissing tears the new session down
    # straight away (it shows "Disconnected"), so wait for the sheet to leave the tree and then
    # for its dismissal animation to finish.
    wait_until(lambda ids, _: "sheet.confirm" not in ids and SCREEN_ID in ids,
               "the editor to close and the new screen card")
    time.sleep(1.0)


def awake_ring():
    """Returns a snapshot taken while the main ring is awake (items at full size)."""
    ids = wait_until(lambda ids, _: "ring.move" in ids and "ring.modifiers" in ids,
                     "the session ring (ring.move)", timeout=45)
    if ids["ring.modifiers"][2] < AWAKE_MIN_WIDTH:
        tap_xy(ids["ring.move"])  # the first tap on an idle ring only wakes it
        time.sleep(0.6)
        ids, _ = snapshot()
        if ids.get("ring.modifiers", (0, 0, 0))[2] < AWAKE_MIN_WIDTH:
            raise Fail("could not wake the ring")
    return ids


def drive():
    connect_start = time.monotonic()
    tap_id(SCREEN_ID)
    ids = awake_ring()
    log(f"connected in {time.monotonic() - connect_start:.1f}s")
    screenshot("connected")
    if any(e["event"] == "closed" for e in rfb_events()):
        raise Fail("the app closed the RFB connection right after connecting")

    # Open the modifier ring, then read its awake frames once.
    tap_xy(ids["ring.modifiers"][:2])
    time.sleep(0.6)  # spring animation
    ids, _ = snapshot()
    for needed in ("ring.key.tab", "ring.modifier.command"):
        if needed not in ids or ids[needed][2] < AWAKE_MIN_WIDTH:
            raise Fail(f"{needed} missing or not awake on the modifier ring")
    tab, command = ids["ring.key.tab"][:2], ids["ring.modifier.command"][:2]

    # One burst: Tab, then Command (latched for one key) + Tab.
    tap_xy(tab)
    time.sleep(BURST_GAP)
    tap_xy(command)
    time.sleep(BURST_GAP)
    tap_xy(tab)
    time.sleep(0.8)
    screenshot("after-keys")
    ring_pointers = [e for e in rfb_events() if e["event"] == "pointer"]
    if ring_pointers:
        raise Fail(f"ring taps leaked to the Mac as pointer events: {ring_pointers}")

    # Canvas regression check (#17): a single finger tap away from the ring is a left click.
    width, height = 402.0, 874.0
    raw = json.loads((RESULTS / "ui-last.json").read_text())
    top = raw[0] if isinstance(raw, list) and raw else raw
    frame = top.get("frame") if isinstance(top, dict) else None
    if frame:
        width, height = float(frame["width"]), float(frame["height"])
    tap_xy((width * 0.3, height * 0.45))
    time.sleep(1.0)
    screenshot("canvas-tap")


def check_log():
    events = rfb_events()
    keys = [(e["down"], e["keysym"]) for e in events if e["event"] == "key"]
    pointers = [e for e in events if e["event"] == "pointer"]
    expected_keys = [(True, "0xff09"), (False, "0xff09"),
                     (True, "0xffeb"), (True, "0xff09"), (False, "0xff09"), (False, "0xffeb")]
    if keys != expected_keys:
        raise Fail(f"keysym order mismatch:\n  expected {expected_keys}\n  got      {keys}")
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
