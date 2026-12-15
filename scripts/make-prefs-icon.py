#!/usr/bin/env python3
"""Draws the Settings icon (29 pt, @2x and @3x) for tweak/prefs: an indigo rounded square with a black
notch at the top. Standard library only; run once, the PNGs are committed. Usage: scripts/make-prefs-icon.py"""
import os, struct, zlib

def rounded_rect(x, y, x0, y0, x1, y1, r):
    if x < x0 or x > x1 or y < y0 or y > y1:
        return False
    cx = min(max(x, x0 + r), x1 - r)
    cy = min(max(y, y0 + r), y1 - r)
    return (x - cx) ** 2 + (y - cy) ** 2 <= r * r

def notch(x, y):
    # Top edge open, bottom corners round: 56% wide, 24% tall.
    x0, x1, h, r = 0.22, 0.78, 0.24, 0.09
    if y > h or x < x0 or x > x1:
        return False
    if y < h - r:
        return True
    return rounded_rect(x, y, x0, -1, x1, h, r)

def pixel(u, v):
    if not rounded_rect(u, v, 0, 0, 1, 1, 0.2237):
        return (0, 0, 0, 0)
    if notch(u, v):
        return (0, 0, 0, 255)
    t = v  # a light top-to-bottom gradient, like Apple's settings icons
    return (int(110 - 20 * t), int(108 - 22 * t), int(240 - 22 * t), 255)

def png(size, path, ss=4):
    rows = []
    for py in range(size):
        row = bytearray([0])
        for px in range(size):
            acc = [0, 0, 0, 0]
            for sy in range(ss):
                for sx in range(ss):
                    r, g, b, a = pixel((px + (sx + 0.5) / ss) / size, (py + (sy + 0.5) / ss) / size)
                    acc[0] += r * a; acc[1] += g * a; acc[2] += b * a; acc[3] += a
            n = ss * ss
            a = acc[3] / n
            rgb = [int(c / acc[3]) if acc[3] else 0 for c in acc[:3]]
            row += bytes(rgb + [int(round(a))])
        rows.append(bytes(row))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
    data += chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(data)

out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tweak", "prefs", "Resources")
png(29, os.path.join(out, "icon.png"))
png(58, os.path.join(out, "icon@2x.png"))
png(87, os.path.join(out, "icon@3x.png"))
