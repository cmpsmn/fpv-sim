#!/usr/bin/env python3
"""Talks MSP to the sim through its WebSocket bridge, the way the Betaflight App does.

  msp_ws_probe.py [--port 5770] [--reboot]

Asks for the API version, firmware and craft name; with --reboot also sends "Save and
reboot" (MSP_EEPROM_WRITE, MSP_SET_REBOOT), waits for the bridge to drop the connection and
reconnects. Standard library only. Exits 0 on success.
"""
import argparse
import base64
import os
import socket
import struct
import sys
import time


def ws_connect(port):
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    key = base64.b64encode(os.urandom(16)).decode()
    s.sendall((f"GET / HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nUpgrade: websocket\r\n"
               f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n"
               "Origin: https://app.betaflight.com\r\n\r\n").encode())
    resp = b""
    while b"\r\n\r\n" not in resp:
        chunk = s.recv(1024)
        if not chunk:
            raise RuntimeError("bridge closed during handshake")
        resp += chunk
    if b" 101 " not in resp.split(b"\r\n")[0]:
        raise RuntimeError("handshake refused: " + resp.split(b"\r\n")[0].decode())
    return s, resp.split(b"\r\n\r\n", 1)[1]


def ws_send(s, payload):
    mask = os.urandom(4)
    head = bytes([0x82])
    n = len(payload)
    head += bytes([0x80 | n]) if n < 126 else bytes([0x80 | 126]) + struct.pack(">H", n)
    s.sendall(head + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))


def ws_read(s, buf, timeout):
    """Returns (payload bytes of all frames read, rest) within timeout; None payload on close."""
    s.settimeout(timeout)
    out = b""
    deadline = time.time() + timeout
    while time.time() < deadline:
        while len(buf) >= 2:
            n = buf[1] & 0x7F
            pos = 2
            if n == 126:
                if len(buf) < 4:
                    break
                n = struct.unpack(">H", buf[2:4])[0]
                pos = 4
            if len(buf) < pos + n:
                break
            op = buf[0] & 0x0F
            if op == 8:
                return None, b""
            out += buf[pos:pos + n]
            buf = buf[pos + n:]
        if out:
            return out, buf
        try:
            chunk = s.recv(4096)
        except socket.timeout:
            break
        if not chunk:
            return None, b""
        buf += chunk
    return out, buf


def msp(cmd, data=b""):
    body = bytes([len(data), cmd]) + data
    crc = 0
    for b in body:
        crc ^= b
    return b"$M<" + body + bytes([crc])


def request(s, buf, cmd, data=b""):
    ws_send(s, msp(cmd, data))
    got = b""
    deadline = time.time() + 5
    while time.time() < deadline:
        chunk, buf = ws_read(s, buf, 1.0)
        if chunk is None:
            raise RuntimeError("connection closed")
        got += chunk
        i = got.find(b"$M>")
        if i >= 0 and len(got) >= i + 5 and len(got) >= i + 6 + got[i + 3]:
            n = got[i + 3]
            if got[i + 4] == cmd:
                return got[i + 5:i + 5 + n], buf
            got = got[i + 6 + n:]
    raise RuntimeError(f"no answer to MSP {cmd}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=5770)
    ap.add_argument("--reboot", action="store_true")
    a = ap.parse_args()
    s, buf = ws_connect(a.port)
    api, buf = request(s, buf, 1)
    fc, buf = request(s, buf, 2)
    ver, buf = request(s, buf, 3)
    name, buf = request(s, buf, 10)
    print(f"API {api[1]}.{api[2]}, {fc[:4].decode()} {ver[0]}.{ver[1]}.{ver[2]}, craft '{name.decode()}'")
    if a.reboot:
        request(s, buf, 250)  # MSP_EEPROM_WRITE
        ws_send(s, msp(68))   # MSP_SET_REBOOT
        deadline = time.time() + 20
        closed = False
        while time.time() < deadline and not closed:
            chunk, buf = ws_read(s, buf, 1.0)
            closed = chunk is None
        s.close()
        if not closed:
            print("bridge did not drop the connection on reboot")
            return 1
        print("rebooting, connection dropped")
        for _ in range(60):
            time.sleep(0.5)
            try:
                s, buf = ws_connect(a.port)
                api, buf = request(s, buf, 1)
                print(f"reconnected after reboot, API {api[1]}.{api[2]}")
                return 0
            except (OSError, RuntimeError):
                continue
        print("could not reconnect after the reboot")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
