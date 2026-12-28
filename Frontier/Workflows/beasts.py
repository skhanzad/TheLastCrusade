"""Preview the imported rigs in Blender and build an editable packed library."""
import bpy as B, math
from mathutils import Vector as V
from pathlib import Path
base=Path(__file__).resolve().parents[1]
studio=(base.parent/'Buildings/Workflows/studio.py').read_text('utf-8-sig')
mode='draft'
exec(studio[studio.index('ctx=B.context'):studio.index('data={};items=[]')])
ctx.preferences.filepaths.save_version=0
scene.render.resolution_x=3200
scene.render.resolution_y=610
scene.cycles.samples=16
scene.render.filepath=str(base/'Previews/Animals.png')
scene.frame_end=88
camera.data.ortho_scale=17.6
camera.location=V((0,-16,3.9))
camera.rotation_euler=(V((0,0,1.15))-camera.location).to_track_quat('-Z','Y').to_euler()
for n,x in zip(['Destrier','Courser','Camel','Ox','Sheep','Goat'],[-6.86,-3.31,.07,3.30,5.92,7.67]):
    B.ops.import_scene.gltf(filepath=str(base/'Kit/Animals'/(n+'.glb')))
    arm=next(o for o in ctx.selected_objects if o.type=='ARMATURE')
    arm.name=n+' rig'
    print(n,len(arm.data.bones),[t.name for t in arm.animation_data.nla_tracks])
    assert len(arm.data.bones)==(27 if n in ['Destrier','Courser'] else 24)
    if n in ['Destrier','Courser']:assert 'RiderSocket' in arm.data.bones
    arm.location.x=x
    arm.rotation_mode='XYZ'
    arm.rotation_euler.z=-1.14
scene.frame_set(12)
ctx.view_layer.update()
B.ops.file.pack_all()
B.ops.wm.save_as_mainfile(filepath=str(base/'Kit/Animals.blend'))
B.ops.render.render(write_still=True)

