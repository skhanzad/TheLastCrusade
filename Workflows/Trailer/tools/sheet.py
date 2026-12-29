"""Grid review stills into one labelled sheet: sheet.py <dir> [out.png] [cols] [width]"""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

d = sys.argv[1]
out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(d, "_sheet.png")
cols = int(sys.argv[3]) if len(sys.argv) > 3 else 3
tw = int(sys.argv[4]) if len(sys.argv) > 4 else 640
files = sorted(f for f in os.listdir(d) if f.endswith(".png") and not f.startswith("_"))
# crop the letterbox: keep the 2.39:1 band
th = int(tw / 2.39)
rows = (len(files) + cols - 1) // cols
sheet = Image.new("RGB", (cols * tw, rows * (th + 20)), (10, 10, 10))
dr = ImageDraw.Draw(sheet)
font = ImageFont.load_default()
for i, f in enumerate(files):
    im = Image.open(os.path.join(d, f)).convert("RGB")
    w, h = im.size
    bh = int(w / 2.39)
    im = im.crop((0, (h - bh) // 2, w, (h + bh) // 2)).resize((tw, th), Image.LANCZOS)
    x, y = (i % cols) * tw, (i // cols) * (th + 20)
    sheet.paste(im, (x, y))
    dr.text((x + 4, y + th + 4), f[:-4], fill=(230, 200, 130), font=font)
sheet.save(out)
print(out, sheet.size)
