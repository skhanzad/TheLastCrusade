"""Preview clips straight from the library (no GLB): python mlook.py Model[,Model] Clip[,Clip] [views] [n] [tag]"""
import sys
import numpy as np
from rig import Rig
from solve import Solver
from clips import Ctx, FPS
from bake import bake_clip, ground_fix
from preview import Painter, joint_mats, skin, sheet
from common import WS
import library

models = sys.argv[1].split(',')
cns = sys.argv[2].split(',')
views = sys.argv[3].split(',') if len(sys.argv) > 3 else ['side', 'q']
nshow = int(sys.argv[4]) if len(sys.argv) > 4 else 10
tag = sys.argv[5] if len(sys.argv) > 5 else cns[0]
SIZE = tuple(int(x) for x in (sys.argv[6] if len(sys.argv) > 6 else "200x270").split("x"))
VIEWS = {'q': 35, 'qb': 215, 'rq': -35, 'rs': -90, 'rb': 145}
rows = []
for model in models:
    rig = Rig(model); sol = Solver(rig); ctx = Ctx(rig)
    lib = library.build(ctx)
    painter = Painter(rig, 14000)
    for cn in cns:
        clip = lib[cn]
        b = bake_clip(rig, sol, ctx, clip)
        if cn.startswith('Death'):
            ground_fix(rig, b, settle_from=int(clip.meta.get('ground', 0.6) * clip.frames))
        print(model, cn, 'frames', clip.frames, 'meta', clip.meta, 'diag',
              {k: (round(float(v), 3) if isinstance(v, (float, np.floating)) else v) for k, v in b.diag.items()}, flush=True)
        idx = np.linspace(0, clip.frames, nshow).round().astype(int)
        for view in views:
            ims = []; labs = []
            for i in idx:
                Vt = skin(rig.mesh, joint_mats(rig.sk, b.lr[i], b.lt[i]))
                v = VIEWS.get(view, view)
                v = float(v) if not isinstance(v, str) else v
                ims.append(painter.render(Vt, v, size=SIZE, center=(0, 0.95, 0.2), scale=SIZE[1] / 2.9))
                labs.append('%s %s f%d' % (model, cn, i))
            rows.append(sheet(ims, nshow, labs))
out = sheet(rows, 1)
path = WS / 'out' / ('mlook_%s.png' % tag)
out.save(path)
print(path)
