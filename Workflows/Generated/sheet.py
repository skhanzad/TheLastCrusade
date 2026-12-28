"""Contact sheet: python sheet.py out.png cell img1 img2 ... (labels = file stems). Checker behind alpha."""
import sys
from pathlib import Path
from PIL import Image, ImageDraw


def checker(w, h, s=16):
    im = Image.new('RGB', (w, h), (200, 200, 200))
    d = ImageDraw.Draw(im)
    for y in range(0, h, s):
        for x in range(0, w, s):
            if (x // s + y // s) % 2:
                d.rectangle([x, y, x + s - 1, y + s - 1], fill=(150, 150, 150))
    return im


def sheet(out, cell, files, cols=None, bg=None):
    files = [Path(f) for f in files]
    n = len(files)
    cols = cols or min(n, 4)
    rows = (n + cols - 1) // cols
    W = Image.new('RGB', (cols * cell, rows * (cell + 14)), (40, 40, 40))
    d = ImageDraw.Draw(W)
    for i, f in enumerate(files):
        im = Image.open(f)
        im.thumbnail((cell, cell))
        x, y = (i % cols) * cell, (i // cols) * (cell + 14)
        if im.mode == 'RGBA':
            base = checker(im.width, im.height) if bg is None else Image.new('RGB', im.size, bg)
            base.paste(im, (0, 0), im)
            im = base
        W.paste(im.convert('RGB'), (x, y + 14))
        d.text((x + 2, y + 1), f.stem[:40], fill=(255, 255, 0))
    W.save(out)
    return out


if __name__ == '__main__':
    sheet(sys.argv[1], int(sys.argv[2]), sys.argv[3:])
