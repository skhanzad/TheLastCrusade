import json,struct,os,sys
from pathlib import Path
import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components
root=Path(os.environ['LOCALAPPDATA'])/'Comfy-Desktop'/'ComfyUI-Shared'/'output'/'TheLastCrusade'
class Model:
 def __init__(self,path):
  self.path=path
  file=path.read_bytes()
  magic,ver,size,n=struct.unpack_from('<4sIII',file)
  assert size==len(file) and ver==2 and magic==b'glTF'
  self.j=j=json.loads(file[20:20+n])
  self.bin=bytearray(file[28+n:])
  self.prim=p=j['meshes'][0]['primitives'][0]
  self.ac=j['accessors'][p['attributes']['POSITION']]
  self.v=self.attr(p['attributes']['POSITION'],3)
  self.f=self.attr(p['indices'],3)
  assert np.isfinite(self.v).all() and self.f.max()<len(self.v)
 def attr(self,a,n):
  ac=self.j['accessors'][a]
  bv=self.j['bufferViews'][ac['bufferView']]
  return np.frombuffer(self.bin,dtype={5126:'<f4',5125:'<u4',5123:'<u2'}[ac['componentType']],offset=bv.get('byteOffset',0)+ac.get('byteOffset',0),count=ac['count']*(1 if ac['type']=='SCALAR' else n)).reshape(-1,n)
 def check(self):
  j=self.j
  print(self.path.name,len(self.f),j['nodes'],self.prim,j['materials'])
  print('bounds',self.v.min(0),self.v.max(0))
  _,inv=np.unique(self.v,axis=0,return_inverse=True)
  f=inv.ravel()[self.f]
  n,labels=connected_components(coo_matrix((np.ones(f.size),(f.ravel(),np.roll(f,1,axis=1).ravel())),shape=(inv.max()+1,)*2),directed=False)
  for k in np.bincount(labels).argsort()[::-1][:10]:
   p=self.v[labels[inv.ravel()]==k]
   print('island',len(p),p.min(0),p.max(0))
  for im in j['images']:
   start=j['bufferViews'][im['bufferView']].get('byteOffset',0)
   print(im['mimeType'],struct.unpack_from('>II',self.bin,start+16))
 def write(self,name):
  self.ac.update(min=self.v.min(0).tolist(),max=self.v.max(0).tolist())
  for k in ['meshes','nodes','materials']:self.j[k][0]['name']=name+(' | PBR' if k=='materials' else '')
  jb=json.dumps(self.j,separators=(',',':')).encode()
  jb+=b' '*(-len(jb)%4)
  Path('Units/'+name+'.glb').write_bytes(struct.pack('<4sIII4s',b'glTF',2,28+len(jb)+len(self.bin),len(jb),b'JSON')+jb+struct.pack('<I4s',len(self.bin),b'BIN\0')+self.bin)
if __name__=='__main__':
 for file in root.glob('*.glb'):
  Model(file).check()
