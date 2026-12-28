"""Per-frame weapon aim error (requested vs achieved) for a clip: python aimdbg.py Model Clip [step]"""
import sys
import numpy as np
from rig import Rig
from solve import Solver
from clips import Ctx
import library

m, cn = sys.argv[1], sys.argv[2]
step = int(sys.argv[3]) if len(sys.argv) > 3 else 3
rig = Rig(m); sol = Solver(rig); ctx = Ctx(rig)
clip = library.build(ctx)[cn]
specs = clip.specs(ctx)
sol.reset()
for i, sp in enumerate(specs):
    sol.solve(sp)
    if i % step:
        continue
    out = []
    for sd in 'RL':
        h = sp.get('hand.' + sd)
        if not isinstance(h, dict) or 'pos' not in h:
            continue
        ach = sol.G['Hand.' + sd] @ rig.prop[sd]['axis']
        req = h.get('aim')
        if req is None and h.get('rot') is not None:
            req = h['rot'] @ rig.prop[sd]['axis']
            req = sol.ucD @ req if h.get('space', 'chest') == 'chest' else req
        elif req is not None:
            req = sol.ucD @ req if h.get('space', 'chest') == 'chest' else req
        err = np.degrees(np.arccos(np.clip(ach @ req / np.linalg.norm(req), -1, 1))) if req is not None else -1
        hp = sol.P['Hand.' + sd]
        out.append('%s err %5.1f ach %s hand %s' % (sd, err, np.round(ach, 2), np.round(hp, 2)))
    e = sol.last_err
    print('f%3d' % i, ' | '.join(out), '| wrist R %.0f L %.0f arm R %.2f L %.2f' % (e['wristR'], e['wristL'], e['armR'], e['armL']))
