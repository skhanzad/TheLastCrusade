"""Blender 5.3 finishing for TRELLIS/Pixal3D prop GLBs.
blender -b --factory-startup -P finish_props.py -- <Name> <raw.glb> <h|w> <metres> <budget> <category> <out.glb> <stats.json> <preview_prefix>

- upright (raw output is already Y-up/Z-up-in-Blender), floaters removed for solid props
- yaw: rectangular props (house/tent/farm) are turned so their footprint's minimum-area rectangle is axis aligned,
  keeping the side that faced the reference camera (glTF +Z, Blender -Y) as the front
- origin at the base centre (trees: trunk base), real-world scale from the rule (height or largest footprint side)
- decimated to the budget if needed, metallic forced to 0, textures <= 1024, single material
- exports GLB (+Y up, +Z forward) and writes stats (tris, size [x, y, z] in glTF axes, radius)
- renders a 3/4 preview with a 1.8 m figure and a far (100 m) preview
"""
import bpy, bmesh, sys, json, math
from mathutils import Vector, Matrix

a = sys.argv[sys.argv.index('--') + 1:]
NAME, SRC, RULE, METRES, BUDGET, CAT, OUT, STATS, PREVIEW = a[0], a[1], a[2], float(a[3]), int(a[4]), a[5], a[6], a[7], a[8]
YAW_EXTRA = float(a[9]) if len(a) > 9 else 0.0  # manual extra yaw (degrees) if the auto front is wrong
SOLID = CAT not in ('tree', 'shrub')
RECT = CAT in ('house', 'tent', 'farm', 'misc')

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)
meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
for o in bpy.context.scene.objects:
    o.select_set(o in meshes)
bpy.context.view_layer.objects.active = meshes[0]
if len(meshes) > 1:
    bpy.ops.object.join()
ob = bpy.context.view_layer.objects.active
for o in list(bpy.context.scene.objects):
    if o is not ob and o.type != 'MESH':
        bpy.data.objects.remove(o)
ob.parent = None
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
me = ob.data
# glTF import splits vertices at UV seams: weld them so connectivity islands are real geometric islands
bm = bmesh.new(); bm.from_mesh(me)
bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-5)
bm.to_mesh(me); bm.free()
for p_ in me.polygons:
    p_.use_smooth = True

# ---- remove floaters (islands < 1.5 % of faces) on solid props
if SOLID:
    bm = bmesh.new(); bm.from_mesh(me)
    bm.faces.ensure_lookup_table()
    seen = set(); islands = []
    for f in bm.faces:
        if f.index in seen:
            continue
        stack = [f]; isl = []
        seen.add(f.index)
        while stack:
            g = stack.pop(); isl.append(g)
            for e in g.edges:
                for h in e.link_faces:
                    if h.index not in seen:
                        seen.add(h.index); stack.append(h)
        islands.append(isl)
    total = len(bm.faces)
    kill = [f for isl in islands if len(isl) < 0.015 * total for f in isl]
    if kill:
        bmesh.ops.delete(bm, geom=kill, context='FACES')
    print('ISLANDS', len(islands), 'removed faces', len(kill))
    bm.to_mesh(me); bm.free()

verts = [v.co.copy() for v in me.vertices]


def bbox(vs):
    return (Vector((min(v.x for v in vs), min(v.y for v in vs), min(v.z for v in vs))),
            Vector((max(v.x for v in vs), max(v.y for v in vs), max(v.z for v in vs))))


# ---- yaw alignment via minimum-area rectangle of the footprint hull
def hull2d(pts):
    pts = sorted(set(pts))
    if len(pts) < 3:
        return pts
    def cross(o, a, b):
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])
    lo, hi = [], []
    for p in pts:
        while len(lo) >= 2 and cross(lo[-2], lo[-1], p) <= 0:
            lo.pop()
        lo.append(p)
    for p in reversed(pts):
        while len(hi) >= 2 and cross(hi[-2], hi[-1], p) <= 0:
            hi.pop()
        hi.append(p)
    return lo[:-1] + hi[:-1]


yaw = 0.0
if RECT:
    zmin = min(v.z for v in verts); zmax = max(v.z for v in verts)
    low = [(round(v.x, 4), round(v.y, 4)) for v in verts if v.z < zmin + 0.6 * (zmax - zmin)]
    h = hull2d(low)
    best = None
    for i in range(len(h)):
        x0, y0 = h[i]; x1, y1 = h[(i + 1) % len(h)]
        ang = math.atan2(y1 - y0, x1 - x0)
        c, s = math.cos(-ang), math.sin(-ang)
        xs = [c * x - s * y for x, y in h]; ys = [s * x + c * y for x, y in h]
        area = (max(xs) - min(xs)) * (max(ys) - min(ys))
        if best is None or area < best[0]:
            best = (area, ang)
    ang = best[1]
    # equivalent rotations every 90 deg: take the one closest to zero (front stays toward -Y)
    yaw = -((ang + math.pi / 4) % (math.pi / 2) - math.pi / 4)
yaw += math.radians(YAW_EXTRA)
R = Matrix.Rotation(yaw, 4, 'Z')
me.transform(R)
verts = [v.co.copy() for v in me.vertices]
mn, mx = bbox(verts)

# ---- origin: base centre
if CAT in ('tree', 'shrub'):
    base = [v for v in verts if v.z < mn.z + 0.04 * (mx.z - mn.z)]
    cx = sum(v.x for v in base) / len(base); cy = sum(v.y for v in base) / len(base)
    if CAT == 'shrub':
        cx, cy = (mn.x + mx.x) / 2, (mn.y + mx.y) / 2
else:
    cx, cy = (mn.x + mx.x) / 2, (mn.y + mx.y) / 2
me.transform(Matrix.Translation((-cx, -cy, -mn.z)))
verts = [v.co.copy() for v in me.vertices]
mn, mx = bbox(verts)
dims = mx - mn
cur = dims.z if RULE == 'h' else max(dims.x, dims.y)
k = METRES / cur
me.transform(Matrix.Scale(k, 4))
me.update()

# ---- triangulate + decimate to budget
bm = bmesh.new(); bm.from_mesh(me)
bmesh.ops.triangulate(bm, faces=bm.faces[:])
bm.to_mesh(me); bm.free()
tris = len(me.polygons)
if tris > BUDGET:
    mod = ob.modifiers.new('dec', 'DECIMATE')
    mod.ratio = BUDGET / tris * 0.98
    mod.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier='dec')
tris = len(me.polygons)

# ---- material: single, metallic 0, textures <= 1024
for slot in ob.material_slots[1:]:
    pass
mats = [m for m in me.materials if m]
for m in mats:
    m.use_backface_culling = SOLID
    nt = m.node_tree
    for n in nt.nodes:
        if n.type == 'BSDF_PRINCIPLED':
            for l in list(n.inputs['Metallic'].links):
                nt.links.remove(l)
            n.inputs['Metallic'].default_value = 0.0
        if n.type == 'TEX_IMAGE' and n.image and max(n.image.size) > 1024:
            n.image.scale(1024, 1024)
    m.name = NAME
me.name = NAME
ob.name = NAME

# ---- stats (glTF axes: x, y=up, z=forward)
verts = [ob.matrix_world @ v.co for v in me.vertices]
mn, mx = bbox(verts)
size = [round(mx.x - mn.x, 3), round(mx.z - mn.z, 3), round(mx.y - mn.y, 3)]
ground = [v for v in verts if v.z < (1.0 if CAT in ('tree',) else 1.5)]
radius = max(math.hypot(v.x, v.y) for v in ground) if ground else 0.5
canopy = max(math.hypot(v.x, v.y) for v in verts)
st = {'tris': tris, 'size': size, 'radius': round(radius, 2), 'canopy_radius': round(canopy, 2), 'yaw_deg': round(math.degrees(yaw), 1)}
json.dump(st, open(STATS, 'w'))
print('STATS', NAME, st)

bpy.ops.object.select_all(action='DESELECT')
ob.select_set(True)
bpy.ops.export_scene.gltf(filepath=OUT, export_format='GLB', use_selection=True, export_yup=True, export_apply=True,
                          export_materials='EXPORT', export_image_format='AUTO', export_normals=True,
                          export_texcoords=True, export_animations=False)

# ---- previews
sc = bpy.context.scene
try:
    sc.render.engine = 'BLENDER_EEVEE'
except Exception:
    sc.render.engine = 'BLENDER_WORKBENCH'
w = bpy.data.worlds.new('w'); sc.world = w
w.use_nodes = True
bg = w.node_tree.nodes.get('Background')
if bg:
    bg.inputs[0].default_value = (0.55, 0.62, 0.75, 1); bg.inputs[1].default_value = 0.9
sun = bpy.data.objects.new('sun', bpy.data.lights.new('sun', 'SUN'))
sun.data.energy = 3.5
sun.rotation_euler = (math.radians(50), 0, math.radians(35))
sc.collection.objects.link(sun)
bpy.ops.mesh.primitive_plane_add(size=400, location=(0, 0, 0))
gp = bpy.context.active_object
gm = bpy.data.materials.new('g'); gm.use_nodes = True
gm.node_tree.nodes['Principled BSDF'].inputs['Base Color'].default_value = (0.42, 0.36, 0.26, 1)
gp.data.materials.append(gm)
bpy.ops.mesh.primitive_cylinder_add(radius=0.25, depth=1.8, location=(max(size[0], size[2]) * 0.5 + 1.0, 0, 0.9))
man = bpy.context.active_object
mm = bpy.data.materials.new('m'); mm.use_nodes = True
mm.node_tree.nodes['Principled BSDF'].inputs['Base Color'].default_value = (0.6, 0.05, 0.05, 1)
man.data.materials.append(mm)
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam'))
sc.collection.objects.link(cam); sc.camera = cam
cam.data.lens = 50
H = max(size)
target = Vector((0, 0, size[1] * 0.45))


def shoot(dist, path, res, elev=0.32):
    d = Vector((0.75, -1.0, elev)).normalized()
    cam.location = target + d * dist
    cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


shoot(H * 2.4 + 2, PREVIEW + '_near.png', (640, 640))
shoot(100.0, PREVIEW + '_far100.png', (256, 256), 0.25)
