"""Architectural elements. Local coordinates are metres, Z up, entrance toward -Y."""
import bpy as B
from mathutils import Vector as V, Matrix
from contextlib import contextmanager
from math import sin,cos,pi,sqrt,atan2,ceil
import random
from pathlib import Path
from collections import defaultdict
from itertools import product
root=Path('Buildings').resolve()
T=Matrix.Identity(4)
tau=2*pi
spec={'GreyKeep':2.55,'IvoryAshlar':3.6,'Fieldstone':2.7,'Oak':2.15,'Boards':2.15,'Slate':3.1,'Tile':3.45,'Thatch':2.7,'Plaster':3.4,'Adobe':3.8,'Sandstone':2.4,'Copper':2.6,'Mosaic':1.8,'Canvas':1.3,'Cobbles':2.2,'Brick':2.65,'Glass':1.95,'Marble':2.7}
colors={'Red':(.47,.012,.018),'Blue':(.016,.065,.21),'Green':(.015,.186,.115),'Ochre':(.62,.237,.026),'Cream':(.89,.74,.49),'Teal':(.007,.172,.155),'Gold':(.83,.435,.07),'Iron':(.079,.07,.068),'Black':(.013,.009,.007),'Lead':(.085,.104,.124),'Dark':(.08,.036,.013),'Cord':(.36,.208,.108),'Jar':(.492,.122,.045),'Water':(.026,.263,.30),'Coal':(.88,.105,.008),'Leaves':(.117,.208,.039),'Leaf':(.216,.319,.067),'Bread':(.646,.31,.084),'Light':(.64,.344,.086)}
def material(key):
    m=B.data.materials.get('TLC | '+key)
    if m:return m
    m=B.data.materials.new('TLC | '+key);m.use_nodes=True
    tree=m.node_tree
    shader=tree.nodes.get('Principled BSDF')
    shader.inputs['Roughness'].default_value={'Gold':.29,'Iron':.46,'Lead':.49,'Copper':.55,'Water':.17,'Mosaic':.32,'Glass':.26}.get(key,.84)
    if key in ('Iron','Lead','Gold','Copper'):shader.inputs['Metallic'].default_value=.72
    if key in spec:
        tex=tree.nodes.new('ShaderNodeTexImage')
        tex.location=(-530,190)
        tex.image=B.data.images.load(str(root/'Textures'/(key+'.png')),check_existing=True)
        tree.links.new(tex.outputs[0],shader.inputs['Base Color'])
    else:shader.inputs['Base Color'].default_value=(*colors[key],1)
    if key=='Coal':
        shader.inputs['Emission Color'].default_value=(1,.087,.005,1)
        shader.inputs['Emission Strength'].default_value=2.4
    return m

def relief():
    # Shallow relief in Cycles using the same tileable scans as height inputs.
    for key in spec:
        m=B.data.materials.get('TLC | '+key)
        if not m:continue
        tree=m.node_tree
        tex=next(n for n in tree.nodes if n.type=='TEX_IMAGE')
        node=tree.nodes.new('ShaderNodeBump');node.location=(-210,-250)
        node.inputs['Strength'].default_value=.35
        node.inputs['Distance'].default_value=.104 if key in ('Fieldstone','Slate','GreyKeep','IvoryAshlar','Cobbles','Tile') else .029
        tree.links.new(tex.outputs[0],node.inputs['Height'])
        tree.links.new(node.outputs['Normal'],tree.nodes.get('Principled BSDF').inputs['Normal'])

def begin(name,east):
    global verts,faces,uv,mats,indices,T,E,W,C,R,rand
    verts=[];faces=[];uv=[];mats=[];indices=[]
    T=Matrix.Identity(4)
    E=east
    W='IvoryAshlar' if E else 'GreyKeep'
    C='Sandstone' if E else 'Marble'
    R='Green' if E else 'Red'
    rand=random.Random(name)
@contextmanager
def at(x=0,y=0,z=0,a=0):
    global T
    old=T
    T=T@Matrix.Translation((x,y,z))@Matrix.Rotation(a,4,'Z')
    try: yield
    finally:T=old

def geom(k,points,polys,uvs=None):
    if k not in mats:mats.append(k)
    idx=mats.index(k)
    s=spec.get(k,2.5)
    start=len(verts)
    pts=[V(p) for p in points]
    verts.extend(T@p for p in pts)
    for i,f in enumerate(polys):
        faces.append([start+j for j in f]);indices.append(idx)
        if uvs and uvs[i] is not None:
            uv.extend([(u/s,v/s) for u,v in uvs[i]])
        else:
            a,b,c=[pts[j] for j in f[:3]]
            n=(b-a).cross(c-a)
            dim=max(range(3),key=lambda j:abs(n[j]))
            u,v=[(1,2),(0,2),(0,1)][dim]
            uv.extend((pts[j][u]/s,pts[j][v]/s) for j in f)

def finish(name):
    mesh=B.data.meshes.new(name)
    mesh.from_pydata(verts,[],faces)
    for k in mats:mesh.materials.append(material(k))
    mesh.polygons.foreach_set('material_index',indices)
    mesh.uv_layers.new(name='UVMap').data.foreach_set('uv',[v for p in uv for v in p])
    mesh.update()
    obj=B.data.objects.new(name,mesh)
    B.context.collection.objects.link(obj)
    B.ops.object.select_all(action='DESELECT')
    B.context.view_layer.objects.active=obj;obj.select_set(True)
    # Tiny dressed edges catch the light at game camera distances.
    bevel=obj.modifiers.new('Dressed edges','BEVEL')
    bevel.width=.019;bevel.segments=1;bevel.angle_limit=.72
    bevel.harden_normals=True;bevel.use_clamp_overlap=True
    return obj

quads=[(3,2,1,0),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)]
def box(k,x,y,z,w,d,h):
    geom(k,[(x+i*w/2,y+j*d/2,Z) for Z in (z,z+h) for i,j in [(-1,-1),(1,-1),(1,1),(-1,1)]],quads)
def beam(k,a,b,w,d=None):
    a=V(a);b=V(b);delta=b-a
    if delta.length<.001:return
    u=delta.normalized()
    v=V((0,0,1)).cross(u)
    if v.length<.001:v=V((1,0,0))
    v.normalize();t=u.cross(v)
    points=[q+v*(i*w/2)+t*(j*(d or w)/2) for q in (a,b) for i,j in [(-1,-1),(1,-1),(1,1),(-1,1)]]
    coords=[None,None]+[[(0,0),(0,w),(delta.length,w),(delta.length,0)]]*4
    if k in ('Slate','Tile','Thatch'):
        h=delta.length*(1 if b.z>a.z else -1)
        coords=[None,None]+[[(0,0),(w,0),(w,h),(0,h)]]*4
    geom(k,points,quads,coords)
def lathe(k,x,y,z,levels,n=16,angle=0):
    pts=[(x+r*cos(tau*i/n+angle),y+r*sin(tau*i/n+angle),z+dz) for dz,r in levels for i in range(n)]
    m=len(pts)
    f=[tuple(reversed(range(n))),tuple(range(m-n,m))]
    tex=[None,None]
    for h,((dz,r),(dz2,r2)) in enumerate(zip(levels,levels[1:])):
        for i in range(n):
            j=(i+1)%n
            f.append([h*n+i,h*n+j,(h+1)*n+j,(h+1)*n+i])
            w=tau*max(r,r2)/n
            tex.append([(i*w,z+dz),((i+1)*w,z+dz),((i+1)*w,z+dz2),(i*w,z+dz2)])
    geom(k,pts,f,tex)
def cyl(k,x,y,z,r,h,n=16,r2=None):
    lathe(k,x,y,z,[(0,r),(h,r if r2 is None else r2)],n)
def poly(k,outline,y,d):
    p=list(outline)
    if sum(a*z-b*h for (a,h),(b,z) in zip(p,p[1:]+p[:1]))<0:p.reverse()
    n=len(p)
    geom(k,[(x,Y,z) for Y in (y-d/2,y+d/2) for x,z in p],[tuple(range(n)),tuple(reversed(range(n,n*2)))]+[(i,i+n,(i+1)%n+n,(i+1)%n) for i in range(n)])
def distributed(width,n):
    return [width*((j+.5)/n-.5) for j in range(n)]
def sides(w,d,z,fn):
    for i,(x,y,l) in enumerate([(0,-d/2,w),(w/2,0,d),(0,d/2,w),(-w/2,0,d)]):
        with at(x,y,z,i*pi/2):fn(l,i)
def platform(w,d,x=0,y=0):
    box('Fieldstone',x,y,0,w,d,.115)
    box('Cobbles',x,y,.11,w-.04,d-.04,.06)
def stairs(x,y,z,w,h,n):
    for j in range(n):box(W,x,y-.32*(n-j-.5),z,w,.332,h*(j+1)/n)
def archpoint(r,s,t,pointed):
    a=pi*t
    return r*cos(a),s+r*(sin(a)+(.45*(1-abs(cos(a))) if pointed else 0))
def arch(k,x,y,z,w,h,t=.15,pointed=None,alt=None,depth=.18):
    sharp=E if pointed is None else pointed
    r=w/2;spring=h-r*(1.45 if sharp else 1)
    p=lambda rad,u:archpoint(rad,spring,u,sharp)
    n=12 if w>1.1 else 8
    with at(x,y,z):
        if k:
            poly(k,[(-r,0),(r,0)]+[p(r,j/n) for j in range(n+1)],-.026,.055)
        if t:
            trim=C if not alt else 'Sandstone'
            for sign in [-1,1]:
                count=max(2,round(spring/.4))
                for j in range(count):
                    box(alt if alt and j%2 else trim,sign*(r+t*.5),-.065,j*spring/count,t,depth,spring/count-.006)
                box(trim,sign*(r+t*.5),-.08,spring-.086,t+.085,depth+.045,.106)
            for j in range(n):
                a=(j+.009)/n;b=(j+.991)/n
                poly(alt if alt and j%2 else trim,[p(r,a),p(r+t,a),p(r+t,b),p(r,b)],-.07,depth)
def door(x,y,z,w=1.56,h=2.55,fancy=False,gate=False):
    with at(x,y-.122,z):
        r=w/2
        spring=h-r*(1.45 if E else 1)
        poly('Dark',[(-r,0),(r,0)]+[archpoint(r,spring,j/12,E) for j in range(13)],.066,.154)
        for s in [-1,1]:box('Sandstone',s*(r+.089),.06,0,.171,.164,spring)
        arch('Black' if gate else 'Boards',0,0,0,w,h,.25 if fancy else .17,alt='GreyKeep' if E and fancy else None,depth=.265)
        if gate:
            for a in distributed(w,int(w/.19)):
                ht=h-w*.72+sqrt(max(0,(w/2)**2-a*a))
                box('Iron',a,-.11,0,.074,.081,ht)
            for j in range(1,int(h/.4)):box('Iron',0,-.117,j*.34,w*(.85 if j*.34>h-w*.58 else 1),.068,.065)
        else:
            box('Dark',0,-.068,.003,.032,.043,h-.014)
            for a in [-1,1]:
                for H in (.31,h*.57):
                    box('Iron',a*w*.274,-.083,H,w*.444,.057,.104)
                    for t in [.14,.35,.44]:box('Gold',a*w*t,-.123,H+.028,.045,.032,.045)
                box('Iron',a*.126,-.092,.92,.13,.077,.224)
                box('Gold',a*.126,-.143,.984,.077,.081,.083)
        box(C,0,-.14,0,w+.52,.47,.095)
        if fancy:
            for sign in [-1,1]:
                x0=(w/2+.49)*sign
                column(x0,-.18,0,h+.34,.135)
            for j in range(3):box(C if j!=1 else ('Mosaic' if E else W),0,-.12,h+.287+j*.138,w+1.54+j*.116,.49+j*.074,.142)
def column(x,y,z,h,r=.17):
    lathe(C,x,y,z,[(0,1.54*r),(.15,1.54*r),(.21,1.2*r),(.31,r),(h-.34,.86*r),(h-.29,1.24*r),(h-.221,1.21*r),(h-.105,1.59*r)],12)
    box(C,x,y,z+h-.105,3.28*r,3.28*r,.113)
def window(x,y,z,w=.66,h=1.36,kind='arch'):
    with at(x,y,z):
        if kind=='slit':
            box('Black',0,-.016,0,.152,.051,h)
            if not E:box('Black',0,-.017,h*.64,.435,.05,.105)
            for s in (0,h):box(C,0,-.053,s,.39,.143,.103)
            return
        if kind=='shutter':
            box('Black',0,-.047,0,w,.12,h)
            for a in [-1,1]:
                box('Boards',a*w*.754,-.054,0,w*.455,.127,h)
                for t in [.12,h-.2]:box('Oak',a*w*.754,-.128,t,w*.463,.078,.09)
            for t in [-.05,h]:box('Oak',0,-.081,t,w*1.13,.22,.134)
        else:
            arch('Glass' if kind=='glass' else 'Black',0,0,0,w,h,.117,kind=='glass' or E,alt='GreyKeep' if E and kind=='grand' else None)
            if E and kind!='glass':
                for a in distributed(w,max(3,int(w/.13))):box('Oak',a,-.08,.04,.039,.04,h-w*.65)
                for f in [.25,.5,.72]:box('Oak',0,-.09,(h-w*.65)*f,w,.044,.042)
        if not E or kind=='shutter':
            box('Lead' if kind=='glass' else 'Oak',0,-.086,0,.058,.081,h-.017)
            box('Lead' if kind=='glass' else 'Oak',0,-.078,h*.56,w,.074,.071)
        box(C,0,-.09,-.105,w+.406,.335,.14)
def windows(w,d,z,n,m,kind='arch',front=True,height=1.26,ww=.65):
    def row(l,i):
        if i==0 and not front:return
        for a in distributed(l*.91,n if i%2==0 else m):window(a,0,0,ww,height,kind)
    sides(w,d,z,row)
def block(w,d,h,k=None,quoins=True):
    box(k or W,0,0,0,w,d,h)
    box('Fieldstone',0,0,0,w+.18,d+.18,.48)
    box('Sandstone',0,0,.46,w+.25,d+.25,.16)
    if quoins:
        n=max(3,round((h-.6)/.39))
        for x,y in product([-1,1],repeat=2):
            for j in range(n):
                a,b=(.48,.285) if j%2 else (.292,.48)
                box(C if not E else 'Sandstone',x*(w/2-a/2+.047),y*(d/2-b/2+.048),.61+j*(h-.61)/n,a,b,(h-.61)/n-.012)
def band(w,d,z,k=None):
    for i,(over,hh) in enumerate([(.17,.1),(.32,.175),(.425,.08)]):
        box(k or C,0,0,z,w+over,d+over,hh);z+=hh
def parapet(w,d,z,crenels=True):
    band(w,d,z-.29)
    def line(l,i):
        box(W,0,0,0,l+.32,.39,.55)
        box(C,0,0,.522,l+.36,.421,.088)
        if not crenels:return
        n=max(2,round(l/1.27))
        for a in range(n):
            x=l*(a/n-.5)
            box(W,x,0,.60,.68,.39,.623)
            box(C,x,0,1.21,.758,.438,.107)
            if E:box(W,x,0,1.31,.424,.377,.149)
    sides(w,d,z,line)


def roof(w,d,z,h,k='Slate',gable=None):
    # Double pitch with the long ridge parallel to the local X axis.
    with at(0,0,z):
        for j in [-1,1]:
            with at(a=0 if j==1 else pi):
                beam(k,(-.001,-d/2-.33,-.24),(-.001,0,h),w+.684,.21 if k!='Thatch' else .37)
                beam('Oak',(-w/2-.34,-d/2-.32,-.29),(w/2+.34,-d/2-.32,-.29),.161,.207)
                for a1 in distributed(w,round(w/.64)):
                    beam('Oak',(a1,-d/2+.14,-.29),(a1,-d/2-.43,-.411),.12,.119)
                for a1 in [-w/2-.35,w/2+.35]:
                    beam('Oak',(a1,-d/2-.38,-.27),(a1,0,h+.022),.145,.235)
            with at(j*(w/2-.045),0,0,j*pi/2):
                poly(gable or W,[(-d/2,0),(d/2,0),(0,h)],0,.1)
                box('Oak',0,-.053,-.047,d,.162,.146)
                box('Oak',0,-.061,0,.16,.139,h)
                if gable=='Plaster':
                    for s in (-1,1):
                        beam('Oak',(s*d*.43,-.06,0),(0,-.06,h*.785),.111)
        beam('Tile' if k=='Tile' else 'Lead' if k=='Slate' else 'Oak',(-w/2-.415,0,h+.056),(w/2+.415,0,h+.056),.254,.218)
def chimney(x,y,z,h):
    with at(x,y,z):
        box('Brick',0,0,0,.818,.814,h)
        for j in [h-.4,h-.167]:box('GreyKeep',0,0,j,.982,.98,.136)
        box('Black',0,0,h,.64,.64,.016)
def timber(w,d,z,h):
    def frame(l,i):
        for t in (0,h-.23):box('Oak',0,-.028,t,l+.155,.181,.237)
        n=round(l/2)
        for j in range(n+1):box('Oak',l*(j/n-.5),-.044,0,.17,.181,h)
        for j in range(n):
            for s in [-1,1]:
                q=l*(j/n-.5)+(l/n if s<0 else 0)
                beam('Oak',(q,-.048,h*.61),(q+s*.59,-.048,h-.226),.119,.144)
    sides(w,d,z,frame)
def cross(x,y,z,h):
    box('Gold',x,y,z,.125*h,.117*h,h)
    box('Gold',x,y,z+.62*h,.693*h,.12*h,.118*h)
def star(x,y,z,r):
    for j in range(8):
        t=j*pi/4
        def v(k,a):return (x+r*k*sin(a),z+r*k*cos(a))
        poly('Gold',[v(1,t),v(.485,t+.393),(x,z),v(.485,t-.393)],y,.026)
def banner(x,y,z,w=1,h=2,color=None):
    with at(x,y,z):
        beam('Gold',(-w*.681,0,h),(w*.681,0,h),.075)
        k=color or R
        tip=.19*h
        poly(k,[(-w/2,h),(w/2,h),(w/2,tip),(0,0),(-w/2,tip)],0,.067)
        for s in [-1,1]:box('Gold',s*(w/2-.042),-.039,tip,.041,.017,h-tip)
        if E:star(0,-.052,h*.62,w*.39)
        else:
            box('Cream',0,-.05,h*.274,.166*w,.041,h*.581)
            box('Cream',0,-.052,h*.631,.703*w,.043,.169*w)
def flag(x,y,z,s=1):
    cyl('Oak',x,y,z,.054*s,3.38*s,10)
    cyl('Gold',x,y,z+3.33*s,.112*s,.345*s,10,.016)
    with at(x,y,z+2*s,.165):
        for i in range(12):
            def p(j,t):
                return (s*j*.177,s*(sin(j*.71)*.154+.035*t),s*(t*(1-j*.047)+.021*j+.051*cos(j*.68)))
            geom(R,[p(i,0),p(i+1,0),p(i+1,1),p(i,1)],[(0,1,2,3),(3,2,1,0)])
def dome(x,y,z,r,k='Copper',h=None):
    h=h or r*.92
    with at(x,y,z):
        cyl(W,0,0,0,r,.335,32)
        cyl('Mosaic',0,0,.21,r+.046,.31,32)
        cyl(C,0,0,.515,r+.115,.123,32)
        lathe(k,0,0,.609,[(h*sin(i*pi/24),r*cos(i*pi/24)) for i in range(12)]+[(h,.06)],32)
        for j in range(12):
            t=j*tau/12
            def p(i):
                a=i*pi/16
                return (r*cos(a)*cos(t),r*cos(a)*sin(t),.626+h*sin(a))
            for i in range(8):beam('Gold' if k=='Copper' else 'Sandstone',p(i),p(i+1),.041)
        lathe('Gold',0,0,h+.59,[(0,.138),(.21,.167),(.36,.059),(.46,.113),(.58,.063),(.96,.013)],12)
def drum(x,y,z,r,h,cap='crenels',n=20):
    with at(x,y,z):
        cyl(W,0,0,0,r,h,n)
        cyl('Fieldstone',0,0,0,r+.217,min(1.12,h*.26),n,r+.062)
        for H in [1.1,h-.66,h-.243]:
            if H<h:cyl(C,0,0,H,r+.123,.148,n)
        for a in range(n):
            with at(a=(a+.5)*tau/n):
                if a%2==0:
                    box(C,0,-r,h-.69,.274,.41,.522)
                if a%3==0 and h>3.9:
                    window(0,-r*cos(pi/n),h-2.41,.22,1.1,'slit')
                    if h>7.6:window(0,-r*cos(pi/n),h-5.83,.22,1,'slit')
        cyl(W,0,0,h-.176,r+.244,.451,n)
        cyl(C,0,0,h+.237,r+.29,.127,n)
        if cap=='crenels':
            for a in range(n//2):
                with at(a=a*2*tau/n):
                    box(W,0,-r,h+.36,r*.305,.423,.695)
                    box(C,0,-r,h+1.039,r*.305+.09,.50,.116)
        elif cap=='dome':dome(0,0,h+.35,r)
        else:
            cyl(cap,0,0,h+.34,r+.41,r*1.92,n,.105)
            cyl('Gold',0,0,h+.326+r*1.92,.109,.62,8,.009)
def arcade(x,y,z,l,n,h=3.1):
    w=l/n
    with at(x,y,z):
        for i in range(n+1):
            spring=h-w*.49*(1.45 if E else 1)
            column(-l/2+w*i,0,0,spring,.15)
            box(W,-l/2+w*i,0,spring-.008,.237,.349,h-spring+.259)
        for a in distributed(l,n):
            r=w*.5-.113
            spring=h-w*.49*(1.45 if E else 1)
            def P(j):return archpoint(r,spring,j/12,E)
            for j in range(12):
                p,q=P(j),P(j+1)
                poly(W,[(a+p[0],p[1]),(a+q[0],q[1]),(a+q[0],h+.25),(a+p[0],h+.25)],0,.351)
            arch(None,a,-.16,spring-.02,r*2,r*(1.45 if E else 1)+.02,.126,E,'GreyKeep' if E else None)
        box(C,0,0,h+.227,l+.465,.513,.178)
def shade(x,y,z,w,d,k='Red'):
    with at(x,y,z):
        n=max(5,round(w/.43)|1)
        for i,u in enumerate(distributed(w,n)):
            col=k if i%2==0 else 'Canvas'
            p=[(0,0),(-d*.47,-.4),(-d,-.57)]
            for a,b in zip(p,p[1:]):beam(col,(u,*a),(u,*b),w/n+.006,.046)
            poly(col,[(u-w/n/2,-.56),(u+w/n/2,-.56),(u+w/n/2,-.8),(u,-.91),(u-w/n/2,-.8)],-d,.035)
        beam('Oak',(-w/2-.155,-d,-.619),(w/2+.155,-d,-.619),.093)
        for s in [-1,1]:
            a=s*(w/2-.087)
            cyl('Oak',a,-d,-z,.075,z-.386,10)
            beam('Oak',(a,-d,-.65),(a,0,-.142),.087)
def lean(x,y,z,w,d,k='Tile'):
    with at(x,y,z):
        beam(k,(0,.1,0),(0,-d-.228,-.846),w+.48,.156)
        beam('Oak',(-w*.5-.24,-d,-.9),(w*.5+.24,-d,-.9),.175)
        for i in range(round(w/3)+1):
            a=w*(i/round(w/3)-.5)
            box('Oak',a,-d,-z,.175,.175,z-.857)
            box('Fieldstone',a,-d,-z,.334,.335,.371)
            for s in [-1,1]:
                if abs(a+s*.6)<w*.6:beam('Oak',(a,-d,-1.54),(a+s*.6,-d,-.916),.097)
        for a in distributed(w,round(w/.68)):beam('Oak',(a,.06,-.14),(a,-d-.228,-.97),.116)


def barrel(x,y,z=0,s=1):
    lathe('Boards',x,y,z,[(0,.327*s),(.184*s,.36*s),(.52*s,.386*s),(.843*s,.363*s),(.98*s,.327*s)],12)
    for a,r in [(.068,.356),(.27,.38),(.708,.388),(.90,.357)]:cyl('Iron',x,y,z+a*s,r*s,.044*s,12)
def jar(x,y,z=0,s=1,k='Jar'):
    lathe(k,x,y,z,[(dz*s,r*s) for dz,r in [(0,.20),(.14,.308),(.42,.37),(.635,.264),(.737,.14),(.797,.14),(.828,.18),(.87,.18)]],16)
    cyl('Black',x,y,z+.872*s,.135*s,.012)
def stock(x,y,grain=False):
    with at(x,y):
        if grain:
            for i,(a,b,c) in enumerate([(-.48,0,0),(.52,0,0),(0,0,.62)]):
                box('Thatch',a,b,c,.973,.801,.615)
                for dx in [-.275,.275]:box('Cord',a+dx,b,c-.003 if c else 0,.038,.827,.628)
        else:
            barrel(-.44,0);barrel(.37,.19,0,1.12);barrel(.06,-.61,0,.75)
def trough(x,y,w):
    box('Fieldstone',x,y,0,w,.886,.472)
    box('Water',x,y,.473,w-.138,.758,.044)
    for s in [-1,1]:
        box(C,x,y+s*.404,.475,w+.08,.122,.149)
        box(C,x+s*(w/2-.046),y,.475,.156,.75,.149)
def rack(x,y,axes=False):
    with at(x,y):
        for a in [-1.19,1.19]:
            box('Oak',a,0,0,.148,.194,1.46)
            box('Oak',a,0,0,.215,.849,.128)
        for h in [.19,1.135]:box('Oak',0,0,h,2.52,.159,.158)
        for a in distributed(2.316,5 if axes else 8):
            h=1.717 if axes else rand.uniform(2.323,2.654)
            beam('Oak',(a,-.348,0),(a,-.033,h),.064)
            if axes:
                poly('Lead',[(a-.204,h+.145),(a,h+.06),(a+.204,h+.145),(a+.204,h-.159),(a,h-.075),(a-.204,h-.159)],-.035,.082)
            else:
                cyl('Iron',a,-.034,h-.014,.088,.295,6,.005)
            cyl('Gold',a,-.056,h-.099,.055,.089,8)
def target(x,y,a=0):
    with at(x,y,0,a):
        for s in [-1,1]:beam('Oak',(s*.59,0,0),(s*.21,.09,1.38),.11)
        beam('Oak',(0,.76,0),(0,.15,1.26),.101)
        for i,(r,k) in enumerate([(.719,'Thatch'),(.566,'Canvas'),(.428,'Red'),(.284,'Canvas'),(.151,'Red')]):
            poly(k,[(r*cos(tau*j/24),1.25+r*sin(tau*j/24)) for j in range(24)],-.023-i*.041,.246 if i==0 else .036)
        for a1,z1 in [(-.215,1.189),(.098,1.283),(.289,1.465)]:
            beam('Oak',(a1,-.22,z1),(a1+.059,-.711,z1+.103),.022)
            beam('Cream',(a1+.046,-.611,z1+.08),(a1+.061,-.718,z1+.104),.056)
def well(x,y,r=.98):
    cyl('Fieldstone',x,y,0,r,.766,16)
    cyl(C,x,y,.74,r+.071,.138,16)
    cyl('Water',x,y,.88,r-.128,.006,24)
    for j in range(16):
        with at(x,y,0,j*tau/16):box(C,0,r-.061,.882,r*.37,.207,.159)
    if E:
        lathe('Marble',x,y,.875,[(0,.21),(.175,.132),(.588,.074),(.75,.495),(.808,.51),(.837,.084),(1.23,.041)],16)
    else:
        for i in [-1,1]:box('Oak',x+i*r*.892,y,.851,.136,.19,1.815)
        beam('Oak',(x-1.12,y,2.459),(x+1.12,y,2.459),.184)
        cyl('Cord',x,y,.98,.018,1.46,6)
        barrel(x+.1,y,.906,.455)
        with at(x,y,2.531):roof(2*r,.94,0,.522,'Tile','Plaster')
def squareTower(x,y,w,d,h,top='battlement'):
    with at(x,y):
        block(w,d,h)
        for z in [h-2.57,h-5.763,h-8.91]:
            if z>1:windows(w,d,z,2,2,'slit',False,height=1.14)
        if top=='battlement':parapet(w,d,h)
        else:
            band(w,d,h-.178)
            spire(0,0,h+.135,w+.53,w*.956,top)
def spire(x,y,z,w,h,k='Slate'):
    lathe(k,x,y,z,[(0,w*.721),(.216,w*.713),(h,.101)],4,pi/4)
    cyl('Gold',x,y,z+h,.094,.504,8,.009)
def screen(x,y,z,w,h):
    box('Black',x,y,z,w,.192,h)
    for j in range(5):
        box('Oak',x-w/2+j*w/4,y-.109,z,.091,.132,h)
    for i in range(8):box('Boards',x,y-.116,z+i*h/8,w,.087,.062)
    for j in range(round(w/.133)+1):box('Boards',x-w*.5+j*w/round(w/.133),y-.12,z,.035,.102,h)
    for t in [-.138,h]:box('Oak',x,y-.048,z+t,w+.315,.51,.152)
def forge(x,y,z=0):
    with at(x,y,z):
        box('Brick',0,0,0,2.041,1.068,2.8)
        arch('Black',0,-.54,.523,1.305,1.667,.2)
        box('GreyKeep',0,-.68,0,2.041,.942,.579)
        box('Black',0,-.778,.587,1.325,.6,.044)
        for i in range(25):
            a=rand.uniform(-.572,.572);b=rand.uniform(-1.062,-.591)
            cyl('Coal' if i%3 else 'Black',a,b,.623,rand.uniform(.065,.155),rand.uniform(.043,.142),6,.044)
        cyl('Oak',-1.775,-1.21,0,.326,.546,10)
        poly('Lead',[(-2.25,.546),(-1.39,.546),(-1.539,.754),(-1.079,.917),(-1.041,1.01),(-2.227,1.01),(-2.19,.838),(-2.024,.755)],-1.21,.356)
def fence(x,y,l,a=0):
    with at(x,y,0,a):
        for j in range(round(l/1.6)+1):
            box('Oak',l*(j/round(l/1.6)-.5),0,0,.144,.144,1.114)
        for z in [.297,.784]:box('Boards',0,0,z,l+.103,.108,.135)
def awning_stall(x,y,z,k='Red',books=False):
    with at(x,y,z):
        shade(0,0,3.124,3.814,1.909,k)
        box('Boards',0,-1.25,0,3.164,.843,.891)
        box('Oak',0,-1.25,.87,3.362,.925,.121)
        for j in range(3):
            if books:
                for i in range(4):
                    box(['Blue','Red','Green','Dark'][i],j-1+.037*i,-1.24,.989+i*.147,.594,.475,.145)
                    box('Canvas',j-1+.037*i,-1.482,1.019+i*.147,.54,.024,.085)
            else:
                for u in [.03,.305]:
                    for i in range(3):
                        lathe('Bread',j-1+(i-1)*.29,-1.43+u,.989,[(0,.138),(.064,.152),(.13,.096),(.159,.026)],10)

