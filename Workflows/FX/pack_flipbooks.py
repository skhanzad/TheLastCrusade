"""Pack the raw flipbook frames from fire_flipbooks.py into game atlases (8x8 frames).

  python Workflows/FX/pack_flipbooks.py <raw_dir> <dest_dir> <preset> [<preset> ...]

Flames  -> <preset>.png: RGB = premultiplied emission / hdr (sRGB-encoded), A = soot coverage.
           Loops are made seamless: the last K frames are crossfaded into the first K.
Smoke   -> smoke_light.png: RGBA = straight lighting from right, top, left, bottom (linear),
           smoke_density.png: L = coverage.
flipbooks.json gets hdr scale, frame size and loop flag per preset.
Also writes <preset>_preview.png (frames composited over dark grey) for checking.
"""
import json
import os
import sys

import numpy as np
from PIL import Image

N, K, COLS = 64, 16, 8


def srgb(x):
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(x, 1.0 / 2.4) - 0.055)


def loop(fr):
    if fr.shape[0] < N + K:
        return fr[:N]
    out = fr[:N].copy()
    for i in range(K):
        t = (i + 0.5) / K
        out[i] = fr[N + i] * (1.0 - t) + fr[i] * t
    return out


def atlas(fr):
    n, h, w, c = fr.shape
    rows = (n + COLS - 1) // COLS
    a = np.zeros((rows * h, COLS * w, c), dtype=fr.dtype)
    for i in range(n):
        y, x = divmod(i, COLS)
        a[y * h:(y + 1) * h, x * w:(x + 1) * w] = fr[i]
    return a


def dilate(img, mask, steps=10):
    """Push values out past the mask edge (frame by frame) so mips / bilinear never pull in black."""
    img = img.copy()
    m = mask.astype(np.float32)
    for _ in range(steps):
        acc = np.zeros_like(img)
        cnt = np.zeros_like(m)
        for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
            acc += np.roll(np.roll(img * m[..., None], dy, -3), dx, -2)
            cnt += np.roll(np.roll(m, dy, -2), dx, -1)
        grow = (m < 0.5) & (cnt > 0.5)
        img = np.where(grow[..., None], acc / np.maximum(cnt, 1e-6)[..., None], img)
        m = np.where(grow, 1.0, m)
    return img


def to8(x):
    return (np.clip(x, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8)


def main():
    raw, dest = sys.argv[1], sys.argv[2]
    os.makedirs(dest, exist_ok=True)
    meta_path = os.path.join(dest, "flipbooks.json")
    meta = json.load(open(meta_path)) if os.path.exists(meta_path) else {}
    for preset in sys.argv[3:]:
        fr = np.load(os.path.join(raw, preset + "_frames.npy")).astype(np.float32)
        looping = preset in ("fire_big", "grass", "torch")
        if preset == "smoke":
            fr = fr[:N]
            lit, a = fr[..., :4], fr[..., 4:5]
            straight = lit / np.maximum(a, 0.03)
            s = float(np.percentile(straight[(a[..., 0] > 0.25)], 99.5))
            straight = np.where(a > 0.004, straight / s, 0.0)
            # dilate the lighting past the silhouette (bilinear / mip bleed)
            straight = dilate(straight, a[..., 0] > 0.004, 12)
            at = atlas(straight)
            Image.fromarray(to8(at), "RGBA").save(os.path.join(dest, "smoke_light.png"))
            Image.fromarray(to8(atlas(a)[..., 0]), "L").save(os.path.join(dest, "smoke_density.png"))
            h, w = fr.shape[1:3]
            meta[preset] = {"frame": [w, h], "frames": N, "cols": COLS, "light_scale": s, "loop": False}
            # preview: top-lit grey smoke over blue-grey
            pv = atlas(np.concatenate([np.repeat(straight[..., 1:2] * 0.8 + 0.15, 3, -1), a], -1))
            bg = np.array([0.25, 0.3, 0.38])
            rgb = pv[..., :3] * pv[..., 3:4] + bg * (1.0 - pv[..., 3:4])
            Image.fromarray(to8(srgb(rgb))).save(os.path.join(dest, preset + "_preview.png"))
            print(preset, "light scale %.3f" % s, at.shape)
            continue
        fr = loop(fr) if looping else fr[:N]
        rgb, a = fr[..., :3], fr[..., 3:4]
        m = rgb.max(-1)
        hdr = float(np.percentile(m[m > 0.02], 99.7))
        enc = np.concatenate([srgb(rgb / hdr), np.clip(a, 0.0, 1.0)], -1)
        at = atlas(enc)
        Image.fromarray(to8(at), "RGBA").save(os.path.join(dest, preset + ".png"))
        h, w = fr.shape[1:3]
        meta[preset] = {"frame": [w, h], "frames": N, "cols": COLS, "hdr": hdr, "loop": looping}
        # preview: premultiplied over dark grey, simple tonemap
        bg = np.array([0.04, 0.045, 0.05])
        lin = atlas(rgb) + bg * (1.0 - atlas(a))
        lin = lin / (1.0 + lin * 0.35)
        Image.fromarray(to8(srgb(lin))).save(os.path.join(dest, preset + "_preview.png"))
        print(preset, "hdr %.3f" % hdr, at.shape, "soot max %.2f" % float(a.max()))
    json.dump(meta, open(meta_path, "w"), indent=1)


main()
