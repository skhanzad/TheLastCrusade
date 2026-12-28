"""Blender import and packed scene regression checks, run from project root."""
import bpy as B,json
from pathlib import Path
from mathutils import Vector
root=Path('Buildings').resolve()
for faction in ('Crusaders','Sultanate'):
    index=json.loads((root/(faction+'.json')).read_text())
    units=(root.parent/('Sultanate' if faction=='Sultanate' else '')/'Units')
    assert set(index)=={p.stem for p in units.glob('*.glb')}
    assert len(index)==len(set(e['file'] for e in index.values()))==12
    B.ops.wm.open_mainfile(filepath=str(root/(faction+'.blend')))
    sc=B.context.scene
    assert sum(o.type=='CAMERA' for o in sc.objects)==13
    assert all(i.packed_file for i in B.data.images if i.source=='FILE')
    for unit,entry in index.items():
        assert sc.objects[entry['name']]['Associated unit']==unit
    for unit,entry in index.items():
        B.ops.wm.read_factory_settings(use_empty=True)
        B.ops.import_scene.gltf(filepath=str(root/entry['file']))
        obj,=[o for o in B.context.scene.objects if o.type=='MESH']
        assert obj.name==entry['name']
        bounds=[obj.matrix_world@Vector(pt) for pt in obj.bound_box]
        lo=[min(p[j] for p in bounds) for j in range(3)]
        hi=[max(p[j] for p in bounds) for j in range(3)]
        assert abs(lo[2])<.001 and abs(hi[2]-entry['height'])<.015,(unit,lo,hi,entry)
        assert obj.data.uv_layers and len(obj.data.polygons)>1000
        assert len(B.data.images)>=4 and all(i.packed_file and i.size[0]>0 for i in B.data.images if i.source=='FILE')
        over=max(max(hi[j],-lo[j])-entry['footprint'][j]/2 for j in range(2))
        print('PASS',unit,obj.name,len(obj.data.polygons),'overhang',round(over,3),flush=True)

