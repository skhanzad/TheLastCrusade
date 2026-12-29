"""Overlay a world-coordinate grid (every 100 m) on a world preview PNG (1 px = 2 m, map centred at 0)."""
import sys
from PIL import Image, ImageDraw

src, dst = sys.argv[1], sys.argv[2]
size_m = float(sys.argv[3]) if len(sys.argv) > 3 else 1536.0
im = Image.open(src).convert("RGB")
w = im.width
half = size_m / 2
d = ImageDraw.Draw(im)
for v in range(-700, 701, 100):
    p = int((v + half) / 2)
    col = (255, 255, 255) if v == 0 else (230, 230, 230)
    d.line([(p, 0), (p, w)], fill=col, width=1)
    d.line([(0, p), (w, p)], fill=col, width=1)
    d.text((p + 2, 2), str(v), fill=(255, 255, 0))
    d.text((2, p + 2), str(v), fill=(0, 255, 255))
im.save(dst)
