#!/usr/bin/env python3
"""Render the RemindRx app icon (1024x1024 PNG). Stdlib only: zlib + struct PNG writer.

Usage: python3 -I scripts/make_appicon.py [output.png]
Default output: MedReminder/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png

Art: a capsule pill tilted 45 degrees (rising to the upper right), centered on a full-bleed
canvas square (iOS applies the squircle mask). Fill is DESIGN.md `primary` (light), with a
canvas-coloured split band across the middle and a thin darker-blue rim. No text, no gradients.
Edges are anti-aliased analytically from a signed distance field, so output is deterministic.
"""
import math
import os
import struct
import sys
import zlib

SIZE = 1024

# DESIGN.md colors, light values (an icon ships one appearance).
PRIMARY = (0x00, 0x66, 0xCC)    # primary.light  #0066cc
CANVAS = (0xFF, 0xFF, 0xFF)     # canvas.light   #ffffff
RIM = tuple(round(c * 0.78) for c in PRIMARY)   # darker shade of primary for the edge, not a new hue

# Geometry, in pixels.
LENGTH = 660                    # capsule tip to tip
RADIUS = 150                    # half the capsule width
RIM_WIDTH = 14
BAND_WIDTH = 30                 # the split between the two halves
ANGLE = math.radians(45)

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
DEFAULT_OUT = os.path.join(ROOT, 'MedReminder', 'Assets.xcassets', 'AppIcon.appiconset', 'AppIcon-1024.png')


def clamp01(x):
    return 0.0 if x < 0 else 1.0 if x > 1 else x


def mix(a, b, t):
    return tuple(x + (y - x) * t for x, y in zip(a, b))


def pixel(x, y):
    """Colour at pixel centre (x + .5, y + .5)."""
    dx, dy = x + 0.5 - SIZE / 2, y + 0.5 - SIZE / 2
    u = dx * math.cos(ANGLE) - dy * math.sin(ANGLE)     # along the pill (image y points down)
    v = dx * math.sin(ANGLE) + dy * math.cos(ANGLE)     # across the pill
    if abs(u) > LENGTH / 2 + 2 or abs(v) > RADIUS + 2:
        return CANVAS
    half = LENGTH / 2 - RADIUS                          # half-length of the capsule's core segment
    d = math.hypot(max(abs(u) - half, 0.0), v) - RADIUS  # signed distance to the capsule outline
    coverage = clamp01(0.5 - d)
    if coverage == 0:
        return CANVAS
    fill = mix(PRIMARY, RIM, clamp01(d + RIM_WIDTH + 0.5))
    fill = mix(fill, CANVAS, clamp01(0.5 - (abs(u) - BAND_WIDTH / 2)))
    return mix(CANVAS, fill, coverage)


def render():
    rows = []
    for y in range(SIZE):
        row = bytearray(b'\x00')                        # filter type 0 (None)
        for x in range(SIZE):
            row.extend(int(round(c)) for c in pixel(x, y))
        rows.append(bytes(row))
    return b''.join(rows)


def png(raw, width, height):
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xFFFFFFFF)
    ihdr = struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)   # 8-bit RGB, no alpha (App Store requires opaque)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', ihdr) + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')


def main(out):
    raw = render()
    # Sanity: corners are canvas, the middle of each half is exactly primary, the centre is the band.
    at = lambda x, y: tuple(raw[y * (SIZE * 3 + 1) + 1 + x * 3: y * (SIZE * 3 + 1) + 4 + x * 3])
    q = int(SIZE / 2 + 160 * math.cos(ANGLE))
    assert at(0, 0) == at(SIZE - 1, SIZE - 1) == CANVAS
    assert at(q, SIZE - q) == at(SIZE - q, q) == PRIMARY, (at(q, SIZE - q), at(SIZE - q, q))
    assert at(SIZE // 2, SIZE // 2) == CANVAS
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    with open(out, 'wb') as fh:
        fh.write(png(raw, SIZE, SIZE))
    print(f'wrote {out} ({SIZE}x{SIZE})')


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else DEFAULT_OUT)
