from roster import *
import bind
from bind import Model, unit, mix, ramp, segment, coo_matrix, np, json
from joints import FITS
from scipy.sparse.csgraph import connected_components
from grips import grips,owners
bind.FITS=FITS

def skin(name,v,f,bones):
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
    robe=name in ('Qadi','Weaver','Scribe','Sultan')
    across=ramp(x-hip[0]*.55,0,226 if robe else 125)
    legs=np.zeros_like(w)
    for sign,side in [(-1,'.R'),(1,'.L')]:
        knee=bones['LowerLeg'+side][1]
        ankle=bones['Foot'+side][1]
        ball=bones['Toes'+side][1]
        bend=ramp(knee[1]-y,0,206 if not robe else 280)
        foot=ramp(ankle[1]-y,0,126)
        toe=ramp(((p-ball)*unit((ball-ankle)*[1,0,1])).sum(1),0,72)
        leg=blend(B('UpperLeg'+side),B('LowerLeg'+side),bend)
        leg=blend(leg,blend(B('Foot'+side),B('Toes'+side),toe),foot)
        legs+=leg*(across if sign==1 else 1-across)[:,None]
    amount=ramp(hip[1]-y,75,315)
    if robe:amount*=1-.22*ramp(y,248,148)
    if name=='Sultan':amount*=1-.94*np.maximum(ramp(abs(x),275,120),ramp(z,-33,-130))
    w=blend(w,legs,amount)
    torso=w.copy()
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
        radius=143 if name in ('Qadi','Scribe','Sultan','Emir') else 118
        lateral=ramp(u,150 if name!='Weaver' else 129,90)
        forward=ramp(z,hip[2]+151,88)*ramp(y,sh[1]-60,-200)
        strength=ramp(d,radius,-72)*np.maximum(lateral,forward)
        strength*=ramp(y,sh[1]+67,-168)
        if name=='Sultan':strength*=ramp(z,hip[2]+95,124)
        if name in ('Weaver','Scribe','Sultan'):strength*=ramp(u,-8,94)
        w=blend(w,arm,strength)
    # Use the actual welded surface graph to isolate equipment by necks
    # and cut planes. This keeps neighbouring clothes clear of the weights.
    ff=ids[f]
    i=ff.ravel()
    j=np.roll(ff,1,axis=1).ravel()
    delta=np.linalg.norm(p[i]-p[j],axis=1)
    adj=coo_matrix((1/np.maximum(delta,6),(i,j)),shape=(len(p),len(p))).tocsr()
    adj+=adj.T
    sums=np.asarray(adj.sum(axis=1)).ravel()
    adj=adj.multiply((1/np.maximum(sums,1e-8))[:,None]).tocsr()
    def island(mask,where):
        sel=mask[i]&mask[j]
        _,labels=connected_components(coo_matrix((np.ones(sel.sum()),(i[sel],j[sel])),shape=adj.shape),directed=False)
        return labels==labels[np.where(mask,np.linalg.norm(p-where,axis=1),np.inf).argmin()]
    def body(mask):w[mask]=torso[mask]
    def boots(mask):w[mask]=legs[mask]
    fixed=np.zeros(len(p),bool)
    lock=np.full((len(p),1),.025)
    def hold(mask,bone='Hand.R',pin=.28):
        w[mask]=B(bone)
        fixed[mask]=True
        lock[mask]=pin
    grips(name,x,y,z,island,body,boots,hold)
    base=w.copy()
    lock[sums==0]=1
    for _ in range(20):
        w=lock*base+(1-lock)*(adj@w)
    for _ in range(26 if name in ('Weaver','Scribe','Sultan','Emir','Wali') else 15):
        w=.18*w+.82*(adj@w)
    w[sums==0]=base[sums==0]
    skull=ramp(y,head[1]-18,88)*ramp(np.abs(x-head[0]),212,-75)
    w=blend(w,B('Head'),skull*(~fixed))
    return w[ids]

if __name__=='__main__':
    Path('Rigged/Units').mkdir(exist_ok=True,parents=True)
    dst=Path('Workflows/bind_pose.json')
    poses=json.loads(dst.read_text()) if dst.exists() else {}
    for n in sys.argv[1:] or FITS:
        poses[n]=bind.rig(n,skin,owners)
        print(n,len(poses[n]))
    dst.write_text(json.dumps(poses))
