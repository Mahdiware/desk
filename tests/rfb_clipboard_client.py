#!/usr/bin/env python3
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Minimal RFB 3.8 client used by Desk's clipboard integration tests.
# It speaks the same legacy ClientCutText/ServerCutText messages as a real VNC
# viewer. This is a *simulated RFB client*, not TigerVNC Viewer.

import select
import socket
import struct
import subprocess
import time

# DES bit-reversal table required by RFB VNC authentication.
_DES_PAD = [
    0x00, 0x80, 0x40, 0xC0, 0x20, 0xA0, 0x60, 0xE0,
    0x10, 0x90, 0x50, 0xD0, 0x30, 0xB0, 0x70, 0xF0,
    0x08, 0x88, 0x48, 0xC8, 0x28, 0xA8, 0x68, 0xE8,
    0x18, 0x98, 0x58, 0xD8, 0x38, 0xB8, 0x78, 0xF8,
    0x04, 0x84, 0x44, 0xC4, 0x24, 0xA4, 0x64, 0xE4,
    0x14, 0x94, 0x54, 0xD4, 0x34, 0xB4, 0x74, 0xF4,
    0x0C, 0x8C, 0x4C, 0xCC, 0x2C, 0xAC, 0x6C, 0xEC,
    0x1C, 0x9C, 0x5C, 0xDC, 0x3C, 0xBC, 0x7C, 0xFC,
    0x02, 0x82, 0x42, 0xC2, 0x22, 0xA2, 0x62, 0xE2,
    0x12, 0x92, 0x52, 0xD2, 0x32, 0xB2, 0x72, 0xF2,
    0x0A, 0x8A, 0x4A, 0xCA, 0x2A, 0xAA, 0x6A, 0xEA,
    0x1A, 0x9A, 0x5A, 0xDA, 0x3A, 0xBA, 0x7A, 0xFA,
    0x06, 0x86, 0x46, 0xC6, 0x26, 0xA6, 0x66, 0xE6,
    0x16, 0x96, 0x56, 0xD6, 0x36, 0xB6, 0x76, 0xF6,
    0x0E, 0x8E, 0x4E, 0xCE, 0x2E, 0xAE, 0x6E, 0xEE,
    0x1E, 0x9E, 0x5E, 0xDE, 0x3E, 0xBE, 0x7E, 0xFE,
    0x01, 0x81, 0x41, 0xC1, 0x21, 0xA1, 0x61, 0xE1,
    0x11, 0x91, 0x51, 0xD1, 0x31, 0xB1, 0x71, 0xF1,
    0x09, 0x89, 0x49, 0xC9, 0x29, 0xA9, 0x69, 0xE9,
    0x19, 0x99, 0x59, 0xD9, 0x39, 0xB9, 0x79, 0xF9,
    0x05, 0x85, 0x45, 0xC5, 0x25, 0xA5, 0x65, 0xE5,
    0x15, 0x95, 0x55, 0xD5, 0x35, 0xB5, 0x75, 0xF5,
    0x0D, 0x8D, 0x4D, 0xCD, 0x2D, 0xAD, 0x6D, 0xED,
    0x1D, 0x9D, 0x5D, 0xDD, 0x3D, 0xBD, 0x7D, 0xFD,
    0x03, 0x83, 0x43, 0xC3, 0x23, 0xA3, 0x63, 0xE3,
    0x13, 0x93, 0x53, 0xD3, 0x33, 0xB3, 0x73, 0xF3,
    0x0B, 0x8B, 0x4B, 0xCB, 0x2B, 0xAB, 0x6B, 0xEB,
    0x1B, 0x9B, 0x5B, 0xDB, 0x3B, 0xBB, 0x7B, 0xFB,
    0x07, 0x87, 0x47, 0xC7, 0x27, 0xA7, 0x67, 0xE7,
    0x17, 0x97, 0x57, 0xD7, 0x37, 0xB7, 0x77, 0xF7,
    0x0F, 0x8F, 0x4F, 0xCF, 0x2F, 0xAF, 0x6F, 0xEF,
    0x1F, 0x9F, 0x5F, 0xDF, 0x3F, 0xBF, 0x7F, 0xFF,
]


def _recv_exact(sock, n):
    buf = b""
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise EOFError("VNC connection closed")
        buf += chunk
    return buf


def _vnc_auth(challenge, password):
    key = bytes(_DES_PAD[ord(c)] for c in (password + "\0" * 8)[:8])
    return subprocess.check_output(
        ["openssl", "enc", "-provider", "legacy", "-provider", "default",
         "-des-ecb", "-nopad", "-K", key.hex()],
        input=challenge,
        stderr=subprocess.DEVNULL,
    )[:16]


class RFBClient:
    """RFB 3.8 client supporting legacy VNC cut text exchange."""

    def __init__(self, host, port, password=None, timeout=10):
        self.sock = socket.create_connection((host, port), timeout)
        self.sock.settimeout(5.0)
        banner = _recv_exact(self.sock, 12)
        if not banner.startswith(b"RFB 003.00"):
            raise RuntimeError("unexpected RFB version: %r" % banner)
        self.sock.sendall(b"RFB 003.008\n")
        count = _recv_exact(self.sock, 1)[0]
        types = _recv_exact(self.sock, count)
        sec = 2 if 2 in types else (1 if 1 in types else types[0])
        self.sock.sendall(bytes([sec]))
        if sec == 2:
            if not password:
                raise RuntimeError("server requires VNC password authentication")
            self.sock.sendall(_vnc_auth(_recv_exact(self.sock, 16), password))
        elif sec != 1:
            raise RuntimeError("unsupported VNC security type %d" % sec)
        if struct.unpack(">I", _recv_exact(self.sock, 4))[0] != 0:
            raise RuntimeError("VNC authentication failed")
        self.sock.sendall(b"\x01")  # ClientInit: shared connection
        self.server_init = _recv_exact(self.sock, 24)
        name_len = struct.unpack(">I", self.server_init[20:24])[0]
        self.desktop_name = _recv_exact(self.sock, name_len)
        self.pending = bytearray()
        # Client->server 2: SetEncodings (Raw only, keeps update framing simple).
        self.sock.sendall(b"\x02\x00" + struct.pack(">Hi", 1, 0))

    def send_cut_text(self, text):
        data = text.encode("utf-8") if isinstance(text, str) else text
        # Client->server 6: ClientCutText (3 padding bytes + U32 length).
        self.sock.sendall(b"\x06\0\0\0" + struct.pack(">I", len(data)) + data)

    def _skip_framebuffer_update(self):
        if len(self.pending) < 4:
            return None
        nrects = struct.unpack(">H", self.pending[2:4])[0]
        pos = 4  # start of the next rectangle header
        for _ in range(nrects):
            if len(self.pending) < pos + 12:
                return None
            rw, rh, enc = struct.unpack(">HHi", self.pending[pos + 4:pos + 12])
            pos += 12
            if enc < 0:  # pseudo-encoding (cursor, compress level, ...): no data
                continue
            if enc == 0:  # Raw, 32bpp
                pos += rw * rh * 4
            elif enc == 1:  # CopyRect
                pos += 4
            elif enc in (6, 15, 16):  # Zlib, TRLE, ZRLE: U32 length prefix
                if len(self.pending) < pos + 4:
                    return None
                pos += 4 + struct.unpack(">I", self.pending[pos:pos + 4])[0]
            else:
                raise RuntimeError("unsupported RFB encoding in update: %d" % enc)
            if len(self.pending) < pos:
                return None
        del self.pending[:pos]
        return True

    def _read_message(self, deadline):
        while True:
            if not self.pending:
                remaining = min(deadline - time.time(), 0.5)
                if deadline - time.time() <= 0:
                    return None
                ready, _, _ = select.select([self.sock], [], [], max(0.0, remaining))
                if not ready:
                    return None
                chunk = self.sock.recv(65536)
                if not chunk:
                    raise EOFError("VNC connection closed")
                self.pending.extend(chunk)
            msg = self.pending[0]
            if msg == 3:  # ServerCutText
                if len(self.pending) < 8:
                    pass
                else:
                    n = struct.unpack(">I", self.pending[4:8])[0]
                    if len(self.pending) >= 8 + n:
                        text = bytes(self.pending[8:8 + n])
                        del self.pending[:8 + n]
                        return ("cut", text.decode("utf-8", "replace"))
            elif msg == 0:  # FramebufferUpdate
                if self._skip_framebuffer_update():
                    continue
            elif msg == 1:  # SetColourMapEntries
                if len(self.pending) >= 6:
                    n = struct.unpack(">H", self.pending[4:6])[0]
                    if len(self.pending) >= 6 + n * 6:
                        del self.pending[:6 + n * 6]
                        continue
            elif msg == 2:  # Bell
                del self.pending[:1]
                continue
            else:
                raise RuntimeError(
                    "unexpected RFB server message %d (pending=%s)"
                    % (msg, bytes(self.pending[:32]).hex())
                )
            remaining = min(deadline - time.time(), 0.5)
            if deadline - time.time() <= 0:
                return None
            ready, _, _ = select.select([self.sock], [], [], max(0.0, remaining))
            if not ready:
                return None
            chunk = self.sock.recv(65536)
            if not chunk:
                raise EOFError("VNC connection closed")
            self.pending.extend(chunk)

    def pump(self, seconds):
        """Collect ServerCutText events while keeping the RFB connection alive."""
        deadline = time.time() + seconds
        events = []
        next_keepalive = time.time() + 1.5
        while time.time() < deadline:
            if time.time() >= next_keepalive:
                # Client->server 3: FramebufferUpdateRequest (0 rects).
                self.sock.sendall(b"\x03\x00" + b"\x00" * 8)
                next_keepalive = time.time() + 1.5
            msg = self._read_message(deadline)
            if msg and msg[0] == "cut":
                events.append(msg[1])
        return events

    def close(self):
        self.sock.close()

    def __enter__(self):
        return self

    def __exit__(self, *_exc):
        self.close()
