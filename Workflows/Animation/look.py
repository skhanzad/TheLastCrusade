"""Quick preview sheets: python look.py Model Clip[,Clip] [views]"""
import sys, time
import numpy as np
from rig import Rig
from solve import Solver
from clips import Ctx, build_library, FPS
from bake import bake_clip, ground_fix
from preview import Painter, joint_mats, skin, sheet
from common import WS

models = sys.argv[1].split(',')
clipnames = sys.argv[2].split(',') if len(sys.argv) > 2 else None
views = sys.argv[3].split(',') if len(sys.argv) > 3 else ['front', 'side']
SIZE = tuple(int(x) for x in (sys.argv[6] if len(sys.argv) > 6 else "200x270").split("x"))
nshow = int(sys.argv[4]) if len(sys.argv) > 4 else 8
rows = []
for model in models:
    rig = Rig(model); sol = Solver(rig); ctx = Ctx(rig)
    lib = build_library(ctx)
    painter = Painter(rig, 14000)
    for cn in clipnames or list(lib):
        clip = lib[cn]
        b = bake_clip(rig, sol, ctx, clip)
        if cn.startswith('Death'):
            ground_fix(rig, b, settle_from=int(clip.meta.get('ground', 0.6) * clip.frames))
        print(model, cn, 'frames', clip.frames, 'diag', {k: (round(v, 3) if isinstance(v, float) else v) for k, v in b.diag.items()})
        idx = np.linspace(0, clip.frames, nshow).round().astype(int)
        for view in views:
            ims = []; labs = []
            for i in idx:
                Vt = skin(rig.mesh, joint_mats(rig.sk, b.lr[i], b.lt[i]))
                ims.append(painter.render(Vt, {'q': 35, 'qb': 215, 'rq': -35, 'rs': -90}.get(view, view), size=SIZE, center=(0, 0.9, 0.0)))
                labs.append('%s %s f%d' % (model, cn, i))
            rows.append(sheet(ims, nshow, labs))
out = sheet(rows, 1)
path = WS / 'out' / ('look_%s.png' % (sys.argv[5] if len(sys.argv) > 5 else 'x'))
out.save(path)
print(path)
