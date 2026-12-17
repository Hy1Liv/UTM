#!/usr/bin/env python3
"""Small QMP helper for the QuantumOS QEMU test.

Commands:
  qmp <socket> --screenshot out.ppm --png out.png [--label Name] [--compare old.ppm]
  click <socket> <guest_x> <guest_y>
"""

import argparse
import json
import os
import socket
import sys
import time


class Qmp:
    def __init__(self, path):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(30)
        self.sock.connect(path)
        self.buffer = b""
        greeting = self._read_message()
        if "QMP" not in greeting:
            raise RuntimeError("No QMP greeting: %r" % (greeting,))
        self.command("qmp_capabilities")

    def _read_message(self):
        while b"\n" not in self.buffer:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise RuntimeError("QMP socket closed")
            self.buffer += chunk
        line, self.buffer = self.buffer.split(b"\n", 1)
        return json.loads(line.decode("utf-8"))

    def command(self, name, arguments=None):
        message = {"execute": name}
        if arguments is not None:
            message["arguments"] = arguments
        self.sock.sendall((json.dumps(message) + "\n").encode("utf-8"))
        deadline = time.time() + 30
        while time.time() < deadline:
            reply = self._read_message()
            if "event" in reply:
                continue
            if "error" in reply:
                raise RuntimeError("QMP %s failed: %s" % (name, reply["error"]))
            if reply.get("return") is not None or name == "screendump":
                return reply.get("return")
        raise RuntimeError("QMP timeout for %s" % name)

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


def read_ppm(path):
    with open(path, "rb") as handle:
        data = handle.read()
    if not data.startswith(b"P6"):
        raise RuntimeError("%s is not a binary PPM" % path)
    index = 2
    tokens = []
    while len(tokens) < 3:
        while index < len(data) and data[index:index + 1] in b" \t\r\n":
            index += 1
        if data[index:index + 1] == b"#":
            while index < len(data) and data[index:index + 1] != b"\n":
                index += 1
            continue
        start = index
        while index < len(data) and data[index:index + 1] not in b" \t\r\n":
            index += 1
        tokens.append(int(data[start:index]))
    index += 1
    width, height, maxval = tokens
    if maxval != 255:
        raise RuntimeError("Unsupported PPM maxval %d" % maxval)
    pixels = data[index:index + width * height * 3]
    if len(pixels) != width * height * 3:
        raise RuntimeError("PPM pixel data is cut short")
    return width, height, pixels


def screenshot(qmp, path, png, label, compare):
    if os.path.exists(path):
        os.remove(path)
    qmp.command("screendump", {"filename": path})
    for _ in range(100):
        if os.path.exists(path) and os.path.getsize(path) > 1000:
            break
        time.sleep(0.05)
    width, height, pixels = read_ppm(path)
    if width != 480 or height != 1040:
        raise RuntimeError("%s: screenshot is %dx%d, expected 480x1040" % (label, width, height))

    total = width * height
    colors = set()
    non_black = 0
    bright = 0
    for i in range(0, len(pixels), 3 * 7):
        triple = (pixels[i], pixels[i + 1], pixels[i + 2])
        colors.add(triple)
        if triple != (0, 0, 0):
            non_black += 1
        if sum(triple) > 180:
            bright += 1
    sampled = total // 7
    if len(colors) < 20:
        raise RuntimeError("%s: screenshot has only %d sampled colours; expected the GUI" % (label, len(colors)))
    if non_black / sampled < 0.5:
        raise RuntimeError("%s: screenshot is mostly black" % label)
    if bright / sampled < 0.005:
        raise RuntimeError("%s: screenshot has almost no bright text or cards" % label)

    try:
        from PIL import Image
        image = Image.frombytes("RGB", (width, height), pixels)
        image.save(png)
        print("%s: %dx%d, %d sampled colours, %d%% non-black, saved %s" %
              (label, width, height, len(colors), round(100 * non_black / sampled), png))
    except ImportError:
        print("%s: %dx%d, %d sampled colours, %d%% non-black (Pillow not installed)" %
              (label, width, height, len(colors), round(100 * non_black / sampled)))

    if compare:
        old_w, old_h, old_pixels = read_ppm(compare)
        if (old_w, old_h) != (width, height):
            raise RuntimeError("Comparison screenshot has a different size")
        changed = 0
        compared = 0
        for i in range(0, len(pixels), 3 * 11):
            compared += 1
            if pixels[i:i + 3] != old_pixels[i:i + 3]:
                changed += 1
        ratio = changed / compared
        print("%s: %.1f%% of sampled pixels differ from the previous screen" % (label, 100 * ratio))
        if ratio < 0.05:
            raise RuntimeError("%s: screen did not change after the tap (touch input failed?)" % label)


def send_click(qmp, guest_x, guest_y):
    # QMP absolute values use the 0..0x7fff range. The guest maps them to the
    # 480x1040 virtio-tablet axes, which the shell maps again to its screen.
    x_value = int(round(guest_x * 0x7FFF / 480.0))
    y_value = int(round(guest_y * 0x7FFF / 1040.0))
    events = [
        {"type": "abs", "data": {"axis": "x", "value": x_value}},
        {"type": "abs", "data": {"axis": "y", "value": y_value}},
        {"type": "btn", "data": {"down": True, "button": "left"}},
        {"type": "btn", "data": {"down": False, "button": "left"}},
    ]
    qmp.command("input-send-event", {"events": events})
    print("Sent tap at guest (%d, %d)" % (guest_x, guest_y))


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="mode", required=True)
    shot = sub.add_parser("qmp")
    shot.add_argument("socket")
    shot.add_argument("--screenshot", required=True)
    shot.add_argument("--png", required=True)
    shot.add_argument("--label", default="Screen")
    shot.add_argument("--compare")
    click = sub.add_parser("click")
    click.add_argument("socket")
    click.add_argument("x", type=float)
    click.add_argument("y", type=float)
    args = parser.parse_args()

    qmp = Qmp(args.socket)
    try:
        if args.mode == "qmp":
            screenshot(qmp, args.screenshot, args.png, args.label, args.compare)
        else:
            send_click(qmp, args.x, args.y)
    finally:
        qmp.close()


if __name__ == "__main__":
    try:
        main()
    except Exception as error:  # noqa: BLE001
        print("test-quantumos.py error: %s" % error, file=sys.stderr)
        sys.exit(1)
