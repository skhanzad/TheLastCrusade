"""Blender (headless): decimate a skinned GLB and export a geometry-only GLB.
Usage: blender -b --factory-startup --python-exit-code 3 -P lod_blender.py -- src.glb out.glb target_tris [prop_boost]
Faces are split into parts (per material, and hand-held props separately) and each part is decimated with its own
ratio so small trims, rivets, weapons and shields keep their silhouette. Weights and UVs are interpolated by
Blender's collapse decimator. The pipeline later transplants the primitives into the original skeleton/materials."""
import bpy, sys, bmesh

args = sys.argv[sys.argv.index('--') + 1:]
src, out, target = args[0], args[1], int(args[2])
prop_boost = float(args[3]) if len(args) > 3 else 1.8
small_boost = 1.5

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src, merge_vertices=True)
objs = list(bpy.context.scene.objects)
mesh = [o for o in objs if o.type == 'MESH' and o.find_armature() is not None]
assert len(mesh) == 1, [o.name for o in objs]
mesh = mesh[0]
arm = mesh.find_armature()
for o in objs:
    if o not in (mesh, arm):
        bpy.data.objects.remove(o, do_unlink=True)
me = mesh.data
tris0 = sum(len(p.vertices) - 2 for p in me.polygons)

# ---- classify faces into parts
vg_name = {g.index: g.name for g in mesh.vertex_groups}
hands = {}
for side in ('L', 'R'):
    if 'Hand.' + side not in arm.data.bones:
        continue   # animals: no hand-held props
    b = arm.data.bones['Hand.' + side]
    hands['Hand.' + side] = arm.matrix_world @ b.head_local
mw = mesh.matrix_world
is_prop = [False] * len(me.vertices)
for v in me.vertices:
    hw = {vg_name[g.group]: g.weight for g in v.groups}
    co = mw @ v.co
    for hn, hp in hands.items():
        if hw.get(hn, 0) > 0.5 and (co - hp).length > 0.14:
            is_prop[v.index] = True
part_of = []
for p in me.polygons:
    prop = all(is_prop[i] for i in p.vertices)
    part_of.append((p.material_index, prop))
parts = sorted(set(part_of))
counts = {k: 0 for k in parts}
for p, k in zip(me.polygons, part_of):
    counts[k] += len(p.vertices) - 2
main_key = max(counts, key=counts.get)


def boost(k):
    if k[1]:
        return prop_boost
    if k != main_key:
        return small_boost
    return 1.0


# solve the base ratio so the total hits the target
lo, hi = 0.0005, 1.0
for _ in range(40):
    r = (lo + hi) / 2
    tot = sum(min(c, max(min(c, 24), c * r * boost(k))) for k, c in counts.items())
    if tot > target:
        hi = r
    else:
        lo = r
ratio = lo
print('PARTS', {str(k): c for k, c in counts.items()}, 'ratio', round(ratio, 4))

# ---- split into objects
bpy.context.view_layer.objects.active = mesh
pieces = []
for k in parts:
    dup = mesh.copy(); dup.data = mesh.data.copy()
    bpy.context.collection.objects.link(dup)
    bm = bmesh.new(); bm.from_mesh(dup.data)
    bm.faces.ensure_lookup_table()
    kill = [f for f, pk in zip(bm.faces, part_of) if pk != k]
    bmesh.ops.delete(bm, geom=kill, context='FACES')
    loose = [v for v in bm.verts if not v.link_faces]
    bmesh.ops.delete(bm, geom=loose, context='VERTS')
    bm.to_mesh(dup.data); bm.free()
    c = counts[k]
    want = min(c, max(min(c, 24), c * ratio * boost(k)))
    if want < c * 0.98:
        mod = dup.modifiers.new('dec', 'DECIMATE')
        mod.decimate_type = 'COLLAPSE'
        mod.use_collapse_triangulate = True
        mod.ratio = want / c
        with bpy.context.temp_override(object=dup, active_object=dup, selected_objects=[dup]):
            bpy.ops.object.modifier_move_to_index(modifier='dec', index=0)
            bpy.ops.object.modifier_apply(modifier='dec')
    else:
        bm = bmesh.new(); bm.from_mesh(dup.data)
        bmesh.ops.triangulate(bm, faces=bm.faces[:])
        bm.to_mesh(dup.data); bm.free()
    pieces.append(dup)
bpy.data.objects.remove(mesh, do_unlink=True)
for o in bpy.context.scene.objects:
    o.select_set(False)
for o in pieces:
    o.select_set(True)
bpy.context.view_layer.objects.active = pieces[0]
bpy.ops.object.join()
mesh = bpy.context.view_layer.objects.active
me = mesh.data
tris1 = sum(len(p.vertices) - 2 for p in me.polygons)
bpy.ops.object.vertex_group_limit_total(group_select_mode='ALL', limit=4)
bpy.ops.object.vertex_group_normalize_all(group_select_mode='ALL', lock_active=False)
print('LOD', src, 'tris', tris0, '->', tris1)
kw = dict(filepath=out, export_format='GLB', export_animations=False, export_skins=True, export_morph=False,
          export_yup=True, export_apply=False, export_tangents=False, export_normals=True, export_texcoords=True,
          export_materials='EXPORT', export_extras=False, use_selection=False)
props = bpy.ops.export_scene.gltf.get_rna_type().properties
for k, v in [('export_vertex_color', 'ACTIVE'), ('export_image_format', 'NONE'), ('export_all_vertex_colors', True),
             ('export_active_vertex_color_when_no_material', True)]:
    if k in props:
        kw[k] = v
bpy.ops.export_scene.gltf(**kw)
print('EXPORTED', out)
