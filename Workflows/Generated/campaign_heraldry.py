"""Realm crests for the grand campaign UI (procedural, no AI models).

Builds per-realm heraldry from the shared crest art in Crusade/assets/generated/ui/:
  crest_tripoli.png  - the Cross of Toulouse (voided, pommetty) in gold on red, on the crusader shield
  crest_antioch.png  - a silver cross pattee on blue, on the crusader shield
  crest_nizari.png   - an eight-pointed star (two squares, a plain geometric figure) on ivory,
                       on the sultanate roundel
Jerusalem and the Ayyubids keep crest_crusader.png / crest_sultanate.png.

Usage:  python campaign_heraldry.py      (writes into Crusade/assets/generated/ui/campaign/)
Then import with bash Crusade/tools/import.sh.
"""
import os
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

ROOT = os.path.dirname(os.path.abspath(__file__))
UI = os.path.normpath(os.path.join(ROOT, "..", "..", "Crusade", "assets", "generated", "ui"))
OUT = os.path.join(UI, "campaign")
N = 512
SS = 4


def load(name):
    return np.array(Image.open(os.path.join(UI, name)).convert("RGBA")).astype(np.float32) / 255.0


def poly_mask(polys, circles=()):
    """Supersampled coverage (N x N, 0..1) of polygons and circles in 512-space."""
    im = Image.new("L", (N * SS, N * SS), 0)
    d = ImageDraw.Draw(im)
    for p in polys:
        d.polygon([(x * SS, y * SS) for x, y in p], fill=255)
    for (cx, cy, r) in circles:
        d.ellipse([(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS], fill=255)
    im = im.resize((N, N), Image.LANCZOS)
    return np.array(im).astype(np.float32) / 255.0


def noise(seed, scale=24.0):
    rng = np.random.default_rng(seed)
    n = rng.random((N // 8 + 2, N // 8 + 2)).astype(np.float32)
    n = np.array(Image.fromarray((n * 255).astype(np.uint8)).resize((N, N), Image.BICUBIC)).astype(np.float32) / 255.0
    f = rng.random((N, N)).astype(np.float32)
    return 0.75 * n + 0.25 * ndimage.gaussian_filter(f, 1.2)


def metal(mask, base, hi, lo, outline, seed):
    """Embossed metal: shade by the mask's distance-field normal (light from the top left)."""
    inside = mask > 0.5
    dist = ndimage.distance_transform_edt(inside).astype(np.float32)
    h = np.clip(dist / 7.0, 0.0, 1.0)
    gy, gx = np.gradient(ndimage.gaussian_filter(h, 1.0))
    light = np.clip(0.5 + 2.6 * (-gx * 0.7 - gy * 0.7), 0.0, 1.0)
    n = noise(seed)
    t = np.clip(0.25 + 0.6 * light + 0.15 * (n - 0.5), 0.0, 1.0)[..., None]
    col = np.where(t < 0.5, lo + (base - lo) * (t / 0.5), base + (hi - base) * ((t - 0.5) / 0.5))
    edge = np.clip(1.0 - dist / 2.2, 0.0, 1.0)[..., None] * inside[..., None]
    col = col * (1.0 - 0.75 * edge) + outline * 0.75 * edge
    return col


def over(dst, rgb, a):
    a = a[..., None]
    dst[..., :3] = dst[..., :3] * (1.0 - a) + rgb * a
    return dst


GOLD = (np.array([0.87, 0.68, 0.33]), np.array([1.0, 0.90, 0.58]), np.array([0.50, 0.33, 0.10]), np.array([0.25, 0.14, 0.04]))
SILVER = (np.array([0.80, 0.82, 0.86]), np.array([0.98, 0.99, 1.0]), np.array([0.42, 0.45, 0.52]), np.array([0.12, 0.13, 0.18]))


def shield_with_field(field_rgb, seed):
    """The crusader shield with its white field (and the cross on it) replaced by a coloured field."""
    src = load("crest_crusader.png")
    rgb = src[..., :3]
    a = src[..., 3]
    mx = rgb.max(-1)
    mn = rgb.min(-1)
    white = (a > 0.9) & (mx - mn < 0.09) & (mx > 0.45)
    white = ndimage.binary_opening(white, iterations=1)
    lab, k = ndimage.label(white)
    big = np.argmax(np.bincount(lab.ravel())[1:]) + 1
    interior = ndimage.binary_fill_holes(lab == big)
    interior = ndimage.binary_dilation(interior, iterations=2) & (a > 0.9) & ~((mx - mn > 0.18) & ~ndimage.binary_fill_holes(lab == big))
    interior = ndimage.binary_fill_holes(interior)
    dist = ndimage.distance_transform_edt(interior).astype(np.float32)
    n = noise(seed)
    yy = np.linspace(0.0, 1.0, N, dtype=np.float32)[:, None]
    shade = (1.08 - 0.22 * yy) * (0.9 + 0.2 * n)
    shade *= 0.55 + 0.45 * np.clip(dist / 16.0, 0.0, 1.0)      # inner shadow along the rim
    fld = np.clip(field_rgb[None, None, :] * shade[..., None], 0.0, 1.0)
    out = src.copy()
    m = interior.astype(np.float32)
    m = ndimage.gaussian_filter(m, 0.7)
    out = over(out, fld, m)
    return out, interior


def toulouse(cx, cy, R):
    """Cross of Toulouse: four arms widening to clechee ends, each end with three pommels."""
    polys, circles = [], []
    w0 = R * 0.16     # half width at the centre
    w1 = R * 0.42     # half width at the end
    notch = R * 0.22
    for ang in range(4):
        th = np.deg2rad(90 * ang)
        c, s = np.cos(th), np.sin(th)

        def P(u, v):
            return (cx + u * c - v * s, cy + u * s + v * c)
        polys.append([P(0, -w0), P(R * 0.92, -w1), P(R * 0.92 - notch, 0), P(R * 0.92, w1), P(0, w0)])
        rb = R * 0.10
        circles += [(*P(R * 0.92 + rb * 0.3, -w1 - rb * 0.2), rb), (*P(R * 0.92 + rb * 0.3, w1 + rb * 0.2), rb),
                    (*P(R * 0.92 - notch + rb * 0.9, 0), rb * 0.95)]
    full = poly_mask(polys)
    balls = poly_mask([], circles)
    inner = ndimage.binary_erosion(full > 0.5, iterations=int(R * 0.1))
    inner = ndimage.gaussian_filter(inner.astype(np.float32), 0.8)
    voided = np.clip(full - inner, 0.0, 1.0)
    return np.clip(voided + balls, 0.0, 1.0), inner


def pattee(cx, cy, R):
    polys = []
    w0, w1 = R * 0.17, R * 0.5
    for ang in range(4):
        th = np.deg2rad(90 * ang)
        c, s = np.cos(th), np.sin(th)

        def P(u, v):
            return (cx + u * c - v * s, cy + u * s + v * c)
        polys.append([P(0, -w0), P(R, -w1), P(R * 0.9, 0), P(R, w1), P(0, w0)])
    return poly_mask(polys)


def star8(cx, cy, R):
    sq = []
    for rot in (0.0, 45.0):
        pts = []
        for k in range(4):
            th = np.deg2rad(rot + 45 + 90 * k)
            pts.append((cx + R * np.cos(th), cy + R * np.sin(th)))
        sq.append(pts)
    return poly_mask(sq)


def save(arr, name):
    os.makedirs(OUT, exist_ok=True)
    im = Image.fromarray((np.clip(arr, 0.0, 1.0) * 255).astype(np.uint8), "RGBA")
    im.save(os.path.join(OUT, name))
    print("wrote", os.path.join(OUT, name))


def tripoli():
    out, interior = shield_with_field(np.array([0.62, 0.08, 0.10]), 11)
    ys, xs = np.nonzero(interior)
    cx, cy = (xs.min() + xs.max()) / 2.0, ys.min() + (ys.max() - ys.min()) * 0.42
    R = (xs.max() - xs.min()) * 0.40
    m, _ = toulouse(cx, cy, R)
    shadow = ndimage.shift(ndimage.gaussian_filter(m, 3.0), (5, 4)) * 0.55
    out = over(out, np.zeros(3), shadow * interior)
    out = over(out, metal(m, *GOLD, 21), m)
    save(out, "crest_tripoli.png")


def antioch():
    out, interior = shield_with_field(np.array([0.12, 0.22, 0.52]), 12)
    ys, xs = np.nonzero(interior)
    cx, cy = (xs.min() + xs.max()) / 2.0, ys.min() + (ys.max() - ys.min()) * 0.42
    R = (xs.max() - xs.min()) * 0.38
    m = pattee(cx, cy, R)
    shadow = ndimage.shift(ndimage.gaussian_filter(m, 3.0), (5, 4)) * 0.55
    out = over(out, np.zeros(3), shadow * interior)
    out = over(out, metal(m, *SILVER, 22), m)
    save(out, "crest_antioch.png")


def nizari():
    src = load("crest_sultanate.png")
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    r = np.hypot(xx - 255.5, yy - 255.5)
    disc = np.clip(176.0 - r, 0.0, 1.0)
    n = noise(13)
    shade = (0.95 - 0.35 * np.clip((r - 120.0) / 56.0, 0.0, 1.0)) * (0.93 + 0.12 * n)
    fld = np.array([0.90, 0.88, 0.80])[None, None, :] * shade[..., None]
    out = over(src.copy(), fld, disc)
    m = star8(255.5, 255.5, 128.0)
    hole = poly_mask([], [(255.5, 255.5, 42.0)])
    green = np.array([0.10, 0.36, 0.24])[None, None, :] * (0.85 + 0.25 * n[..., None])
    shadow = ndimage.shift(ndimage.gaussian_filter(m, 3.0), (5, 4)) * 0.5
    out = over(out, np.zeros(3), shadow * disc)
    out = over(out, metal(m, *GOLD, 23), m)
    inner = ndimage.binary_erosion(m > 0.5, iterations=9).astype(np.float32)
    inner = ndimage.gaussian_filter(inner, 0.8)
    out = over(out, green, inner)
    out = over(out, metal(hole, *GOLD, 24), hole)
    save(out, "crest_nizari.png")


if __name__ == "__main__":
    tripoli()
    antioch()
    nizari()
