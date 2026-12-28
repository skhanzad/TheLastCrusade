"""Build vegetation props with make_veg.py (Blender). python veg.py [Name ...]"""
import json, subprocess, sys
from pathlib import Path

WS = Path(__file__).resolve().parent
BLENDER = 'C:/Program Files/Blender Foundation/Blender 5.3/blender.exe'


def latest(stem):
    fs = sorted((WS / 'raw').glob(stem + '_*.glb'))
    return str(fs[0]) if fs else ''  # first reconstruction (the one reviewed)


VEG = {
    # TRELLIS trunk + olive cards. height in metres, total budget, clumps (2 quads each), card size
    'OliveTree_A': dict(raw='mesh_OliveTree_A', atlas='olive', height=5.5, budget=7000, trunk_budget=3200, clumps=400,
                        card=1.0, cores=7, clear=0.38, shrink=0.9, canopy={'from': 'trellis'}, core_scale=0.45, seed=11),
    # B reuses A's reconstructed trunk (the B reconstruction stalled under VRAM pressure): mirrored, turned, squat,
    # with a broad flat umbrella canopy
    'OliveTree_B': dict(raw='mesh_OliveTree_A', atlas='olive', height=4.5, budget=6000, trunk_budget=2600, clumps=360,
                        card=1.0, cores=6, clear=0.42, shrink=0.9, canopy_scale=(1.3, 1.3, 0.7), mirror=True, yaw=70,
                        trunk_squash=(1.25, 1.0), canopy={'from': 'trellis'}, core_scale=0.45, seed=12),
    'Shrub_A': dict(raw='', atlas='shrubA', height=1.2, budget=1500, clumps=150, card=0.62, cores=3,
                    canopy={'from': 'ellipsoid', 'rx': 0.7, 'ry': 0.65, 'rz': 0.5, 'cz': 0.6}, seed=13),
    'Shrub_B': dict(raw='', atlas='shrubB', height=0.9, budget=1500, clumps=140, card=0.55, cores=3,
                    canopy={'from': 'ellipsoid', 'rx': 0.8, 'ry': 0.75, 'rz': 0.38, 'cz': 0.42}, seed=14),
}


def core_uv(atlas):
    """Atlas texel (u, v from top-left) inside dense foliage whose 9x9 neighbourhood is opaque and closest to the
    darker mean leaf colour: the opaque core blobs sample it, so they read as shadowed foliage."""
    import numpy as np
    from PIL import Image
    a = np.asarray(Image.open(atlas).convert('RGBA'), np.float32) / 255
    s = a[::4, ::4]
    op = s[..., 3] > 0.99
    ok = op.copy()
    for dy in (-2, -1, 1, 2):
        for dx in (-2, -1, 1, 2):
            ok &= np.roll(np.roll(op, dy, 0), dx, 1)
    mean = s[..., :3][op].mean(0) * 0.8
    d = np.linalg.norm(s[..., :3] - mean, axis=-1) + (~ok) * 9
    y, x = np.unravel_index(np.argmin(d), d.shape)
    return (float(x * 4 / a.shape[1]), float(y * 4 / a.shape[0]))


def build(n):
    c = dict(VEG[n])
    c['name'] = n
    c['raw'] = latest(c['raw']) if c['raw'] else ''
    c['atlas'] = str(WS / 'foliage' / f"{c['atlas']}_atlas.png")
    c['core_uv'] = core_uv(c['atlas'])
    c['out'] = str(WS / 'final' / f'{n}.glb')
    c['stats'] = str(WS / 'props_stats' / f'{n}.json')
    c['preview'] = str(WS / 'preview' / f'fin_{n}')
    cp = WS / 'props_stats' / f'{n}_cfg.json'
    cp.write_text(json.dumps(c, indent=1))
    r = subprocess.run([BLENDER, '-b', '--factory-startup', '-P', str(WS / 'make_veg.py'), '--', str(cp)],
                       capture_output=True, text=True)
    for line in (r.stdout + r.stderr).splitlines():
        if any(k in line for k in ('STATS', 'VEG', 'Error', 'Traceback', 'error:')):
            print(line)


if __name__ == '__main__':
    for n in sys.argv[1:] or list(VEG):
        build(n)
