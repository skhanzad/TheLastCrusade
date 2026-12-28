"""Normalize the ComfyUI results to the same +Y up, +Z forward metre scale."""
from roster import *
import numpy as np,shutil
from glb import Model,root
import portrait
from realm import remove_faces
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components
from portraits import anchors
from fittings import faces,offsets,clean_mesh,ornaments

def separate(m):
    v,ids=np.unique(m.v,axis=0,return_inverse=True)
    f=ids.ravel()[m.f]
    i=f.ravel()
    j=np.roll(f,1,axis=1).ravel()
    _,groups=connected_components(coo_matrix((np.ones(len(i)),(i,j)),shape=(len(v),len(v))),directed=False)
    return groups[ids.ravel()]

def finish(n,src):
    m=Model(src)
    groups=separate(m)
    biggest=np.bincount(groups).argsort()[::-1]
    v=m.v
    v[:,1]-=v[:,1].min()
    v*=heights[n]/v[:,1].max()
    # Head and waist centers exclude long equipment from the origin estimate.
    x,y,z=v.T
    torso=np.median(x[(y>1.26)&(y<1.51)])
    feet=(y>.048)&(y<.129)&(abs(x-torso)<.32)
    height_band=(y>1.45)&(y<1.65)&(abs(x-torso)<.2)
    x-=np.median(x[height_band])
    z-=np.median(z[feet])
    dx,dz=offsets.get(n,(0,0))
    x+=dx*.001
    z+=dz*.001
    for k in biggest[1:6]:
        q=v[groups==k]*1000
        if len(q)>12:print('island',k,len(q),q.min(0).astype(int),q.max(0).astype(int))
    clean_mesh(m,n,groups,biggest)
    # Level each shoe separately, keeping equipment and fabric clear of the ground.
    for sign in [-1,1]:
        idx=(y<.130)&(x*sign>.018)&(x*sign<.306)&(z>-.15)&(z<.245)
        if idx.any():
            dy=y[idx].min()
            if dy<.075:
                y[idx]=np.maximum(0,y[idx]-(dy+.004)*np.clip((.13-y[idx])/.052,0,1))
    m.bin=bytearray(m.bin)
    if n in faces:
        folder=Path('References/Portraits')
        folder.mkdir(exist_ok=True)
        tile=folder/(n+'.png')
        if not tile.exists():
            shutil.copyfile(sorted((root/'Sultanate'/'Portraits').glob(n+'_*.png'))[-1],tile)
        cx,cy,cz,sx,sy,rx,up,down,depth=faces[n]
        portrait.fits[n]=(cx,cy,cz,*anchors[n],sx,sy,rx,up,down,depth)
        portrait.project(m,n)
    ornaments(m,n)
    m.write(n)
    print(n,len(m.f),np.rint(v.min(0)*1000).astype(int),np.rint(v.max(0)*1000).astype(int))
if __name__=='__main__':
    for name in sys.argv[1:] or heights:
        files=sorted((root/'Sultanate').glob(source(name)+'_*.glb'))
        if files:finish(name,files[-1])
