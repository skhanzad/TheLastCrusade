"""Blender: import a GLB, print stats and render 4 workbench views (front=-Y blender (glTF +Z), right, back, top).
blender -b --factory-startup -P inspect_glb.py -- in.glb out_prefix"""
import bpy, sys, math
from mathutils import Vector

argv = sys.argv[sys.argv.index('--') + 1:]
src, out = argv[0], argv[1]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
obs = [o for o in bpy.context.scene.objects if o.type == 'MESH']
for o in obs:
    me = o.data
    print('OBJ', o.name, 'verts', len(me.vertices), 'polys', len(me.polygons), 'loc', tuple(o.location), 'rot', tuple(o.rotation_euler))
    bb = [o.matrix_world @ Vector(c) for c in o.bound_box]
    mn = Vector((min(v.x for v in bb), min(v.y for v in bb), min(v.z for v in bb)))
    mx = Vector((max(v.x for v in bb), max(v.y for v in bb), max(v.z for v in bb)))
    print('BBOX', tuple(round(x, 3) for x in mn), tuple(round(x, 3) for x in mx))
    for m in me.materials:
        print('MAT', m.name, [(n.type, n.image.name if getattr(n, 'image', None) else '', tuple(n.image.size) if getattr(n, 'image', None) else '') for n in m.node_tree.nodes])
sc = bpy.context.scene
sc.render.engine = 'BLENDER_WORKBENCH'
sc.display.shading.light = 'STUDIO'
sc.display.shading.color_type = 'TEXTURE'
sc.render.resolution_x = sc.render.resolution_y = 512
sc.render.film_transparent = False
w = bpy.data.worlds.new('w'); sc.world = w
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam'))
sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'
o = obs[0]
bb = [o.matrix_world @ Vector(c) for c in o.bound_box]
c = sum(bb, Vector()) / 8
size = max((max(v[i] for v in bb) - min(v[i] for v in bb)) for i in range(3))
cam.data.ortho_scale = size * 1.2
for name, d in [('front', Vector((0, -1, 0))), ('right', Vector((1, 0, 0))), ('back', Vector((0, 1, 0))), ('top', Vector((0, 0, 1)))]:
    cam.location = c + d * size * 3
    cam.rotation_euler = (-d).to_track_quat('-Z', 'Y' if name != 'top' else 'Y').to_euler()
    if name == 'top':
        cam.rotation_euler = (0, 0, 0)
    sc.render.filepath = f'{out}_{name}.png'
    bpy.ops.render.render(write_still=True)
