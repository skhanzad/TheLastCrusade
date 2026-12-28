"""Finish decal candidates into game decals (RGBA 1024 + tangent-space normal map, OpenGL/Godot convention).

Two keying modes:
  * 'white'  : the stain was generated on a plain white background. Alpha is recovered from how much
               light the stain absorbs (difference keying against a locally estimated background),
               colour is un-premultiplied, glossy highlights inside the stain are filled.
  * 'photo'  : a full-frame ground photo (crater, hoofprints). Alpha is an irregular, noise-broken
               radial falloff around the centre.
Usage: python decals.py            (finishes every entry in PICKS)
"""
import json, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter, ImageDraw

WS = Path(__file__).resolve().parent
RAW = WS / 'raw'
DST = WS.parent.parent / 'Crusade' / 'assets' / 'generated' / 'decals'
N = 1024

# name -> (source raw file stem, kind, mode, params)
PICKS = {
    'blood_splat_1': ('cand_blood_splat_1_00001_', 'blood_splat', 'white', {}),
    'blood_splat_2': ('cand2_blood_splat_2_s0_00001_', 'blood_splat', 'white', {}),
    'blood_splat_3': ('cand2_blood_splat_3_s0_00001_', 'blood_splat', 'white', {}),
    'blood_splat_4': ('cand_blood_splat_4_00001_', 'blood_splat', 'white', {}),
    'blood_splat_5': ('cand2_blood_splat_5_s0_00001_', 'blood_splat', 'white', {}),
    'blood_splat_6': ('cand_blood_splat_6_00001_', 'blood_splat', 'white', {}),
    'blood_pool_1': ('cand_blood_pool_2_00001_', 'blood_pool', 'white', {'thick': 1.0}),
    'blood_pool_2': ('cand2_blood_pool_3_s0_00001_', 'blood_pool', 'white', {'thick': 1.0}),
    'blood_pool_3': ('cand_blood_pool_1_00001_', 'blood_pool', 'white', {'thick': 1.0}),
    'blood_smear_1': ('cand2_blood_smear_1_s2_00001_', 'blood_smear', 'white', {}),
    'blood_smear_2': ('cand_blood_smear_2_00001_', 'blood_smear', 'white', {}),
    'scorch_1': ('cand4_scorch_1_s0_00001_', 'scorch', 'white', {}),
    'scorch_2': ('cand3_scorch_2_s1_00001_', 'scorch', 'white', {}),
    'crater_1': ('cand3_crater_s0_00001_', 'crater', 'photo', {'seed': 11}),
    'hoofprints_1': ('cand3_hoofprints_s1_00001_', 'hoofprints', 'photo', {'seed': 23}),
}
# suggested world footprint (metres across the square) and roughness for the fx agent
SIZE_M = {'blood_splat': 1.6, 'blood_pool': 2.2, 'blood_smear': 2.5, 'scorch': 4.0, 'crater': 3.5, 'hoofprints': 4.0}
ROUGH = {'blood_splat': 0.25, 'blood_pool': 0.08, 'blood_smear': 0.35, 'scorch': 0.95, 'crater': 0.95, 'hoofprints': 0.6}


import nimg
from nimg import blur, maxf, minf


def background(rgb):
    """Per-pixel background: weighted average of clearly-background pixels (bright, unsaturated)."""
    mn = rgb.min(-1)
    mask = ((mn > 0.72) & (rgb.max(-1) - mn < 0.12)).astype(np.float32)
    if mask.mean() < 0.02:
        return np.ones_like(rgb)
    glob = (rgb * mask[..., None]).sum((0, 1)) / mask.sum()
    h, w, _ = rgb.shape
    sm = nimg.resize(rgb, w // 8, h // 8, Image.BOX)
    mk = nimg.resize(mask, w // 8, h // 8, Image.BOX)
    num = nimg.blur(sm * mk[..., None], 12)
    den = nimg.blur(mk, 12)[..., None]
    est = np.where(den > 0.05, num / np.maximum(den, 1e-4), glob)
    est = nimg.resize(est, w, h)
    return np.clip(np.maximum(est, rgb * mask[..., None]), 0.6, 1.0)


def fill_holes(solid):
    """Pixels that are not solid and cannot reach the border through non-solid pixels."""
    h, w = solid.shape
    m = np.pad(np.where(solid, 0, 255).astype(np.uint8), 1, constant_values=255)
    im = Image.fromarray(m).copy()  # copy: floodfill is a no-op on numpy-shared buffers
    ImageDraw.floodfill(im, (0, 0), 128)
    a = np.asarray(im)[1:-1, 1:-1]
    return a == 255  # unreached background-like pixels = holes


def wavg(col, wgt, r):
    num = np.stack([blur(col[..., c] * wgt, r) for c in range(3)], -1)
    den = blur(wgt, r)[..., None]
    return num / np.maximum(den, 1e-4)


def key_white(rgb, kind):
    bg = background(rgb)
    ratio = np.clip(rgb / bg, 0, 1)
    if kind.startswith('blood'):
        # blood absorbs green/blue almost completely: alpha from those channels
        a = (1.0 - 0.5 * (ratio[..., 1] + ratio[..., 2])) / 0.96
    else:  # soot: grey/black absorber, alpha from luminance
        a = (1.0 - (0.3 * ratio[..., 0] + 0.59 * ratio[..., 1] + 0.11 * ratio[..., 2])) / 0.93
    a = np.clip(a, 0, 1)
    a = np.clip((a - 0.05) / 0.9, 0, 1)  # kill paper noise
    if kind == 'scorch':
        a = np.clip(a * 1.2, 0, 1) ** 0.7  # soot reads near-opaque in the centre
    solid = a > 0.45
    holes = fill_holes(solid)
    # close thin glossy highlight streaks inside the stain
    closed = minf(maxf(a, 5), 5)
    interior = blur(solid.astype(np.float32), 3) > 0.6
    hl = (holes | (interior & (closed - a > 0.15)))
    a = np.where(holes, 1.0, a)
    a = np.where(interior, np.maximum(a, closed), a)
    if kind.startswith('blood'):
        # thick blood is opaque: the eroded core of the solid stain goes to alpha 1
        core = blur((solid | holes).astype(np.float32), 3)
        a = np.maximum(a, np.clip((core - 0.55) / 0.35, 0, 1))
    # un-premultiply colour: I = a F + (1-a) B
    F = (rgb - (1 - a[..., None]) * bg) / np.maximum(a[..., None], 1e-3)
    F = np.clip(F, 0, 1)
    valid = (a > 0.5) & ~hl
    # highlight pixels (and very faint ones) take the local average stain colour
    lum = F @ np.array([0.3, 0.59, 0.11], np.float32)
    if kind.startswith('blood'):
        valid &= lum < 0.35
    avg = wavg(F, valid.astype(np.float32), 6)
    far = wavg(F, valid.astype(np.float32), 40)
    avg = np.where(blur(valid.astype(np.float32), 6)[..., None] > 0.02, avg, far)
    replace = hl | (a < 0.5) | (~valid)
    F = np.where(replace[..., None], avg, F)
    if kind.startswith('blood'):
        # keep blood physically plausible: no bright/pink highlights, slightly darker for dirt
        F[..., 0] = np.clip(F[..., 0], 0.06, 0.62)
        F[..., 1] = np.minimum(F[..., 1], F[..., 0] * 0.22)
        F[..., 2] = np.minimum(F[..., 2], F[..., 0] * 0.22)
    return F, a


def key_photo(rgb, seed):
    h, w, _ = rgb.shape
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    cx, cy = w / 2, h / 2
    r = np.hypot(xx - cx, yy - cy) / (0.5 * min(w, h))
    ang = np.arctan2(yy - cy, xx - cx)
    rng = np.random.default_rng(seed)
    # angular wobble of the edge + fine fractal noise to break the circle
    wob = sum(rng.uniform(0.03, 0.08) * np.sin(k * ang + rng.uniform(0, 6.28)) for k in (3, 5, 7, 11))
    noise = sum(blur(rng.standard_normal((h, w)).astype(np.float32), s) * (s ** 0.5) for s in (4, 12, 32))
    noise = noise / (noise.std() + 1e-6)
    edge = 0.84 + wob + 0.03 * noise
    a = np.clip((edge - r) / 0.34, 0, 1)
    a = a * a * (3 - 2 * a)
    return rgb.copy(), a


def autocrop(F, a, margin=0.04):
    """Recentre the stain and scale it to fill the square (keeps aspect)."""
    ys, xs = np.nonzero(a > 0.04)
    if len(xs) == 0:
        return F, a
    x0, x1, y0, y1 = xs.min(), xs.max(), ys.min(), ys.max()
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    half = max(x1 - x0, y1 - y0) / 2 * (1 + 2 * margin) + 2
    box = (cx - half, cy - half, cx + half, cy + half)
    rgba = np.concatenate([F, a[..., None]], -1)
    out = []
    for c in range(4):
        im = Image.fromarray(rgba[..., c].astype(np.float32), 'F')
        im = im.transform((N, N), Image.EXTENT, box, Image.BICUBIC, fillcolor=0)
        out.append(np.asarray(im, dtype=np.float32))
    rgba = np.clip(np.stack(out, -1), 0, 1)
    return rgba[..., :3], rgba[..., 3]


def bleed(F, a):
    """Fill RGB under transparent pixels with nearby stain colour (no white fringes when mipmapped)."""
    wgt = (a > 0.3).astype(np.float32)
    near = wavg(F, wgt, 4)
    far = wavg(F, wgt, 64)
    fill = np.where(blur(wgt, 4)[..., None] > 0.01, near, far)
    t = np.clip(a / 0.3, 0, 1)[..., None]
    return F * t + fill * (1 - t)


def normal_from_height(hgt, strength):
    gx = np.zeros_like(hgt)
    gy = np.zeros_like(hgt)
    gx[:, 1:-1] = (hgt[:, 2:] - hgt[:, :-2]) * 0.5
    gy[1:-1, :] = (hgt[2:, :] - hgt[:-2, :]) * 0.5
    n = np.stack([-gx * strength, gy * strength, np.ones_like(hgt)], -1)  # OpenGL: +G = up in image
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return ((n * 0.5 + 0.5) * 255 + 0.5).astype(np.uint8)


def height_for(kind, F, a, params):
    lum = F @ np.array([0.3, 0.59, 0.11], np.float32)
    if kind.startswith('blood'):
        thick = params.get('thick', 0.6)
        hgt = blur(a, 1.5) * (0.6 + 0.4 * blur(1 - lum / max(lum.max(), 1e-3), 3)) * thick
        return hgt, 6.0
    if kind == 'scorch':
        return blur(lum, 1.0) * a * 0.4, 3.0
    # photo decals: luminance high-pass as fine relief (lighter clods/rims stand up)
    l = blur(lum, 1.0)
    hp = l - blur(l, 16)
    if kind == 'crater':
        h, w = a.shape
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        r = np.hypot(xx - w / 2, yy - h / 2) / (0.5 * min(w, h))
        bowl = -np.clip(1 - (r / 0.6) ** 2, 0, 1) * 6.0 + 1.2 * np.exp(-((r - 0.64) / 0.07) ** 2)
        return (bowl * 0.5 + hp * 1.2) * a, 3.0
    return hp * 1.2 * a, 3.0


def finish(name, stem, kind, mode, params):
    src = RAW / (stem + '.png')
    rgb = np.asarray(Image.open(src).convert('RGB'), dtype=np.float32) / 255.0
    if mode == 'white':
        F, a = key_white(rgb, kind)
        F, a = autocrop(F, a)
    else:
        F, a = key_photo(rgb, params.get('seed', 1))
        if rgb.shape[0] != N:
            F = np.asarray(Image.fromarray((F * 255).astype(np.uint8)).resize((N, N), Image.LANCZOS), np.float32) / 255
            a = np.asarray(Image.fromarray(a.astype(np.float32), 'F').resize((N, N), Image.BILINEAR), np.float32)
    # zero the outermost pixels so clamped sampling never shows a hard square edge
    a[:2, :] = a[-2:, :] = 0
    a[:, :2] = a[:, -2:] = 0
    hgt, strength = height_for(kind, F, a, params)
    F = bleed(F, a)
    rgba = np.concatenate([F, a[..., None]], -1)
    out = Image.fromarray((np.clip(rgba, 0, 1) * 255 + 0.5).astype(np.uint8), 'RGBA')
    DST.mkdir(parents=True, exist_ok=True)
    out.save(DST / (name + '.png'), optimize=True)
    Image.fromarray(normal_from_height(hgt, strength * 40.0), 'RGB').save(DST / (name + '_n.png'), optimize=True)
    return {'file': name + '.png', 'normal': name + '_n.png', 'kind': kind,
            'size_m': SIZE_M[kind], 'rough': ROUGH[kind]}


def main(names):
    man_path = DST / 'manifest.json'
    man = json.loads(man_path.read_text()) if man_path.exists() else {}
    for name, (stem, kind, mode, params) in PICKS.items():
        if names and name not in names:
            continue
        man[name] = finish(name, stem, kind, mode, params)
        print('decal', name, man[name])
    man_path.write_text(json.dumps(dict(sorted(man.items())), indent=1))


if __name__ == '__main__':
    main(sys.argv[1:])
