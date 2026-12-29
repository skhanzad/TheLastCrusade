"""Render a scouting relief map from a cinema terrain dump (heights, water, surfaces) with a 100 m grid."""
import json, sys
import numpy as np
from PIL import Image, ImageDraw

stem = sys.argv[1]
meta = json.load(open(stem + ".json"))
n, cell, half = meta["n"], meta["cell"], meta["half"]
h = np.fromfile(stem + ".f32", dtype=np.float32).reshape(n, n)
w = np.fromfile(stem + "_w.f32", dtype=np.float32).reshape(n, n)
s = np.fromfile(stem + "_s.u8", dtype=np.uint8).reshape(n, n)
gy, gx = np.gradient(h, cell)
light = np.array([-0.6, -0.45, 0.66])
nrm = np.stack([-gx, -gy, np.ones_like(h)], -1)
nrm /= np.linalg.norm(nrm, axis=-1, keepdims=True)
shade = np.clip(nrm @ light / np.linalg.norm(light), 0, 1) * 0.75 + 0.25
lo, hi = np.percentile(h, 1), np.percentile(h, 99)
t = np.clip((h - lo) / (hi - lo + 1e-6), 0, 1)
col = np.stack([0.35 + 0.5 * t, 0.45 + 0.35 * t, 0.25 + 0.3 * t], -1)
pal = {1: (0.75, 0.68, 0.45), 2: (0.85, 0.78, 0.55), 3: (0.6, 0.58, 0.56), 5: (0.8, 0.7, 0.5), 6: (0.35, 0.28, 0.2), 8: (0.55, 0.4, 0.25)}
for k, c in pal.items():
    col[s == k] = col[s == k] * 0.5 + np.array(c) * 0.5
col *= shade[..., None]
wet = w > 0.02
col[wet] = np.array([0.15, 0.3, 0.42]) * (1 - np.clip(w[wet], 0, 1.5)[:, None] * 0.3)
cont = (np.abs((h % 5.0) - 2.5) > 2.3)
col[cont] *= 0.7
img = Image.fromarray((np.clip(col, 0, 1) * 255).astype(np.uint8)).resize((n * 2, n * 2), Image.NEAREST)
d = ImageDraw.Draw(img)
sc = 2 / cell
for v in range(-700, 701, 100):
    p = int((v + half) * sc)
    d.line([(p, 0), (p, n * 2)], fill=(255, 255, 255), width=1)
    d.line([(0, p), (n * 2, p)], fill=(255, 255, 255), width=1)
    d.text((p + 2, 2), str(v), fill=(255, 255, 0))
    d.text((2, p + 2), str(v), fill=(0, 255, 255))
for x, z in meta["slots"]:
    cx, cz = (x + half) * sc, (z + half) * sc
    d.ellipse([cx - 8, cz - 8, cx + 8, cz + 8], outline=(255, 0, 0), width=3)
print("h range %.1f..%.1f" % (h.min(), h.max()), "slots", meta["slots"])
img.save(stem + "_relief.png")
