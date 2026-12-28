"""Seamless ground materials: Z-Image Turbo + SeamlessTiling (same graph as Frontier/Workflows/Grass.json),
then albedo de-lighting, wrap-around height -> normal (OpenGL), roughness, 2x2 tile preview.

  python ground.py gen [Name ...]      generate candidates (seeds in TABLE, 2 per material)
  python ground.py finish [Name ...]   finish the chosen candidate (PICK) into assets/generated/ground
"""
import json, sys
from pathlib import Path
import numpy as np
from PIL import Image
import comfy, nimg

WS = Path(__file__).resolve().parent
RAW = WS / 'raw'
DST = WS.parent.parent / 'Crusade' / 'assets' / 'generated' / 'ground'
PRE = WS / 'preview'
TPL = ('Seamless tileable square photorealistic PBR albedo texture of {}. Orthographic top down surface scan '
       'photographed straight down, flat even overcast diffuse light, no cast shadows, uniform detail across the entire '
       'frame, no objects, no border, edge to edge material.')

# name: (description, scale_m, rough_base, rough_var, height_gain, seed)
TABLE = {
    'DryGrass': ('sun-bleached dry golden summer grass, straw-coloured dead grass blades lying in all directions over '
                 'dusty light brown soil with sparse tiny dry weeds, Levantine hillside in late summer', 4.0, 0.88, 0.08, 1.0, 61001),
    'GreenMeadow': ('lush short green spring meadow grass, dense fresh green and yellow-green grass blades with a few '
                    'clover leaves, river valley pasture', 4.0, 0.80, 0.10, 1.0, 61101),
    'Farmland': ('a freshly ploughed farm field, evenly spaced parallel straight furrows of brown tilled earth running '
                 'vertically from top to bottom, crumbly clods of soil and a little straw stubble', 6.0, 0.92, 0.06, 1.6, 61201),
    'CrackedEarth': ('dry sun-baked cracked clay earth of an arid riverbed, polygonal shrinkage cracks, pale ochre and '
                     'beige mud plates with slightly curled edges and fine dust', 4.0, 0.93, 0.05, 1.4, 61301),
    'DesertSand': ('fine warm golden desert sand with regular parallel wind ripples running diagonally across the whole '
                   'surface, smooth dune sand', 6.0, 0.90, 0.05, 0.9, 61401),
    'RockyScree': ('a rocky limestone scree slope, angular broken pale grey and tan limestone rocks and gravel of mixed '
                   'sizes packed together with dust between the stones', 4.0, 0.82, 0.10, 1.8, 61501),
    'CobbleRoad': ('an old worn medieval road of rounded grey and tan limestone cobblestones of irregular sizes set in '
                   'packed sandy earth with dust in the gaps', 3.0, 0.78, 0.12, 1.6, 61601),
    'Mud': ('wet dark brown churned mud trampled by soldiers and horses, squelched ridges, hoof and boot imprints, '
            'shallow muddy puddles and glistening wet patches', 4.0, 0.55, 0.40, 1.3, 61701),
    'RiverPebbles': ('smooth rounded river pebbles of grey, white, ochre and brown tones in mixed sizes packed closely '
                     'together on a riverbank, slightly damp', 2.5, 0.55, 0.25, 1.7, 61801),
    'OliveSoil': ('dusty muted reddish-brown earth of an old Mediterranean olive grove, dry crumbly clods and fine dust, '
                  'scattered small pale limestone pebbles, a few fallen dry grey-green olive leaves, tiny twigs and dry grass '
                  'stubble, natural uneven soil', 4.0, 0.90, 0.06, 1.2, 62901),
}
PICK = {  # name -> raw stem chosen after review (contact sheets in preview/ground_cands_*.png)
    'CobbleRoad': 'ground_CobbleRoad_s0_00001_', 'CrackedEarth': 'ground_CrackedEarth_s1_00001_',
    'DesertSand': 'ground_DesertSand_s0_00001_', 'DryGrass': 'ground_DryGrass_s1_00001_',
    'Farmland': 'ground_Farmland_s0_00001_', 'GreenMeadow': 'ground_GreenMeadow_s1_00001_',
    'Mud': 'ground_Mud_s0_00001_', 'RiverPebbles': 'ground_RiverPebbles_s1_00001_',
    'RockyScree': 'ground_RockyScree_s0_00001_', 'OliveSoil': 'ground_OliveSoil_s0_00002_',
}


def gen(names):
    for n in names:
        d, *_r, seed = TABLE[n]
        for j in range(2):
            comfy.gen_image(f'ground_{n}_s{j}', TPL.format(d), seed + j, tile=True, sub='ground')


def delight(rgb, keep=0.4):
    """Flatten very low-frequency brightness (lighting blotches that reveal tiling) - wrap-aware."""
    lum = rgb @ np.array([0.3, 0.59, 0.11], np.float32)
    low = nimg.blur(lum, 96, wrap=True)
    m = lum.mean()
    gain = (m + (low - m) * keep) / np.maximum(low, 1e-3)
    return np.clip(rgb * gain[..., None], 0, 1)


def normal_wrap(h, strength):
    gx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5
    gy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5
    n = np.stack([-gx * strength, gy * strength, np.ones_like(h)], -1)  # OpenGL (+Y up), Godot default
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return ((n * 0.5 + 0.5) * 255 + 0.5).astype(np.uint8)


def finish(n, stem=None):
    d, scale, rb, rv, hg, seed = TABLE[n]
    stem = stem or PICK.get(n, f'ground_{n}_s0_00001_')
    rgb = np.asarray(Image.open(RAW / (stem + '.png')).convert('RGB'), np.float32) / 255
    if rgb.shape[0] != 1024:
        rgb = nimg.resize(rgb, 1024, 1024, Image.LANCZOS)
    alb = delight(rgb)
    lum = alb @ np.array([0.3, 0.59, 0.11], np.float32)
    # height: mid + fine frequencies of luminance (cavities darker); scale-normalised
    l1 = nimg.blur(lum, 0.8, wrap=True)
    hgt = (l1 - nimg.blur(lum, 40, wrap=True))
    hgt = hgt / (hgt.std() + 1e-6)
    nrm = normal_wrap(hgt * 0.03 * hg, 40.0)
    # roughness: base +/- variation; darker (wetter/cavity) parts slightly rougher except mud/pebbles (wet = smoother)
    z = (lum - lum.mean()) / (lum.std() + 1e-6)
    sign = -1.0 if n in ('Mud', 'RiverPebbles') else 1.0
    rough = np.clip(rb - sign * rv * 0.5 * np.tanh(z), 0.05, 1.0)
    if n in ('Mud',):
        wet = np.clip((-z - 0.8) / 1.0, 0, 1)  # dark puddles become glossy
        rough = rough * (1 - 0.7 * wet)
    DST.mkdir(parents=True, exist_ok=True)
    Image.fromarray((alb * 255 + 0.5).astype(np.uint8)).save(DST / f'{n}_albedo.png', optimize=True)
    Image.fromarray(nrm).save(DST / f'{n}_normal.png', optimize=True)
    Image.fromarray((rough * 255 + 0.5).astype(np.uint8), 'L').save(DST / f'{n}_rough.png', optimize=True)
    # 2x2 tiling preview at half res + seam metric
    a8 = (alb * 255).astype(np.uint8)
    tile = np.tile(a8, (2, 2, 1))
    Image.fromarray(tile).resize((1024, 1024), Image.LANCZOS).save(PRE / f'tile_{n}.png')
    seam = np.abs(alb[0] - alb[-1]).mean() + np.abs(alb[:, 0] - alb[:, -1]).mean()
    inner = np.abs(alb[511] - alb[512]).mean() + np.abs(alb[:, 511] - alb[:, 512]).mean()
    print(f'{n}: seam {seam:.4f} vs interior {inner:.4f}')
    return {'albedo': f'{n}_albedo.png', 'normal': f'{n}_normal.png', 'rough': f'{n}_rough.png', 'scale_m': scale}


if __name__ == '__main__':
    mode, names = sys.argv[1], sys.argv[2:] or list(TABLE)
    if mode == 'gen':
        gen(names)
    else:
        mp = DST / 'manifest.json'
        man = json.loads(mp.read_text()) if mp.exists() else {}
        for n in names:
            stem = None
            if ':' in n:
                n, stem = n.split(':')
            man[n] = finish(n, stem)
        mp.write_text(json.dumps(dict(sorted(man.items())), indent=1))
