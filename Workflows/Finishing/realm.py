"""Scale the local ComfyUI exports in metres. Run from the project root."""
from glb import Model,Path,np,root
from armor import accessor,helmet
import sys
heights={'King':1.945,'Duke':1.832,'Baron':1.921,'Farmer':1.81,'Villager':1.646,'Monk':1.76,'Bishop':1.999,'Archer':1.94,'StandardBearer':2.216}
def center(m,n):
 v=m.v
 v[:,1]-=v[:,1].min()
 v*=heights[n]/v[:,1].max()
 # Use the torso to exclude long weapons and standards from the pivot.
 y={'Archer':1.32,'Bishop':1.41,'StandardBearer':1.36,'Baron':1.34}.get(n,1.32)
 x=np.median(v[(abs(v[:,1]-y)<.135),0])
 ankles=v[(v[:,1]>.042)&(v[:,1]<.115)&(abs(v[:,0]-x)<.285)]
 left=ankles[ankles[:,0]<x]
 right=ankles[ankles[:,0]>x]
 if len(left) and len(right):
  x=(np.median(left[:,0])+np.median(right[:,0]))*.5
 v[:,0]-=x
 v[:,2]-=np.median(ankles[:,2])
def ground(m,n):
 v=m.v
 # Form a small, flat contact patch at each sole.
 for side in (-1,1):
  mask=(v[:,1]<.125)&(v[:,0]*side>.028)&(v[:,0]*side<.31)
  if not np.any(mask):continue
  floor=v[mask,1].min()
  if floor>.065:continue
  shift=floor+.005
  v[mask,1]=np.maximum(0,v[mask,1]-shift*np.clip((.125-v[mask,1])/.075,0,1))
def remove_faces(m,keep):
 # Limit the index accessor to the retained surfaces. Keep the original
 # texcoords, tangents and vertex order used for the ComfyUI atlas.
 idx=m.f[keep].copy()
 m.f[:len(idx)]=idx
 m.f=m.f[:len(idx)]
 ac=m.j['accessors'][m.prim['indices']]
 ac.update(count=idx.size,min=[int(idx.min())],max=[int(idx.max())])
 m.v[np.setdiff1d(np.arange(len(m.v)),np.unique(idx))]=m.v[idx[0,0]]

def retain_body(m):
 from scipy.sparse import coo_matrix
 from scipy.sparse.csgraph import connected_components
 _,ids=np.unique(m.v,axis=0,return_inverse=True)
 faces=ids.ravel()[m.f]
 links=coo_matrix((np.ones(faces.size),(faces.ravel(),np.roll(faces,1,axis=1).ravel())),shape=(ids.max()+1,)*2)
 _,components=connected_components(links,directed=False)
 remove_faces(m,components[faces[:,0]]==np.bincount(components).argmax())

def finish(n,src):
 m=Model(src)
 center(m,n)
 ground(m,n)
 v=m.v
 x,y,z=v.T
 if n=='King':
  y[:]=np.maximum(0,y-np.clip((z+.06)*.118,0,.034)*np.clip((.215-y)/.145,0,1))
 if n in ['Duke','Baron','Bishop']:
  y[:]=np.maximum(0,y-np.clip((z+.05)*.076,0,.019)*np.clip((.17-y)/.11,0,1))
 if n=='Bishop':
  y[:]=np.maximum(0,y-.008*np.clip((-x-.26)/.06,0,1)*np.clip((.41-y)/.26,0,1))
 if n=='Baron':
  y[:]=np.maximum(0,y-.026*np.clip((-x-.26)/.06,0,1)*np.clip((.40-y)/.26,0,1))
 if n=='Farmer':
  # The reconstruction duplicated three tips behind the actual pitchfork.
  retain_body(m)
  v[:,0]-=.042
  v[:,2]+=.036
  v*=1.766/v[:,1].max()
 if n=='Archer':
  y[:]=np.maximum(0,y-.018*np.clip((x-.22)/.14,0,1)*np.clip((.14-y)/.088,0,1))
 if n=='Monk':
  retain_body(m)
 if n=='StandardBearer':
  retain_body(m)
  pole=(x<-.066)&(z>.19)&(y<.85)
  y[pole]-=y[pole].min()*np.clip((.84-y[pole])/.7,0,1)
  x-=.23
  z+=.039
  v*=1.078
  origin=np.array([-.003,1.71,-.008])
  sn=np.clip((y-1.536)/.1,0,1)*(np.abs(x)<.165)
  for axis,amount in enumerate((.39,.41,.49)):
   v[:,axis]-=(v[:,axis]-origin[axis])*sn*amount
  m.bin=bytearray(m.bin)
  helmet(m,n,origin)
  from details import finial
  finial(m)
 from portrait import project
 project(m,n)
 if n=='King':
  from details import stones
  stones(m)
 m.write(n)
 print(n,'body tris',len(m.f),'bounds',np.round(m.v.min(0),3),np.round(m.v.max(0),3))
if __name__=='__main__':
 for n in sys.argv[1:] or heights:
  matches=sorted(root.glob(n+'_*.glb'))
  if matches:finish(n,matches[-1])





