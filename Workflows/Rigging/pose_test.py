"""Reopen, test controls and render a pose proof without saving over the rigs."""
import bpy as B, numpy as np,sys,math
from pathlib import Path
from mathutils import Vector,Matrix
ctx=B.context
sc=ctx.scene
def coords(me):
    p=np.empty(len(me.vertices)*3,dtype=np.float32)
    me.vertices.foreach_get('co',p)
    return p.reshape(-1,3)
def evaluate(obj):
    return coords(obj.evaluated_get(ctx.evaluated_depsgraph_get()).data)
def reach(arm,name,change,tilt=0):
    pb=arm.pose.bones[name]
    mat=pb.matrix.copy()
    mat.translation+=Vector(change)
    if tilt:
        pos=mat.translation.copy()
        mat=Matrix.Rotation(math.radians(tilt),4,'Y')@mat
        mat.translation=pos
    pb.matrix=mat
    ctx.view_layer.update()
def check():
    assert all(i.packed_file for i in B.data.images if i.source=='FILE')
    rigs=[a for a in sc.objects if a.type=='ARMATURE']
    assert len(rigs) in (3,9)
    for rig in rigs:
        n=rig.children[0].name
        obj=rig.children[0]
        pb=rig.pose.bones
        assert len(obj.vertex_groups)==23 and obj.modifiers[0].object==rig
        assert all(abs(sum(g.weight for g in v.groups)-1)<1e-5 for v in obj.data.vertices)
        base=coords(obj.data)
        diff=np.max(abs(evaluate(obj)-base))
        assert diff<.0002,(n,diff)
        # Check independent stepping on both sides, then reset.
        for side in ('.L','.R'):
            k='IK_Foot'+side
            start=pb['Foot'+side].head.copy()
            reach(rig,k,(0,-.06,.06))
            assert (pb['Foot'+side].head-start).length>.05,n
            assert np.linalg.norm(evaluate(obj)-base,axis=1).max()>.05
            pb[k].matrix_basis=Matrix.Identity(4)
            ctx.view_layer.update()
        for side in ('.L','.R'):
            k='IK_Hand'+side
            start=pb['Hand'+side].head.copy()
            reach(rig,k,(0,.02,.035))
            assert (pb['Hand'+side].head-start).length>.012,n
            pb[k].matrix_basis=Matrix.Identity(4)
            ctx.view_layer.update()
        # Test FK switch and reset before posing.
        rig['IK Arm.L']=0.
        rig.update_tag()
        ctx.view_layer.update()
        assert pb['LowerArm.L'].constraints['Reach'].influence<.01
        rig['IK Arm.L']=1.
        rig.update_tag()
        ctx.view_layer.update()
        pb['Head'].rotation_euler.y=math.radians(13 if n not in ('Spearman','Duke','Villager') else -15)
        ctx.view_layer.update()
        if 'Carry' in pb:
            reach(rig,'Carry',(0,.015,.064),8 if n!='King' else -5)
        elif n=='Knight':
            reach(rig,'IK_Hand.R',(-.068,-.123,.085),16)
            reach(rig,'IK_Hand.L',(.035,-.056,.07),-8)
        else:
            reach(rig,'IK_Hand.R',(-.039,-.024,.052),-4)
            reach(rig,'IK_Hand.L',(.042,-.023,.034),5)
        pose=evaluate(obj)
        edges=np.zeros(len(obj.data.edges)*2,dtype=np.int32)
        obj.data.edges.foreach_get('vertices',edges)
        a,b=edges.reshape(-1,2).T
        stretch=np.linalg.norm(pose[a]-pose[b],axis=1)-np.linalg.norm(base[a]-base[b],axis=1)
        worst=base[a[np.argmax(stretch)]]
        print('POSE',n,'rest error mm',round(float(diff*1000),4),'max stretch mm',round(float(stretch.max()*1000),2),'at',(worst[[0,2,1]]*[1000,1000,-1000]).round().astype(int),'over 12mm',np.sum(stretch>.012))
        assert np.isfinite(pose).all()
check()
if 'render' in sys.argv:
    if Path(B.data.filepath).stem=='Crusaders':
        sc.camera.data.ortho_scale*=1.12
    pref=ctx.preferences.addons['cycles'].preferences
    pref.compute_device_type='OPTIX'
    pref.refresh_devices()
    for d in pref.devices:d.use=d.type=='OPTIX'
    sc.cycles.device='GPU'
    sc.cycles.samples=12
    sc.render.resolution_percentage=72
    sc.render.filepath=str(Path('Rigged',Path(B.data.filepath).stem+'_Pose.png').resolve())
    B.ops.render.render(write_still=True)
