#!/usr/bin/env python3
"""Recolors the green brand PNGs (launcher icon / native splash) to the
default BLUE identity: a hue rotation that maps the old brand green
#1AD995 onto the new default primary #2563EB, applied only to pixels in
the green hue band (so neutrals and anti-aliasing stay intact).
Usage: recolor_brand_png.py file.png [...]  (in place)"""
import colorsys, sys
from PIL import Image

SRC = colorsys.rgb_to_hsv(0x1A / 255, 0xD9 / 255, 0x95 / 255)
DST = colorsys.rgb_to_hsv(0x25 / 255, 0x63 / 255, 0xEB / 255)
DH = DST[0] - SRC[0]
SS = DST[1] / SRC[1]
VS = DST[2] / SRC[2]


def px(r, g, b):
    h, s, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
    if not (100 / 360 <= h <= 200 / 360) or s < 0.02:
        return r, g, b
    # Blend the value/saturation correction by saturation so pale tints
    # (the logo's white→mint gradient) keep their lightness.
    w = min(1.0, s / SRC[1])
    s2 = min(1.0, s * (1 + (SS - 1) * w))
    v2 = min(1.0, v * (1 + (VS - 1) * w))
    r2, g2, b2 = colorsys.hsv_to_rgb((h + DH) % 1.0, s2, v2)
    return round(r2 * 255), round(g2 * 255), round(b2 * 255)


for f in sys.argv[1:]:
    im = Image.open(f).convert('RGBA')
    data = [(*px(r, g, b), a) for r, g, b, a in im.getdata()]
    im.putdata(data)
    im.save(f, optimize=True)
    print('recolored', f)
