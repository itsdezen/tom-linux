#!/usr/bin/env python3
"""QMP driver for the Tom Preview interactive wizard evidence test.

Connects to the QMP socket of a `tom-testbed play --headless` VM, drives the
installer with keyboard events, captures PNG screenshots under screens/, and
verifies the installed preview root boots to the installed shell screen.
"""

import json
import os
import socket
import struct
import sys
import time
import zlib


class QMP:
    def __init__(self, sock_path):
        self.sock_path = sock_path
        self.sock = None
        self.file = None

    def connect(self, timeout=60):
        deadline = time.time() + timeout
        while time.time() < deadline:
            if os.path.exists(self.sock_path):
                try:
                    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    s.settimeout(5)
                    s.connect(self.sock_path)
                    f = s.makefile("rwb")
                    f.readline()  # greeting
                    self.sock, self.file = s, f
                    self.cmd("qmp_capabilities")
                    return
                except OSError:
                    pass
            time.sleep(0.1)
        raise RuntimeError("QMP socket did not become ready: " + self.sock_path)

    def cmd(self, name, args=None):
        obj = {"execute": name}
        if args:
            obj["arguments"] = args
        self.file.write((json.dumps(obj) + "\n").encode())
        self.file.flush()
        while True:
            line = self.file.readline()
            if not line:
                return None
            try:
                out = json.loads(line)
            except Exception:
                continue
            if "return" in out or "error" in out:
                return out

    def sendkey(self, key):
        self.cmd("human-monitor-command", {"command-line": "sendkey " + key})
        time.sleep(0.14)

    def typ(self, text):
        special = {" ": "spc", "-": "minus", "_": "shift-minus", ".": "dot", "/": "slash"}
        for ch in text:
            if ch in special:
                self.sendkey(special[ch])
            elif ch.isupper():
                self.sendkey("shift-" + ch.lower())
            else:
                self.sendkey(ch)

    def screenshot(self, path):
        res = self.cmd("screendump", {"filename": path, "format": "png"})
        if not res or "error" in res:
            raise RuntimeError("screendump failed: %r" % (res,))
        if not os.path.exists(path) or os.path.getsize(path) < 500:
            raise RuntimeError("screenshot missing or blank: " + path)


def png_bright_pixels(path):
    """Return (width, height, bright pixel count) for an 8-bit RGB/RGBA PNG."""
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise RuntimeError("not a PNG: " + path)
    pos = 8
    idat = b""
    w = h = bit_depth = color_type = None
    while pos < len(data):
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        chunk_type = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if chunk_type == b"IHDR":
            w, h, bit_depth, color_type = struct.unpack(">IIBB", chunk[:10])
        elif chunk_type == b"IDAT":
            idat += chunk
    if bit_depth != 8 or color_type not in (2, 6):
        raise RuntimeError("unsupported PNG format: %r/%r" % (bit_depth, color_type))
    bpp = 3 if color_type == 2 else 4
    stride = w * bpp
    raw = zlib.decompress(idat)
    prev = bytearray(stride)
    idx = 0
    bright = 0
    for _ in range(h):
        filt = raw[idx]
        idx += 1
        row = bytearray(raw[idx:idx + stride])
        idx += stride
        for x in range(stride):
            a = row[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if filt == 1:
                row[x] = (row[x] + a) & 255
            elif filt == 2:
                row[x] = (row[x] + b) & 255
            elif filt == 3:
                row[x] = (row[x] + ((a + b) // 2)) & 255
            elif filt == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                row[x] = (row[x] + pr) & 255
        for x in range(0, stride, bpp):
            if max(row[x], row[x + 1], row[x + 2]) > 120:
                bright += 1
        prev = row
    return w, h, bright


def main():
    if len(sys.argv) != 4:
        raise SystemExit("usage: preview-driver.py <run_dir> <serial_log> <qmp_sock>")
    run_dir, serial_path, qmp_sock = sys.argv[1:4]
    screens = os.path.join(run_dir, "screens")
    os.makedirs(screens, exist_ok=True)

    def serial():
        try:
            with open(serial_path, encoding="utf-8", errors="replace") as fh:
                return fh.read()
        except OSError:
            return ""

    def wait_for(marker, timeout=90):
        deadline = time.time() + timeout
        while time.time() < deadline:
            if marker in serial():
                return
            time.sleep(0.1)
        tail = serial()[-2000:]
        raise RuntimeError("timed out waiting for %r\n--- serial tail ---\n%s" % (marker, tail))

    qmp = QMP(qmp_sock)
    qmp.connect(60)

    def shot(name):
        path = os.path.join(screens, name + ".png")
        qmp.screenshot(path)
        print("screenshot: " + path)

    try:
        wait_for("TOM_PREVIEW: screen=splash", 60)
        wait_for("TOM_PREVIEW: splash ready", 60)
        splash_path = os.path.join(screens, "01-splash.png")
        for attempt in range(6):
            time.sleep(0.25)
            qmp.screenshot(splash_path)
            w, h, bright = png_bright_pixels(splash_path)
            if w >= 640 and h >= 480 and bright >= 5000:
                print("screenshot: %s (splash %dx%d, %d bright pixels)" % (splash_path, w, h, bright))
                break
        else:
            raise RuntimeError("splash screenshot is blank/dark after retries: %s" % splash_path)
        wait_for("TOM_PREVIEW: screen=language")
        shot("02-language")
        qmp.sendkey("ret")
        wait_for("TOM_PREVIEW: screen=keyboard")
        shot("03-keyboard")
        qmp.typ("tom")
        qmp.sendkey("ret")
        wait_for("TOM_PREVIEW: screen=timezone")
        shot("04-timezone")
        qmp.sendkey("ret")
        wait_for("TOM_PREVIEW: screen=network")
        shot("05-network")
        qmp.sendkey("ret")
        wait_for("TOM_PREVIEW: screen=disk")
        shot("06-disk")
        qmp.sendkey("spc")
        qmp.sendkey("tab")
        qmp.sendkey("ret")
        wait_for("TOM_PREVIEW: screen=account")
        shot("07-account")
        qmp.typ("tom")
        qmp.sendkey("tab")
        qmp.typ("tompass")
        qmp.sendkey("tab")
        qmp.typ("tompass")
        qmp.sendkey("tab")
        qmp.sendkey("ret")
        wait_for("TOM_PREVIEW: screen=encryption")
        shot("08-encryption")
        qmp.sendkey("tab")
        qmp.sendkey("ret")
        wait_for("TOM_PREVIEW: screen=progress")
        time.sleep(0.7)
        shot("09-progress")
        wait_for("TOM_PREVIEW: screen=complete", 90)
        shot("10-complete")
        qmp.sendkey("ret")
        wait_for("TOM_PREVIEW: init mode=installed", 90)
        wait_for("TOM_PREVIEW: screen=installed user=tom", 60)
        wait_for("TOM_PREVIEW: installed console shell ready on ttyAMA0", 30)
        time.sleep(0.5)
        shot("11-installed")
        print("preview screenshots captured: 11")
    finally:
        try:
            qmp.cmd("quit")
        except Exception:
            pass


if __name__ == "__main__":
    main()
