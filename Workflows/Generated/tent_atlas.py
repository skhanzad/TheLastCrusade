"""Atlases for the procedural tents (one material each). Layout (v from top):
  0.00-0.45 wall canvas (u = 0..1 once around the perimeter), 0.45-0.90 roof canvas (u around the eave, v eave->apex),
  0.90-1.00 strip: u 0-0.5 oak (poles/pegs), 0.5-0.75 rope, 0.75-1.0 gold.
Canvas detail comes from Buildings/Textures/Canvas.png (read only). python tent_atlas.py"""
from pathlib import Path
import numpy as np
from PIL import Image
import nimg

WS = Path(__file__).resolve().parent
TEX = WS.parent.parent / 'Buildings' / 'Textures'
N = 1024
rng = np.random.default_rng(5)


def canvas_detail(h):
    c = np.asarray(Image.open(TEX / 'Canvas.png').convert('L').resize((N, N)), np.float32) / 255
    c = c / c.mean()
    reps = int(np.ceil(h / N)) + 1
    return np.tile(c, (reps, 1))[:h]


def stripes(h, n, cols, dirt_bottom=True, trim=None):
    u = (np.arange(N) + 0.5) / N
    idx = (np.floor(u * n).astype(int)) % len(cols)
    rgb = np.asarray(cols, np.float32)[idx][None, :, :].repeat(h, 0)
    d = canvas_detail(h)[..., None]
    rgb = rgb * (0.82 + 0.18 * d)
    v = np.linspace(0, 1, h)[:, None, None]
    # soft folds: vertical shading bands
    fold = 1 + 0.06 * np.sin(u * np.pi * 2 * n * 0.5)[None, :, None]
    rgb *= fold
    if trim is not None:
        y0, y1, col = trim
        rgb[int(y0 * h):int(y1 * h)] = np.asarray(col, np.float32) * (0.85 + 0.15 * d[int(y0 * h):int(y1 * h)])
    if dirt_bottom:
        dirt = np.clip((v - 0.75) / 0.25, 0, 1) ** 1.5
        noise = nimg.blur(rng.standard_normal((h, N)).astype(np.float32), 6)[..., None]
        dirt = np.clip(dirt * (1 + 0.8 * noise), 0, 1)
        rgb = rgb * (1 - 0.45 * dirt) + np.array([0.36, 0.28, 0.18]) * 0.45 * dirt
    # weathering mottling
    mott = nimg.blur(rng.standard_normal((h, N)).astype(np.float32), 30)[..., None]
    rgb *= 1 + 0.05 * mott / (mott.std() + 1e-6)
    return np.clip(rgb, 0, 1)


def strip(h):
    oak = np.asarray(Image.open(TEX / 'Oak.png').convert('RGB').resize((N // 2, h)), np.float32) / 255
    rope = np.full((h, N // 4, 3), (0.52, 0.42, 0.28), np.float32) * (0.9 + 0.1 * rng.random((h, N // 4, 1)))
    gold = np.full((h, N // 4, 3), (0.80, 0.60, 0.22), np.float32)
    return np.concatenate([oak, rope, gold], 1)


def build(name, wall, roof):
    hw, hr = int(N * 0.45), int(N * 0.45)
    hs = N - hw - hr
    A = np.concatenate([wall(hw), roof(hr), strip(hs)], 0)
    Image.fromarray((A * 255 + 0.5).astype(np.uint8)).save(WS / 'foliage' / f'{name}_atlas.png')
    print('atlas', name)


RED, WHITE = (0.55, 0.06, 0.05), (0.88, 0.84, 0.74)
GREEN, CREAM, GOLD = (0.09, 0.32, 0.17), (0.86, 0.80, 0.64), (0.78, 0.58, 0.20)

if __name__ == '__main__':
    (WS / 'foliage').mkdir(exist_ok=True)
    # pavilion: 20 m perimeter, 0.5 m stripes -> 40 stripes; red valance trim on the roof atlas bottom (eave)
    build('pavilion', lambda h: stripes(h, 40, [RED, WHITE]),
          lambda h: stripes(h, 40, [RED, WHITE], dirt_bottom=False, trim=(0.0, 0.06, RED)))
    # round tent: 8 green/cream band pairs, gold trim at the wall top and the roof eave
    build('roundtent', lambda h: stripes(h, 16, [GREEN, CREAM], trim=(0.0, 0.05, GOLD)),
          lambda h: stripes(h, 16, [GREEN, GREEN, CREAM, GREEN], dirt_bottom=False, trim=(0.0, 0.05, GOLD)))
