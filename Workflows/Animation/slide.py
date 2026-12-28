"""Foot-slide diagnostic for baked locomotion: world = in-place + speed * t (along +Z).
python slide.py Model Clip speed"""
import sys
import numpy as np
from rig import Rig
from solve import Solver
from clips import Ctx, FPS
from bake import bake_clip
import library


def slide_report(rig, b, speed, verbose=False):
    sk = rig.sk
    I = sk.idx
    res = {}
    n = len(b.lr)
    for s in 'LR':
        rows = []
        for i in range(n):
            gr, gp = sk.fk(b.lr[i], b.lt[i])
            toe = gp[I['Toes.' + s]].copy(); ank = gp[I['Foot.' + s]].copy()
            toe[2] += speed * i / FPS; ank[2] += speed * i / FPS
            rows.append((toe, ank))
        toe = np.array([r[0] for r in rows]); ank = np.array([r[1] for r in rows])
        # planted: toe joint low
        low = toe[:, 1] < (rig.p['Toes.' + s][1] + 0.02)
        vt = np.linalg.norm(np.diff(toe[:, [0, 2]], axis=0), axis=1) * FPS
        pl = low[1:] & low[:-1]
        res[s] = dict(planted_frames=int(pl.sum()), slide_mean=float(vt[pl].mean()) if pl.any() else 0.0,
                      slide_max=float(vt[pl].max()) if pl.any() else 0.0, min_toe_y=float(toe[:, 1].min()),
                      min_ank_y=float(ank[:, 1].min()))
        if verbose:
            print(s, 'toe y', np.round(toe[:, 1], 3))
            print(s, 'toe z world', np.round(toe[:, 2], 3))
    return res


if __name__ == '__main__':
    m, cn, sp = sys.argv[1], sys.argv[2], float(sys.argv[3])
    rig = Rig(m); sol = Solver(rig); ctx = Ctx(rig)
    clip = library.build(ctx)[cn]
    b = bake_clip(rig, sol, ctx, clip)
    print(slide_report(rig, b, sp, '-v' in sys.argv))
