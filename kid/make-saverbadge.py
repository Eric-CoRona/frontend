#!/usr/bin/env python3
# Kid screensaver badge: the stock muOS DVD-saver badge with the kid's initials and colours.
# usage: make-saverbadge.py STOCK_LOGO.png INITIALS RRGGBB OUT.png
# The stock badge (opt/muos/share/media/logo.png) is read from the user's own muOS image and not stored here.
import sys
from PIL import Image, ImageDraw

src, text, accent, out = sys.argv[1], sys.argv[2].upper(), sys.argv[3], sys.argv[4]
acc = tuple(int(accent[i:i + 2], 16) for i in (0, 2, 4))
im = Image.open(src).convert('RGBA')
px = im.load()

# Per-row colour of the M's strokes (bright gold at the top to deep gold at the bottom), taken from its left leg.
LEG_X = (33, 38)
row = {}
for y in range(40, 90):
    c = max((px[x, y] for x in range(*LEG_X)), key=lambda p: p[0] + p[1])
    row[y] = c[:3]
SEAM = (62, 53, 1)
TOP, BOT = 41, 86            # letter top and bottom rows (as the M)
LEFT, RIGHT = 32, 85         # letter block left and right columns (as the M)
W = 8                        # stroke width (as the M's legs)
SEAMS = (54, 64, 75)         # dark seam rows across the vertical strokes (as the M's legs)

# Remove the M: paint its area with the badge's black centre.
d = ImageDraw.Draw(im)
d.rectangle([LEFT - 3, TOP - 3, RIGHT + 3, BOT + 3], fill=(0, 0, 0, 255))

def letter(ch, x0, w):
    """Return (strokes, seams) for one blocky letter: rectangles in badge pixels, chamfer 45 degrees on outer corners."""
    x1, h = x0 + w - 1, BOT
    if ch == 'T':
        bar = (x0, TOP, x1, TOP + W - 1)
        cx = x0 + (w - W) // 2
        stem = (cx, TOP + W, cx + W - 1, h)
        return [bar, stem], [('h', cx, cx + W - 1, y) for y in SEAMS] + [('h', cx, cx + W - 1, TOP + W)]
    if ch == 'C':
        col = (x0, TOP, x0 + W - 1, h)
        top = (x0 + W, TOP, x1, TOP + W - 1)
        bot = (x0 + W, h - W + 1, x1, h)
        return [col, top, bot], [('h', x0, x0 + W - 1, y) for y in SEAMS] + [('v', x0 + W, TOP, TOP + W - 1), ('v', x0 + W, h - W + 1, h)]
    if ch == 'L':
        col = (x0, TOP, x0 + W - 1, h)
        bot = (x0 + W, h - W + 1, x1, h)
        return [col, bot], [('h', x0, x0 + W - 1, y) for y in SEAMS if y < h - W] + [('v', x0 + W, h - W + 1, h)]
    raise SystemExit('letter not drawn: ' + ch)

gap = 5
lw = (RIGHT - LEFT + 1 - gap) // 2
for i, ch in enumerate(text[:2]):
    x0 = LEFT + i * (lw + gap)
    strokes, seams = letter(ch, x0, lw)
    mask = Image.new('L', im.size, 0)
    md = ImageDraw.Draw(mask)
    for r in strokes:
        md.rectangle(r, fill=255)
    # 45-degree chamfers on the letter's outer corners, like the M's diagonals
    for (cx, cy, sx, sy) in ((x0, TOP, 1, 1), (x0 + lw - 1, TOP, -1, 1), (x0, BOT, 1, -1), (x0 + lw - 1, BOT, -1, -1)):
        for k in range(3):
            for j in range(3 - k):
                mask.putpixel((cx + sx * j, cy + sy * k), 0)
    m = mask.load()
    for y in range(TOP, BOT + 1):
        for x in range(x0, x0 + lw):
            if m[x, y]:
                c = row[y]
                edge = any(not m[x + dx, y + dy] for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)))
                if edge: c = tuple(int(v * 0.82) for v in c)
                px[x, y] = c + (255,)
    for s in seams:
        if s[0] == 'h':
            for x in range(s[1], s[2] + 1): px[x, s[3]] = SEAM + (255,)
        else:
            for y in range(s[2], s[3] + 1): px[s[1], y] = SEAM + (255,)

# Recolour the gold to the kid's accent, keeping its light and shade.
REF = 237
for y in range(im.height):
    for x in range(im.width):
        r, g, b, a = px[x, y]
        if a and r > g and r - b > 30:            # gold-ish pixel
            f = min(1.0, r / REF)
            px[x, y] = (int(acc[0] * f), int(acc[1] * f), int(acc[2] * f), a)
im.save(out)
print(out)
