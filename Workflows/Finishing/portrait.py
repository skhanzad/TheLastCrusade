"""Conform the generated portrait texture to the front of each reconstructed head."""
from armor import append_data,accessor
import numpy as np
from pathlib import Path
# Nose position on mesh in mm, matching point on the source photo, texels per metre,
# left/right extent, upper and lower extent and depth falloff in mm.
fits={
'Archer':(42,1665,89,456,228,684,685,76,85,96,61),
 'Monk':(48,1519,237,468,192,736,722,80,107,110,59),
 'Bishop':(7,1566,67,498,305,657,642,94,113,145,78),
 'Villager':(46,1453,207,514,184,745,711,87,118,87,66),
 'Baron':(50,1606,92,475,221,680,704,93,77,116,73),
 'Duke':(-11,1659,182,460,163,690,691,88,102,112,69),
 'Farmer':(36,1573,138,499,201,692,707,92,58,115,53),
 'King':(-7,1734,216,446,209,617,675,109,76,138,73),
}
def project(m,name):
 if name not in fits:return
 cx,cy,cz,u,v,sx,sy,rx,up,down,depth=fits[name]
 pos=m.v.copy()
 x,y,z=(pos*1000-[cx,cy,cz]).T
 # Keep the original profile, ears and the back of the head. Fade into the
 # other material along the hairline, under the chin and around the temples.
 def fade(t):
  t=t.clip(0,1)
  return t*t*(3-2*t)
 w=fade((14-z)/9)*fade((rx-abs(x))/25)*fade((up-y)/19)*fade((down+y)/30)*fade((depth+z)/29)
 idx=m.f[w[m.f].max(1)>.001]
 ii,inv=np.unique(idx,return_inverse=True)
 norm=m.attr(m.prim['attributes']['NORMAL'],3)[ii]
 # Project the portrait onto an inset UV region of the original image.
 import struct
 tile=Path('References/Portraits/'+name+'.png')
 if tile.exists():
  data=tile.read_bytes()
  u=v=128
 else:data=Path('References/'+name+'.png').read_bytes()
 width,height=struct.unpack_from('>II',data,16)
 uv=np.column_stack(((u+sx*x[ii]*.001)/width,(v-sy*y[ii]*.001)/height))
 colors=np.ones((len(ii),4))
 colors[:,3]=w[ii]
 j=m.j
 m.bin=bytearray(m.bin)
 vi=append_data(m,data)
 j['images'].append(dict(bufferView=vi,mimeType='image/png'))
 j['textures'].append(dict(source=len(j['images'])-1))
 j['materials'].append(dict(name=name+' | Portrait',alphaMode='BLEND',doubleSided=False,pbrMetallicRoughness=dict(baseColorTexture=dict(index=len(j['textures'])-1),roughnessFactor=.86,metallicFactor=0.)))
 j['meshes'][0]['primitives'].append(dict(mode=4,material=len(j['materials'])-1,indices=accessor(m,inv.ravel(),1),attributes=dict(POSITION=accessor(m,pos[ii]+norm*.00042,3),NORMAL=accessor(m,norm,3),TEXCOORD_0=accessor(m,uv,2),COLOR_0=accessor(m,colors,4))))


 # A shallow, curved infill follows the moustache across a small gap left by
 # the remesher. Reuse the same projected texture to match surrounding hair.
 if name=='King':
  xx,yy=np.meshgrid(np.linspace(-40,40,17),np.linspace(-49,2,13))
  zz=202.5-.011*xx**2-.021*(yy+21)**2
  pp=np.stack((cx+xx,cy+yy,zz),axis=2).reshape(-1,3)
  nn=np.stack((xx*.022,(yy+21)*.042,np.ones_like(xx)),axis=2).reshape(-1,3)
  nn/=np.linalg.norm(nn,axis=1,keepdims=True)
  tt=np.stack(((u+sx*xx*.001)/width,(v-sy*yy*.001)/height),axis=2).reshape(-1,2)
  faces=[]
  for row in range(12):
   for col in range(16):
    i=row*17+col
    faces.extend([i,i+1,i+18,i+18,i+17,i])
  j['meshes'][0]['primitives'].append(dict(mode=4,material=len(j['materials'])-1,indices=accessor(m,faces,1),attributes=dict(POSITION=accessor(m,pp*.001,3),NORMAL=accessor(m,nn,3),TEXCOORD_0=accessor(m,tt,2))))






