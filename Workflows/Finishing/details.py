"""Finish small metalwork and weapon details in model space, measured in metres."""
from armor import np,accessor,unit
from math import sin,cos,pi

def add(m,title,rgb,metal,rough,points,norms,indices):
 j=m.j
 j['materials'].append(dict(name=title,pbrMetallicRoughness=dict(baseColorFactor=[*rgb,1.],metallicFactor=metal,roughnessFactor=rough)))
 j['meshes'][0]['primitives'].append(dict(mode=4,material=len(j['materials'])-1,indices=accessor(m,indices,1),attributes=dict(POSITION=accessor(m,points,3),NORMAL=accessor(m,norms,3))))
def stones(m):
 # Settings follow the curvature of the circlet. The long axis runs vertically.
 for gold in (True,False):
  pos=[];norm=[];tri=[]
  for cx,cy,cz,angle,size in [(-8,1856,197,0,1),(-70,1854,174,-.56,.78),(52,1855,173,.58,.78),(-104,1851,129,-1.03,.59),(84,1853,125,1.02,.59)]:
   normal=np.array([sin(angle),0,cos(angle)])
   side=np.array([cos(angle),0,-sin(angle)])
   up=np.array([0,1,0])
   center=np.array([cx,cy,cz])
   rings=[(1,-10),(1,5),(.90,8),(.71,8),(.67,5)] if gold else [(.72,5),(.71,9),(.54,12),(.32,13.5),(.02,14)]
   count=18
   for i,(r,d) in enumerate(rings):
    start=len(pos)
    for k in range(count):
     a=k*2*pi/count
     radial=side*cos(a)+up*sin(a)
     pos.append((center+size*((radial*13.8+up*2.8*sin(a))*r+normal*d))*.001)
     norm.append(unit(radial*([1,1,.44,-.3,-1] if gold else [1,.86,.59,.28,0])[i]+normal*([0,.2,.85,.75,0] if gold else [.2,.4,.8,.96,1])[i]))
     if i:
      a1=start+k;b=start+(k+1)%count
      tri.extend([a1-count,b-count,b,b,a1,a1-count])
  if gold:add(m,'Gold bezels',[.62,.33,.083],.86,.25,pos,norm,tri)
  else:add(m,'Garnets',[.274,.003,.012],.25,.16,pos,norm,tri)

def finial(m):
 # The standard's crossbar is fastened to an ash pole with a brass socket.
 for title,color,metal,rough,profile in [
 ('Ash staff',[.166,.068,.027],0,.62,[(1.248,.014),(2.021,.014)]),
 ('Gilt socket',[.49,.238,.04],.78,.34,[(1.951,.019),(1.97,.022),(1.993,.021),(2.006,.024),(2.012,.021),(2.022,.016),(2.033,.021),(2.048,.014),(2.05,.005)]),
 ('Spear finial',[.335,.364,.39],.86,.26,[(2.034,.009),(2.06,.03),(2.17,.0004)])]:
  pts=[];ns=[];faces=[]
  N=16 if title!='Spear finial' else 4
  for i,(h,r) in enumerate(profile):
   start=len(pts)
   for k in range(N):
    a=k*2*pi/N
    f=(h-1.25)/.73
    normal=np.array([cos(a),0,sin(a)])
    pts.append(np.array([-.361-.013*f,h,.259-.033*f])+normal*r*[1,1,1 if N==16 else .4])
    ns.append(normal)
    if i:
     u=start+k;v=start+(k+1)%N
     faces.extend([u-N,u,v,v,v-N,u-N])
  add(m,title,color,metal,rough,pts,ns,faces)
