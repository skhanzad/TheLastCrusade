from pathlib import Path
import sys,os,math
import numpy as np
sys.path.insert(0,'Workflows/Finishing')
from glb import Model,root
from scipy.spatial import cKDTree
from scipy.sparse.csgraph import connected_components
from scipy.spatial.transform import Rotation
heights=dict(Destrier=2070,Courser=2160,Camel=2270,Ox=1660,Sheep=1010,Goat=1170)
turns={'Goat':-15,'Sheep':-15,'Ox':-25,'Camel':-8.2,'Destrier':-26.6,'Courser':-13.5}
def load(n):
    m=Model(sorted((root/'Frontier').glob(n+'_*.glb'))[-1])
    rot=Rotation.from_euler('y',90+turns.get(n,0),degrees=True)
    v=rot.apply(m.v)
    v[:,1]-=v[:,1].min()
    v*=heights[n]/v[:,1].max()
    v[:,[0,2]]-=(np.min(v[:,[0,2]],axis=0)+np.max(v[:,[0,2]],axis=0))/2
    # Estimate the ground plane from the four toe pads, ignoring long tails.
    tips=[]
    for s in [-1,1]:
        for b in [-1,1]:
            mask=(s*v[:,0]>0)&(b*(v[:,2]+(535 if n=='Camel' else 0))>heights[n]*.037)&(v[:,1]<heights[n]*.28)
            if b==-1:mask&=v[:,2]>v[:,2].min()*(1.1 if n in ['Camel','Sheep','Goat'] else .79)
            a=v[mask]
            tips.append(np.mean(a[a[:,1]<a[:,1].min()+heights[n]*.01],axis=0))
    toes=np.array(tips)
    floor=np.linalg.lstsq(np.column_stack([toes[:,0],toes[:,2],np.ones(4)]),toes[:,1],rcond=None)[0]
    tilt=Rotation.align_vectors([0.,1,0],[-floor[0],1,-floor[1]])[0]
    rot=tilt*rot
    v=tilt.apply(v)
    v[:,1]-=v[:,1].min()
    v*=heights[n]/v[:,1].max()
    v[:,[0,2]]-=(np.min(v[:,[0,2]],axis=0)+np.max(v[:,[0,2]],axis=0))/2
    return m,rot,v
def scan(n):
    m,r,v=load(n)
    m.check if False else None
    print(n,v.min(0).astype(int),v.max(0).astype(int),list(m.prim['attributes']))
    x,y,z=v.T
    for h in np.arange(.025,.454,.078):
        p=v[abs(y-heights[n]*h)<heights[n]*.019][:,[0,2]]
        graph=cKDTree(p).sparse_distance_matrix(cKDTree(p),heights[n]*.017,output_type='coo_matrix')
        k,lab=connected_components(graph,directed=False)
        print(int(h*heights[n]),'  '.join('%s:%s'%(((a.min(0)+a.max(0))*.5).astype(int),np.ptp(a,axis=0).astype(int)) for a in sorted([p[lab==i] for i in range(k) if sum(lab==i)>10],key=lambda a:a[:,1].mean())))
    for t in np.linspace(z.min(),z.max(),16):
        p=v[(abs(z-t)<heights[n]*.036)&(y>heights[n]*.46)]
        if len(p):print(int(t),'x',int(p[:,0].mean()),'y',int(p[:,1].min()),int(p[:,1].max()))
if __name__=='__main__':
    for n in sys.argv[1:]:scan(n)










