#!/usr/bin/env python3
"""Contract tests for fake_rfb modes; uses only Python's standard library."""
import json
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SERVER = ROOT / "scripts" / "qa" / "fake_rfb.py"


class RFBClient:
    def __init__(self, port):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=5)
        self.sock.settimeout(5)
        self.sock.sendall(self.read_exact(12))  # ProtocolVersion echo
        self.assert_equal(self.read_exact(2), b"\x01\x01")
        self.sock.sendall(b"\x01")
        self.assert_equal(self.read_exact(4), b"\0\0\0\0")
        self.sock.sendall(b"\x01")
        header = self.read_exact(24)
        self.width, self.height = struct.unpack(">HH", header[:4])
        self.name = self.read_exact(struct.unpack(">I", header[20:24])[0])
        self.send_pixel_format()

    @staticmethod
    def assert_equal(actual, expected):
        if actual != expected:
            raise AssertionError(f"expected {expected!r}, got {actual!r}")

    def read_exact(self, length):
        data = bytearray()
        while len(data) < length:
            chunk = self.sock.recv(length - len(data))
            if not chunk:
                raise EOFError(f"socket closed after {len(data)}/{length} bytes")
            data.extend(chunk)
        return bytes(data)

    def send_pixel_format(self):
        self.sock.sendall(b"\0\0\0\0" + struct.pack(">BBBBHHHBBB3x", 32, 24, 0, 1, 255, 255, 255, 16, 8, 0))

    def request_frame(self):
        self.sock.sendall(struct.pack(">BBHHHH", 3, 0, 0, 0, self.width, self.height))

    def read_frame_prefix(self):
        self.assert_equal(self.read_exact(1), b"\0")
        self.assert_equal(self.read_exact(3), b"\0\0\x01")
        x, y, width, height, encoding = struct.unpack(">HHHHi", self.read_exact(12))
        self.assert_equal((x, y, width, height, encoding), (0, 0, self.width, self.height, 0))
        return width * height * 4


class FakeRFBTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.log = Path(self.tmp.name) / "events.jsonl"
        listener = socket.socket()
        listener.bind(("127.0.0.1", 0))
        self.port = listener.getsockname()[1]
        listener.close()
        self.proc = None
        self.client = None

    def tearDown(self):
        if self.client:
            self.client.sock.close()
        if self.proc:
            self.proc.terminate()
            self.proc.wait(timeout=5)
            if self.proc.stdout:
                self.proc.stdout.close()
            if self.proc.stderr:
                self.proc.stderr.close()
        self.tmp.cleanup()

    def start(self, mode=None, dual=False):
        command = [sys.executable, str(SERVER), str(self.port), str(self.log)]
        if dual:
            command.append("--dual")
        if mode:
            command.append(f"--chaos={mode}")
        self.proc = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        line = self.proc.stdout.readline().strip()
        self.assertIn("listening on 127.0.0.1", line)

    def events(self, until="chaos"):
        deadline = time.monotonic() + 2
        events = []
        while time.monotonic() < deadline:
            if self.log.exists():
                events = [json.loads(line) for line in self.log.read_text().splitlines()]
                if any(event.get("event") == until for event in events):
                    return events
            time.sleep(0.01)
        return events

    def test_refusal_is_distinct_from_an_accepted_connection(self):
        self.start()
        with socket.create_connection(("127.0.0.1", self.port), timeout=5) as sock:
            with sock.makefile("rb") as stream:
                sock.sendall(stream.read(12))
                self.assertEqual(stream.read(2), bytes([1, 1]))
        self.assertEqual([event["event"] for event in self.events("closed")],
                         ["offered-none", "closed"])

    def test_default_sends_one_clean_frame(self):
        self.start()
        client = self.client = RFBClient(self.port)
        client.request_frame()
        pixels = client.read_exact(client.read_frame_prefix())
        self.assertEqual(len(pixels), 1440 * 900 * 4)
        self.assertEqual(client.name, b"Fake Mac")
        choices = [e["type"] for e in self.events("connected") if e["event"] == "security-choice"]
        self.assertEqual(choices, [1])
        client.sock.close()

    def test_dual_negotiation_and_fresh_region(self):
        self.start(dual=True)
        client = self.client = RFBClient(self.port)
        # No layout before the client advertises ExtendedDesktopSize.
        client.request_frame()
        desktop = client.read_exact(client.read_frame_prefix())
        client.sock.sendall(struct.pack(">BxHiii", 2, 3, 0, -223, -308))
        for x in (720, 0):
            client.sock.sendall(struct.pack(">BBHHHH", 3, 0, x, 0, 720, 900))
            self.assertEqual(client.read_exact(4), b"\0\0\0\1")
            self.assertEqual(struct.unpack(">HHHHi", client.read_exact(12)), (0, 0, 1440, 900, -308))
            self.assertEqual(client.read_exact(4), b"\2\0\0\0")
            for screen in (1, 2):
                self.assertEqual(struct.unpack(">IHHHHI", client.read_exact(16)),
                                 (screen, (screen - 1) * 720, 0, 720, 900, 0))
            self.assertEqual(client.read_exact(4), b"\0\0\0\1")
            self.assertEqual(struct.unpack(">HHHHi", client.read_exact(12)), (x, 0, 720, 900, 0))
            expected = b"".join(desktop[start:start + 720 * 4]
                                for start in range(x * 4, len(desktop), 1440 * 4))
            self.assertEqual(client.read_exact(len(expected)), expected)
        client.sock.sendall(struct.pack(">BBHHHH", 3, 1, 0, 0, 720, 900))
        self.assertEqual(client.read_exact(4), bytes(4))
        events = self.events("layout")
        requests = [(e["incremental"], e["x"], e["y"], e["width"], e["height"])
                    for e in events if e["event"] == "request"]
        self.assertEqual(requests, [(False, 0, 0, 1440, 900), (False, 720, 0, 720, 900),
                                    (False, 0, 0, 720, 900), (True, 0, 0, 720, 900)])
        self.assertEqual([e["screens"] for e in events if e["event"] == "layout"], [2, 2])
        self.assertEqual([e["x"] for e in events if e["event"] == "raw"], [0, 720, 0])

    def test_default_ignores_extended_desktop_size(self):
        self.start()
        client = self.client = RFBClient(self.port)
        client.sock.sendall(struct.pack(">BxHi", 2, 1, -308))
        client.request_frame()
        client.read_exact(client.read_frame_prefix())
        self.assertFalse(any(e["event"] in {"request", "layout", "raw"} for e in self.events("connected")))

    def test_drop_after_frame_logs_then_closes(self):
        self.start("drop-after-frame")
        client = self.client = RFBClient(self.port)
        client.request_frame()
        client.read_exact(client.read_frame_prefix())
        self.assertEqual(client.sock.recv(1), b"")
        self.assertIn({"event": "chaos", "mode": "drop-after-frame"}, [{k: v for k, v in event.items() if k != "t"} for event in self.events()])

    def test_midframe_sends_partial_pixels_then_closes(self):
        self.start("midframe")
        client = self.client = RFBClient(self.port)
        client.request_frame()
        pixels = client.read_frame_prefix()
        partial = client.sock.recv(pixels)
        self.assertGreater(len(partial), 0)
        self.assertLess(len(partial), pixels)
        while client.sock.recv(65536):
            pass
        self.assertIn({"event": "chaos", "mode": "midframe"}, [{k: v for k, v in event.items() if k != "t"} for event in self.events()])

    def test_slow_delays_and_chunks_full_frame(self):
        self.start("slow")
        client = self.client = RFBClient(self.port)
        started = time.monotonic()
        client.request_frame()
        pixels = client.read_frame_prefix()
        self.assertGreaterEqual(time.monotonic() - started, 1.8)
        received = bytearray()
        chunks = 0
        while len(received) < pixels:
            received.extend(client.sock.recv(min(65536, pixels - len(received))))
            chunks += 1
        self.assertGreater(chunks, 1)
        self.assertIn({"event": "chaos", "mode": "slow"}, [{k: v for k, v in event.items() if k != "t"} for event in self.events()])

    def test_garbage_sends_invalid_message_and_keeps_socket_open(self):
        self.start("garbage")
        client = self.client = RFBClient(self.port)
        client.request_frame()
        client.read_exact(client.read_frame_prefix())
        self.assertEqual(client.read_exact(1), b"\xff")
        client.sock.settimeout(0.1)
        with self.assertRaises(socket.timeout):
            client.sock.recv(1)
        self.assertIn({"event": "chaos", "mode": "garbage"}, [{k: v for k, v in event.items() if k != "t"} for event in self.events()])


if __name__ == "__main__":
    unittest.main(verbosity=2)
