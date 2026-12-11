#!/usr/bin/env python3
"""UI polish 12-11 — the ONE-STAGE splash: the AETHONE app tile (the blue
brand gradient squircle with the white mark, its signal ring and the cyan
spark), rendered per density for BOTH native launch paths, so the native
frame and the first Flutter frame (lib/features/shared/splash_gate.dart,
SplashTilePainter — the same geometry and colours) are identical:

  drawable-<dpi>/splash_logo.png     pre-12 windowBackground bitmap
                                     (layer-list over @color/splash_bg),
                                     144 dp square, tile 120 dp
  drawable-<dpi>/splash_icon_12.png  API 31+ windowSplashScreenAnimatedIcon,
                                     288 dp square, tile 120 dp (inside the
                                     192 dp safe circle — the tile's corner
                                     reaches 70.4 dp from the centre)

The field behind it is @color/splash_bg (values = day #185ED4, values-night
= night #0B193B): the centre colour of the Flutter splash gradient, which
fades its gradient/rings/wordmark in from that flat colour.

Run: python3 scripts/brand/build_splash_tile.py   (needs cairosvg)
"""
import os

import cairosvg

RES = os.path.join(os.path.dirname(__file__), '../../android/app/src/main/res')
DPI = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}

# The brand vector's two polygons (viewBox 0 0 178 178).
BIG = [(145.384, 58.2384), (145.384, 129.896), (107.889, 152.187), (107.889, 81.2598),
       (70.0611, 62.0675), (66.1993, 60.1085), (44.0259, 48.8598), (81.3942, 25.7725)]
SMALL = [(96.7484, 118.975), (60.9782, 142.672), (32.5667, 127.956), (32.5667, 96.024),
         (70.0611, 72.6083), (70.0611, 105.149)]
X0, X1, Y0, Y1 = 32.5667, 145.384, 25.7725, 152.187

# --- geometry, dp (mirrors AethSplash in lib/core/design_tokens.dart) ---
TILE = 120.0
TILE_R = 35.0
RING_R = 36.25
RING_W = 2.5
GLYPH_H = 50.0
SPARK_DX, SPARK_DY, SPARK_R, SPARK_W = 30.0, -30.0, 6.25, 2.5
TILE_FROM, TILE_TO = '#3D9EFF', '#0347D9'
SPARK = '#22D3EE'


def tile_svg(canvas):
    c = canvas / 2
    x, y = c - TILE / 2, c - TILE / 2
    k = GLYPH_H / (Y1 - Y0)
    gw = (X1 - X0) * k
    ox, oy = c - gw / 2 - X0 * k, c - GLYPH_H / 2 - Y0 * k
    polys = ''.join(
        '<polygon fill="#FFFFFF" points="%s"/>' % ' '.join(
            '%.4f,%.4f' % (px * k + ox, py * k + oy) for px, py in poly)
        for poly in (BIG, SMALL))
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{canvas}" height="{canvas}" viewBox="0 0 {canvas} {canvas}">
<defs><linearGradient id="g" x1="{x}" y1="{y}" x2="{x + TILE}" y2="{y + TILE}" gradientUnits="userSpaceOnUse">
<stop offset="0" stop-color="{TILE_FROM}"/><stop offset="1" stop-color="{TILE_TO}"/></linearGradient></defs>
<rect x="{x}" y="{y}" width="{TILE}" height="{TILE}" rx="{TILE_R}" fill="url(#g)"/>
<circle cx="{c}" cy="{c}" r="{RING_R}" fill="none" stroke="#FFFFFF" stroke-opacity="0.25" stroke-width="{RING_W}"/>
{polys}
<circle cx="{c + SPARK_DX}" cy="{c + SPARK_DY}" r="{SPARK_R}" fill="{SPARK}" stroke="#FFFFFF" stroke-width="{SPARK_W}"/>
</svg>'''


def main():
    for name, canvas in (('splash_logo', 144), ('splash_icon_12', 288)):
        svg = tile_svg(canvas).encode()
        for dpi, scale in DPI.items():
            folder = os.path.join(RES, f'drawable-{dpi}')
            os.makedirs(folder, exist_ok=True)
            px = int(round(canvas * scale))
            cairosvg.svg2png(bytestring=svg, write_to=os.path.join(folder, f'{name}.png'),
                             output_width=px, output_height=px)
    print('ok')


if __name__ == '__main__':
    main()
