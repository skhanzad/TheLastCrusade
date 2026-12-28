"""Foliage card atlases (2x2 RGBA, 1024) for the vegetation props: Z-Image sprigs on white -> white-keyed alpha.

  python foliage.py gen [kind ...]      4 sprig images per kind
  python foliage.py atlas [kind ...]    key + pack into foliage/<kind>_atlas.png
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image
import comfy, nimg

WS = Path(__file__).resolve().parent
RAW = WS / 'raw'
OUT = WS / 'foliage'
SUF = (' Botanical photograph seen from directly above, the foliage fills most of the frame as one dense mass, sharp '
       'focus, soft even diffuse lighting, no shadow, isolated on a plain pure white background, nothing else, no text.')
KINDS = {
    'olive': ('A dense cluster of olive tree twigs thickly covered with many narrow lance-shaped silver-green olive '
              'leaves with paler undersides, overlapping leaves with no gaps.', 91001),
    'shrubA': ('A dense rounded cluster of short twigs covered in many small oval dusty sage-green leaves of a mastic '
               'shrub, overlapping leaves with no gaps.', 91101),
    'shrubB': ('A dense tangled cushion of spiny grey-green thorny twigs with tiny grey leaves of a thorny burnet desert '
               'shrub, compact mass.', 91201),
}


def gen(kinds):
    for k in kinds:
        t, seed = KINDS[k]
        for j in range(4):
            comfy.gen_image(f'fol_{k}_{j}', t + SUF, seed + j * 13, sub='foliage')


def key(path):
    rgb = np.asarray(Image.open(path).convert('RGB'), np.float32) / 255
    # background: bright & unsaturated
    mn, mx = rgb.min(-1), rgb.max(-1)
    bgness = np.clip((mn - 0.78) / 0.14, 0, 1) * np.clip(1 - (mx - mn) / 0.10, 0, 1)
    a = 1 - bgness
    a = np.clip((nimg.blur(a, 0.7) - 0.25) / 0.5, 0, 1)
    # bleed colour into transparent area
    w = (a > 0.6).astype(np.float32)
    fill = nimg.blur(rgb * w[..., None], 8) / np.maximum(nimg.blur(w, 8), 1e-4)[..., None]
    far = (rgb * w[..., None]).sum((0, 1)) / max(w.sum(), 1)
    fill = np.where(nimg.blur(w, 8)[..., None] > 0.01, fill, far)
    t = np.clip(a / 0.6, 0, 1)[..., None]
    rgb = rgb * t + fill * (1 - t)
    # a touch darker and more saturated: cards receive full sun on both faces, real canopies self-shadow
    lum = (rgb @ np.array([0.3, 0.59, 0.11], np.float32))[..., None]
    rgb = np.clip((lum + (rgb - lum) * 1.25) * 0.82, 0, 1)
    return np.concatenate([rgb, a[..., None]], -1)


def atlas(kinds):
    OUT.mkdir(exist_ok=True)
    for k in kinds:
        tiles = []
        for j in range(4):
            src = sorted(RAW.glob(f'fol_{k}_{j}_*.png'))[-1]
            rgba = key(src)
            im = Image.fromarray((rgba * 255 + 0.5).astype(np.uint8), 'RGBA').resize((512, 512), Image.LANCZOS)
            tiles.append(im)
        A = Image.new('RGBA', (1024, 1024))
        for j, im in enumerate(tiles):
            A.paste(im, ((j % 2) * 512, (j // 2) * 512))
        A.save(OUT / f'{k}_atlas.png')
        bg = Image.new('RGB', A.size, (120, 100, 70)); bg.paste(A, (0, 0), A)
        bg.save(WS / 'preview' / f'atlas_{k}.png')
        print('atlas', k)


if __name__ == '__main__':
    mode, kinds = sys.argv[1], sys.argv[2:] or list(KINDS)
    gen(kinds) if mode == 'gen' else atlas(kinds)
