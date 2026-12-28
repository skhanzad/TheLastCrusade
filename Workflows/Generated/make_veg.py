"""Blender 5.3: vegetation props = TRELLIS trunk (largest island of the raw reconstruction, decimated) + a canopy of
alpha-clipped foliage cards (2x2 atlas from foliage.py) with spherical normals, plus a few opaque low-poly core
blobs so the canopy reads solid from RTS distance. Two materials: <Name> (bark, baked by TRELLIS) and
<Name>_Foliage (alphaMode MASK, double sided).

blender -b --factory-startup -P make_veg.py -- <cfg.json>
cfg: name, raw (glb or ""), atlas, height, budget, clumps, card (m), canopy {"from": "trellis"|"ellipsoid",
     "rx","ry","rz","cz"}, cores, out, stats, preview, seed
"""
import bpy, bmesh, sys, json, math, random
from mathutils import Vector, Matrix, Quaternion
from mathutils.kdtree import KDTree

cfg = json.load(open(sys.argv[sys.argv.index('--') + 1]))
NAME = cfg['name']
rng = random.Random(cfg.get('seed', 1))
bpy.ops.wm.read_factory_settings(use_empty=True)
H = cfg['height']
trunk = None
canopy_pts = []

if cfg.get('raw'):
    bpy.ops.import_scene.gltf(filepath=cfg['raw'])
    ob = [o for o in bpy.context.scene.objects if o.type == 'MESH'][0]
    for o in list(bpy.context.scene.objects):
        if o is not ob:
            bpy.data.objects.remove(o)
    ob.parent = None
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    me = ob.data
    bm = bmesh.new(); bm.from_mesh(me)
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-5)  # weld glTF UV-seam splits
    bm.to_mesh(me); bm.free()
    for p_ in me.polygons:
        p_.use_smooth = True
    vs = [v.co for v in me.vertices]
    zmin = min(v.z for v in vs); zmax = max(v.z for v in vs)
    base = [v for v in vs if v.z < zmin + 0.04 * (zmax - zmin)]
    cx = sum(v.x for v in base) / len(base); cy = sum(v.y for v in base) / len(base)
    me.transform(Matrix.Translation((-cx, -cy, -zmin)))
    me.transform(Matrix.Scale(H / (zmax - zmin), 4))
    if cfg.get('yaw'):
        me.transform(Matrix.Rotation(math.radians(cfg['yaw']), 4, 'Z'))
    if cfg.get('mirror'):
        me.transform(Matrix.Scale(-1, 4, (1, 0, 0)))
        me.flip_normals()
    if cfg.get('trunk_squash'):
        me.transform(Matrix.Diagonal((cfg['trunk_squash'][0], cfg['trunk_squash'][0], cfg['trunk_squash'][1], 1)))
    # islands
    bm = bmesh.new(); bm.from_mesh(me); bm.faces.ensure_lookup_table()
    seen = set(); islands = []
    for f in bm.faces:
        if f.index in seen:
            continue
        stack = [f]; isl = []; seen.add(f.index)
        while stack:
            g = stack.pop(); isl.append(g)
            for e in g.edges:
                for h2 in e.link_faces:
                    if h2.index not in seen:
                        seen.add(h2.index); stack.append(h2)
        islands.append(isl)
    islands.sort(key=len, reverse=True)
    keep = set(f.index for f in islands[0])
    # keep other big islands that reach low (secondary trunks/roots)
    for isl in islands[1:]:
        if len(isl) > 0.08 * len(islands[0]):
            keep |= set(f.index for f in isl)
    kill = [f for f in bm.faces if f.index not in keep]
    for f in kill:
        for v in f.verts:
            canopy_pts.append(v.co.copy())
    # the upper part of the kept trunk island also hosts leaves: sample its high vertices as canopy too
    trunk_top = max(v.co.z for f in bm.faces if f.index in keep for v in f.verts)
    bmesh.ops.delete(bm, geom=kill, context='FACES')
    bm.to_mesh(me); bm.free()
    print('VEG islands', len(islands), 'trunk faces', len(me.polygons), 'leaf pts', len(canopy_pts))
    tb = cfg.get('trunk_budget', 2500)
    if len(me.polygons) > tb:
        bm = bmesh.new(); bm.from_mesh(me); bmesh.ops.triangulate(bm, faces=bm.faces[:]); bm.to_mesh(me); bm.free()
        mod = ob.modifiers.new('dec', 'DECIMATE'); mod.ratio = tb / len(me.polygons)
        bpy.ops.object.modifier_apply(modifier='dec')
    for m in me.materials:
        nt = m.node_tree
        for n in nt.nodes:
            if n.type == 'BSDF_PRINCIPLED':
                for l in list(n.inputs['Metallic'].links):
                    nt.links.remove(l)
                n.inputs['Metallic'].default_value = 0.0
        m.name = NAME
        m.use_backface_culling = True
    ob.name = NAME
    me.name = NAME
    trunk = ob

cz = cfg['canopy']
if cz['from'] == 'ellipsoid' or len(canopy_pts) < 50:
    canopy_pts = []
    while len(canopy_pts) < 4000:
        p = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1)))
        if p.length <= 1 and (p.z > -0.45):
            canopy_pts.append(Vector((p.x * cz['rx'], p.y * cz['ry'], cz['cz'] + p.z * cz['rz'])))
    print('VEG ellipsoid canopy')

# canopy: keep the trunk visible below 'clear' x height, pull points toward the centre a little
clear = cfg.get('clear', 0.0) * H
canopy_pts = [p for p in canopy_pts if p.z > clear] or canopy_pts
cc = sum(canopy_pts, Vector()) / len(canopy_pts)
shrink = cfg.get('shrink', 1.0)
canopy_pts = [cc + (p - cc) * shrink for p in canopy_pts]
if cfg.get('canopy_scale'):
    sx, sy, sz = cfg['canopy_scale']
    canopy_pts = [Vector((cc.x + (p.x - cc.x) * sx, cc.y + (p.y - cc.y) * sy, cc.z + (p.z - cc.z) * sz)) for p in canopy_pts]
pts = rng.sample(canopy_pts, min(len(canopy_pts), 6000))
N = cfg['clumps']
chosen = [max(pts, key=lambda p: (p - cc).length)]
d2 = [(p - chosen[0]).length_squared for p in pts]
while len(chosen) < N:
    i = max(range(len(pts)), key=lambda j: d2[j])
    chosen.append(pts[i])
    q = pts[i]
    d2 = [min(d2[j], (pts[j] - q).length_squared) for j in range(len(pts))]

fol = bpy.data.meshes.new(NAME + '_Foliage')
bm = bmesh.new()
uvl = bm.loops.layers.uv.new('UVMap')
normals = []  # per loop, in creation order
S = cfg['card']


def quad(center, nrm, size, tile, flip, spin):
    t = nrm.orthogonal().normalized()
    t = Quaternion(nrm, spin) @ t
    b = nrm.cross(t).normalized()
    hs = size * 0.5
    corners = [center + (-t - b) * hs, center + (t - b) * hs, center + (t + b) * hs, center + (-t + b) * hs]
    vs = [bm.verts.new(c) for c in corners]
    f = bm.faces.new(vs)
    u0, v0 = (tile % 2) * 0.5, (tile // 2) * 0.5
    uv = [(0.01, 0.01), (0.49, 0.01), (0.49, 0.49), (0.01, 0.49)]
    if flip:
        uv = [uv[1], uv[0], uv[3], uv[2]]
    for l, (u, v) in zip(f.loops, uv):
        l[uvl].uv = (u0 + u, 1 - (v0 + v))
    return f


faces_n = []
for p in chosen:
    out = (p - cc)
    out = out.normalized() if out.length > 1e-4 else Vector((0, 0, 1))
    out = (out + Vector((0, 0, 0.35))).normalized()
    center = p - out * S * 0.1
    size = S * rng.uniform(0.8, 1.25)
    for k in range(2):
        axis = out.orthogonal().normalized()
        tilt = rng.uniform(-0.6, 0.6) + (0 if k == 0 else math.radians(rng.uniform(55, 90)))
        n = (Quaternion(axis, tilt) @ out).normalized()
        f = quad(center, n, size, rng.randrange(4), rng.random() < 0.5, rng.uniform(0, math.tau))
        faces_n.append((f, out))

# opaque core blobs (k-means of canopy points), uv'd into the dense centre of tile 0
K = cfg.get('cores', 0)
if K:
    cents = rng.sample(pts, K)
    for _ in range(8):
        groups = [[] for _ in range(K)]
        for p in pts[::3]:
            j = min(range(K), key=lambda i: (p - cents[i]).length_squared)
            groups[j].append(p)
        cents = [sum(g, Vector()) / len(g) if g else cents[i] for i, g in enumerate(groups)]
    for c, g in zip(cents, groups):
        if len(g) < 10:
            continue
        ext = Vector([max(abs(q[i] - c[i]) for q in g) for i in range(3)]) * cfg.get('core_scale', 0.55)
        res = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=1.0)
        for v in res['verts']:
            v.co = Vector((c.x + v.co.x * ext.x, c.y + v.co.y * ext.y, c.z + v.co.z * ext.z))
        cf = set(f for v in res['verts'] for f in v.link_faces)
        for f in cf:
            for l in f.loops:
                cu, cv = cfg.get('core_uv', (0.25, 0.25))
                l[uvl].uv = (cu + rng.uniform(-0.002, 0.002), 1 - (cv + rng.uniform(-0.002, 0.002)))
            faces_n.append((f, None))
bm.to_mesh(fol)
# custom normals: spherical from canopy centre (soft, volumetric shading)
fol.update()
loop_normals = [None] * len(fol.loops)
for poly in fol.polygons:
    for li in poly.loop_indices:
        v = fol.vertices[fol.loops[li].vertex_index].co
        n = (v - cc)
        n = Vector((n.x, n.y, n.z * 0.8 + 0.25 * n.length)).normalized() if n.length > 1e-4 else Vector((0, 0, 1))
        loop_normals[li] = n
fol.normals_split_custom_set(loop_normals)
bm.free()
fob = bpy.data.objects.new(NAME + '_Foliage', fol)
bpy.context.scene.collection.objects.link(fob)

# foliage material: atlas, alpha clip (glTF MASK via Math ROUND), double sided
mat = bpy.data.materials.new(NAME + '_Foliage')
mat.use_nodes = True
mat.use_backface_culling = False
nt = mat.node_tree
bsdf = nt.nodes['Principled BSDF']
img = bpy.data.images.load(cfg['atlas'])
tex = nt.nodes.new('ShaderNodeTexImage'); tex.image = img
nt.links.new(tex.outputs['Color'], bsdf.inputs['Base Color'])
rnd = nt.nodes.new('ShaderNodeMath'); rnd.operation = 'ROUND'
nt.links.new(tex.outputs['Alpha'], rnd.inputs[0])
nt.links.new(rnd.outputs[0], bsdf.inputs['Alpha'])
bsdf.inputs['Roughness'].default_value = 0.85
bsdf.inputs['Metallic'].default_value = 0.0
try:
    mat.surface_render_method = 'DITHERED'
except Exception:
    pass
fol.materials.append(mat)

objs = [fob] + ([trunk] if trunk else [])
for o in bpy.context.scene.objects:
    o.select_set(o in objs)
bpy.context.view_layer.objects.active = trunk or fob
if trunk:
    bpy.ops.object.join()
final = bpy.context.view_layer.objects.active
final.name = NAME
fm = final.data
zs = [v.co.z for v in fm.vertices]
fm.transform(Matrix.Translation((0, 0, -min(zs))))
fm.transform(Matrix.Scale(H / (max(zs) - min(zs)), 4))
fm.update()

# stats + export
vs = [final.matrix_world @ v.co for v in fm.vertices]
tris = sum(len(p.vertices) - 2 for p in fm.polygons)
mn = Vector((min(v.x for v in vs), min(v.y for v in vs), min(v.z for v in vs)))
mx = Vector((max(v.x for v in vs), max(v.y for v in vs), max(v.z for v in vs)))
size = [round(mx.x - mn.x, 3), round(mx.z - mn.z, 3), round(mx.y - mn.y, 3)]
low = [v for v in vs if v.z < 1.0]
radius = max(math.hypot(v.x, v.y) for v in low) if low else 0.3
if not trunk:
    radius = max(math.hypot(v.x, v.y) for v in vs) * 0.6
st = {'tris': tris, 'size': size, 'radius': round(min(radius, 0.9 if trunk else radius), 2),
      'canopy_radius': round(max(math.hypot(v.x, v.y) for v in vs), 2), 'materials': len(fm.materials)}
json.dump(st, open(cfg['stats'], 'w'))
print('STATS', NAME, st)
bpy.ops.object.select_all(action='DESELECT'); final.select_set(True)
bpy.ops.export_scene.gltf(filepath=cfg['out'], export_format='GLB', use_selection=True, export_yup=True,
                          export_apply=True, export_materials='EXPORT', export_image_format='AUTO',
                          export_normals=True, export_texcoords=True, export_animations=False)

# previews (same rig as finish_props.py)
sc = bpy.context.scene
sc.render.engine = 'BLENDER_EEVEE'
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs[0].default_value = (0.55, 0.62, 0.75, 1)
sun = bpy.data.objects.new('sun', bpy.data.lights.new('sun', 'SUN')); sun.data.energy = 3.5
sun.rotation_euler = (math.radians(50), 0, math.radians(35)); sc.collection.objects.link(sun)
bpy.ops.mesh.primitive_plane_add(size=400)
g = bpy.context.active_object; gm = bpy.data.materials.new('g'); gm.use_nodes = True
gm.node_tree.nodes['Principled BSDF'].inputs['Base Color'].default_value = (0.42, 0.36, 0.26, 1); g.data.materials.append(gm)
bpy.ops.mesh.primitive_cylinder_add(radius=0.25, depth=1.8, location=(max(size[0], size[2]) * 0.5 + 1.0, 0, 0.9))
man = bpy.context.active_object; mm = bpy.data.materials.new('m'); mm.use_nodes = True
mm.node_tree.nodes['Principled BSDF'].inputs['Base Color'].default_value = (0.6, 0.05, 0.05, 1); man.data.materials.append(mm)
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
target = Vector((0, 0, size[1] * 0.45))


def shoot(dist, path, res, elev=0.32):
    d = Vector((0.75, -1.0, elev)).normalized()
    cam.location = target + d * dist
    cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


shoot(max(size) * 2.4 + 2, cfg['preview'] + '_near.png', (640, 640))
shoot(60.0, cfg['preview'] + '_far60.png', (256, 256), 0.35)
