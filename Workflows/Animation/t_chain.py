import numpy as np, sys
from rig import Rig
from solve import Solver
from clips import Ctx, build_library
from bake import bake_clip
from assemble import assemble, tracks_from_baked
from common import *
m='Knight'
rig=Rig(m); sol=Solver(rig); ctx=Ctx(rig)
lib=build_library(ctx)
anims=[]
for cn,name in [('Idle','Idle'),('Walk','Walk-loop'),('Run','Run')]:
    b=bake_clip(rig,sol,ctx,lib[cn])
    t,r,tr=tracks_from_baked(rig.sk,b)
    anims.append((name,t,r,tr))
import os
os.makedirs(str(UNITS_OUT/'_test'),exist_ok=True)
assemble(source(m), WS/'out/lod/Knight_main.glb', UNITS_OUT/'_test'/'KnightTest.glb', anims)
print('ok')
