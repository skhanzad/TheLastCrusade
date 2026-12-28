from glb import *
from math import pi,cos,sin,sqrt
from collections import defaultdict
def unit(x):return x/max(1e-12,np.linalg.norm(x))
def append_data(m,data):
 views=m.j['bufferViews']
 views.append(dict(buffer=0,byteOffset=len(m.bin),byteLength=len(data)))
 m.bin.extend(data)
 m.bin.extend(b'\0'*(-len(m.bin)%4))
 m.j['buffers'][0]['byteLength']=len(m.bin)
 return len(views)-1
def accessor(m,d,t):
 a=np.array(d,dtype='<u4' if t==1 else '<f4').reshape(-1,t)
 i=append_data(m,a.tobytes())
 m.j["bufferViews"][i]["target"]=34963 if t==1 else 34962
 ac=dict(bufferView=i,componentType=5125 if t==1 else 5126,count=len(a),type='SCALAR' if t==1 else 'VEC'+str(t))
 if t==3:ac.update(min=a.min(0).tolist(),max=a.max(0).tolist())
 m.j['accessors'].append(ac)
 return len(m.j['accessors'])-1
def helmet(m,name,origin):
 k=name=='Knight'; s=name=='Spearman'; a=name=='Axeman'
 j=m.j
 vi=append_data(m,Path('References/Steel.png').read_bytes())
 j['images'].append(dict(bufferView=vi,mimeType='image/png'))
 j['textures'].append(dict(source=len(j['images'])-1))
 def material(title,color,metal,rough,texture=False):
  p=dict(baseColorFactor=[*color,1.],metallicFactor=metal,roughnessFactor=rough)
  if texture:p['baseColorTexture']={'index':len(j['textures'])-1}
  j['materials'].append(dict(name=title,pbrMetallicRoughness=p,doubleSided=True))
  return len(j['materials'])-1
 steel=material('Hammered steel',(.86,.89,.96) if not a else (.36,.398,.47),.84,.38,True)
 trim=material('Aged brass',(.44,.24,.075),.83,.37) if k else material('Polished iron',(.39,.41,.43),.89,.3)
 black=material('Dark lining',(.005,.004,.003),0,.96)
 rivet=material('Rivet heads',(.52,.48,.38) if k else (.47,.25,.075),.87,.27)
 pieces=defaultdict(list)
 faces=defaultdict(list)
 def quad(mat,*pts):
  i=len(pieces[mat]);pieces[mat].extend(pts)
  faces[mat].extend([i,i+1,i+2,i,i+2,i+3])
 def point(x,n,uv):return tuple(origin+x*.001),tuple(n),uv
 # Parametric sheet-metal shell in millimetres. A wider keel protects the nose.
 profile=[(-137,99,113),(-110,103,120),(-60,108,130),(-24,110,131),(12,110,128),(30,109,127)]
 if k:profile.extend([(97,99,113),(111,96,110),(117,90,103),(119,1,1)])
 elif s:profile.extend([(48,107,124),(72,98,114),(94,82,95),(112,58,69),(125,32,36),(129,1,1)])
 else:profile.extend([(52,105,120),(76,94,108),(100,75,88),(128,45,56),(155,1,1)])
 P=np.array(profile).T
 def shape(u,y,d=0):
  rx,rz=[np.interp(y,P[0],col)+d for col in P[1:]]
  nose=max(0,1-abs(u)/1.15)**1.6
  f=np.interp(y,[-137,-72,-20,5,42,115],[15,25,23,10,4,0])
  return np.array([rx*sin(u),y+max(0,(-y-61)/76)*(1-cos(u))*(11 if k else 26),rz*cos(u)+nose*f])
 from functools import lru_cache
 @lru_cache(None)
 def panel(u,y,d=0):
  n=unit(np.cross(shape(u+.001,y,d)-shape(u-.001,y,d),shape(u,y+.25,d)-shape(u,y-.25,d)))
  return point(shape(u,y,d),n,(.5+u/(2*pi),.52-y/370))
 def surface(mat,us,ys,delta=0):
  for u,v in zip(us,us[1:]):
   for y,z in zip(ys,ys[1:]):
    quad(mat,panel(u,y,delta),panel(v,y,delta),panel(v,z,delta),panel(u,z,delta))
 def edge(mat,pts):
  p,q,r,t=pts
  n=unit(np.cross(q-p,t-p))
  quad(mat,*[point(x,n,(x[0]/280+.5,x[1]/300+.5)) for x in pts])
 def band(mat,y,z,d,us,under=-.2):
  surface(mat,us,[y,z],d)
  for u,v in zip(us,us[1:]):
   for a0,b0,h in ((u,v,z),(v,u,y)):
    edge(mat,[shape(a0,h,d),shape(b0,h,d),shape(b0,h,under),shape(a0,h,under)])
 def stud(u,y,d,r=4.4):
  cen=shape(u,y,d)
  normal=np.array(panel(u,y)[1]); side=unit(np.cross([0,1,0],normal)); up=np.cross(normal,side)
  def sp(t,h):
   tangent=side*cos(t)+up*sin(t)
   n=normal*sin(h)+tangent*cos(h)
   return point(cen+r*(n-normal*.25),n,(0,0))
  for t in np.arange(8)*pi/4:
   for h,b in [(0,.84),(.84,1.54)]:
    quad(rivet,sp(t,h),sp(t+pi/4,h),sp(t+pi/4,b),sp(t,b))
 us=np.linspace(-pi,pi,81)
 face=np.linspace(-pi/4,pi/4,21)
 # Optic slots with dark, inset lining
 surface(black,us,[-130,-65,0,55],-8)
 surface(steel,us,[-137,-120,-106])
 for uu in (us[:31],us[50:]):
  surface(steel,uu,[-106,-76,-46,-24,-9,9])
 surface(steel,us,[9]+[t[0] for t in profile if t[0]>9])
 surface(steel,face,[-106,-99])
 surface(steel,face,[-27,-17,-9])
 surface(steel,face[9:12],[-9,9])
 for x,y in ((-9,-6),(9,6)):
  for u,v in zip(face,face[1:]):
   edge(trim,[shape(u,x),shape(v,x),shape(v,y,-7),shape(u,y,-7)])
 for u in (face[0],face[-1]):
  edge(black,[shape(u,-9),shape(u,9),shape(u,9,-9),shape(u,-9,-9)])
 # Punched vents, each cut through to the lining.
 for i in range(10):
  for l in range(4):
   u,v=face[2*i],face[2*i+2]
   y,z=-99+18*l,-81+18*l
   if i in (0,4,5,9) or (not k and i in (1,8) and l==0):
    surface(steel,[u,(u+v)/2,v],[y,z]);continue
   ring=[(u,y),((u+v)/2,y),(v,y),(v,(y+z)/2),(v,z),((u+v)/2,z),(u,z),(u,(y+z)/2)]
   hole=[((u+v)*.5+.037*cos(t),(y+z)*.5+4.4*sin(t)) for t in (np.arange(8)-3)*pi/4]
   for b in range(8):
    x1,x2=hole[b-1],hole[b]
    quad(steel,panel(*ring[b-1]),panel(*ring[b]),panel(*x2),panel(*x1))
    edge(black,[shape(*x1),shape(*x2),shape(*x2,-8),shape(*x1,-8)])
 band(trim,-137,-132,1.7,us,-7)
 band(trim,11,30 if k else 24,2.6,us)
 band(trim,-19,-10,1.7,face)
 if k:band(trim,101,112,2,us)
 # Narrow nasal guard with flared ends
 ys=[-133,-121,-110,-95,-70,-50,-24,-19,-10,0,11,18,30,44,65,90,109] if k else [-124,-110,-84,-58,-24,-19,-10,0,11,20,32,48,72,90,100]
 def guard(y):
  return np.interp(y,[-133,-102,-30,-10,0,13,30,57,109],[.20,.085,.084,.095,.073,.095,.15,.08,.115]) if k else .073
 for y,z in zip(ys,ys[1:]):
  for sign in [-1,1]:
   u=guard(y)*sign; v=guard(z)*sign
   pts=[panel(0,y,7),panel(u,y,4),panel(v,z,4),panel(0,z,7)]
   quad(trim,*(pts if sign>0 else pts[::-1]))
   edge(trim,[shape(u,y,4),shape(v,z,4),shape(v,z,-1),shape(u,y,-1)])
 for u in us[:-1:4]:
  stud(u,20,4)
  if k:stud(u,106,3,3.3)
 for u in us[2::5]:stud(u,-123,1.3,3.4)
 for y in [-112,-58,20,72]:stud(0,y,7.5,4.1)
 for u in [-.85,.85]:stud(u,-14,1,5.5)
 if s:
  # Sloped kettle brim with rolled perimeter
  for u,v in zip(us,us[1:]):
   for (h,d),(h1,d1),mat in [( (7,53),(31,0),steel ),((3,54),(7,53),trim),((27,0),(3,54),steel)]:
    edge(mat,[shape(u,h,d),shape(v,h,d),shape(v,h1,d1),shape(u,h1,d1)])
 # Close the crown
 cap=profile[-1][0]
 for u,v in zip(us,us[1:]):
  ii=len(pieces[steel])
  for pos in (shape(u,cap),shape(v,cap),np.array([0,cap,0])):
   pieces[steel].append(point(pos,[0,1,0],(.5,.1)))
  faces[steel].extend([ii,ii+1,ii+2])
 for mat,verts in pieces.items():
  unique,inv=np.unique(np.array([(*p,*n,*uv) for p,n,uv in verts],np.float32),axis=0,return_inverse=True)
  xyz,norm,uv=unique[:,:3],unique[:,3:6],unique[:,6:]
  inds=inv.ravel()[faces[mat]]
  j['meshes'][0]['primitives'].append(dict(attributes=dict(POSITION=accessor(m,xyz,3),NORMAL=accessor(m,norm,3),**({"TEXCOORD_0":accessor(m,uv,2)} if mat==steel else {})),indices=accessor(m,inds,1),mode=4,material=mat))
