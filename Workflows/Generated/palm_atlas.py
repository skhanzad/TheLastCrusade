"""Procedural foliage atlases for P2 vegetation (no GPU):
 foliage/palm_atlas.png  1024: left half = green date-palm frond (base at bottom, tip at top), right half = dry frond
 foliage/reed_atlas.png  1024: a clump of reed blades with a few bulrush heads (base at the bottom edge)
Drawn at 2x with Pillow, colour-bled into transparent texels (clean mips for alpha scissor), downsampled.
python palm_atlas.py"""
import math
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw
import nimg

WS = Path(__file__).resolve().parent
OUT = WS / 'foliage'
rng = np.random.default_rng(3141)
S2 = 2048


def col(c, jit=0.06):
    c = np.clip(np.asarray(c) * (1 + rng.uniform(-jit, jit, 3)) * (1 + rng.uniform(-jit, jit)), 0, 1)
    return tuple(int(v * 255) for v in c) + (255,)


def tapered(d, p0, p1, w0, w1, c):
    (x0, y0), (x1, y1) = p0, p1
    L = math.hypot(x1 - x0, y1 - y0) + 1e-6
    nx, ny = -(y1 - y0) / L, (x1 - x0) / L
    d.polygon([(x0 + nx * w0, y0 + ny * w0), (x1 + nx * w1, y1 + ny * w1), (x1 - nx * w1, y1 - ny * w1),
               (x0 - nx * w0, y0 - ny * w0)], fill=c)


def frond(d, x0, width, dry):
    cx = x0 + width / 2
    top, base = 30, S2 - 4
    reach = width / 2 - 40
    green, green2 = (0.34, 0.44, 0.27), (0.42, 0.50, 0.30)
    tan, tan2 = (0.58, 0.45, 0.27), (0.45, 0.33, 0.20)
    n = 80
    for side in (-1, 1):
        for i in range(n):
            t = 0.06 + 0.93 * i / (n - 1)
            if dry and rng.uniform() < 0.3:
                continue
            y = base - t * (base - top)
            Lr = reach * (math.sin(math.pi * (0.12 + 0.88 * t)) ** 0.6) * (1 - 0.3 * t) * rng.uniform(0.85, 1.0)
            if t < 0.16:  # spines near the base
                Lr *= 0.35
            a = math.radians((62 if dry else 42) + rng.uniform(-6, 6))
            ex, ey = cx + side * Lr * math.sin(a), y - Lr * math.cos(a) * (0.55 if dry else 1.0)
            if dry:
                ey = y + Lr * 0.25  # drooping
            c = col(tan if rng.uniform() < 0.6 else tan2) if dry else col(green if rng.uniform() < 0.55 else green2)
            if t < 0.16:
                c = col((0.55, 0.47, 0.30))
            tapered(d, (cx + side * 3, y), (ex, ey), 7 if t >= 0.16 else 3, 1.2, c)
    # rachis on top
    for k in range(40):
        t0, t1 = k / 40, (k + 1) / 40
        y0, y1 = base - t0 * (base - top), base - t1 * (base - top)
        tapered(d, (cx, y0), (cx, y1), 14 * (1 - t0) + 3, 14 * (1 - t1) + 3, col(tan2 if dry else (0.62, 0.60, 0.36), 0.02))


def reeds(d):
    for i in range(46):
        bx = rng.uniform(260, S2 - 260)
        h = rng.uniform(0.55, 0.97) * (S2 - 60)
        lean = rng.uniform(-260, 260)
        old = rng.uniform() < 0.35
        c = col((0.66, 0.60, 0.38) if old else (0.38, 0.48, 0.24), 0.08)
        w0 = rng.uniform(7, 12)
        pts = []
        for k in range(13):
            t = k / 12
            pts.append((bx + lean * t * t, S2 - 2 - h * t))
        for k in range(12):
            t = k / 12
            tapered(d, pts[k], pts[k + 1], w0 * (1 - t) + 1.2, w0 * (1 - (k + 1) / 12) + 1.2, c)
    for i in range(6):  # bulrush stalks with brown heads
        bx = rng.uniform(400, S2 - 400)
        h = rng.uniform(0.75, 0.92) * S2
        lean = rng.uniform(-80, 80)
        tapered(d, (bx, S2 - 2), (bx + lean, S2 - h), 5, 3, col((0.48, 0.50, 0.28), 0.05))
        hx, hy = bx + lean * 0.9, S2 - h * 0.9
        d.ellipse([hx - 16, hy - 95, hx + 16, hy + 95], fill=col((0.36, 0.22, 0.12), 0.05))


def finish(im, name):
    a = np.asarray(im, np.float32) / 255
    al = a[..., 3]
    rgb = a[..., :3]
    w = nimg.blur(al, 24)
    bleed = np.stack([nimg.blur(rgb[..., c] * al, 24) for c in range(3)], -1) / np.maximum(w, 1e-4)[..., None]
    rgb = np.where(al[..., None] > 0.5, rgb, bleed)
    # gentle per-texel tonal noise so cards do not look flat
    rgb = rgb * (1 + 0.06 * nimg.blur(rng.standard_normal(al.shape).astype(np.float32), 2.0)[..., None] / 0.2)
    out = np.concatenate([np.clip(rgb, 0, 1), al[..., None]], -1)
    img = Image.fromarray((out * 255 + .5).astype(np.uint8), 'RGBA').resize((1024, 1024), Image.LANCZOS)
    img.save(OUT / name)
    pv = Image.new('RGB', img.size, (90, 120, 160)); pv.paste(img, (0, 0), img)
    pv.save(WS / 'preview' / ('atlas_' + name))
    print('atlas', name)


if __name__ == '__main__':
    im = Image.new('RGBA', (S2, S2), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    frond(d, 0, S2 // 2, dry=False)
    frond(d, S2 // 2, S2 // 2, dry=True)
    finish(im, 'palm_atlas.png')
    im = Image.new('RGBA', (S2, S2), (0, 0, 0, 0))
    reeds(ImageDraw.Draw(im))
    finish(im, 'reed_atlas.png')
