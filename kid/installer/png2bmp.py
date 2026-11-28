# Write a BMP in exactly the stock muOS layout: BITMAPINFOHEADER (40), 24-bit BI_RGB,
# bottom-up rows, 0 ppm, no palette, no colour-space block.
import struct, sys, hashlib
from PIL import Image
src, dst, ref = sys.argv[1], sys.argv[2], sys.argv[3]
im = Image.open(src).convert("RGB")
w, h = im.size
row = ((w * 24 + 31) // 32) * 4
px = im.tobytes()
body = bytearray()
for y in range(h - 1, -1, -1):
    line = px[y * w * 3:(y + 1) * w * 3]
    bgr = bytearray(len(line)); bgr[0::3] = line[2::3]; bgr[1::3] = line[1::3]; bgr[2::3] = line[0::3]
    body += bgr + b"\0" * (row - w * 3)
hdr = struct.pack("<2sIHHI", b"BM", 54 + len(body), 0, 0, 54) + struct.pack("<IiiHHIIiiII", 40, w, h, 1, 24, 0, len(body), 0, 0, 0, 0)
open(dst, "wb").write(hdr + body)
# Checks: header identical in shape to stock (all fields except the image itself), decodes back to the PNG
r = open(ref, "rb").read(54); o = open(dst, "rb").read(54)
print("header identical to stock:", r == o)
back = Image.open(dst); print("decoded:", back.format, back.mode, back.size)
print("pixels identical to PNG:", back.convert("RGB").tobytes() == px)
print("size", len(hdr + body), "sha256", hashlib.sha256(hdr + body).hexdigest())
