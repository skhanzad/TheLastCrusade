import sys, numpy as np
from rig import Rig; from solve import Solver; from clips import Ctx, build_library
m, cn = sys.argv[1], sys.argv[2]
r=Rig(m); s=Solver(r); c=Ctx(r); lib=build_library(c); clip=lib[cn]
s.reset()
for i,sp in enumerate(clip.specs(c)):
    s.solve(sp); e=s.last_err
    print(i, 'wR %.0f wL %.0f armR %.3f armL %.3f'%(e['wristR'],e['wristL'],e['armR'],e['armL']), {k:tuple(round(float(x),1) for x in v) for k,v in s.last_res.items()})
