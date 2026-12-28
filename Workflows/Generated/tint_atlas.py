"""Fallback shrub atlases: tinted copies of the olive sprig atlas (GPU was unavailable for dedicated sprigs).
python tint_atlas.py  -> foliage/shrubA_atlas.png, foliage/shrubB_atlas.png"""
import numpy as np
from PIL import Image

def tint(src, dst, mul, sat, gain=1.0):
    a = np.asarray(Image.open(src).convert('RGBA')).astype(np.float32) / 255
    rgb, al = a[..., :3], a[..., 3:]
    g = rgb.mean(-1, keepdims=True)
    rgb = np.clip((g + (rgb - g) * sat) * np.array(mul, np.float32) * gain, 0, 1)
    Image.fromarray((np.concatenate([rgb, al], -1) * 255 + .5).astype(np.uint8)).save(dst)

if __name__ == '__main__':
    # A: mastic / kermes-oak green (muted, slightly yellow); B: dusty grey saltbush
    tint('foliage/olive_atlas.png', 'foliage/shrubA_atlas.png', (0.92, 1.0, 0.78), 1.05, 0.92)
    tint('foliage/olive_atlas.png', 'foliage/shrubB_atlas.png', (1.05, 1.0, 0.88), 0.6)
