#!/usr/bin/env python3
"""Round 25 (item 10) — the splash GLYPH: the AETHONE mark alone (no tile),
on a transparent canvas, rendered per density from the brand vector
(design/آیکون اپ/1.svg — the two polygons) with the default-blue gradient.

Outputs (android/app/src/main/res):
  drawable-<dpi>/splash_logo.png         pre-12 windowBackground bitmap,
                                          160 dp square, glyph 120 dp tall
  drawable-<dpi>/splash_icon_12.png      API 31+ windowSplashScreenAnimatedIcon,
                                          288 dp square, glyph 120 dp tall
                                          (inside the 192 dp safe circle)
  drawable-night-<dpi>/…                  the same with the lighter night
                                          gradient (contrast on #0A101D)
Run: python3 scripts/brand/build_splash_glyph.py   (needs Pillow + numpy)
"""
import os
import numpy as np
from PIL import Image, ImageDraw

RES = os.path.join(os.path.dirname(__file__), '../../android/app/src/main/res')
# The brand vector's two polygons (viewBox 0 0 178 178).
BIG = [(145.384, 58.2384), (145.384, 129.896), (107.889, 152.187), (107.889, 81.2598),
       (70.0611, 62.0675), (66.1993, 60.1085), (44.0259, 48.8598), (81.3942, 25.7725)]
SMALL = [(96.7484, 118.975), (60.9782, 142.672), (32.5667, 127.956), (32.5667, 96.024),
         (70.0611, 72.6083), (70.0611, 105.149)]
X0, X1, Y0, Y1 = 32.5667, 145.384, 25.7725, 152.187
GLYPH_DP = 120.0          # glyph height in dp (Flutter SplashGate uses the same)
DPI = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
# (top-right colour, bottom-left colour)
LIGHT = ((0x60, 0xA5, 0xFA), (0x1D, 0x4E, 0xD8))
NIGHT = ((0xBF, 0xDB, 0xFE), (0x3B, 0x82, 0xF6))
SS = 4                    # supersampling


def render(canvas_dp, scale, colors):
    px = int(round(canvas_dp * scale))
    big = px * SS
    k = GLYPH_DP * scale * SS / (Y1 - Y0)
    gw, gh = (X1 - X0) * k, (Y1 - Y0) * k
    ox, oy = (big - gw) / 2 - X0 * k, (big - gh) / 2 - Y0 * k
    mask = Image.new('L', (big, big), 0)
    d = ImageDraw.Draw(mask)
    for poly in (BIG, SMALL):
        d.polygon([(x * k + ox, y * k + oy) for x, y in poly], fill=255)
    # Diagonal gradient across the glyph box: top-right → bottom-left.
    yy, xx = np.mgrid[0:big, 0:big].astype(np.float32)
    gx0, gy0 = X0 * k + ox, Y0 * k + oy
    u = ((gx0 + gw - xx) / gw + (yy - gy0) / gh) / 2
    u = np.clip(u, 0, 1)[..., None]
    a, b = np.array(colors[0], np.float32), np.array(colors[1], np.float32)
    rgb = a * (1 - u) + b * u
    rgba = np.dstack([rgb, np.array(mask, np.float32)]).astype(np.uint8)
    return Image.fromarray(rgba, 'RGBA').resize((px, px), Image.LANCZOS)


def main():
    for night, colors in ((False, LIGHT), (True, NIGHT)):
        for dpi, scale in DPI.items():
            folder = os.path.join(RES, f"drawable-{'night-' if night else ''}{dpi}")
            os.makedirs(folder, exist_ok=True)
            render(160, scale, colors).save(os.path.join(folder, 'splash_logo.png'), optimize=True)
            render(288, scale, colors).save(os.path.join(folder, 'splash_icon_12.png'), optimize=True)
    print('ok')


if __name__ == '__main__':
    main()
