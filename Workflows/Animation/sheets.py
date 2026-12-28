"""Contact sheets from the FINAL GLBs (exported files, posed by their own clips).
python sheets.py Model[,..]|P0|ALL [stage|game] [view]   -> sheets/<Model>.png"""
import sys
from concurrent.futures import ProcessPoolExecutor
import numpy as np
from glbview import GlbModel
from preview import sheet
from common import *

CLIPS = ['Idle', 'Walk', 'Run', 'Attack1', 'Attack2', 'Block', 'Hit', 'Death1', 'Death2', 'Shoot', 'Ride', 'RideAttack',
         'RideShoot', 'Work', 'Cheer', 'Brace', 'Push', 'Guard', 'Attack3', 'Thrust']


def one(args):
    model, where, view, ncol = args
    base = (TMP / 'stage') if where == 'stage' else UNITS_OUT
    M = GlbModel(base / f'{model}.glb', max_tris=9000)
    rows = []
    for cn in [c for c in CLIPS if c in M.anims]:
        L = M.length(cn)
        ims, labs = [], []
        for t in np.linspace(0, L, ncol):
            V = M.pose(cn, t)
            ims.append(M.render(V, view, size=(150, 185), center=(0, 0.85, 0)))
            labs.append('%s %.2fs' % (cn, t))
        rows.append(sheet(ims, ncol, labs))
    SHEETS.mkdir(parents=True, exist_ok=True)
    out = SHEETS / f'{model}.png'
    sheet(rows, 1, title=f'{model}  ({where})').save(out)
    return str(out)


if __name__ == '__main__':
    a = sys.argv[1]
    ms = P0 if a == 'P0' else ALL if a == 'ALL' else a.split(',')
    where = sys.argv[2] if len(sys.argv) > 2 else 'stage'
    view = float(sys.argv[3]) if len(sys.argv) > 3 else -35
    with ProcessPoolExecutor(min(len(ms), 12)) as ex:
        for r in ex.map(one, [(m, where, view, 6) for m in ms]):
            print(r, flush=True)


def animal_sheet(name, where='stage', view=90, ncol=8, clips=None, out=None):
    base = (TMP / 'stage') if where == 'stage' else ANIMALS_OUT
    M = GlbModel(base / f'{name}.glb', max_tris=9000)
    rows = []
    for cn in clips or list(M.anims):
        L = M.length(cn)
        ims, labs = [], []
        for t in np.linspace(0, L, ncol):
            V = M.pose(cn, t)
            ims.append(M.render(V, view, size=(210, 170), center=(0, 0.9, 0.1), scale=62))
            labs.append('%s %.2fs' % (cn, t))
        rows.append(sheet(ims, ncol, labs))
    SHEETS.mkdir(parents=True, exist_ok=True)
    out = out or SHEETS / f'{name}.png'
    sheet(rows, 1, title=f'{name}  ({where})').save(out)
    return str(out)
