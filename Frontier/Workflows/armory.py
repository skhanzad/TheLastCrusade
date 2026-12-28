"""Render the field engines together at their in-game scale."""
import bpy as B, math
from mathutils import Vector as V
from pathlib import Path
base=Path(__file__).resolve().parents[1]
studio=(base.parent/'Buildings/Workflows/studio.py').read_text('utf-8-sig')
mode='draft'
exec(studio[studio.index('ctx=B.context'):studio.index('data={};items=[]')])
scene.render.resolution_x=2880
scene.render.resolution_y=1200
scene.cycles.samples=16
scene.render.filepath=str(base/'Previews/Siege.png')
camera.data.ortho_scale=36.5
camera.location=V((0,-32,17.5))
camera.rotation_euler=(V((0,0,4.2))-camera.location).to_track_quat('-Z','Y').to_euler()
for n,x,y in [('Ballista',-13,-4),('Mangonel',-7.4,-3.5),('Trebuchet',-.9,1.6),('BatteringRam',5.16,-3.76),('SiegeTower',11.52,1.73),('Ladder',-11.3,4.88)]:
    B.ops.import_scene.gltf(filepath=str(base/'Kit/Siege'/(n+'.glb')))
    items=list(ctx.selected_objects)
    B.ops.object.empty_add()
    par=ctx.object
    for item in items:
        if item.parent is None:item.parent=par
    par.location=V((x,y,0))
    par.rotation_euler.z=-.78
B.ops.render.render(write_still=True)
