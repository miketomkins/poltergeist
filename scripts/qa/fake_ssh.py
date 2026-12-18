#!/usr/bin/env python3
"""Scripted SSH server for terminal QA (docs/qa-flows/07) and PoltergeistSSH's live tests.

Listens on 127.0.0.1, accepts one password (default user "qa", password "ghost") and starts a
tiny line-echo "shell" on a PTY. Every event is logged as one JSON line so a flow can assert
what the app actually sent: authentication attempts (never the password itself, only whether
it matched), PTY size, window changes, and each chunk of bytes received as hex.

Usage:
  fake_ssh.py PORT LOG [--host-key PATH] [--user NAME] [--password PW] [--keys-only]
              [--authorized-keys PATH]

--host-key PATH keeps the server's key in PATH (created on first use), so the app's trust
prompt appears once; point it at a new path to simulate a changed key. --keys-only refuses
passwords, as many Linux servers do. --authorized-keys PATH accepts the public keys listed
in PATH (OpenSSH "type base64 [comment]" lines, re-read on every attempt, so a test can add
a synthetic key while the server runs); without it every key is refused. Public-key attempts
log the key's type and fingerprint, never private material.

Needs paramiko (pip install paramiko==5.1.0, or `uv run --with paramiko==5.1.0`).
"""
import argparse
import base64
import hashlib
import json
import os
import socket
import sys
import threading
import time

import paramiko

PROMPT = b"qa@fake ~ % "


class Log:
    def __init__(self, path):
        self.path = path
        self.lock = threading.Lock()

    def write(self, event, **fields):
        record = {"t": round(time.time(), 3), "event": event, **fields}
        with self.lock, open(self.path, "a") as handle:
            handle.write(json.dumps(record) + "\n")


def load_host_key(path):
    if path and os.path.exists(path):
        return paramiko.ECDSAKey.from_private_key_file(path)
    key = paramiko.ECDSAKey.generate(bits=256)
    if path:
        key.write_private_key_file(path)
    return key


def openssh_line(key):
    return f"{key.get_name()} {key.get_base64()}"


def fingerprint(key):
    digest = hashlib.sha256(key.asbytes()).digest()
    return "SHA256:" + base64.b64encode(digest).decode().rstrip("=")


class Server(paramiko.ServerInterface):
    def __init__(self, log, user, password, keys_only, authorized_keys):
        self.log = log
        self.user = user
        self.password = password
        self.keys_only = keys_only
        self.authorized_keys = authorized_keys
        self.shell_ready = threading.Event()

    def get_allowed_auths(self, username):
        return "publickey" if self.keys_only else "password,publickey"

    def check_auth_password(self, username, password):
        if self.keys_only:
            self.log.write("auth", method="password", username=username, ok=False, refused=True)
            return paramiko.AUTH_FAILED
        ok = username == self.user and password == self.password
        self.log.write("auth", method="password", username=username, ok=ok)
        return paramiko.AUTH_SUCCESSFUL if ok else paramiko.AUTH_FAILED

    def authorized(self):
        if not self.authorized_keys or not os.path.exists(self.authorized_keys):
            return set()
        with open(self.authorized_keys) as handle:
            return {" ".join(line.split()[:2]) for line in handle if len(line.split()) >= 2}

    def check_auth_publickey(self, username, key):
        ok = username == self.user and openssh_line(key) in self.authorized()
        self.log.write("auth", method="publickey", username=username, ok=ok,
                       key_type=key.get_name(), fingerprint=fingerprint(key))
        return paramiko.AUTH_SUCCESSFUL if ok else paramiko.AUTH_FAILED

    def check_channel_request(self, kind, chanid):
        return paramiko.OPEN_SUCCEEDED if kind == "session" else paramiko.OPEN_FAILED_ADMINISTRATIVELY_PROHIBITED

    def check_channel_pty_request(self, channel, term, width, height, pixelwidth, pixelheight, modes):
        self.log.write("pty", term=term.decode() if isinstance(term, bytes) else term, cols=width, rows=height)
        return True

    def check_channel_env_request(self, channel, name, value):
        self.log.write("env", name=name.decode() if isinstance(name, bytes) else name,
                       value=value.decode() if isinstance(value, bytes) else value)
        return True

    def check_channel_shell_request(self, channel):
        self.log.write("shell")
        self.shell_ready.set()
        return True

    def check_channel_window_change_request(self, channel, width, height, pixelwidth, pixelheight):
        self.log.write("resize", cols=width, rows=height)
        return True


def run_shell(channel, log):
    channel.sendall(b"Welcome to the fake SSH server.\r\n" + PROMPT)
    line = bytearray()
    while True:
        data = channel.recv(4096)
        if not data:
            break
        log.write("recv", hex=data.hex(), text=data.decode("utf-8", "replace"))
        for byte in data:
            if byte == 0x0D:  # Return
                command = line.decode("utf-8", "replace").strip()
                line.clear()
                if command == "exit":
                    channel.sendall(b"\r\nlogout\r\n")
                    channel.send_exit_status(0)
                    log.write("exit", status=0)
                    return
                reply = b"\r\n"
                if command:
                    reply += b"you typed: " + command.encode() + b"\r\n"
                channel.sendall(reply + PROMPT)
            elif byte == 0x03:  # Ctrl-C
                line.clear()
                channel.sendall(b"^C\r\n" + PROMPT)
            elif byte == 0x7F:  # Delete
                if line:
                    line.pop()
                    channel.sendall(b"\b \b")
            elif byte >= 0x20:
                line.append(byte)
                channel.sendall(bytes([byte]))


def handle(client, address, host_key, args, log):
    log.write("connected", peer=f"{address[0]}:{address[1]}")
    transport = paramiko.Transport(client)
    transport.add_server_key(host_key)
    server = Server(log, args.user, args.password, args.keys_only, args.authorized_keys)
    try:
        transport.start_server(server=server)
    except (paramiko.SSHException, EOFError, OSError) as error:
        log.write("closed", reason=f"handshake: {error}")
        return
    channel = transport.accept(30)
    if channel is None:
        log.write("closed", reason="no channel")
        transport.close()
        return
    if not server.shell_ready.wait(10):
        log.write("closed", reason="no shell request")
        transport.close()
        return
    try:
        run_shell(channel, log)
    except (OSError, EOFError, paramiko.SSHException) as error:
        log.write("closed", reason=str(error))
    else:
        log.write("closed", reason="shell ended")
    finally:
        try:
            channel.close()
        finally:
            transport.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("port", type=int)
    parser.add_argument("log")
    parser.add_argument("--host-key")
    parser.add_argument("--user", default="qa")
    parser.add_argument("--password", default="ghost")
    parser.add_argument("--keys-only", action="store_true")
    parser.add_argument("--authorized-keys")
    args = parser.parse_args()

    log = Log(args.log)
    host_key = load_host_key(args.host_key)
    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("127.0.0.1", args.port))
    listener.listen(8)
    log.write("listening", port=args.port, host_key=openssh_line(host_key), fingerprint=fingerprint(host_key))
    print(f"fake_ssh listening on 127.0.0.1:{args.port} key {fingerprint(host_key)}", flush=True)
    try:
        while True:
            client, address = listener.accept()
            threading.Thread(target=handle, args=(client, address, host_key, args, log), daemon=True).start()
    except KeyboardInterrupt:
        pass
    finally:
        listener.close()


if __name__ == "__main__":
    sys.exit(main())
