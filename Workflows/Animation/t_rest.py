import numpy as np, time, sys
from rig import Rig
from solve import Solver
from preview import Painter, joint_mats, skin, sheet
models=sys.argv[1:] or ['Knight']
ims=[];labs=[]
for m in models:
    t=time.time()
    r=Rig(m); s=Solver(r)
    lr,lt=s.solve({})
    err=np.abs(lr-r.sk.lr).max(), np.abs(lt-r.sk.lt).max()
    print(m,'rest reproduction err',err, s.last_err, 'load %.2fs'%(time.time()-t))
    p=Painter(r, 20000)
    V=skin(r.mesh, joint_mats(r.sk, lr, lt))
    for v in ['front','side']:
        ims.append(p.render(V,v,size=(240,320))); labs.append(m+' '+v)
    print('render %.2fs'%(time.time()-t))
sheet(ims,8,labs).save('out/rest.png')
