"""Create modular stonework, field gear and working pivot assemblies in Blender."""
import sys,math,random,json
from pathlib import Path
sys.path.insert(0,str(Path('Buildings/Workflows').resolve()))
import stonework as st
from stonework import *
kit=Path('Frontier/Kit').resolve()
B.ops.wm.read_factory_settings(use_empty=True)
ctx=B.context
scene=ctx.scene
objects={}
parts=[]
def part(label,p=(0,0,0)):
    ob=finish(label)
    ob.name=label
    for v in ob.data.vertices:v.co-=V(p)
    ob.location=V(p)
    parts.append(ob)
    begin(label,east)
def wheel(x,y,r):
    with at(x,y,r,pi/2):
        for j in range(16):
            def pos(q,s):return (s*r*cos(tau*q/16),0,s*r*sin(tau*q/16))
            beam('Oak',pos(j,.87),pos(j+1,.87),.237*r,.26*r)
            beam('Iron',pos(j,.978),pos(j+1,.978),.254*r,.056*r)
            if j%2==0:beam('Boards',pos(j,0),pos(j,.86),.138*r)
        for k,s,l in [('Oak',.291,.51),('Iron',.193,.61),('Gold',.093,.659)]:
            poly(k,[(s*r*cos(tau*j/12),s*r*sin(tau*j/12)) for j in range(12)],0,l*r)
def carriage(w,d,r=.52):
    for sign in (-1,1):
        yy=sign*d*.354
        box('Oak',0,yy,r-.081,w+.622,.212,.184)
        for s in (-1,1):
            x=s*(w*.5+.125)
            wheel(x,yy,r)
            part('Wheel_'+('L' if s>0 else 'R')+('F' if sign<0 else 'B'),(x,yy,r))
    for sign in (-1,1):
        box('Oak',sign*(w*.5-.131),0,r+.074,.235,d,.249)
        for y in [-.386*d,.386*d]:
            box('Iron',sign*(w*.5-.131),y,r+.066,.261,.227,.285)
    for y in distributed(d-.124,round(d/.236)):
        box('Boards',0,y,r+.314,w-.145,.21,.092)
def ballista():
    carriage(1.98,2.316,.418)
    cyl('Iron',0,0,.819,.541,.168)
    cyl('Boards',0,0,.949,.364,.542,12,.296)
    cyl('Gold',0,0,1.436,.347,.071)
    part('Carriage')
    for s in [-1,1]:
        box('Oak',s*.243,0,1.48,.182,.743,.526)
        box('Iron',s*.243,0,1.919,.21,.762,.083)
    part('Yaw',(0,0,1.48))
    box('Boards',0,.148,1.76,.315,3.546,.26)
    for z in [1.435,2.293]:
        box('Oak',0,-.885,z,1.957,.416,.16)
        for s in [-1,1]:
            box('Iron',s*.676,-.885,z-.022,.339,.447,.206)
            cyl('Gold',s*.676,-.885,z+.167,.104,.087)
    for s in [-1,1]:
        x=s*.676
        cyl('Cord',x,-.885,1.603,.162,.698,12)
        for j in range(6):cyl('Dark',x,-.885,1.627+j*.119,.166,.031)
        beam('Oak',(x,-.885,1.908),(s*1.97,-.459,1.955),.181)
        beam('Iron',(s*1.97,-.459,1.955),(s*2.21,-.184,1.956),.121)
        beam('Cord',(s*2.21,-.184,1.956),(0,1.46,2.033),.042)
        beam('Iron',(s*.837,-.846,1.563),(s*.131,.331,1.866),.075)
        box('Iron',s*.155,.113,2.026,.041,3.152,.054)
    beam('Oak',(-.576,1.597,1.884),(.576,1.597,1.884),.117)
    box('Iron',0,1.663,1.698,.384,.38,.367)
    part('Prod',(0,0,1.883))
    beam('Oak',(0,1.485,2.093),(0,-1.864,2.093),.091)
    beam('Lead',(0,-1.812,2.093),(0,-2.184,2.093),.169)
    for s in [-1,1]:beam('Cream',(s*.085,1.139,2.118),(s*.103,1.478,2.186),.049,.153)
    part('Bolt',(0,0,2.093))
def thrower(large):
    w,d,r=(3.817,6.426,.728) if large else (2.443,3.763,.535)
    carriage(w,d,r)
    h=5.292 if large else 1.612
    for s in [-1,1]:
        x=s*(w/2-.189)
        if large:
            for a in [-1,1]:
                beam('Oak',(x,a*d*.41,r+.425),(x,0,h),.312)
                beam('Boards',(x,a*d*.263,r+.382),(x,0,h*.706),.164)
            box('Oak',x,0,r+.336,.272,.279,h-r-.179)
            box('Iron',x,0,h-.319,.361,.548,.548)
            box('Oak',x,0,2.741,.251,3.477,.21)
        else:
            box('Oak',x,-.989,.894,.186,.313,1.523)
            beam('Boards',(x,-1.025,2.143),(x,.332,.868),.127)
            box('Iron',x,-.989,2.134,.226,.348,.229)
            box('Oak',x,0,.935,.344,.595,.952)
    if not large:box('Oak',0,-.988,2.231,w-.25,.316,.149)
    for a in [-.26,.26]:
        box('Iron',a,0,r+.413,.065,d*.88,.07)
    part('Engine')
    beam('Oak',(-w*.57,0,h),(w*.57,0,h),.258)
    for s in [-1,1]:box('Iron',s*w*.512,0,h-.163,.182,.329,.324)
    if large:
        beam('Boards',(0,-1.12,h-1.031),(0,3.376,h+3.103),.35)
        for i in range(4):beam('Iron',(0,.39+i*.126,h+.347+i*.117),(0,.451+i*.126,h+.405+i*.117),.383)
        for s in [-1,1]:beam('Iron',(0,-1.093,h-.946),(s*.662,-1.093,h-2.082),.109)
        box('Boards',0,-1.093,h-2.818,1.813,1.346,1.092)
        for x in [-.743,-.353,.353,.743]:box('Iron',x,-1.093,h-2.833,.084,1.392,1.135)
        for s in [-1,1]:beam('Cord',(0,3.39,h+3.164),(s*.281,3.676,h+.417),.056)
        box('Dark',0,3.671,h+.32,.611,.592,.161)
        cyl('GreyKeep',0,3.671,h+.439,.281,.356,9,.153)
    else:
        beam('Boards',(0,-.37,h-.357),(0,1.68,h+1.714),.24)
        lathe('Iron',0,1.647,h+1.562,[(0,.141),(.246,.487),(.365,.51)])
        cyl('Fieldstone',0,1.65,h+1.89,.308,.323,9,.204)
        for i in [-1,1]:beam('Cord',(i*.87,1.57,.983),(0,1.607,h+1.64),.037)
    part('Arm',(0,0,h))
def ram():
    carriage(2.348,4.871,.493)
    for sign in [-1,1]:
        x=sign*.963
        for y in [-1.943,0,1.934]:box('Oak',x,y,.867,.194,.214,1.758)
        beam('Oak',(x,-2.221,2.45),(x,2.221,2.45),.198)
        for j in range(2):beam('Boards',(x,-1.94+j*1.94,.877),(x,j*1.94,2.371),.142)
        for y in [-1.55,1.55]:beam('Iron',(x,y,2.424),(0,y,1.612),.049)
    with at(a=pi/2):roof(4.084,2.36,2.659,.744,'Boards','Boards')
    part('Shelter')
    beam('Oak',(0,-3.226,1.569),(0,2.545,1.569),.49)
    for y in [-2.917,-2.047,-1.391,.95,1.575,2.34]:box('Iron',0,y,1.296,.548,.11,.549)
    box('Iron',0,-3.357,1.205,.698,.682,.719)
    box('Lead',0,-3.745,1.258,.565,.185,.61)
    part('Log',(0,0,1.578))
def assault():
    carriage(3.981,4.489,.625)
    for i in range(3):
        z=1.033+i*2.248
        box('Boards',0,0,z,3.879,4.261,.156)
        for s in [-1,1]:
            for j in [-1,1]:
                box('Oak',s*1.816,j*1.961,z,.225,.254,2.287)
                beam('Oak',(s*1.827,j*1.925,z+.1),(s*1.827,-j*1.925,z+2.161),.19)
            for q in range(5):box('Boards',1.982*s,0,z+.184+q*.279,.118,4.124,.26)
            box('Iron',1.987*s,0,z+1.575,.174,4.292,.13)
        if i<2:box('Boards',0,-2.153,z,4.01,.195,2.277)
    for s in [-1,1]:banner(s*1.243,-2.315,2.042,1.136,3.221,'Green')
    box('Boards',0,0,7.724,4.08,4.279,.166)
    flag(0,0,7.885,.85)
    part('Tower')
    box('Boards',0,-2.165,5.53,3.274,.187,2.317)
    for s in [-1,1]:box('Iron',s*1.291,-2.277,5.53,.17,.098,2.317)
    part('Bridge',(0,-2.165,5.53))
def wall():
    block(6,2.345,4.51,quoins=False)
    box(st.C,0,0,4.401,6,2.616,.254)
    box(st.W,0,-1.118,4.607,6,.441,.576)
    for u in distributed(6,5):
        box(st.W,u,-1.121,5.159,.712,.435,.715)
        box(st.C,u,-1.121,5.865,.787,.495,.096)
        if east:box(st.W,u,-1.12,5.947,.401,.421,.167)
        box(st.C,u,-1.242,4.066,.241,.393,.379)
    for u in [-2.06,2.06]:window(u,-1.18,2.526,.21,1.16,'slit')
def gate():
    for s in [-1,1]:
        with at(s*2.389,0):
            box(st.W,0,0,0,1.222,3.024,6.789)
            box('Fieldstone',0,0,0,1.396,3.169,.679)
            banner(0,-1.615,3.53,.871,2.97)
    for j in range(16):
        def pt(t):return archpoint(1.78,2.591,t/16,east)
        a,b=pt(j),pt(j+1)
        poly(st.W,[a,b,(b[0],6.769),(a[0],6.769)],0,3.006)
    arch(None,0,-1.511,2.585,3.56,1.78*(1.45 if east else 1)+.006,.225,alt='GreyKeep' if east else None)
    box(st.C,0,0,6.711,6.1,3.105,.224)
    parapet(5.629,2.818,6.957)
    part('Gatehouse')
    for s in [-1,1]:
        x=.891*s
        box('Boards',x,-.264,0,1.774,.236,4.378 if not east else 5.215)
        for h in [.371,1.491,2.513,3.612]:box('Iron',x,-.406,h,1.776,.091,.139)
        box('Gold',s*.24,-.491,1.508,.192,.123,.251)
        part('LeftDoor' if s==1 else 'RightDoor',(s*1.78,-.278,0))
def tower():
    if east:squareTower(0,0,5.25,5.24,7.017)
    else:drum(0,0,0,2.764,7.023)
    banner(0,-2.823,3.094,1.44,3.085)
    flag(0,0,7.446,.965)
def wallstairs():
    stairs(0,2.878,0,2.092,4.655,18)
    for s in [-1,1]:beam(st.C,(s*1.107,-2.892,.227),(s*1.107,2.845,4.927),.301)
def palisade():
    for a in distributed(6,20):
        h=st.rand.uniform(2.523,2.75)
        cyl('Boards',a,0,0,.162,h,8);cyl('Oak',a,0,h,.163,.39,8,.008)
    for z in [.655,1.986]:box('Oak',0,.138,z,6,.162,.123)
def stakes():
    for a in distributed(4,8):
        beam('Oak',(a,.56,0),(a,-.711,1.479),.143)
        beam('Boards',(a,-.545,0),(a,.488,1.153),.111)
    box('Oak',0,0,.606,4.07,.14,.144)


def wagon():
    carriage(1.837,2.925,.436)
    for s in [-1,1]:
        for z in [.866,1.143,1.427]:box('Boards',.868*s,0,z,.107,2.951,.221)
        for y in [-1.29,0,1.29]:box('Oak',s*.973,y,.814,.102,.126,.977)
        beam('Oak',(.54*s,-1.394,.793),(.584*s,-3.974,.669),.123)
    box('Oak',0,1.383,.825,1.643,.098,.694)
    for i in range(3):barrel(.11,-.865+i*.81,.841,.913)
def stack(ore=False):
    if ore:
        for j in range(18):
            x,y=st.rand.uniform(-1.1,1.1),st.rand.uniform(-.73,.73)
            lathe('GreyKeep' if j%3 else 'Iron',x,y,0,[(0,.43),(.296,.505),(st.rand.uniform(.456,1.203),.184)],7)
    else:
        for j in range(3):
            for i in range(4-j):
                x=(i-(3-j)*.5)*.427
                with at(x,0,.21+j*.368):
                    poly('Oak',[(.222*cos(q*tau/10),.222*sin(q*tau/10)) for q in range(10)],0,3.14)
                    for s in [-1,1]:poly('Boards',[(.179*cos(q*tau/10),.179*sin(q*tau/10)) for q in range(10)],1.581*s,.034)
def tent():
    for a in [-1,1]:
        beam('Canvas',(a*2.275,0,.091),(0,0,3.23),5.225,.084)
        for j in [-1,1]:
            beam('Cord',(a*2.081,j*2.462,.418),(a*2.954,j*2.976,.021),.037)
            cyl('Oak',a*2.944,j*2.957,0,.055,.277,6)
        poly('Canvas',[(a*2.253,.057),(0,3.203),(a*.739,.064)],-2.551,.065)
    poly('Canvas',[(-2.253,0),(2.253,0),(0,3.195)],2.562,.077)
    for y in [-2.554,2.552]:cyl('Oak',0,y,0,.07,3.533)
    flag(0,0,3.132,.539)
    barrel(1.909,-3)
def bridge():
    for z in distributed(10,28):box('Boards',0,z,.19,4.035,.331,.165)
    for s in [-1,1]:
        box('Oak',s*1.681,0,0,.28,10.12,.255)
        for y in [-4.838,-2.42,0,2.42,4.838]:box('Oak',s*1.874,y,0,.16,.188,1.354)
        for z in [.74,1.161]:box('Oak',s*1.888,0,z,.147,10.131,.148)
def palm():
    for j in range(20):cyl('Oak',.24*sin(j*.174),0,j*.272,.25-j*.004,.313,10,.214-j*.004)
    for i in range(21):
        with at(0,0,5.39,i*2.39996):
            t=i/21
            def tip(a):return V((a*(3.1-1.28*t),0,2.441*a+1.576*t*a-3.843*a*a*(1-t)))
            for j in range(10):
                p=tip(j*.1);q=tip((j+1)*.1)
                beam('Cord',p,q,.044)
                for s in [-1,1]:
                    off=V((.388,s*.496,-.21))*sin(pi*(j+.66)/11)
                    k=st.rand.choice(['Leaf','Leaves','Forest'])
                    geom(k,[p,q,q+off*.95,p+off],[(0,1,2,3),(3,2,1,0)])
def cypress():
    cyl('Oak',0,0,0,.257,4.498,9,.105)
    for i in range(27):
        t=i/27
        q=.48*(1-t)**.34
        lathe(st.rand.choice(['Forest','Leaves','Shade']),q*cos(2.4*i),q*sin(2.4*i),.654+t*6.593,[(0,.158),(.52,q+.211),(1.206,q*.94),(2.226,.015)],7)
def boulder():
    for j in range(6):
        a,b=st.rand.uniform(-1.378,1.378),st.rand.uniform(-.91,.919)
        lathe('Fieldstone',a,b,0,[(0,1.125),(.545,.988),(st.rand.uniform(.8,2.19),.691)],6,j)
def ladder():
    for x in [-.482,.482]:box('Oak',x,0,0,.106,.131,6.869)
    for j in range(19):box('Boards',0,-.095,.226+j*.346,1.131,.116,.081)
def crate():
    for x,y,z in [(-.511,0,0),(.512,0,0),(0,0,.965)]:
        box('Boards',x,y,z,.93,.93,.921)
        for s in [-1,1]:
            for h in [0,.838]:box('Oak',x,y+s*.505,z+h,.984,.082,.086)
            beam('Oak',(x-.406,y+s*.506,z+.018),(x+.406,y+s*.506,z+.894),.084)
def ammo():
    for i in range(3):
        for j in range(3-i):
            for k in range(3-i):
                lathe('GreyKeep',.539*(j-1+i*.5),.539*(k-1+i*.5),i*.406,[(.267-.266*cos(t*pi/8),max(.02,.272*sin(t*pi/8))) for t in range(9)],12)
def rubble():
    for i in range(40):
        with at(st.rand.uniform(-2.574,2.574),st.rand.uniform(-1.247,1.247),0,st.rand.uniform(-1.3,1.3)):
            box(st.W,0,0,0,.77,.57,st.rand.uniform(.148,.786))
st.colors.update(Forest=(.048,.134,.041),Shade=(.031,.068,.019))
library={
 'Siege':dict(Ballista=ballista,Mangonel=lambda:thrower(False),Trebuchet=lambda:thrower(True),BatteringRam=ram,SiegeTower=assault,Ladder=ladder),
 'Defenses':dict(Palisade=palisade,Stakes=stakes),
 'Supplies':dict(Wagon=wagon,Timber=stack,Ore=lambda:stack(True),Hay=lambda:stock(0,0,True),Barrels=lambda:stock(0,0),Crates=crate,Ammunition=ammo,Tools=lambda:rack(0,0,True),Spears=lambda:rack(0,0),TrainingTarget=lambda:target(0,0),Jars=lambda:[jar(q,0,0,s) for q,s in [(-.69,.81),(0,1.16),(.772,.918)]],Trough=lambda:trough(0,0,2.65)),
 'Field':dict(Camp=tent,CaravanTent=tent,Bridge=bridge,Palm=palm,Cypress=cypress,Rock=boulder,Well=lambda:well(0,0),Fountain=lambda:well(0,0))}
for prefix in ['Kingdom','Sultanate']:
    for k,f in [('Wall',wall),('Tower',tower),('Gate',gate),('Stairs',wallstairs),('Ruin',rubble)]:
        library['Defenses'][prefix+k]=f
for group,defs in library.items():
    folder=kit/group;folder.mkdir(exist_ok=True,parents=True)
    for name,create in defs.items():
        east=name.startswith('Sultanate') or name in ['CaravanTent','Fountain','SiegeTower']
        begin(name,east);parts.clear()
        create()
        if st.faces:part(name)
        hub=B.data.objects.new(name+'Root',None)
        ctx.collection.objects.link(hub)
        for ob in parts:
            ob.parent=hub
        if name=='Ballista':
            yaw=next(o for o in parts if o.name=='Yaw')
            for o in parts:
                if o.name in ('Prod','Bolt'):
                    o.parent=yaw;o.location-=yaw.location
        B.ops.object.select_all(action='DESELECT')
        for o in [hub]+parts:o.select_set(True)
        path=folder/(name+'.glb')
        B.ops.export_scene.gltf(filepath=str(path),use_selection=True,export_apply=True,export_format='GLB',export_animations=False)
        hub.location=V(((len(objects)%7-3)*11,(len(objects)//7-2.5)*12,0))
        objects[name]=[o.name for o in parts]
        print('BUILT',name,flush=True)
(kit/'Parts.json').write_text(json.dumps(objects,indent=2))
B.ops.object.select_all(action='DESELECT')
B.ops.file.pack_all()
ctx.preferences.filepaths.save_version=0
for area in ctx.screen.areas:
    if area.type=='VIEW_3D':
        view=area.spaces.active
        view.region_3d.view_distance=72
        view.overlay.show_extras=False;view.overlay.show_relationship_lines=False
        view.shading.type='MATERIAL'
B.ops.wm.save_as_mainfile(filepath=str(kit/'FieldKit.blend'))

