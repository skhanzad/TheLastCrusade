import numpy as np
offsets={}
faces={'Faris':(-5,1644,237,655,669,71,81,92,51)}
def clean_mesh(m,n,groups,biggest):
    x,y,z=m.v.T
    if n=='Scribe':
        # Reduce a reconstruction ridge in front of the eyes and recompute
        # the normals in the portrait area, keeping UV seam pairs together.
        from scipy.sparse import coo_matrix
        v,idx=np.unique(m.v,axis=0,return_inverse=True)
        idx=idx.ravel()
        f=idx[m.f]
        i,j=f.ravel(),np.roll(f,1,axis=1).ravel()
        a=coo_matrix((np.ones(len(i)),(i,j)),shape=(len(v),len(v))).tocsr()
        a+=a.T
        a=a.multiply(1/np.asarray(a.sum(axis=1)).clip(1)).tocsr()
        u,h,d=v.T
        mask=np.clip((.047-abs(h-1.632))/.023,0,1)*np.clip((d-.161)/.044,0,1)
        for _ in range(14):
            v+=.52*mask[:,None]*(a@v-v)
        d-=.011*mask*np.exp(-((u+.018)/.024)**2-((h-1.634)/.025)**2)
        m.v[:]=v[idx]
        p,q,r=v[f].transpose(1,0,2)
        sums=np.zeros_like(v)
        np.add.at(sums,i,np.repeat(np.cross(q-p,r-p),3,axis=0))
        normals=m.attr(m.prim['attributes']['NORMAL'],3)
        valid=(np.linalg.norm(sums,axis=1)>1e-9)&(mask>0)
        normals[valid[idx]]=sums[idx[valid[idx]]]/np.linalg.norm(sums[idx[valid[idx]]],axis=1)[:,None]
    if n in ('AxeGuard','Spearguard','Grower','Qadi','AlamBearer'):
        pole=(x<-.35)&(z>.14)&(y<1.06)
        y[pole]-=y[pole].min()*np.clip((1.06-y[pole])/.86,0,1)
    if n in ('Grower','Weaver','Spearguard','AlamBearer'):
        y[:]=np.maximum(0,y-np.clip((z-.036)*.092,0,.018)*np.clip((.137-y)/.083,0,1)*(x>-.34))
    if n=='Bowman':
        y[:]=np.maximum(0,y-np.clip((z-.046)*.154,0,.032)*np.clip((.20-y)/.142,0,1))
    if n=='Emir':
        y[:]=np.maximum(0,y-np.clip((z+.002)*.087,0,.018)*np.clip((.17-y)/.105,0,1))
    if n=='AxeGuard':
        y[:]=np.maximum(0,y-np.clip((z+.028)*.151,0,.021)*np.clip((.17-y)/.098,0,1)*(x>-.36))
    if n=='Sultan':
        sword=groups==biggest[1]
        y[sword]-=y[sword].min()*np.clip((.8-y[sword])/.6,0,1)


faces['Spearguard']=[4,1668,107,650,658,89,80,111,65]
offsets['Spearguard']=[-60,60]

faces['AxeGuard']=[15,1665,174,612,625,80,77,104,51]



faces['Sultan']=[-6,1707,205,639,641,96,81,133,72]
offsets['Sultan']=[0,-115]


from math import pi,cos,sin
from details import add
from armor import unit
gold=(.69,.344,.064)
def turned(m,title,rgb,metal,rough,base,direction,profile,count=24,oval=1):
    """Turn a section profile around a local metalwork axis, in millimetres."""
    k=unit(np.asarray(direction,float))
    a=unit(np.cross(k,[0,0,1] if abs(k[2])<.92 else [0,1,0]))
    b=np.cross(k,a)
    pos=[];norm=[];tri=[]
    for i,(d,r) in enumerate(profile):
        dh,dr=np.subtract(profile[min(i+1,len(profile)-1)],profile[max(i-1,0)])
        for j in range(count):
            t=2*pi*j/count
            radial=a*cos(t)+b*sin(t)*oval
            pos.append((np.asarray(base)+k*d+radial*r)*.001)
            norm.append(unit((a*cos(t)+b*sin(t)/oval)*dh-k*dr))
            if i:
                p=i*count+j
                q=i*count+(j+1)%count
                tri.extend([p-count,q-count,q,q,p,p-count])
    add(m,title,rgb,metal,rough,pos,norm,tri)

def ornaments(m,n):
    if n=='Sultan':
        turned(m,'Filigree grip',gold,.86,.27,(4,912,284),(.065,1,.22),
            [(0,13),(11,19),(16,20),(19,15)]+[(d,15 if d%8==0 else 13.2) for d in range(24,100,4)]+[(101,18),(109,18),(114,13)])
        turned(m,'Turban rosette',gold,.84,.24,(0,1846,223),(.05,.14,1),
            [(-21,22),(-1,27),(3,27),(5,24),(7,24),(9,20),(6,18),(6,1)],32,1.18)
        turned(m,'Emerald',(.004,.192,.076),.29,.14,(0,1846,223),(.05,.14,1),
            [(4,18),(9,18),(15,12),(16,.05)],12,1.19)

faces['Emir']=[4,1669,159,670,678,99,93,139,72]


faces['Wali']=[42,1610,144,656,654,83,80,92,59]
offsets['Wali']=[38,35]


faces['Grower']=[-36,1579,205,708,709,85,81,115,64]
offsets['Grower']=[-34,65]


faces['Weaver']=[-85,1466,130,733,733,87,108,90,63]
offsets['Weaver']=[-91,48]


faces['Scribe']=[29,1594,248,702,709,87,92,124,68]


faces['Qadi']=[-20,1611,163,685,696,95,98,149,70]



faces['Bowman']=[16,1590,117,638,645,86,79,90,61]
offsets['Bowman']=[-33,73]


faces['AlamBearer']=[-4,1691,79,582,581,83,85,110,63]
offsets['AlamBearer']=[-100,87]


