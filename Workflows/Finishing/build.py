from glb import *
from armor import helmet, accessor
def finish(name,source):
 m=Model(source)
 v=m.v
 v[:,1]-=v[:,1].min()
 v*=dict(Knight=1.88,Spearman=1.98,Axeman=1.9)[name]/v[:,1].max()
 ankles=v[(v[:,1]>.078)&(v[:,1]<.19)&(abs(v[:,0]-np.median(v[:,0]))<.29)]
 v[:,[0,2]]-=np.array([(np.median(ankles[ankles[:,0]<np.median(v[:,0]),0])+np.median(ankles[ankles[:,0]>np.median(v[:,0]),0]))*.5,np.median(ankles[:,2])])
 # Compress the curved undersides of the boots to form a contact patch.
 boots=(v[:,1]<.135)&(v[:,0]>-.355)&(v[:,2]<.31)
 for side in [-1,1]:
  idx=boots&(side*v[:,0]>0)
  x,y,z=v[idx].T
  low=y.min()
  contact=low+np.maximum(0,z+.04)*(.045 if name!='Axeman' or side>0 else .071)+.003
  v[idx,1]=np.maximum(0,y-contact*np.clip((.135-y)/.089,0,1))
 if name=='Spearman':
  v*=.966
  shaft=(v[:,0]<-.315)&(v[:,1]>1.29)
  v[shaft,1]+=.119*np.clip((v[shaft,1]-1.29)/.26,0,1)
 mask=(np.abs(v[:,0])<.168)&(v[:,2]<.32)
 top=v[mask,1].max()
 head=v[mask&(v[:,1]>top-.17)&(v[:,1]<top-.11)]
 cx,_,cz=(head.max(0)+head.min(0))*.5
 origin=np.array([cx,top-dict(Knight=.157,Spearman=.164,Axeman=.178)[name],cz-.018])
 print(name,origin)
 scale=np.clip((v[:,1]-top+.34)/.087,0,1)*mask
 for i,r in enumerate([.38,.40,.52]):
  v[:,i]-=(v[:,i]-origin[i])*scale*r
 if name=='Spearman':
  pole=(v[:,0]<-.320)&(v[:,2]>.205)&(v[:,1]<1)
  if np.any(pole):
   base=v[pole,1].min()
   print('heel',base)
   v[pole,1]-=np.clip((1.-v[pole,1])/(1.-base),0,1)*base
 m.bin=bytearray(m.bin)
 if name=='Knight':
  # Dark leather palm, with a gradual tint into the existing gauntlet.
  x,y,z=v.T
  factor=np.clip((-.252-x)/.022,0,1)*np.clip((y-.825)/.024,0,1)*np.clip((.996-y)/.055,0,1)*np.clip((z+.135)/.045,0,1)
  rgb=1-factor[:,None]*np.array([.912,.936,.935])
  m.prim['attributes']['COLOR_0']=accessor(m,rgb,3)
 helmet(m,name,origin)
 m.write(name)

if __name__=='__main__':
 import argparse
 cli=argparse.ArgumentParser(description='Fit the crusader equipment to a raw ComfyUI export and write Units/<unit>.glb')
 cli.add_argument('unit',choices=['Knight','Spearman','Axeman'])
 cli.add_argument('source',type=Path)
 args=cli.parse_args()
 finish(args.unit,args.source)
