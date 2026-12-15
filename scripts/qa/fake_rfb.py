#!/usr/bin/env python3
"""Throwaway RFB 3.8 server for testing Poltergeist end to end in the simulator.

No authentication by default (pass "vnc-auth" to ask for a VNC password and accept any),
a static 1440x900 desktop-like framebuffer, raw encoding only.
Every KeyEvent, PointerEvent and ClientCutText is appended to a JSON-lines log so a test
can assert exactly which keysyms / button masks the app sent. Binds 127.0.0.1 only.

Usage: python3 fake_rfb.py [port=5901] [log=rfb-events.jsonl] [vnc-auth] [--dual]
With --dual, honor requested regions and report two 720x900 screens to supporting clients.
Run it as a background process; add a screen in the app with host 127.0.0.1 and this port.
"""
import json, os, socket, struct, sys, threading, time

DUAL = "--dual" in sys.argv[1:]
ARGS = [arg for arg in sys.argv[1:] if arg != "--dual" and not arg.startswith("--chaos=")]
CHAOS = next((arg.split("=", 1)[1] for arg in sys.argv[1:] if arg.startswith("--chaos=")), None)
if CHAOS not in {None, "drop-after-frame", "midframe", "slow", "garbage"}:
    raise SystemExit(f"unknown chaos mode: {CHAOS}")
PORT = int(ARGS[0]) if len(ARGS) > 0 else 5901
LOG = ARGS[1] if len(ARGS) > 1 else "rfb-events.jsonl"
# Third argument "vnc-auth": ask for a VNC password and log "auth-response" when one arrives.
VNC_AUTH = len(ARGS) > 2 and ARGS[2] == "vnc-auth"
W, H = 1440, 900
EXTENDED_DESKTOP_SIZE = -308


def make_pixels():
    px = []
    for y in range(H):
        for x in range(W):
            r = int(60 + 150 * x / W); g = int(80 + 60 * y / H); b = int(170 - 80 * x / W)
            if 120 < x < 700 and 140 < y < 560:          # light "window" with title bar
                r = g = b = 210 if y < 170 else 236
            elif 600 < x < 1250 and 380 < y < 780:       # dark "window"
                r = g = b = 30
            elif 400 < x < 1040 and 830 < y < 880:       # "dock"
                r = g = b = 200
            px.append((r, g, b))
    return px


PIXELS = make_pixels()


def recv_exact(conn, n):
    data = b""
    while len(data) < n:
        chunk = conn.recv(n - len(data))
        if not chunk:
            raise ConnectionError("closed")
        data += chunk
    return data


def log(event):
    event["t"] = time.time()
    with open(LOG, "a") as f:
        f.write(json.dumps(event) + "\n")


def encode(fmt):
    bpp, depth, big, true_color, rmax, gmax, bmax, rs, gs, bs = fmt
    code = {1: "B", 2: "H", 4: "I"}[bpp // 8]
    pack = struct.Struct((">" if big else "<") + code).pack
    out = bytearray()
    for (r, g, b) in PIXELS:
        out += pack(((r * rmax // 255) << rs) | ((g * gmax // 255) << gs) | ((b * bmax // 255) << bs))
    return bytes(out)


def dual_layout():
    # ExtendedDesktopSize must be in its own update, separate from pixel data.
    header = struct.pack(">BxHHHHHiB3x", 0, 1, 0, 0, W, H, EXTENDED_DESKTOP_SIZE, 2)
    return header + b"".join(struct.pack(">IHHHHI", i + 1, i * (W // 2), 0, W // 2, H, 0)
                             for i in range(2))


def raw_region(pixels, stride, x, y, width, height):
    if (x, y, width, height) == (0, 0, W, H):
        return pixels
    return b"".join(pixels[(row * W + x) * stride:(row * W + x + width) * stride]
                    for row in range(y, y + height))


def handle(conn):
    fmt = (32, 24, 0, 1, 255, 255, 255, 16, 8, 0)
    cache = {}
    conn.sendall(b"RFB 003.008\n")
    recv_exact(conn, 12)
    if VNC_AUTH:
        conn.sendall(bytes([1, 2]))      # one security type: VNC Authentication
        recv_exact(conn, 1)
        conn.sendall(os.urandom(16))     # challenge
        recv_exact(conn, 16)             # DES response; any password is accepted
        log({"event": "auth-response"})
    else:
        log({"event": "offered-none"})
        conn.sendall(bytes([1, 1]))      # one security type: None
        choice = recv_exact(conn, 1)
        log({"event": "security-choice", "type": choice[0]})
        if choice != bytes([1]):
            raise ConnectionError("unexpected security choice")
    conn.sendall(struct.pack(">I", 0))   # SecurityResult OK
    recv_exact(conn, 1)                  # ClientInit
    name = b"Fake Mac"
    conn.sendall(struct.pack(">HHBBBBHHHBBB3xI", W, H, *fmt, len(name)) + name)
    log({"event": "connected"})
    sent_full = False
    extended = False
    while True:
        kind = recv_exact(conn, 1)[0]
        if kind == 0:                    # SetPixelFormat
            recv_exact(conn, 3)
            fmt = struct.unpack(">BBBBHHHBBB3x", recv_exact(conn, 16))
            log({"event": "pixelformat", "fmt": list(fmt)})
        elif kind == 2:                  # SetEncodings
            _, n = struct.unpack(">BH", recv_exact(conn, 3))
            encodings = recv_exact(conn, 4 * n)
            extended = DUAL and EXTENDED_DESKTOP_SIZE in struct.unpack(f">{n}i", encodings)
        elif kind == 3:                  # FramebufferUpdateRequest
            incremental, x, y, w, h = struct.unpack(">BHHHH", recv_exact(conn, 9))
            if DUAL:
                region = {"x": x, "y": y, "width": w, "height": h}
                log({"event": "request", "incremental": bool(incremental), **region})
                if not w or not h or x + w > W or y + h > H:
                    raise ConnectionError("invalid update region")
                if extended and not incremental:
                    conn.sendall(dual_layout())
                    log({"event": "layout", "screens": 2})
            else:
                x, y, w, h = 0, 0, W, H
            if incremental and sent_full:
                time.sleep(0.2)
                conn.sendall(struct.pack(">BxH", 0, 0))
                continue
            if fmt not in cache:
                cache[fmt] = encode(fmt)
            pixels = raw_region(cache[fmt], fmt[0] // 8, x, y, w, h)
            frame = struct.pack(">BxH", 0, 1) + struct.pack(">HHHHi", x, y, w, h, 0) + pixels
            if CHAOS == "slow":
                time.sleep(2)
                for start in range(0, len(frame), 65536):
                    conn.sendall(frame[start:start + 65536])
                    time.sleep(0.01)
                log({"event": "chaos", "mode": CHAOS})
            elif CHAOS == "midframe":
                conn.sendall(frame[:16 + len(pixels) // 2])
                log({"event": "chaos", "mode": CHAOS})
                return
            else:
                conn.sendall(frame)
                if CHAOS == "drop-after-frame":
                    log({"event": "chaos", "mode": CHAOS})
                    return
                if CHAOS == "garbage":
                    conn.sendall(b"\xff")
                    log({"event": "chaos", "mode": CHAOS})
            if DUAL:
                log({"event": "raw", **region})
            sent_full = True
        elif kind == 4:                  # KeyEvent
            down, key = struct.unpack(">B2xI", recv_exact(conn, 7))
            log({"event": "key", "down": bool(down), "keysym": hex(key)})
        elif kind == 5:                  # PointerEvent (mask 1=left, 4=right)
            mask, x, y = struct.unpack(">BHH", recv_exact(conn, 5))
            log({"event": "pointer", "mask": mask, "x": x, "y": y})
        elif kind == 6:                  # ClientCutText
            recv_exact(conn, 3)
            (n,) = struct.unpack(">i", recv_exact(conn, 4))
            text = recv_exact(conn, abs(n)) if n > 0 else b""
            log({"event": "cuttext", "text": text.decode("latin-1")})
        else:
            log({"event": "unknown", "type": kind})
            return


def main():
    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", PORT))
    srv.listen(4)
    print(f"listening on 127.0.0.1:{PORT}, log {LOG}", flush=True)
    while True:
        conn, _ = srv.accept()

        def run(c=conn):
            try:
                handle(c)
            except Exception as e:  # noqa: BLE001
                log({"event": "closed", "why": str(e)})
            finally:
                c.close()
        threading.Thread(target=run, daemon=True).start()


if __name__ == "__main__":
    main()
