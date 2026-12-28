"""Build weighted quadrupeds, saddle sockets and local-space looping animation clips."""
from measure import *
from scipy.sparse import coo_matrix
import json,struct
from math import sin,cos,pi,atan2,acos
kit=Path('Frontier/Kit/Animals')
kit.mkdir(exist_ok=True,parents=True)
# Center between leg pairs, tail boundary, pelvis, withers, neck, poll, saddle height.
profiles={
'Goat':(-84,-551,(579,-365),(593,203),(692,326),(880,493),0),
'Sheep':(-101,-710,(635,-409),(624,208),(736,344),(875,481),0),
'Ox':(-193,-1040,(1045,-769),(948,369),(1100,676),(1237,901),0),
'Destrier':(-135,-1007,(1440,-740),(1450,408),(1670,719),(1810,994),1693),
'Courser':(-179,-1065,(1350,-746),(1470,413),(1650,765),(1901,1079),1647),
'Camel':(-556,-1500,(1530,-1101),(1585,106),(1480,571),(1981,976),0)
}
def ramp(q):
    q=np.clip(q,0,1)
    return q*q*(3-2*q)
def animal(n):
    m,rot,v=load(n)
    if n=='Sheep':v[:,0]+=92*np.clip(1-v[:,1]/900,0,1)
    if n=='Goat':v[:,0]+=37
    if n=='Ox':v[:,0]+=70
    H=heights[n]
    legscale={'Goat':.693,'Sheep':.802,'Ox':.86}.get(n,1.)
    center,tail,pel,chest,neck,head,seat=profiles[n]
    x,y,z=v.T
    bones={};ankles={}
    def joint(name,parent,xyz):
        bones[name]=(parent,np.asarray(xyz,float))
    joint('Root',None,(0,0,center))
    joint('Pelvis','Root',(0,*pel))
    joint('Back','Pelvis',(0,(pel[0]+chest[0])*.5,center))
    joint('Chest','Back',(0,*chest))
    joint('Neck','Chest',(0,*neck))
    joint('Head','Neck',(0,*head))
    joint('Tail','Pelvis',(0,pel[0]*1.06,tail+H*.038))
    joint('TailTip','Tail',(0,H*.407,tail-H*.034))
    if seat:
        joint('RiderSocket','Back',(-16,seat, -74 if n=='Destrier' else -97))
        for a,s in zip([1,-1],['L','R']):
            joint('Stirrup_'+s,'Back',(a*H*.144,H*.418,156))
    for front,key in [(1,'Fore'),(-1,'Hind')]:
        for side,label in [(1,'L'),(-1,'R')]:
            k=key+'_'+label
            valid=(x*side>0)&((z-center)*front>0)&(z>tail)
            def cut(h,width=.022):
                q=v[valid&(abs(y/H-h)<width)]
                assert len(q)>0,(n,k,h)
                p=np.median(q,0);p[1]=H*h
                return p
            mask=valid&(y<H*.167)
            y[mask]=np.maximum(0,y[mask]-(y[mask].min()+H*.002)*ramp((H*.167-y[mask])/(H*.102)))
            fet=cut(.103)
            knee=cut(.295*legscale)
            hi=cut(.377*legscale)
            origin=hi.copy()
            origin[1]=H*.544*legscale
            origin[2]=hi[2]*.65+(chest[1] if front>0 else pel[1])*.35
            joint(k,'Chest' if front>0 else 'Pelvis',origin)
            joint('Knee_'+k,k,knee)
            joint('Ankle_'+k,'Knee_'+k,fet)
            joint('Hoof_'+k,'Ankle_'+k,cut(.046))
            ankles[k]=origin,knee,fet
    names=list(bones);eye=np.eye(len(names))
    def B(s):return eye[names.index(s)]
    def blend(a,b,f):return a+(b-a)*np.asarray(f)[:,None]
    # Weld UV duplicates for graph diffusion. Keep saddle and rider rigid to the back.
    p,ids=np.unique(v,axis=0,return_inverse=True);ids=ids.ravel()
    x,y,z=p.T
    w=blend(B('Pelvis'),B('Back'),ramp((z-pel[1])/(center-pel[1])+.22))
    w=blend(w,B('Chest'),ramp((z-center)/(chest[1]-center)-.21))
    w=blend(w,B('Neck'),ramp((z-neck[1])/H*6+.47)*ramp((y/H-.405)*6))
    w=blend(w,B('Head'),ramp((z-head[1])/H*9+.59)*ramp((y/H-.451)*7))
    if seat:
        w=blend(w,B('Back'),ramp((y/H-.334)*8)*ramp((.233-abs((z+11)/H))*17))
    for front,key in [(1,'Fore'),(-1,'Hind')]:
        for side,label in [(1,'L'),(-1,'R')]:
            k=key+'_'+label
            a=blend(B(k),B('Knee_'+k),ramp((.348-y/H/legscale)*9.4))
            a=blend(a,B('Ankle_'+k),ramp((.15-y/H)*10.5))
            a=blend(a,B('Hoof_'+k),ramp((.068-y/H)*22))
            f=ramp((.594-y/H/legscale)*5.4)*ramp(side*x/H*22+.5)*ramp((z-center)*front/H*8)
            w=blend(w,a,f)
    tailmask=ramp((tail-z)/H*29+.62)
    w=blend(w,blend(B('Tail'),B('TailTip'),ramp((.49-y/H)*6)),tailmask)
    f=ids[m.f]
    i=f.ravel();j=np.roll(f,1,axis=1).ravel()
    a=coo_matrix((np.ones(len(i)),(i,j)),shape=(len(p),len(p))).tocsr()
    a+=a.T;a=a.multiply(1/np.maximum(np.asarray(a.sum(axis=1)),1)).tocsr()
    base=w.copy()
    for _ in range(15):w=.085*base+.915*(a@w)
    w=w[ids]
    idx=np.argsort(-w,axis=1)[:,:4]
    wt=np.take_along_axis(w,idx,axis=1)
    wt[wt<.001]=0;wt/=wt.sum(1,keepdims=True)
    idx[wt==0]=0
    v[:,2]-=center
    for _,b in bones.values():b[2]-=center
    m.v[:]=v*.001
    g=m.j
    attrs=m.prim['attributes']
    for attr,dim in [('NORMAL',3),('TANGENT',4)]:
        ar=m.attr(attrs[attr],dim)
        ar[:,:3]=rot.apply(ar[:,:3])
        if attr=='NORMAL':ar[np.linalg.norm(ar,axis=1)<1e-6]=[0,1,0]
    m.ac.update(min=m.v.min(0).tolist(),max=m.v.max(0).tolist())
    for k in ['meshes','nodes','materials']:g[k][0]['name']=n
    data=bytearray(m.bin)
    def add(arr,kind,typ=5126,vertex=False):
        arr=np.asarray(arr,dtype='<f4' if typ==5126 else '<u2')
        view=dict(buffer=0,byteOffset=len(data),byteLength=arr.nbytes)
        if vertex:view['target']=34962
        data.extend(arr.tobytes());data.extend(bytes(-len(data)%4))
        ac=dict(bufferView=len(g['bufferViews']),componentType=typ,count=len(arr),type=kind)
        if kind=='SCALAR':ac.update(min=[float(arr.min())],max=[float(arr.max())])
        g['bufferViews'].append(view);g['accessors'].append(ac)
        return len(g['accessors'])-1
    attrs.update(JOINTS_0=add(idx,'VEC4',5123,True),WEIGHTS_0=add(wt,'VEC4',5126,True))
    inv=[];positions={}
    for k,(parent,p) in bones.items():
        offset=(p-bones[parent][1] if parent else p)*.001
        positions[k]=offset
        node=dict(name=k,translation=offset.tolist())
        children=[i+1 for i,(par,_) in enumerate(bones.values()) if par==k]
        if children:node.update(children=children)
        g['nodes'].append(node)
        mat=np.eye(4);mat[3,:3]=-p*.001;inv.append(mat)
    g['skins']=[dict(name=n+'Rig',joints=list(range(1,len(inv)+1)),skeleton=1,inverseBindMatrices=add(inv,'MAT4'))]
    g['nodes'][0]['skin']=0;g['scenes'][0]['nodes']=[0,1]
    g['animations']=[]
    def clip(label,duration,pace):
        times=np.linspace(0,duration,41)
        channels=[];samplers=[]
        t=add(times,'SCALAR')
        def curve(key,values,path='rotation'):
            output=add(values,'VEC4' if path=='rotation' else 'VEC3')
            channels.append(dict(sampler=len(samplers),target=dict(node=names.index(key)+1,path=path)))
            samplers.append(dict(input=t,output=output,interpolation='LINEAR'))
        u=times/duration*2*pi
        def swing(key,axis,d):curve(key,Rotation.from_euler(axis,d[:,None]).as_quat())
        swing('Neck','x',(.037+pace*.025)*np.sin(u*(2 if pace else 1)))
        swing('Head','x',-.034*np.sin(u+.55))
        swing('Tail','z',.118*np.sin(u))
        swing('TailTip','z',.151*np.sin(u-.72))
        if pace:
            bob=H*.009*(np.cos(u*2)-1)
            curve('Pelvis',positions['Pelvis']+np.column_stack([0*u,bob*.001,0*u]),'translation')
            for k,(a,b,c) in ankles.items():
                fore=k.startswith('Fore')
                phase=(pi if k.endswith('L') else 0)+(0 if fore else (pi if pace>1 else pi*.53))
                f=u+phase
                # Solve two links in the sagittal plane for the desired stride.
                dy=c[1]-a[1]+H*.071*pace*legscale*np.maximum(0,np.sin(f))**2-bob
                dz=c[2]-a[2]-H*.093*pace*legscale*np.cos(f)
                l,m2=np.linalg.norm((a-b)[1:]),np.linalg.norm((c-b)[1:])
                beta=(1 if fore else -1)*np.arccos(np.clip((dy**2+dz**2-l*l-m2*m2)/(2*l*m2),-1,1))
                theta=np.arctan2(-dz,-dy)-np.arctan2(m2*np.sin(beta),l+m2*np.cos(beta))
                t0=atan2(a[2]-b[2],a[1]-b[1]);t1=atan2(b[2]-c[2],b[1]-c[1])
                swing(k,'x',theta-t0)
                swing('Knee_'+k,'x',beta-t1+t0)
                swing('Ankle_'+k,'x',t1-theta-beta+.124*np.maximum(np.sin(f),0))
        g['animations'].append(dict(name=label,samplers=samplers,channels=channels))
    clip('Idle',3.68,0);clip('Walk',1.26,1.)
    if seat:clip('Trot',.72,1.35)
    g['buffers'][0]['byteLength']=len(data)
    b=json.dumps(g,separators=(',',':')).encode();b+=b' '*(-len(b)%4)
    (kit/(n+'.glb')).write_bytes(struct.pack('<4sIII4s',b'glTF',2,28+len(b)+len(data),len(b),b'JSON')+b+struct.pack('<I4s',len(data),b'BIN\0')+data)
    print(n,len(names),'saddle',positions.get('RiderSocket'),'clips',len(g['animations']))
if __name__=='__main__':
    for n in sys.argv[1:] or profiles:animal(n)





