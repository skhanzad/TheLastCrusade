"""Blender 5.3: procedural camp tents (single material each, atlas from tent_atlas.py).
blender -b --factory-startup -P proc_tents.py -- <CrusaderPavilion|AyyubidTent> <out.glb> <stats.json> <preview_prefix>
Front (door) faces -Y in Blender = +Z in glTF. Origin at the ground centre. Metres."""
import bpy, bmesh, sys, json, math, random
from mathutils import Vector

a = sys.argv[sys.argv.index('--') + 1:]
NAME, OUT, STATS, PREVIEW = a[0], a[1], a[2], a[3]
WS = OUT.rsplit('/final/', 1)[0] if '/final/' in OUT else OUT.rsplit('\\final\\', 1)[0]
rng = random.Random(7)
bpy.ops.wm.read_factory_settings(use_empty=True)
bm = bmesh.new()
uvl = bm.loops.layers.uv.new('UVMap')

# atlas regions (image rows from the top, as fractions)
WALL = (0.0, 0.45)
ROOF = (0.45, 0.90)
STRIP = (0.90, 1.0)


def img_uv(u, r, region):
    """u in [0,1] across, r in [0,1] down the region (image space) -> Blender UV."""
    top, bot = region
    return (u, 1 - (top + r * (bot - top) * 0.98 + 0.002))


def face(pts, uvs):
    vs = [bm.verts.new(p) for p in pts]
    f = bm.faces.new(vs)
    for l, uv in zip(f.loops, uvs):
        l[uvl].uv = uv
    return f


def strip_uv(kind):
    u0, u1 = {'oak': (0.02, 0.48), 'rope': (0.52, 0.73), 'gold': (0.77, 0.98)}[kind]
    return [img_uv(u0, 0.1, STRIP), img_uv(u1, 0.1, STRIP), img_uv(u1, 0.9, STRIP), img_uv(u0, 0.9, STRIP)]


def beam(p0, p1, w, kind, sides=6):
    """Prism from p0 to p1 (radius w) textured with a strip region."""
    p0, p1 = Vector(p0), Vector(p1)
    d = (p1 - p0).normalized()
    t = d.orthogonal().normalized()
    b = d.cross(t)
    ring = [t * math.cos(k * 2 * math.pi / sides) * w + b * math.sin(k * 2 * math.pi / sides) * w for k in range(sides)]
    uvs = strip_uv(kind)
    for k in range(sides):
        q0, q1 = ring[k], ring[(k + 1) % sides]
        face([p0 + q0, p0 + q1, p1 + q1, p1 + q0], uvs)


def peg_rope(top, ground):
    beam(top, ground, 0.018, 'rope', 3)
    g = Vector(ground)
    beam(g + Vector((0, 0, -0.05)), g + Vector((0, 0, 0.25)), 0.035, 'oak', 4)


def wobble(p, amt):
    return p + Vector((rng.uniform(-amt, amt), rng.uniform(-amt, amt), 0))


def pavilion():
    L, W, Hw, Hr, ridge, over = 6.0, 4.2, 2.1, 4.2, 1.0, 0.18
    # perimeter walls, door gap in the front (-Y) wall
    corners = [(-L / 2, -W / 2), (L / 2, -W / 2), (L / 2, W / 2), (-L / 2, W / 2)]
    per = 2 * (L + W)
    s_acc = 0.0
    door = 0.65
    for i in range(4):
        x0, y0 = corners[i]; x1, y1 = corners[(i + 1) % 4]
        seg = math.hypot(x1 - x0, y1 - y0)
        n = max(2, int(seg / 0.5))
        for k in range(n):
            ta, tb = k / n, (k + 1) / n
            pa = Vector((x0 + (x1 - x0) * ta, y0 + (y1 - y0) * ta, 0))
            pb = Vector((x0 + (x1 - x0) * tb, y0 + (y1 - y0) * tb, 0))
            if i == 0 and abs((pa.x + pb.x) / 2) < door:
                continue  # doorway
            # slight inward sag at mid height between poles
            sag_a = 0.05 * math.sin(math.pi * ta); sag_b = 0.05 * math.sin(math.pi * tb)
            nrm = Vector((-(y1 - y0), x1 - x0, 0)).normalized() * -1  # outward
            ua, ub = (s_acc + seg * ta) / per, (s_acc + seg * tb) / per
            face([pa, pb, pb + Vector((0, 0, Hw)) - nrm * sag_b, pa + Vector((0, 0, Hw)) - nrm * sag_a],
                 [img_uv(ua, 1, WALL), img_uv(ub, 1, WALL), img_uv(ub, 0, WALL), img_uv(ua, 0, WALL)])
        s_acc += seg
    # door flaps tied back (triangles folded outward)
    for sx in (-1, 1):
        x = sx * door
        face([Vector((x, -W / 2, 0)), Vector((x + sx * 0.55, -W / 2 - 0.35, 0.15)), Vector((x, -W / 2, Hw))],
             [img_uv(0.1, 1, WALL), img_uv(0.13, 0.9, WALL), img_uv(0.1, 0, WALL)])
    # roof: eave ring (with overhang) to ridge
    e = [(-L / 2 - over, -W / 2 - over), (L / 2 + over, -W / 2 - over), (L / 2 + over, W / 2 + over), (-L / 2 - over, W / 2 + over)]
    r = [(-ridge, 0), (ridge, 0), (ridge, 0), (-ridge, 0)]
    eper = 2 * (L + W + 4 * over)
    acc = 0.0
    for i in range(4):
        ea, eb = Vector((*e[i], Hw)), Vector((*e[(i + 1) % 4], Hw))
        ra, rb = Vector((*r[i], Hr)), Vector((*r[(i + 1) % 4], Hr))
        seg = (eb - ea).length
        n = max(1, int(seg / 0.6))
        for k in range(n):
            ta, tb = k / n, (k + 1) / n
            pa, pb = ea.lerp(eb, ta), ea.lerp(eb, tb)
            qa, qb = ra.lerp(rb, ta), ra.lerp(rb, tb)
            # mid-slope sag
            ma, mb = pa.lerp(qa, 0.5) - Vector((0, 0, 0.12)), pb.lerp(qb, 0.5) - Vector((0, 0, 0.12))
            ua, ub = (acc + seg * ta) / eper, (acc + seg * tb) / eper
            face([pa, pb, mb, ma], [img_uv(ua, 0.05, ROOF), img_uv(ub, 0.05, ROOF), img_uv(ub, 0.5, ROOF), img_uv(ua, 0.5, ROOF)])
            if (qb - qa).length > 1e-4:
                face([ma, mb, qb, qa], [img_uv(ua, 0.5, ROOF), img_uv(ub, 0.5, ROOF), img_uv(ub, 1, ROOF), img_uv(ua, 1, ROOF)])
            else:
                face([ma, mb, qa], [img_uv(ua, 0.5, ROOF), img_uv(ub, 0.5, ROOF), img_uv((ua + ub) / 2, 1, ROOF)])
        acc += seg
    # scalloped valance hanging from the eave
    acc = 0.0
    for i in range(4):
        ea, eb = Vector((*e[i], Hw)), Vector((*e[(i + 1) % 4], Hw))
        seg = (eb - ea).length
        n = max(2, int(seg / 0.4))
        for k in range(n):
            pa, pb = ea.lerp(eb, k / n), ea.lerp(eb, (k + 1) / n)
            mid = pa.lerp(pb, 0.5) - Vector((0, 0, 0.42))
            ua, ub = (acc + seg * k / n) / eper, (acc + seg * (k + 1) / n) / eper
            face([pa, pb, pb - Vector((0, 0, 0.25)), mid, pa - Vector((0, 0, 0.25))],
                 [img_uv(ua, 0.0, ROOF), img_uv(ub, 0.0, ROOF), img_uv(ub, 0.05, ROOF), img_uv((ua + ub) / 2, 0.06, ROOF), img_uv(ua, 0.05, ROOF)])
        acc += seg
    # poles, finials, pennants
    for sx in (-1, 1):
        beam((sx * ridge, 0, 0), (sx * ridge, 0, Hr + 0.55), 0.07, 'oak', 6)
        beam((sx * ridge, 0, Hr + 0.55), (sx * ridge, 0, Hr + 0.72), 0.06, 'gold', 6)
        top = Vector((sx * ridge, 0, Hr + 0.5))
        face([top, top + Vector((sx * 0.05, 0, -0.32)), top + Vector((sx * 0.75, 0.05, -0.18))],
             [img_uv(0.0, 0.2, WALL), img_uv(0.0, 0.5, WALL), img_uv(0.01, 0.35, WALL)])
    # guy ropes from eave corners and mid-sides
    for (x, y) in e + [(0, -W / 2 - over), (0, W / 2 + over), (-L / 2 - over, 0), (L / 2 + over, 0)]:
        d = Vector((x, y, 0)).normalized()
        if (x, y) in e:
            d = Vector((math.copysign(1, x), math.copysign(1, y), 0)).normalized()
        peg_rope(Vector((x, y, Hw - 0.05)), Vector((x, y, 0)) + d * 1.4)


def round_tent():
    R, Hw, Hr, over, seg = 3.0, 2.0, 4.1, 0.22, 28
    door = (math.radians(-90 - 14), math.radians(-90 + 14))  # front gap facing -Y
    for k in range(seg):
        a0, a1 = 2 * math.pi * k / seg, 2 * math.pi * (k + 1) / seg
        am = (a0 + a1) / 2
        am_n = math.atan2(math.sin(am), math.cos(am))
        p0 = Vector((R * math.cos(a0), R * math.sin(a0), 0)); p1 = Vector((R * math.cos(a1), R * math.sin(a1), 0))
        u0, u1 = k / seg, (k + 1) / seg
        if not (door[0] < am_n < door[1]):
            face([p0, p1, p1 + Vector((0, 0, Hw)), p0 + Vector((0, 0, Hw))],
                 [img_uv(u0, 1, WALL), img_uv(u1, 1, WALL), img_uv(u1, 0, WALL), img_uv(u0, 0, WALL)])
        else:  # door lintel band above the opening
            face([p0 + Vector((0, 0, Hw - 0.25)), p1 + Vector((0, 0, Hw - 0.25)), p1 + Vector((0, 0, Hw)), p0 + Vector((0, 0, Hw))],
                 [img_uv(u0, 0.12, WALL), img_uv(u1, 0.12, WALL), img_uv(u1, 0, WALL), img_uv(u0, 0, WALL)])
        # roof: two rings (sagging cone) to the apex
        e0 = Vector(((R + over) * math.cos(a0), (R + over) * math.sin(a0), Hw - 0.05))
        e1 = Vector(((R + over) * math.cos(a1), (R + over) * math.sin(a1), Hw - 0.05))
        apex = Vector((0, 0, Hr))
        m0 = e0.lerp(apex, 0.5) - Vector((0, 0, 0.15)); m1 = e1.lerp(apex, 0.5) - Vector((0, 0, 0.15))
        face([e0, e1, m1, m0], [img_uv(u0, 0.0, ROOF), img_uv(u1, 0.0, ROOF), img_uv(u1, 0.5, ROOF), img_uv(u0, 0.5, ROOF)])
        face([m0, m1, apex], [img_uv(u0, 0.5, ROOF), img_uv(u1, 0.5, ROOF), img_uv((u0 + u1) / 2, 1, ROOF)])
        # valance with points
        mid = e0.lerp(e1, 0.5) - Vector((0, 0, 0.38))
        face([e0, e1, e1 - Vector((0, 0, 0.22)), mid, e0 - Vector((0, 0, 0.22))],
             [img_uv(u0, 0.0, ROOF), img_uv(u1, 0.0, ROOF), img_uv(u1, 0.04, ROOF), img_uv((u0 + u1) / 2, 0.05, ROOF), img_uv(u0, 0.04, ROOF)])
        if k % 4 == 0:
            d = Vector((math.cos(am), math.sin(am), 0))
            peg_rope(Vector(((R + over) * math.cos(am), (R + over) * math.sin(am), Hw - 0.1)), d * (R + 1.5))
    # door flaps rolled up (two small cylinders above the opening) and the central pole with gold finial
    # the door gap spans whole wall segments: find its edges and hang tied-back flaps there
    ks = [k for k in range(seg) if door[0] < math.atan2(math.sin((k + 0.5) * 2 * math.pi / seg), math.cos((k + 0.5) * 2 * math.pi / seg)) < door[1]]
    for a_, sgn in ((2 * math.pi * min(ks) / seg, -1), (2 * math.pi * (max(ks) + 1) / seg, 1)):
        p = Vector((R * math.cos(a_), R * math.sin(a_), 0))
        tang = Vector((-math.sin(a_), math.cos(a_), 0)) * sgn
        out = Vector((math.cos(a_), math.sin(a_), 0))
        face([p, p + tang * 0.45 + out * 0.35 + Vector((0, 0, 0.1)), p + Vector((0, 0, Hw - 0.25))],
             [img_uv(0.2, 1, WALL), img_uv(0.22, 0.9, WALL), img_uv(0.2, 0.12, WALL)])
    beam((0, 0, 0), (0, 0, Hr + 0.45), 0.08, 'oak', 6)
    beam((0, 0, Hr + 0.45), (0, 0, Hr + 0.7), 0.09, 'gold', 8)


if NAME == 'CrusaderPavilion':
    pavilion(); atlas = 'pavilion'
else:
    round_tent(); atlas = 'roundtent'

me = bpy.data.meshes.new(NAME)
bmesh.ops.triangulate(bm, faces=bm.faces[:])
bm.to_mesh(me); bm.free()
ob = bpy.data.objects.new(NAME, me)
bpy.context.scene.collection.objects.link(ob)
for p in me.polygons:
    p.use_smooth = False
mat = bpy.data.materials.new(NAME)
mat.use_nodes = True
mat.use_backface_culling = False  # thin cloth: double sided
nt = mat.node_tree
bsdf = nt.nodes['Principled BSDF']
tex = nt.nodes.new('ShaderNodeTexImage')
tex.image = bpy.data.images.load(WS + '/foliage/' + atlas + '_atlas.png')
nt.links.new(tex.outputs['Color'], bsdf.inputs['Base Color'])
bsdf.inputs['Roughness'].default_value = 0.9
bsdf.inputs['Metallic'].default_value = 0.0
me.materials.append(mat)

vs = [v.co for v in me.vertices]
mn = Vector((min(v.x for v in vs), min(v.y for v in vs), min(v.z for v in vs)))
mx = Vector((max(v.x for v in vs), max(v.y for v in vs), max(v.z for v in vs)))
size = [round(mx.x - mn.x, 3), round(mx.z - mn.z, 3), round(mx.y - mn.y, 3)]
body = [v for v in vs if v.z > 0.3]
st = {'tris': len(me.polygons), 'size': size,
      'radius': round(max(math.hypot(v.x, v.y) for v in body), 2), 'canopy_radius': round(max(math.hypot(v.x, v.y) for v in vs), 2)}
json.dump(st, open(STATS, 'w'))
print('STATS', NAME, st)
for o in bpy.context.scene.objects:
    o.select_set(o is ob)
bpy.ops.export_scene.gltf(filepath=OUT, export_format='GLB', use_selection=True, export_yup=True, export_apply=True,
                          export_materials='EXPORT', export_image_format='AUTO', export_animations=False)

sc = bpy.context.scene
sc.render.engine = 'BLENDER_EEVEE'
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs[0].default_value = (0.55, 0.62, 0.75, 1)
sun = bpy.data.objects.new('sun', bpy.data.lights.new('sun', 'SUN')); sun.data.energy = 3.5
sun.rotation_euler = (math.radians(50), 0, math.radians(35)); sc.collection.objects.link(sun)
bpy.ops.mesh.primitive_plane_add(size=400)
g = bpy.context.active_object; gm = bpy.data.materials.new('g'); gm.use_nodes = True
gm.node_tree.nodes['Principled BSDF'].inputs['Base Color'].default_value = (0.42, 0.36, 0.26, 1); g.data.materials.append(gm)
bpy.ops.mesh.primitive_cylinder_add(radius=0.25, depth=1.8, location=(size[0] * 0.5 + 1.8, 0, 0.9))
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
target = Vector((0, 0, size[1] * 0.4))
for dist, path, res in [(max(size) * 2.2 + 2, PREVIEW + '_near.png', (640, 640)), (100.0, PREVIEW + '_far100.png', (256, 256))]:
    d = Vector((0.75, -1.0, 0.32)).normalized()
    cam.location = target + d * dist
    cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
