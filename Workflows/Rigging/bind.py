"""Fit and bind the twelve posed units. All internal coordinates are millimetres."""
from pathlib import Path
import sys,json,struct
import numpy as np
from scipy.sparse import coo_matrix
from scipy.spatial import cKDTree
from scipy.spatial.transform import Rotation
from landmarks import FITS
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Finishing'))
from glb import Model

def unit(a):
    return a/np.linalg.norm(a)

def mix(a,b,t):
    return a+(b-a)*t

def skeleton(name):
    center,right,left=map(lambda p:np.asarray(p,dtype=float),FITS[name])
    hip,mid,neck,head,tip=center
    spine=mix(hip,mid,.29)
    high=mix(mid,neck,.35)
    bones={}
    def add(n,parent,a,b):
        bones[n]=(parent,np.asarray(a),np.asarray(b))
    add('Root',None,[0,0,0],[0,130,0])
    add('Hips','Root',hip,spine)
    add('Spine','Hips',spine,mid)
    add('Chest','Spine',mid,high)
    add('UpperChest','Chest',high,neck)
    add('Neck','UpperChest',neck,head)
    add('Head','Neck',head,tip)
    for side,sign,arm in [('.R',-1,right),('.L',1,left)]:
        sh,el,wr,hand,knee,ank,ball,toe=arm
        clav=mix(high,neck,.51)+[sign*31,0,0]
        socket=hip+[sign*92,-14,(knee[2]-hip[2])*.28]
        for chain,pts,parent in [
            (['Shoulder','UpperArm','LowerArm','Hand'],[clav,sh,el,wr,hand],'UpperChest'),
            (['UpperLeg','LowerLeg','Foot','Toes'],[socket,knee,ank,ball,toe],'Hips')]:
            for label,a,b in zip(chain,pts,pts[1:]):
                add(label+side,parent,a,b)
                parent=label+side
    return bones

def smooth(t):
    t=np.clip(t,0,1)
    return t*t*(3-2*t)

def ramp(t,c,d):
    return smooth((t-c)/d+.5)

def segment(p,a,b):
    t=((p-a)*unit(b-a)).sum(1)/np.linalg.norm(b-a)
    return np.linalg.norm(p-mix(a,b,np.clip(t,0,1)[:,None]),axis=1),t

def attachments(name,p):
    # Grip regions on the original scan. Keep long thin parts uniformly bound,
    # including their edges that sit next to boots, hems or the chest.
    x,y,z=p.T
    r=np.zeros(len(x),bool)
    l=r.copy()
    back=r.copy()
    if name=='Knight':
        r=((x<-249)&(z>105)&(y<850))|((x<-244)&(y>750)&(y<878)&(z>-65))|((x<-266)&(z<-80)&(y>878)&(y<975))
        l=(x>65)&(y>434)&(y<1285)&(z>np.maximum(53,408-.81*x))
        l|=(x>357)&(y>600)&(y<1250)&(z>35)
    if name=='Spearman':
        r=(x<-348)&(z>175)
    if name=='StandardBearer':
        r=((x<-314)&(z>185))|((x<-176)&(z>99)&(y>1240))
    if name=='Farmer':
        r=((x<-335)&(z>180))|((y>1390)&(x<-245)&(z>240))
    if name=='Baron':
        r=((x<-312)&(z>120))|((y>1330)&(x<-210)&(z>100))
        back=(z<-116)&(y<1340)
    if name=='Bishop':
        r=((x<-319)&(z>153))|((x<-281)&(y>1470)&(z>111))
        l=(x>24)&(x<212)&(y>1010)&(y<1320)&(z>117)
    if name=='Duke':
        l=(x>161)&(x<396)&(y>959)&(y<1282)&(z>9)&((x-271)**2+(y-1114)**2*.63<149**2)
    if name=='King':
        r=((abs(x+10)<41)&(z>283)&(y<1090))|((abs(x)<115)&(z>285)&(y<896)&(y>797))
        r|=(abs(x)<84)&(z>293)&(y>=990)&(y<1140)
        back=((abs(x)>273)&(y<1440))|((z<-24)&(y<1400))
    if name=='Axeman':
        r=((z>316)&(x<-95)&(y>1160))|((z>202-.49*x)&(abs(x+(y-1100)*1.1)<85)&(y>813)&(y<1300))
    if name=='Villager':
        r=(z>251)&(x<22)&(y<1115)&(y>711)
    if name=='Monk':
        r=(z>408)&(y>922)&(y<1236)
    if name=='Archer':
        l=((x>200)&(y>148)&(z>4)&(y<927))|((x>336)&(z>159))|((x>228)&(z>62)&(y>1160))
        l|=(x>213)&(x<285)&(z>25)&(y>=920)&(y<=1160)
        back=(z<-155)&(y>875)&(x<61)
    return r,l,back

def skin(name,v,f,bones):
    # Solve once per spatial vertex. Exported UV seams must deform together.
    p,ids=np.unique(v,axis=0,return_inverse=True)
    ids=ids.ravel()
    x,y,z=p.T
    keys=list(bones)
    eye=np.eye(len(keys))
    def B(n):return eye[keys.index(n)]
    def blend(a,b,t):return mix(a,b,t[:,None])
    hip,mid,neck,head,tip=np.asarray(FITS[name][0])
    w=np.zeros((len(p),len(keys)))+B('Hips')
    for n,spread in [('Spine',199),('Chest',218),('UpperChest',170),('Neck',124),('Head',108)]:
        w=blend(w,B(n),ramp(y,bones[n][1][1],spread))
    r,l,back=attachments(name,p)
    # A tunic can span both thighs. Increase cross-leg blending on continuous
    # cloth, preserving independent shins, feet and toe bends below the hem.
    robe=name in ['Bishop','Monk','Villager']
    cape=name in ['King','Baron']
    across=ramp(x-hip[0]*.55,0,190 if robe else 122)
    legs=np.zeros_like(w)
    for sign,side in [(-1,'.R'),(1,'.L')]:
        knee=bones['LowerLeg'+side][1]
        ankle=bones['Foot'+side][1]
        ball=bones['Toes'+side][1]
        bend=ramp(knee[1]-y,0,185 if not robe else 260)
        foot=ramp(ankle[1]-y,0,126)
        toe=ramp(((p-ball)*unit((ball-ankle)*[1,0,1])).sum(1),0,72)
        leg=blend(B('UpperLeg'+side),B('LowerLeg'+side),bend)
        leg=blend(leg,blend(B('Foot'+side),B('Toes'+side),toe),foot)
        legs+=leg*(across if sign==1 else 1-across)[:,None]
    amount=ramp(hip[1]-y,75,315)
    if robe:
        amount*=1-.24*ramp(y,275,160)
    if cape:
        amount*=np.where(back,.025,1)
    w=blend(w,legs,amount)
    torso=w.copy()
    # Compute arm fields along the fitted polyline. Gradual twists at the
    # elbows and wrists are smoothed below along the mesh, not across air.
    for sign,side in [(-1,'.R'),(1,'.L')]:
        sh,el=bones['UpperArm'+side][1:]
        wr,hand=bones['Hand'+side][1:]
        du,tu=segment(p,sh,el)
        df,tf=segment(p,el,wr)
        dh,th=segment(p,wr,hand)
        d=np.minimum.reduce([du,df,dh])
        fore=ramp((tu-1)*np.linalg.norm(el-sh)+tf*np.linalg.norm(wr-el),0,235)
        fore=np.where(abs(du-df)>65,(df<du).astype(float),fore)
        grip=ramp((tf-1)*np.linalg.norm(wr-el)+th*np.linalg.norm(hand-wr),0,156)
        grip=np.where(dh+45<df,1,grip)
        arm=blend(B('UpperArm'+side),B('LowerArm'+side),fore)
        arm=blend(arm,B('Hand'+side),grip)
        arm=blend(arm,B('Shoulder'+side),ramp(sh[1]-y,4,-168)*ramp(du,140,-100))
        u=sign*(x-hip[0])
        radius=119 if name not in ('Monk','King','Bishop') else 144
        if name=='Villager':radius=102
        influence=ramp(d,radius,-65)
        lateral=ramp(u,161 if name!='Villager' else 140,93)
        forward=ramp(z,hip[2]+150,95)*ramp(y,sh[1]-60,-200)
        influence*=np.maximum(lateral,forward)
        influence*=ramp(y,sh[1]+67,-168)
        if name=='King':
            influence*=ramp(z,117,114)
        if name=='Baron':
            influence*=ramp(z,-107,106)
        if name=='Archer' and sign<0:
            influence*=ramp(z,-98,77)
        if name in ['King','Axeman','Monk','Villager']:
            influence*=ramp(u,-6,80)
        w=blend(w,arm,influence)
    # Rigid head and accessories.
    if name=='Farmer':
        w[(y>1605)&(x>-230)]=B('Head')
    if name=='Archer':
        w[back]=B('UpperChest')
    w[r]=B('Hand.R')
    w[l]=B('Hand.L')
    # Heat diffusion over welded triangle adjacency. Pin equipment at the
    # handles and normalize after reducing to four influences.
    ff=ids[f]
    i=ff.ravel()
    j=np.roll(ff,1,axis=1).ravel()
    delta=np.linalg.norm(p[i]-p[j],axis=1)
    adj=coo_matrix((1/np.maximum(delta,6),(i,j)),shape=(len(p),len(p))).tocsr()
    adj+=adj.T
    sums=np.asarray(adj.sum(axis=1)).ravel()
    adj=adj.multiply((1/np.maximum(sums,1e-8))[:,None]).tocsr()
    # Isolate components of horizontal cuts. For example the Knight's boot sits
    # directly behind the blade and the archer's tunic touches the string in projection.
    from scipy.sparse.csgraph import connected_components
    def island(mask,where):
        sel=mask[i]&mask[j]
        _,labels=connected_components(coo_matrix((np.ones(sel.sum()),(i[sel],j[sel])),shape=adj.shape),directed=False)
        return labels==labels[np.linalg.norm(p-where,axis=1).argmin()]
    def relax_to_body(mask,side,level,width):
        nonlocal w
        strength=(1-ramp(y,level,width))*mask
        w=blend(w,torso,strength)
    low=y<1100
    if name=='Knight':
        sword=island(low,[-510,220,781])
        r=(y<906)&sword
        relax_to_body((x<0)&~sword,'R',967,210)
        w[r]=B('Hand.R')
        l|=(x>71)&(z>np.maximum(44,371-.73*x))&(y>514)&(y<1260)
    if name=='Archer':
        bow=island(low,[400,700,185])
        right=island(low,[-220,860,130])
        l=(l&~low)|(bow&((z>93)|(y<990)))
        relax_to_body(~(bow|right),'L',970,236)
        w[l]=B('Hand.L')
    if name=='Farmer':
        hand=island(y<985,[300,795,145])
        relax_to_body((x>0)&~hand,'L',900,160)
    if name=='Bishop':
        staff=island(low,[-355,177,180])
        r=(r&~low)|staff
        w[staff]=B('Hand.R')
    if name=='Axeman':
        r&=(z>201)|(x>119)
        w[(x<121)&(y<975)&(z<201)]=torso[(x<121)&(y<975)&(z<201)]
    if name in ['Spearman','Duke','StandardBearer','Axeman']:
        limit={'Spearman':758,'Duke':790,'StandardBearer':774,'Axeman':892}[name]
        relax_to_body(~(r|l),'',limit,118)
    if name=='King':
        # The two boots overlap the silhouette of the full-length ermine mantle.
        for side,point in [('.R',[-195,100,90]),('.L',[195,100,110])]:
            leg=island(y<700,point)
            w[leg]=legs[leg]
        w[(y<906)&(z>308)&(abs(x)<120)]=B('Hand.R')
        r|=(y<906)&(z>308)&(abs(x)<120)
    w[l]=B('Hand.L')
    base=w.copy()
    lock=np.full((len(p),1),.032)
    lock[sums==0]=1
    lock[r|l]=.52
    if name=='Knight':
        lock[l]=.06
    if name=='King':
        lock[r&(y>905)]=.08
    for _ in range(19):
        w=lock*base+(1-lock)*(adj@w)
    # At fused contact patches a hard pin can stretch a single triangle by
    # several centimetres. Diffuse the transition over neighbouring faces.
    for _ in range(40 if name in ('Knight','King') else 17):
        w=.18*w+.82*(adj@w)
    w[sums==0]=base[sums==0]
    # Preserve rigid skulls above the neck, excluding banners and raised gear.
    skull=ramp(y,head[1]-18,88)*ramp(np.abs(x-head[0]),203,-70)
    w=blend(w,B('Head'),skull*(~(r|l)))
    return w[ids]

def strongest(w):
    order=np.argsort(-w,axis=1,kind='stable')[:,:4]
    weights=np.take_along_axis(w,order,axis=1)
    weights[weights<.001]=0
    weights/=weights.sum(axis=1,keepdims=True)
    order[weights==0]=0
    assert np.isfinite(weights).all()
    return order.astype('<u2'),weights.astype('<f4')

def frame(a,b):
    y=unit(b-a)
    ref=np.array([0.,0.,1.]) if abs(y[2])<.91 else np.array([0.,1.,0.])
    x=unit(np.cross(y,ref))
    mat=np.eye(4)
    mat[:3,:3]=np.column_stack((x,y,np.cross(x,y)))
    mat[:3,3]=a*.001
    return mat

def rig(n,skin_fn=skin,owners=None):
    m=Model(Path('Units',n+'.glb'))
    j=m.j
    bones=skeleton(n)
    keys=list(bones)
    worlds={k:frame(a,b) for k,(_,a,b) in bones.items()}
    # Add the skin directly so no original material or map is re-encoded.
    binary=bytearray(m.bin)
    def put(ar,typ,fmt):
        vi=len(j['bufferViews'])
        data=ar.tobytes()
        view=dict(buffer=0,byteOffset=len(binary),byteLength=len(data))
        if typ!='MAT4':view['target']=34962
        binary.extend(data)
        binary.extend(bytes(-len(binary)%4))
        j['bufferViews'].append(view)
        j['accessors'].append(dict(bufferView=vi,componentType=fmt,type=typ,count=len(ar)))
        return len(j['accessors'])-1
    labels=[]
    for i,(k,(parent,a,b)) in enumerate(bones.items(),1):
        local=np.linalg.inv(worlds[parent])@worlds[k] if parent else worlds[k]
        q=Rotation.from_matrix(local[:3,:3]).as_quat().tolist()
        node=dict(name=k,translation=local[:3,3].tolist(),rotation=q)
        kids=[keys.index(child)+1 for child,data in bones.items() if data[0]==k]
        if kids:node['children']=kids
        j['nodes'].append(node)
        labels.append([k,parent,worlds[k].tolist(),np.linalg.norm(b-a)*.001])
    ibm=put(np.array([np.linalg.inv(mat).T for mat in worlds.values()],dtype='<f4'),'MAT4',5126)
    j['skins']=[dict(name=n+' Armature',joints=list(range(1,len(keys)+1)),skeleton=1,inverseBindMatrices=ibm)]
    j['nodes'][0]['skin']=0
    j['scenes'][0]['nodes']=[0,1]
    for pi,prim in enumerate(j['meshes'][0]['primitives']):
        attr=prim['attributes']
        v=m.attr(attr['POSITION'],3).astype(float)*1000
        if pi==0:
            w=body_weights=skin_fn(n,v,m.f,bones)
        elif pi==1 and 'Portrait' in j['materials'][prim['material']]['name']:
            # Undo the portrait offset, then copy the underlying skin weights.
            origin=v-.42*m.attr(attr['NORMAL'],3)
            gap,index=cKDTree(m.v*1000).query(origin)
            assert gap.max()<.01
            w=body_weights[index]
        else:
            owner='Hand.R' if n=='StandardBearer' and pi>=5 else 'Head'
            if owners:
                owner=owners.get(j['materials'][prim['material']]['name'],owner)
            w=np.zeros((len(v),len(keys)))
            w[:,keys.index(owner)]=1
        joints,weights=strongest(w)
        attr.update(JOINTS_0=put(joints,'VEC4',5123),WEIGHTS_0=put(weights,'VEC4',5126))
    j['buffers'][0]['byteLength']=len(binary)
    jb=json.dumps(j,separators=(',',':')).encode()
    jb+=b' '*(-len(jb)%4)
    Path('Rigged/Units',n+'.glb').write_bytes(struct.pack('<4sIII4s',b'glTF',2,28+len(jb)+len(binary),len(jb),b'JSON')+jb+struct.pack('<I4s',len(binary),b'BIN\0')+binary)
    return labels

if __name__=='__main__':
    Path('Rigged/Units').mkdir(parents=True,exist_ok=True)
    out={}
    for n in FITS:
        out[n]=rig(n)
        print(n,len(out[n]),flush=True)
    Path('Workflows/Rigging/bind_pose.json').write_text(json.dumps(out))
