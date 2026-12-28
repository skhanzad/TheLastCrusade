"""Create editable native rigs in the two source scenes. Run with Blender in background."""
from pathlib import Path
import bpy as B, bmesh, numpy as np
from mathutils import Matrix, Vector
import json, struct, math, sys
from math import pi

axes=Matrix.Rotation(pi/2,4,'X')
roster_path=Path('Workflows/Rigging/bind_pose.json')
if '--roster' in sys.argv:
    roster_path=Path(sys.argv[sys.argv.index('--roster')+1])
roster=json.loads(roster_path.read_text())
shared={'King','Axeman','Monk','Villager','Sultan','Weaver','Scribe'}
ctx=B.context

def groups(obj,name,labels):
    # Read the exported weights, keeping the studio mesh and shader graphs intact.
    data=Path('Rigged/Units',name+'.glb').read_bytes()
    size=struct.unpack_from('<I',data,12)[0]
    g=json.loads(data[20:20+size])
    def arr(k):
        ac=g['accessors'][k]
        view=g['bufferViews'][ac['bufferView']]
        off=28+size+view.get('byteOffset',0)+ac.get('byteOffset',0)
        dim={'SCALAR':1,'VEC3':3,'VEC4':4}[ac['type']]
        dt={5123:'<u2',5125:'<u4',5126:'<f4'}[ac['componentType']]
        return np.frombuffer(data,dtype=dt,count=dim*ac['count'],offset=off).reshape(-1,dim)
    pos=[];weights=[];joints=[]
    for prim in g['meshes'][0]['primitives']:
        a=prim['attributes']
        ids=np.unique(arr(prim['indices']))
        pos.append(arr(a['POSITION'])[ids]);weights.append(arr(a['WEIGHTS_0'])[ids]);joints.append(arr(a['JOINTS_0'])[ids])
    xyz=np.vstack(pos)[:,[0,2,1]].copy()
    xyz[:,1]*=-1
    co=np.zeros((len(obj.data.vertices),3),np.float32)
    obj.data.vertices.foreach_get('co',co.ravel())
    w=np.vstack(weights);j=np.vstack(joints)
    if xyz.shape!=co.shape or not np.allclose(xyz,co,atol=1e-6):
        from mathutils.kdtree import KDTree
        tree=KDTree(len(xyz))
        for i,p in enumerate(xyz):tree.insert(p,i)
        tree.balance()
        remap=np.array([tree.find(p)[1] for p in co])
        assert np.max(np.linalg.norm(co-xyz[remap],axis=1))<1e-5,name
        w=w[remap];j=j[remap]
    ids=[obj.vertex_groups.new(name=k).index for k,_,_,_ in labels]
    bm=bmesh.new()
    bm.from_mesh(obj.data)
    deform=bm.verts.layers.deform.verify()
    for vert,ji,wi in zip(bm.verts,j.tolist(),w.tolist()):
        d=vert[deform]
        for k,t in zip(ji,wi):
            if t>0:d[ids[k]]=t
    bm.to_mesh(obj.data)
    bm.free()
    obj.data.update()

def shape(name,verts,edges):
    me=B.data.meshes.new(name)
    me.from_pydata(verts,edges,[])
    return B.data.objects.new(name,me)

def widgets():
    loop=[(i,(i+1)%4) for i in range(4)]
    box=shape('WGT_Grip',[(a,b,c) for c in (-1,1) for a,b in [(-1,-1),(1,-1),(1,1),(-1,1)]],
              loop+[(a+4,b+4) for a,b in loop]+[(i,i+4) for i in range(4)])
    pole=shape('WGT_Pole',[(1,0,0),(0,1,0),(-1,0,0),(0,-1,0),(0,0,1),(0,0,-1)],
               loop+[(a,b) for a in (4,5) for b in range(4)])
    ring=shape('WGT_Circle',[(math.cos(i*pi/16),0,math.sin(i*pi/16)) for i in range(32)],[(i,(i+1)%32) for i in range(32)])
    return box,pole,ring

def widget(pb,typ,scale,color):
    pb.custom_shape=typ
    pb.use_custom_shape_bone_size=False
    pb.custom_shape_scale_xyz=scale
    pb.color.palette=color

def control(edit,key,base,parent,mat,length):
    b=edit.new(key)
    b.head=mat.translation
    b.tail=mat.translation+mat.to_3x3()@Vector((0,length,0))
    b.align_roll(mat.to_3x3().col[2])
    b.use_deform=base
    if parent:
        b.parent=edit[parent]
        b.use_connect=base and (b.parent.tail-b.head).length<.00001 and parent!='Root'
    return b

def slider(rig,key,desc):
    rig[key]=1.
    rig.id_properties_ui(key).update(min=0.,max=1.,description=desc)
    rig.property_overridable_library_set('["'+key+'"]',True)

def drive(rig,c,prop):
    driver=c.driver_add('influence').driver
    driver.type='AVERAGE'
    var=driver.variables.new()
    var.name='blend'
    var.type='SINGLE_PROP'
    var.targets[0].id=rig
    var.targets[0].data_path='["'+prop+'"]'

def attach(obj,name,shapes):
    labels=roster[name]
    groups(obj,name,labels)
    arm=B.data.armatures.new(name+' • Skeleton')
    rig=B.data.objects.new(name+' • Rig',arm)
    obj.users_collection[0].objects.link(rig)
    rig.matrix_world=obj.matrix_world.copy()
    obj.parent=rig
    obj.matrix_parent_inverse=Matrix.Identity(4)
    obj.matrix_basis=Matrix.Identity(4)
    mod=obj.modifiers.new('Humanoid','ARMATURE')
    mod.object=rig
    rig.show_in_front=True
    arm.display_type='STICK'
    ctx.view_layer.objects.active=rig
    rig.select_set(True)
    B.ops.object.mode_set(mode='EDIT')
    edit=arm.edit_bones
    for key,parent,mat,length in labels:
        control(edit,key,True,parent,axes@Matrix(mat),length)
    if name in shared:
        pivot=(edit['Hand.R'].head+edit['Hand.L'].head)/2
        control(edit,'Carry',False,'UpperChest',Matrix.Translation(pivot),.1)
    tasks=[]
    for side in ('.L','.R'):
        for part,end in [('Arm','Hand'),('Leg','Foot')]:
            upper=edit['Upper'+part+side]
            lower=edit['Lower'+part+side]
            tip=edit[end+side]
            key='IK_'+end+side
            pole='Pole_'+('Elbow' if part=='Arm' else 'Knee')+side
            parent=('Carry' if name in shared else 'UpperChest') if part=='Arm' else 'Root'
            control(edit,key,False,parent,tip.matrix.copy(),.11)
            line=(lower.tail-upper.head).normalized()
            bend=upper.tail-upper.head
            diff=bend-line*bend.dot(line)
            pos=lower.head+diff.normalized()*.31
            control(edit,pole,False,'UpperChest' if part=='Arm' else 'Root',Matrix.Translation(pos),.09)
            tasks.append((key,pole,part,end,side))
    B.ops.object.mode_set(mode='OBJECT')
    body=arm.collections.new('Body')
    fk=arm.collections.new('Limb FK')
    ik=arm.collections.new('Hand and foot controls')
    poles=arm.collections.new('Pole targets')
    box,diamond,ring=shapes
    for b in arm.bones:
        pb=rig.pose.bones[b.name]
        if b.name.startswith('Pole'):
            poles.assign(b)
            widget(pb,diamond,(.037,)*3,'THEME09')
        elif b.name.startswith('IK_'):
            ik.assign(b)
            widget(pb,box,(.048,.062,.04),'THEME04' if b.name.endswith('.L') else 'THEME03')
        elif b.name=='Carry':
            ik.assign(b)
            widget(pb,box,(.166,.095,.074),'THEME09')
        elif b.name.endswith(('.L','.R')) and not b.name.startswith('Shoulder'):
            fk.assign(b)
            pb.color.palette='THEME04' if b.name.endswith('.L') else 'THEME03'
        else:
            body.assign(b)
            pb.color.palette='THEME05'
            if b.name=='Root':widget(pb,ring,(.414,)*3,'THEME09')
        pb.rotation_mode='XYZ'
    records=[]
    for key,pole,part,end,side in tasks:
        prop='IK '+part+side
        slider(rig,prop,'1 = use the target and pole, 0 = rotate the limb bones directly')
        up=rig.pose.bones['Upper'+part+side]
        lo=rig.pose.bones['Lower'+part+side]
        tip=rig.pose.bones[end+side]
        c=lo.constraints.new('IK')
        c.name='Reach'
        c.target=rig;c.subtarget=key
        c.chain_count=2
        c.use_stretch=False
        c.pole_target=rig;c.pole_subtarget=pole
        c.iterations=120
        orient=tip.constraints.new('COPY_ROTATION')
        orient.target=rig;orient.subtarget=key
        orient.owner_space='POSE';orient.target_space='POSE'
        records.append((up,lo,tip,c,orient,prop))
    # Derive each pole angle from the actual bent bind pose, not a T pose.
    for _ in range(8):
        ctx.view_layer.update()
        changes=[]
        for up,lo,tip,c,orient,prop in records:
            axis=(lo.tail-up.head).normalized()
            start=up.tail-up.head
            target=up.bone.tail_local-up.head
            angle=math.atan2(axis.dot(start.cross(target)),start.dot(target)-start.dot(axis)*target.dot(axis))
            changes.append((c,(c.pole_angle+angle+pi)%(2*pi)-pi))
        for c,alpha in changes:c.pole_angle=alpha
    ctx.view_layer.update()
    for up,lo,tip,c,orient,prop in records:
        drive(rig,c,prop)
        drive(rig,orient,prop)
    ctx.view_layer.update()
    for up,lo,tip,c,orient,prop in records:
        print('CHECK',name,prop,'elbow/knee mm',round((lo.head-lo.bone.head_local).length*1000,3),'wrist/ankle mm',round((tip.head-tip.bone.head_local).length*1000,3),'twist',round(math.degrees((up.matrix.to_quaternion().rotation_difference(up.bone.matrix_local.to_quaternion())).angle),2))
    rig.select_set(False)
    return rig

def main():
    shapes=widgets()
    B.ops.object.select_all(action='DESELECT')
    rigs=[]
    for obj in list(ctx.scene.objects):
        if obj.name in roster:
            rigs.append(attach(obj,obj.name,shapes))
    assert len(rigs) in [3,9]
    if 'probe' in sys.argv:return
    dest=Path('Rigged')/Path(B.data.filepath).name
    ctx.preferences.filepaths.save_version=0
    first=next(o for o in rigs if o.name.startswith(('Knight','King','Faris','Sultan')))
    ctx.view_layer.objects.active=first
    first.select_set(True)
    B.ops.object.mode_set(mode='POSE')
    for area in ctx.screen.areas:
        if area.type=='VIEW_3D':
            space=area.spaces.active
            space.overlay.show_overlays=True
            space.overlay.show_floor=False
            space.overlay.show_axis_x=False
            space.overlay.show_axis_y=False
            space.overlay.show_relationship_lines=False
            space.overlay.show_extras=False
            space.overlay.show_cursor=False
            space.overlay.show_text=True
            space.region_3d.view_perspective='CAMERA'
            space.region_3d.view_camera_zoom=14
    ctx.scene.render.filepath='//'+dest.stem+'_Pose.png'
    B.ops.wm.save_as_mainfile(filepath=str(dest.resolve()),relative_remap=False)

if __name__=='__main__':main()

