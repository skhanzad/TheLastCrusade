"""Extra tileable textures for P2 procedural props (derived from library textures, read-only) -> textures/
Awning (faded red/cream stripes on Canvas), Terracotta (Plaster tinted), Produce (oranges/dates mottle), Iron (dark steel).
python tex_extra.py"""
from pathlib import Path
import numpy as np
from PIL import Image
import nimg

WS = Path(__file__).resolve().parent
LIB = WS.parent.parent / 'Buildings' / 'Textures'
rng = np.random.default_rng(1212)


def load(n):
    return np.asarray(Image.open(LIB / n).convert('RGB'), np.float32) / 255


def save(a, n, size=1024):
    im = Image.fromarray((np.clip(a, 0, 1) * 255 + .5).astype(np.uint8))
    if size != im.width:
        im = im.resize((size, size), Image.LANCZOS)
    im.save(WS / 'textures' / n)
    print('tex', n, size)


def tn(sigma, n=1024):
    x = nimg.blur(rng.standard_normal((n, n)).astype(np.float32), sigma, wrap=True)
    return x / (x.std() + 1e-6)


cv = load('Canvas.png')
lum = cv.mean(-1, keepdims=True)
lum = lum / lum.mean()
x = np.arange(1024)[None, :, None]
stripe = (np.floor(x / 128) % 2) == 0  # 8 stripes / tile -> tiles
red, cream = np.array([0.62, 0.20, 0.16]), np.array([0.86, 0.80, 0.66])
fade = 1 + 0.08 * tn(60)[..., None]
save(np.where(stripe, red, cream) * lum * fade * 0.95, 'Awning.png')
pl = load('Plaster.png')
save(pl.mean(-1, keepdims=True) / pl.mean() * np.array([0.70, 0.40, 0.26]) * (1 + 0.06 * tn(20)[..., None]), 'Terracotta.png', 512)
# produce: packed round fruit (oranges) - Voronoi-ish blobs with highlights
n = 512
yy, xx = np.mgrid[0:n, 0:n].astype(np.float32)
pts = rng.uniform(0, n, (140, 2))
d1 = np.full((n, n), 1e9, np.float32); d2 = d1.copy(); idx = np.zeros((n, n), np.int32)
for i, (px, py) in enumerate(pts):
    for ox in (-n, 0, n):
        for oy in (-n, 0, n):
            d = np.hypot(xx - px - ox, yy - py - oy)
            m = d < d1
            d2 = np.where(m, d1, np.minimum(d2, d)); idx = np.where(m, i, idx); d1 = np.where(m, d, d1)
edge = np.clip((d2 - d1) / 6, 0, 1)
hue = rng.uniform(0, 1, 140)[idx]
col = np.where((hue < 0.7)[..., None], np.array([0.90, 0.48, 0.10]), np.array([0.42, 0.22, 0.10]))  # oranges + dates
shade = (0.55 + 0.45 * edge) * (1 + 0.1 * tn(2, n))
save(col * shade[..., None], 'Produce.png', 512)
iron = 1 + 0.10 * tn(40) + 0.05 * tn(4) + 0.04 * tn(0.8)
save(np.array([0.30, 0.31, 0.33]) * iron[..., None], 'Iron.png', 512)
