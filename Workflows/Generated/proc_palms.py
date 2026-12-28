"""Blender 5.3: procedural date palms and reed clumps (P2) from palm_atlas.py atlases.
DatePalm_A (10 m, slight lean), DatePalm_B (7.5 m, strong lean), Reeds_A (2.2 m bulrush clump).
Trunk: Bark prisms along a curved spine (opaque). Fronds: V-folded strips with alpha-clipped atlas (glTF MASK via ROUND,
double sided) and soft up/outward custom normals. Front -Y (Blender) = +Z glTF, origin at the trunk base.
blender -b --factory-startup -P proc_palms.py -- <Name> <out.glb> <stats.json> <preview_prefix>"""
import bpy, bmesh, sys, json, math, random
from mathutils import Vector, Matrix

a = sys.argv[sys.argv.index('--') + 1:]
NAME, OUT, STATS, PREVIEW = a[0], a[1], a[2], a[3]
ROOT = 'D:/myGame/TheLastCrusade'
BARK = ROOT + '/Crusade/assets/ground/Bark.png'
PALM = ROOT + '/Workflows/Generated/foliage/palm_atlas.png'
REED = ROOT + '/Workflows/Generated/foliage/reed_atlas.png'
CFG = {'DatePalm_A': dict(h=10.0, lean=0.9, fronds=24, dry=9, flen=4.4, seed=11),
       'DatePalm_B': dict(h=7.5, lean=1.8, fronds=20, dry=7, flen=3.8, seed=23),
       'Reeds_A': dict(h=2.2, cards=22, radius=0.85, seed=37)}[NAME]
rng = random.Random(CFG['seed'])
bpy.ops.wm.read_factory_settings(use_empty=True)
UP = Vector((0, 0, 1))


def new_mesh():
    bm = bmesh.new()
    return bm, bm.loops.layers.uv.new('UVMap')


def make_mat(name, img_path, clip):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes['Principled BSDF']
    tex = nt.nodes.new('ShaderNodeTexImage'); tex.image = bpy.data.images.load(img_path, check_existing=True)
    nt.links.new(tex.outputs['Color'], bsdf.inputs['Base Color'])
    bsdf.inputs['Roughness'].default_value = 0.85 if clip else 0.9
    bsdf.inputs['Metallic'].default_value = 0.0
    if clip:
        rnd = nt.nodes.new('ShaderNodeMath'); rnd.operation = 'ROUND'
        nt.links.new(tex.outputs['Alpha'], rnd.inputs[0])
        nt.links.new(rnd.outputs[0], bsdf.inputs['Alpha'])
        m.use_backface_culling = False
        try:
            m.surface_render_method = 'DITHERED'
        except Exception:
            pass
    else:
        m.use_backface_culling = True
    return m


def finish_obj(bm, name, normals_fn=None):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me); bm.free()
    if normals_fn:
        me.update()
        ln = [None] * len(me.loops)
        for p in me.polygons:
            for li in p.loop_indices:
                ln[li] = normals_fn(me.vertices[me.loops[li].vertex_index].co)
        me.normals_split_custom_set(ln)
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def spine(t, h, lean, yaw):
    return Vector((lean * t ** 1.7 * math.cos(yaw), lean * t ** 1.7 * math.sin(yaw), h * t))


def palm():
    h, lean, yaw = CFG['h'], CFG['lean'], rng.uniform(0, 2 * math.pi)
    bm, uvl = new_mesh()
    seg, sides = 10, 8
    rings = []
    for i in range(seg + 1):
        t = i / seg
        c = spine(t, h * 0.97, lean, yaw)
        r = 0.24 * (1 - 0.2 * t) + 0.16 * max(0, 1 - t * 6) ** 2 + (0.08 if i == seg else 0)
        ring = []
        for k in range(sides + 1):
            th = 2 * math.pi * k / sides
            v = bm.verts.new(c + Vector((math.cos(th) * r, math.sin(th) * r, 0)))
            ring.append((v, k / sides * 2.0, c.z / 1.2))
        rings.append(ring)
    for i in range(seg):
        for k in range(sides):
            q = [rings[i][k], rings[i][k + 1], rings[i + 1][k + 1], rings[i + 1][k]]
            f = bm.faces.new([x[0] for x in q])
            for l, x in zip(f.loops, q):
                l[uvl].uv = (x[1], x[2])
            f.smooth = True
    trunk = finish_obj(bm, NAME)
    trunk.data.materials.append(make_mat(NAME, BARK, False))
    top = spine(1.0, h * 0.97, lean, yaw)

    bm, uvl = new_mesh()
    ga = math.pi * (3 - math.sqrt(5))
    fronds = []
    for i in range(CFG['fronds']):
        q = i / (CFG['fronds'] - 1)
        fronds.append((ga * i + rng.uniform(-0.2, 0.2), math.radians(60 - 85 * q + rng.uniform(-8, 8)),
                       CFG['flen'] * rng.uniform(0.85, 1.05) * (0.8 + 0.2 * q), 0.0, 0.0))
    for i in range(CFG['dry']):
        fronds.append((rng.uniform(0, 2 * math.pi), math.radians(rng.uniform(-78, -55)), CFG['flen'] * 0.62, 0.5, -0.35))
    for phi, el, L, u0, z0 in fronds:
        dh = Vector((math.cos(phi), math.sin(phi), 0))
        droop = 0.10 if u0 == 0 else 0.02
        n = 8
        pts = []
        for k in range(n + 1):
            s = k / n
            d = L * s
            pts.append(top + Vector((0, 0, z0)) + dh * (d * math.cos(el)) + UP * (d * math.sin(el) - droop * d * d))
        rows = []
        for k in range(n + 1):
            s = k / n
            T = (pts[min(k + 1, n)] - pts[max(k - 1, 0)]).normalized()
            side = T.cross(UP)
            side = side.normalized() if side.length > 1e-4 else dh.cross(UP).normalized()
            N = side.cross(T).normalized()
            hw = 0.25 * L * (math.sin(math.pi * (0.06 + 0.94 * s)) ** 0.6 if s > 0 else 0.15)
            fold = 0.35 if u0 == 0 else -0.25
            vl = bm.verts.new(pts[k] - side * hw + N * hw * fold)
            vc = bm.verts.new(pts[k])
            vr = bm.verts.new(pts[k] + side * hw + N * hw * fold)
            rows.append((vl, vc, vr, s))
        for k in range(n):
            (l0, c0, r0, s0), (l1, c1, r1, s1) = rows[k], rows[k + 1]
            for quad, us in (((l0, c0, c1, l1), (0.0, 0.25, 0.25, 0.0)), ((c0, r0, r1, c1), (0.25, 0.5, 0.5, 0.25))):
                f = bm.faces.new(quad)
                vs = (s0, s0, s1, s1)
                for l, uu, vv in zip(f.loops, us, vs):
                    l[uvl].uv = (u0 + uu, 0.003 + vv * 0.994)
    crown = top.copy()

    def nrm(co):
        r = co - crown
        r.z = 0
        return (r.normalized() * 0.55 + UP * 0.85).normalized() if r.length > 1e-4 else UP

    fol = finish_obj(bm, NAME + '_Foliage', nrm)
    fol.data.materials.append(make_mat(NAME + '_Foliage', PALM, True))
    return [trunk, fol], 0.4


def reeds():
    bm, uvl = new_mesh()
    for i in range(CFG['cards']):
        r = CFG['radius'] * math.sqrt(rng.uniform(0, 1))
        th = rng.uniform(0, 2 * math.pi)
        base = Vector((r * math.cos(th), r * math.sin(th), -0.02))
        hh = CFG['h'] * rng.uniform(0.7, 1.0)
        w = hh * 0.42
        yaw = rng.uniform(0, math.pi)
        sx = Vector((math.cos(yaw), math.sin(yaw), 0)) * (w / 2)
        tilt = Vector((math.cos(th), math.sin(th), 0)) * (r / CFG['radius']) * 0.22 * hh
        tl = base + UP * hh + tilt
        vs = [bm.verts.new(base - sx), bm.verts.new(base + sx), bm.verts.new(tl + sx), bm.verts.new(tl - sx)]
        f = bm.faces.new(vs)
        u0 = rng.choice((0.0, 0.0, 1.0))  # some cards mirrored for variety
        for l, uv in zip(f.loops, ((u0, 0.003), (1 - u0, 0.003), (1 - u0, 0.997), (u0, 0.997))):
            l[uvl].uv = uv

    def nrm(co):
        rr = Vector((co.x, co.y, 0))
        return (rr.normalized() * 0.5 + UP * 0.9).normalized() if rr.length > 1e-4 else UP

    fol = finish_obj(bm, NAME + '_Foliage', nrm)
    fol.data.materials.append(make_mat(NAME + '_Foliage', REED, True))
    return [fol], None


objs, trunk_r = palm() if NAME.startswith('DatePalm') else reeds()
for o in bpy.context.scene.objects:
    o.select_set(o in objs)
bpy.context.view_layer.objects.active = objs[0]
if len(objs) > 1:
    bpy.ops.object.join()
final = bpy.context.view_layer.objects.active
final.name = NAME
fm = final.data
zs = [v.co.z for v in fm.vertices]
fm.transform(Matrix.Translation((0, 0, -min(zs))))
fm.update()
vs = [v.co for v in fm.vertices]
tris = sum(len(p.vertices) - 2 for p in fm.polygons)
mn = Vector((min(v.x for v in vs), min(v.y for v in vs), min(v.z for v in vs)))
mx = Vector((max(v.x for v in vs), max(v.y for v in vs), max(v.z for v in vs)))
size = [round(mx.x - mn.x, 3), round(mx.z - mn.z, 3), round(mx.y - mn.y, 3)]
canopy = max(math.hypot(v.x, v.y) for v in vs)
st = {'tris': tris, 'size': size, 'radius': trunk_r if trunk_r else round(canopy * 0.6, 2),
      'canopy_radius': round(canopy, 2), 'materials': len(fm.materials)}
json.dump(st, open(STATS, 'w'))
print('STATS', NAME, st)
bpy.ops.object.select_all(action='DESELECT'); final.select_set(True)
bpy.ops.export_scene.gltf(filepath=OUT, export_format='GLB', use_selection=True, export_yup=True, export_apply=True,
                          export_materials='EXPORT', export_image_format='AUTO', export_normals=True,
                          export_texcoords=True, export_animations=False)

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
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
target = Vector((0, 0, size[1] * 0.5))
for dist, path, res in [(max(size) * 1.9 + 2, PREVIEW + '_near.png', (640, 640)), (60.0, PREVIEW + '_far60.png', (256, 256))]:
    d = Vector((0.75, -1.0, 0.3)).normalized()
    cam.location = target + d * dist
    cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
