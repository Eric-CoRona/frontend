#!/usr/bin/env python3
"""Draw the kid launcher's Shows tile (400x400 PNG): a pixel TV with a play button and SHOWS.

Usage: KID_PALETTE=theo|lucy python3 kid/make-showstile.py out.png
Colours come from the palette tables in common/ui/kidfont.c; letters use its 5x7 pixel font.
"""
import os, re, sys
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = open(os.path.join(HERE, '..', 'common', 'ui', 'kidfont.c')).read()

pal_rows = re.findall(r'\{(0x[0-9A-Fa-f]{6}(?:,\s*0x[0-9A-Fa-f]{6}){8})\}', SRC)
names = ['theo', 'lucy']
name = os.environ.get('KID_PALETTE', 'theo')
row = [int(v, 16) for v in pal_rows[names.index(name)].split(',')]
rgb = lambda v: ((v >> 16) & 255, (v >> 8) & 255, v & 255)
BG, BG_LOW, PANEL, ACCENT, TEXT, SEA, SHADOW, WHITE, LOW = map(rgb, row)

glyph_src = SRC[SRC.index('kid_glyphs[95]'):]
glyphs = [[int(b, 16) for b in g.split(',')] for g in re.findall(r'\{(0x[0-9A-Fa-f]{2}(?:,\s*0x[0-9A-Fa-f]{2}){6})\}', glyph_src)[:95]]

def text(d, s, cx, y, scale, col, shadow=None):
    w = len(s) * 6 * scale - scale
    x0 = cx - w // 2
    for pass_col, off in ((shadow, scale), (col, 0)) if shadow else ((col, 0),):
        for i, ch in enumerate(s):
            g = glyphs[ord(ch) - 32]
            for r, bits in enumerate(g):
                for c in range(5):
                    if bits & (0x10 >> c):
                        x = x0 + i * 6 * scale + c * scale + off
                        yy = y + r * scale + off
                        d.rectangle([x, yy, x + scale - 1, yy + scale - 1], fill=pass_col)

def mix(a, b, t):
    return tuple(int(a[i] * (1 - t) + b[i] * t) for i in range(3))

A = 400
im = Image.new('RGB', (A, A))
d = ImageDraw.Draw(im)
for y in range(A):
    d.line([(0, y), (A, y)], fill=mix(BG_LOW, mix(BG_LOW, ACCENT, .55), y / A))
# faint pixel dots, like the background
for y in range(8, A, 16):
    for x in range(8, A, 16):
        d.rectangle([x, y, x + 1, y + 1], fill=mix(d.im.getpixel((x, y)), WHITE, .12))

s = 10  # outline thickness
tw, th = 248, 176
x0, y0 = (A - tw) // 2, 88
# antenna
for k in range(0, 46, 2):
    d.rectangle([A // 2 - k - s // 2, y0 - k - s // 2, A // 2 - k + s // 2, y0 - k + s // 2], fill=WHITE)
    d.rectangle([A // 2 + k - s // 2, y0 - k - s // 2, A // 2 + k + s // 2, y0 - k + s // 2], fill=WHITE)
# shadow, body, screen
d.rectangle([x0 + 8, y0 + 8, x0 + tw + 8, y0 + th + 8], fill=SHADOW)
d.rectangle([x0, y0, x0 + tw, y0 + th], fill=WHITE)
d.rectangle([x0 + 2 * s, y0 + 2 * s, x0 + tw - 2 * s, y0 + th - 2 * s], fill=PANEL)
# play triangle in stepped pixels
cx, cy, r = A // 2 + 6, y0 + th // 2, 36
for yy in range(-r, r + 1, 4):
    half = int((r - abs(yy)) * 1.5)
    d.rectangle([cx - r * 2 // 3, cy + yy, cx - r * 2 // 3 + half, cy + yy + 3], fill=ACCENT)
# legs
d.rectangle([x0 + tw // 4 - s // 2, y0 + th, x0 + tw // 4 + s, y0 + th + 24], fill=WHITE)
d.rectangle([x0 + 3 * tw // 4 - s, y0 + th, x0 + 3 * tw // 4 + s // 2, y0 + th + 24], fill=WHITE)

text(d, 'SHOWS', A // 2, 316, 8, WHITE, shadow=SHADOW)
im.save(sys.argv[1])
print('wrote', sys.argv[1], name)
