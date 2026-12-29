"""Build the shared building texture arrays from the picked source textures.

python Buildings/Workflows/citadel/pbr.py
-> Crusade/assets/buildings/look/albedo.png  (6 x 5 grid of 1024 tiles: RGB albedo, A roughness)
   Crusade/assets/buildings/look/normal.png  (same grid: RG normal xy, B cavity AO)
   Buildings/Textures/sheet.png               (preview)
Layer order = kit.LAYERS. Missing sources fall back to procedural tiles.
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from kit import LAYERS

ROOT = HERE.parent.parent                  # Buildings/
SRC = ROOT / 'Textures' / 'src'
OLD = ROOT / 'Textures'
OUT = ROOT.parent / 'Crusade' / 'assets' / 'buildings' / 'look'
N = 1024
COLS, ROWS = 6, 5

# source pick per layer (src/<Name>_s<k>.png or a library texture), relief strength, base roughness
PICK = {
    'FrankAshlar': ('src/FrankAshlar_s0.png', 2.6, 0.86), 'Bossage': ('src/Bossage_s0.png', 3.2, 0.86),
    'FineAshlar': ('src/FineAshlar_s0.png', 1.6, 0.8), 'Basalt': ('src/Basalt_s1.png', 2.6, 0.82),
    'Fieldstone': ('src/Fieldstone_s0.png', 3.0, 0.9), 'LimeRender': ('src/LimeRender_s0.png', 1.4, 0.9),
    'MudRender': ('src/MudRender_s0.png', 1.6, 0.93), 'Flagstones': ('src/Flagstones_s0.png', 2.2, 0.86),
    'Earth': ('src/Earth_s0.png', 1.8, 0.95), 'OldTile': ('src/OldTile_s0.png', 3.0, 0.78),
    'Shingle': ('src/Shingle_s0.png', 2.6, 0.85), 'Lead': ('src/Lead_s0.png', 1.2, 0.55),
    'Timber': ('src/Timber_s0.png', 2.2, 0.85), 'Boards': ('Boards.png', 2.0, 0.84), 'Thatch': ('Thatch.png', 2.6, 0.92),
    'Canvas': ('Canvas.png', 0.8, 0.9), 'Marble': ('Marble.png', 0.6, 0.45), 'Mosaic': ('Mosaic.png', 1.0, 0.4),
    'Brick': ('Brick.png', 2.4, 0.86), 'Cobbles': ('Cobbles.png', 2.8, 0.88), 'RubbleCore': ('src/RubbleCore_s0.png', 3.2, 0.93),
    'Slate': ('Slate.png', 2.0, 0.7), 'Leaf': ('src/Leaf_s0.png', 2.0, 0.75), 'Clay': ('src/Clay_s0.png', 1.0, 0.8),
    'Glass': ('Glass.png', 0.6, 0.25), 'Straw': ('src/Straw_s0.png', 1.8, 0.9),
}

# Colour grading of the generated photos: (saturation, value, rgb tint). Keeps roofs, lead and mud
# from reading as saturated "game" colours under the grim sky.
GRADE = {
    'OldTile': (0.62, 0.80, (1.0, 0.96, 0.92)), 'Lead': (0.12, 0.80, (0.97, 0.99, 1.02)),
    'MudRender': (0.62, 0.92, (1.0, 0.98, 0.95)), 'Timber': (0.9, 0.72, (1.10, 0.97, 0.80)),
    'Shingle': (1.0, 0.82, (1.06, 1.0, 0.92)), 'Earth': (0.85, 0.92, (1.0, 1.0, 1.0)),
    'Bossage': (0.85, 0.96, (1.0, 1.0, 1.0)), 'Flagstones': (0.9, 0.9, (1.03, 1.0, 0.95)),
    'LimeRender': (1.0, 0.9, (1.03, 1.0, 0.94)), 'Clay': (0.75, 0.9, (1.0, 1.0, 1.0)),
    'Leaf': (1.15, 1.3, (0.95, 1.05, 0.85)), 'RubbleCore': (0.9, 0.74, (1.05, 1.0, 0.92)),
    'Fieldstone': (0.72, 0.86, (1.0, 0.98, 0.95)),
}


def grade(name, rgb):
    if name not in GRADE:
        return rgb
    sat, val, tint = GRADE[name]
    lum = (rgb @ np.array([0.299, 0.587, 0.114]))[..., None]
    out = (lum + (rgb - lum) * sat) * val * np.array(tint, dtype=np.float32)
    return np.clip(out, 0, 1)


def load(rel):
    p = (OLD / rel) if not rel.startswith('src/') else (ROOT / 'Textures' / rel)
    if not p.exists():
        return None
    return np.asarray(Image.open(p).convert('RGB').resize((N, N), Image.LANCZOS), dtype=np.float32) / 255.0


def blur(a, s):
    """Gaussian blur with wrap-around (tileable) via FFT."""
    h, w = a.shape[:2]
    fy = np.fft.fftfreq(h)[:, None]
    fx = np.fft.fftfreq(w)[None, :]
    g = np.exp(-2 * (np.pi ** 2) * (s ** 2) * (fx ** 2 + fy ** 2))
    if a.ndim == 2:
        return np.real(np.fft.ifft2(np.fft.fft2(a) * g))
    return np.stack([np.real(np.fft.ifft2(np.fft.fft2(a[..., c]) * g)) for c in range(a.shape[2])], -1)


def delight(rgb, amount=0.55):
    lum = rgb @ np.array([0.299, 0.587, 0.114])
    low = blur(lum, 96)
    k = (low.mean() / np.maximum(low, 1e-3)) ** amount
    return np.clip(rgb * k[..., None], 0, 1)


def relief(rgb, strength):
    lum = rgb @ np.array([0.299, 0.587, 0.114])
    h = lum - blur(lum, 28)
    h = blur(h, 0.9)
    h = h / max(1e-4, np.percentile(np.abs(h), 98))
    gx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5
    gy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5
    nx = -gx * strength
    ny = gy * strength          # image y runs down; Godot's tangent-space +Y is up in the texture
    nz = np.ones_like(nx)
    ln = np.sqrt(nx * nx + ny * ny + nz * nz)
    nx, ny = nx / ln, ny / ln
    cav = np.clip(1.0 - 0.9 * np.maximum(0, blur(h, 6) - h), 0.35, 1.0)
    return nx, ny, cav, h


def proc(name, rng):
    """Procedural tiles for flat materials."""
    n1 = blur(rng.random((N, N)), 3)
    n1 = (n1 - n1.min()) / (n1.max() - n1.min() + 1e-6)
    n2 = blur(rng.random((N, N)), 24)
    n2 = (n2 - n2.min()) / (n2.max() - n2.min() + 1e-6)
    if name == 'Iron':
        base = np.array([0.075, 0.07, 0.066])
        rgb = base * (0.75 + 0.5 * n1[..., None]) + np.array([0.06, 0.03, 0.01]) * (n2[..., None] > 0.62)
        return rgb, 1.2, 0.5
    if name == 'Brass':
        rgb = np.array([0.62, 0.46, 0.2]) * (0.8 + 0.35 * n1[..., None]) * (0.85 + 0.3 * n2[..., None])
        return rgb, 0.6, 0.35
    if name == 'Void':
        rgb = np.array([0.018, 0.016, 0.014]) * (0.8 + 0.4 * n1[..., None])
        return rgb, 0.2, 0.95
    if name == 'Water':
        rgb = np.array([0.05, 0.085, 0.08]) * (0.85 + 0.3 * n2[..., None])
        return rgb, 0.4, 0.08
    if name == 'Leaf':
        rgb = np.array([0.12, 0.2, 0.06]) * (0.5 + 1.0 * n1[..., None])
        return rgb, 2.0, 0.75
    if name == 'Clay':
        rgb = np.array([0.55, 0.26, 0.13]) * (0.8 + 0.35 * n2[..., None])
        return rgb, 0.8, 0.8
    if name == 'Straw':
        rgb = np.array([0.62, 0.5, 0.3]) * (0.7 + 0.5 * n1[..., None])
        return rgb, 1.5, 0.9
    rgb = np.full((N, N, 3), 0.5) * (0.8 + 0.4 * n1[..., None])
    return rgb, 1.0, 0.8


def build():
    rng = np.random.default_rng(5)
    OUT.mkdir(parents=True, exist_ok=True)
    alb = np.zeros((ROWS * N, COLS * N, 4), dtype=np.float32)
    nor = np.zeros((ROWS * N, COLS * N, 3), dtype=np.float32)
    report = []
    for i, (name, _) in enumerate(LAYERS):
        r, c = divmod(i, COLS)
        src = None
        strength, rough = 1.0, 0.85
        if name in PICK:
            rel, strength, rough = PICK[name]
            src = load(rel)
        if src is None:
            rgb, strength, rough = proc(name, rng)
            report.append('%-12s procedural' % name)
        else:
            rgb = grade(name, delight(src, 0.5 if name not in ('Mosaic', 'Glass', 'Canvas') else 0.2))
            report.append('%-12s %s' % (name, PICK[name][0]))
        nx, ny, cav, h = relief(rgb, strength)
        lum = rgb @ np.array([0.299, 0.587, 0.114])
        ro = np.clip(rough + (0.45 - lum) * 0.18 + (1 - cav) * 0.1, 0.03, 1.0)
        alb[r * N:(r + 1) * N, c * N:(c + 1) * N, :3] = rgb
        alb[r * N:(r + 1) * N, c * N:(c + 1) * N, 3] = ro
        nor[r * N:(r + 1) * N, c * N:(c + 1) * N, 0] = nx * 0.5 + 0.5
        nor[r * N:(r + 1) * N, c * N:(c + 1) * N, 1] = ny * 0.5 + 0.5
        nor[r * N:(r + 1) * N, c * N:(c + 1) * N, 2] = cav
    for i in range(len(LAYERS), COLS * ROWS):
        r, c = divmod(i, COLS)
        alb[r * N:(r + 1) * N, c * N:(c + 1) * N] = (0.5, 0.5, 0.5, 0.9)
        nor[r * N:(r + 1) * N, c * N:(c + 1) * N] = (0.5, 0.5, 1.0)
    # albedo stays in sRGB space (the source photos are sRGB); roughness is linear in alpha
    Image.fromarray(np.round(np.clip(alb, 0, 1) * 255).astype(np.uint8), 'RGBA').save(OUT / 'albedo.png', optimize=False, compress_level=6)
    Image.fromarray(np.round(np.clip(nor, 0, 1) * 255).astype(np.uint8), 'RGB').save(OUT / 'normal.png', compress_level=6)
    sheet = Image.fromarray(np.round(np.clip(alb[..., :3], 0, 1) * 255).astype(np.uint8), 'RGB').resize((COLS * 192, ROWS * 192))
    sheet.save(ROOT / 'Textures' / 'sheet.png')
    print('\n'.join(report))


if __name__ == '__main__':
    build()
