"""Procedural tileable aged parchment (1024, wrap-around noise everywhere) -> raw/proc_parchment.png
python parchment.py [out]"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image
import nimg

WS = Path(__file__).resolve().parent
N = 1024
rng = np.random.default_rng(1099)


def tnoise(sigma):
    n = nimg.blur(rng.standard_normal((N, N)).astype(np.float32), sigma, wrap=True)
    return n / (n.std() + 1e-6)


def streaks(sigma_long, sigma_short, axis):
    n = rng.standard_normal((N, N)).astype(np.float32)
    # anisotropic: blur strongly along one axis only (wrap-aware)
    for _ in range(3):
        n = nimg._box1d(n, sigma_long, axis, True)
    n = nimg.blur(n, sigma_short, wrap=True)
    return n / (n.std() + 1e-6)


def main(out):
    base = np.array([0.86, 0.78, 0.61], np.float32)
    mott = 0.45 * tnoise(90) + 0.35 * tnoise(30) + 0.2 * tnoise(8)
    fib = 0.6 * streaks(24, 0.8, 1) + 0.4 * streaks(10, 0.6, 0)
    stains = tnoise(60)
    tide = np.clip(1 - np.abs(stains - 1.7) * 5, 0, 1)  # thin tide-mark rings around blotches
    blot = np.clip((stains - 1.7) * 1.2, 0, 1)
    speck = (tnoise(0.7) > 3.2).astype(np.float32)
    lum = 1 + 0.06 * mott + 0.012 * fib - 0.03 * blot - 0.012 * tide - 0.25 * speck
    warm = np.stack([1 + 0.02 * blot, 1 - 0.01 * blot, 1 - 0.06 * blot], -1)
    rgb = base[None, None, :] * lum[..., None] * warm
    Image.fromarray((np.clip(rgb, 0, 1) * 255 + 0.5).astype(np.uint8)).save(out)
    Image.fromarray(np.tile((np.clip(rgb, 0, 1) * 255).astype(np.uint8), (2, 2, 1))).resize((1024, 1024)).save(
        WS / 'preview' / 'tile_parchment_proc.png')


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else str(WS / 'raw' / 'proc_parchment.png'))
