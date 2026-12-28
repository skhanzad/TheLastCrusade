"""Open the saved library and sample each clip on each weighted mesh."""
import bpy
from pathlib import Path
bpy.ops.wm.open_mainfile(filepath=str(Path('Frontier/Kit/Animals.blend').resolve()))
scene=bpy.context.scene
rigs=[obj for obj in scene.objects if obj.type=='ARMATURE']
assert len(rigs)==6
for rig in rigs:
    anim=rig.animation_data
    mesh=next(o for o in scene.objects if o.type=='MESH' and any(getattr(m,'object',None)==rig for m in o.modifiers))
    clips={t.name:t.strips[0].action for t in anim.nla_tracks}
    for t in anim.nla_tracks:t.mute=True
    for k,clip in clips.items():
        anim.action=clip
        states=[]
        for f in (1,5,10,15):
            scene.frame_set(f)
            m=mesh.evaluated_get(bpy.context.evaluated_depsgraph_get())
            states.append([v.co.copy() for v in list(m.data.vertices)[::19]])
        change=max((x-y).length for frame in states[1:] for x,y in zip(states[0],frame))
        print('MOTION',rig.name,k,round(change,3),'m')
        assert .002<change<1.0

