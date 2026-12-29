"""Roster expansion (round 4): run the animation pass (Workflows/Animation, read-only) on the new bodies.

Uses the animation module's own functions, pointed at this roster's rigged sources and scratch dirs:
LODs (Blender), the 20-clip bake, the severed-head gib, then ships into Crusade/assets/units with
loop flags and merges only these models' manifest entries.

  python Workflows/Roster/animate.py Name[:class] ..      e.g. Javelineer:spear Pilgrim:staff
"""
import json, os, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / 'Workflows' / 'Roster' / 'work'
ANIM = ROOT / 'Workflows' / 'Animation'
sys.path.insert(0, str(ANIM))
sys.path.insert(1, str(Path(__file__).resolve().parent))   # xbow_prop
os.chdir(ANIM)   # its scripts expect their own folder (lod_blender.py, src/...)

import common  # noqa: E402

_orig_source = common.source


def source(model):
    p = WORK / 'Rigged' / 'Units' / (model + '.glb')
    return p if p.exists() else _orig_source(model)


common.source = source
import rig  # noqa: E402
import build  # noqa: E402
import heads  # noqa: E402
for mod in (rig, build, heads):
    mod.source = source
build.STAGE = heads.STAGE = WORK / 'stage'
build.LOD = heads.LOD = WORK / 'lod'


def crossbow_keys(ctx):
    """Shoot / RideShoot for the modelled crossbow (xbow_prop.py): aim, loose, lower (Workflows/Animation/crossbow.py,
    which also bakes the reload cycle CrossbowAim / Loose / Span / Load)."""
    import crossbow
    return crossbow.shoot_keys(ctx)


CUSTOM_SHOOT = {'Crossbowman': crossbow_keys}
PREP = {'Crossbowman': lambda: __import__('xbow_prop').ensure()}     # rebuild the modelled crossbow when stale


def run(model, cls):
    if model in PREP:
        PREP[model]()
    rig.CLASS[model] = cls
    import library
    if not hasattr(library, '_orig_throw'):
        library._orig_throw = library.throw_keys
    library.throw_keys = CUSTOM_SHOOT.get(model, library._orig_throw)
    print('LOD', *build.lod(model, force=True)[1], flush=True)
    print('BAKED', *build.bake(model), flush=True)
    m, info = heads.head(model)
    print('HEAD', m, info['tris'], flush=True)
    build.STAGE = WORK / 'stage'
    for suf in ('', '_far'):
        build.ship_file(WORK / 'stage' / f'{model}{suf}.glb', build.UNITS_OUT / f'{model}{suf}.glb',
                        [c for c in build.CLIPS if c in build.LOOPS])
    build.ship_file(WORK / 'stage' / f'{model}_head.glb', build.UNITS_OUT / f'{model}_head.glb', [])
    # manifest: add only this model (same record shape as build.manifest)
    rec = json.loads((WORK / 'stage' / f'{model}.json').read_text())
    d = {'tris': rec['tris'], 'far_tris': rec['far_tris'], 'hips_rest_height': rec['hips_rest_height'],
         'height': rec['height'], 'head': f'{model}_head.glb',
         'head_info': json.loads((WORK / 'stage' / f'{model}_head.json').read_text()), 'clips': rec['clips'],
         'class': cls, 'roster': True}
    build.update_manifest(lambda man: man.setdefault('models', {}).__setitem__(model, d))   # locked merge
    print('SHIPPED', model, flush=True)


if __name__ == '__main__':
    for a in sys.argv[1:]:
        n, _, c = a.partition(':')
        run(n, c or 'spear')
