"""Import each GLB in isolation and test the skin and skeleton in Blender."""
from pathlib import Path
import bpy as B
import numpy as np
import json, sys

def coords(obj):
    mesh=obj.evaluated_get(B.context.evaluated_depsgraph_get()).data
    p=np.empty(3*len(mesh.vertices),np.float32)
    mesh.vertices.foreach_get('co',p)
    return p.reshape(-1,3)

roster_path=Path('Workflows/Rigging/bind_pose.json')
if '--roster' in sys.argv:
    roster_path=Path(sys.argv[sys.argv.index('--roster')+1])
roster=json.loads(roster_path.read_text())
assert len(roster)==12
for name,bones in roster.items():
    B.ops.wm.read_factory_settings(use_empty=True)
    path=Path('Rigged','Units',name+'.glb').resolve()
    assert 'FINISHED' in B.ops.import_scene.gltf(filepath=str(path))
    objects=B.context.scene.objects
    arm,=[o for o in objects if o.type=='ARMATURE']
    # Blender may also create an icosphere widget for leaf bones.
    obj,=[o for o in objects if o.type=='MESH' and o.name==name]
    assert obj.find_armature()==arm
    assert len(arm.data.bones)==len(bones)==23
    for key,parent,_,_ in bones:
        par=arm.data.bones[key].parent
        assert (par.name if par else None)==parent
    textures=[i for i in B.data.images if i.source=='FILE']
    assert textures and all(i.packed_file and min(i.size)>0 for i in textures)
    assert all(1<=len(v.groups)<=4 and abs(sum(g.weight for g in v.groups)-1)<1e-5 for v in obj.data.vertices)
    rest=coords(obj)
    for key in ('Head','UpperArm.L','UpperArm.R','UpperLeg.L','UpperLeg.R'):
        p=arm.pose.bones[key]
        p.rotation_mode='XYZ'
        p.rotation_euler.x=.25
        B.context.view_layer.update()
        delta=np.linalg.norm(coords(obj)-rest,axis=1)
        assert np.isfinite(delta).all() and (delta>.005).sum()>200,(name,key)
        p.rotation_euler.x=0
    B.context.view_layer.update()
    assert np.max(np.abs(coords(obj)-rest))<1e-5
    print('PASS',name,len(rest),'vertices')
