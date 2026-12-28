"""Blender 5.3: procedural map props (fallback/alternative to the TRELLIS path when the GPU is unavailable, and
cleaner for man-made shapes). Uses the existing tileable library textures (Buildings/Textures, Crusade/assets/ground,
read only; embedded into the GLBs). Front faces -Y in Blender (= +Z glTF), origin at the ground centre, metres.

blender -b --factory-startup -P proc_props.py -- <Name> <out.glb> <stats.json> <preview_prefix>
Names: RuinedColumn DesertBoulder_A DesertBoulder_B Haystack MudBrickHouse LevantHouse_B FarmCart DeadTree
       P2: VillageWell CrusaderGraves MarketStall Watermill (textures/ extras from tex_extra.py)
"""
import bpy, bmesh, sys, json, math, random
from mathutils import Vector, Matrix, Euler, noise

a = sys.argv[sys.argv.index('--') + 1:]
NAME, OUT, STATS, PREVIEW = a[0], a[1], a[2], a[3]
ROOT = 'D:/myGame/TheLastCrusade'
TEX = {
    'Marble': ROOT + '/Buildings/Textures/Marble.png', 'Sandstone': ROOT + '/Buildings/Textures/Sandstone.png',
    'IvoryAshlar': ROOT + '/Buildings/Textures/IvoryAshlar.png', 'Adobe': ROOT + '/Buildings/Textures/Adobe.png',
    'Boards': ROOT + '/Buildings/Textures/Boards.png', 'Oak': ROOT + '/Buildings/Textures/Oak.png',
    'Thatch': ROOT + '/Buildings/Textures/Thatch.png', 'Fieldstone': ROOT + '/Buildings/Textures/Fieldstone.png',
    'Plaster': ROOT + '/Buildings/Textures/Plaster.png',
    'Cliff': ROOT + '/Crusade/assets/ground/Cliff.png',
    'MarbleWarm': ROOT + '/Workflows/Generated/textures/Marble_warm.png',
    'SandstoneTan': ROOT + '/Workflows/Generated/textures/Sandstone_tan.png', 'Bark': ROOT + '/Crusade/assets/ground/Bark.png',
    'Awning': ROOT + '/Workflows/Generated/textures/Awning.png', 'Terracotta': ROOT + '/Workflows/Generated/textures/Terracotta.png',
    'Produce': ROOT + '/Workflows/Generated/textures/Produce.png', 'Iron': ROOT + '/Workflows/Generated/textures/Iron.png',
    'Earth': ROOT + '/Crusade/assets/generated/ground/Mud_albedo.png',
}
# metres covered by one texture repeat
TSIZE = {'Marble': 1.5, 'Sandstone': 2.0, 'IvoryAshlar': 3.6, 'Adobe': 3.0, 'Boards': 2.0, 'Oak': 1.2, 'Thatch': 2.0,
         'Fieldstone': 2.7, 'Plaster': 3.0, 'Cliff': 3.0, 'MarbleWarm': 1.5, 'SandstoneTan': 2.0, 'Bark': 1.2, 'Dark': 1.0,
         'Awning': 2.4, 'Terracotta': 0.8, 'Produce': 0.5, 'Iron': 0.6, 'Earth': 4.0}
rng = random.Random(hash(NAME) & 0xffff)
bpy.ops.wm.read_factory_settings(use_empty=True)
bm = bmesh.new()
uvl = bm.loops.layers.uv.new('UVMap')
MATS = []


def mat_index(key):
    if key not in MATS:
        MATS.append(key)
    return MATS.index(key)


def box_uv(f, key, offset=(0.0, 0.0)):
    s = TSIZE[key]
    n = f.normal
    ax = max(range(3), key=lambda i: abs(n[i]))
    for l in f.loops:
        co = l.vert.co
        if ax == 2:
            uv = (co.x, co.y)
        elif ax == 0:
            uv = (co.y * (1 if n.x > 0 else -1), co.z)
        else:
            uv = (co.x * (-1 if n.y > 0 else 1), co.z)
        l[uvl].uv = (uv[0] / s + offset[0], uv[1] / s + offset[1])


def assign(faces, key, uv='box'):
    mi = mat_index(key)
    for f in faces:
        f.material_index = mi
        f.normal_update()
        if uv == 'box':
            box_uv(f, key)


def cube(c, size, key, rot=0.0):
    r = bmesh.ops.create_cube(bm, size=1.0)
    M = Matrix.Translation(c) @ Matrix.Rotation(rot, 4, 'Z') @ Matrix.Diagonal((*size, 1))
    bmesh.ops.transform(bm, matrix=M, verts=r['verts'])
    fs = list({f for v in r['verts'] for f in v.link_faces})
    assign(fs, key)
    return r['verts'], fs


def prism(p0, p1, r0, r1, key, sides=8, cap=True, ucycles=1.0):
    """Tapered tube from p0 to p1 with cylindrical UVs."""
    p0, p1 = Vector(p0), Vector(p1)
    d = (p1 - p0)
    L = d.length
    d.normalize()
    t = d.orthogonal().normalized(); b = d.cross(t)
    s = TSIZE[key]
    ring0 = [bm.verts.new(p0 + (t * math.cos(2 * math.pi * k / sides) + b * math.sin(2 * math.pi * k / sides)) * r0) for k in range(sides)]
    ring1 = [bm.verts.new(p1 + (t * math.cos(2 * math.pi * k / sides) + b * math.sin(2 * math.pi * k / sides)) * r1) for k in range(sides)]
    fs = []
    circ = 2 * math.pi * max(r0, r1)
    for k in range(sides):
        k2 = (k + 1) % sides
        f = bm.faces.new([ring0[k], ring0[k2], ring1[k2], ring1[k]])
        u0, u1 = circ * k / sides / s * ucycles, circ * (k + 1) / sides / s * ucycles
        for l, uv in zip(f.loops, [(u0, 0), (u1, 0), (u1, L / s), (u0, L / s)]):
            l[uvl].uv = uv
        fs.append(f)
    if cap:
        f = bm.faces.new(list(reversed(ring0))); fs.append(f); box_uv(f, key)
        f = bm.faces.new(ring1); fs.append(f); box_uv(f, key)
    mi = mat_index(key)
    for f in fs:
        f.material_index = mi
    return ring0, ring1, fs


def fbm(p, oct=4):
    v, amp, fr = 0.0, 1.0, 1.0
    for _ in range(oct):
        v += amp * noise.noise(p * fr)
        amp *= 0.5; fr *= 2.0
    return v


def blob(center, radii, key, subdiv=3, rough=0.25, seedoff=0.0, flat=0.0, facets=0):
    r = bmesh.ops.create_icosphere(bm, subdivisions=subdiv, radius=1.0)
    vs = r['verts']
    planes = [(Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.3, 1))).normalized(), rng.uniform(0.62, 0.85))
              for _ in range(facets)]
    for v in vs:
        n = v.co.normalized()
        d = 1 + rough * fbm(n * 1.6 + Vector((seedoff, seedoff * 2, 0)))
        p = n * d
        for pn, pd in planes:  # angular fracture facets
            h = p.dot(pn)
            if h > pd:
                p -= pn * (h - pd)
        v.co = Vector((p.x * radii[0], p.y * radii[1], p.z * radii[2]))
        if flat and v.co.z < -radii[2] * flat:
            v.co.z = -radii[2] * flat
        v.co += Vector(center)
    fs = list({f for v in vs for f in v.link_faces})
    assign(fs, key)
    for f in fs:
        f.smooth = True
    return vs, fs


def lathe(profile, key, seg=24, center=(0, 0, 0), wob=0.0):
    """profile: list of (radius, z). Cylindrical UV (u around, v along the profile length)."""
    s = TSIZE[key]
    rings = []
    for (rr, z) in profile:
        ring = []
        for k in range(seg):
            th = 2 * math.pi * k / seg
            w = 1 + wob * fbm(Vector((math.cos(th) * 2, math.sin(th) * 2, z * 1.5)))
            ring.append(bm.verts.new(Vector(center) + Vector((rr * w * math.cos(th), rr * w * math.sin(th), z))))
        rings.append(ring)
    fs = []
    acc = [0.0]
    for i in range(1, len(profile)):
        acc.append(acc[-1] + math.hypot(profile[i][0] - profile[i - 1][0], profile[i][1] - profile[i - 1][1]))
    circ = 2 * math.pi * max(p[0] for p in profile)
    for i in range(len(rings) - 1):
        for k in range(seg):
            k2 = (k + 1) % seg
            vs = [rings[i][k], rings[i][k2], rings[i + 1][k2], rings[i + 1][k]]
            if len({id(v) for v in vs}) < 4:
                continue
            try:
                f = bm.faces.new(vs)
            except ValueError:
                continue
            u0, u1 = circ * k / seg / s, circ * (k + 1) / seg / s
            for l, uv in zip(f.loops, [(u0, acc[i] / s), (u1, acc[i] / s), (u1, acc[i + 1] / s), (u0, acc[i + 1] / s)]):
                l[uvl].uv = uv
            f.material_index = mat_index(key)
            f.smooth = True
            fs.append(f)
    return rings, fs


# ------------------------------------------------------------------------------------------------ builders
def ruined_column():
    cube(Vector((0, 0, 0.25)), (1.35, 1.35, 0.5), 'MarbleWarm')
    cube(Vector((0, 0, 0.58)), (1.12, 1.12, 0.16), 'MarbleWarm')
    lathe([(0.56, 0.66), (0.6, 0.74), (0.52, 0.86), (0.47, 0.9)], 'MarbleWarm', seg=24)
    # fluted shaft with a jagged broken top
    seg, R, z0, z1 = 40, 0.44, 0.9, 3.0
    rings = []
    heights = [z0, 1.6, 2.3]
    for z in heights:
        rings.append([bm.verts.new(Vector(((R - 0.03 * max(0, math.cos(20 * 2 * math.pi * k / seg))) * math.cos(2 * math.pi * k / seg),
                                            (R - 0.03 * max(0, math.cos(20 * 2 * math.pi * k / seg))) * math.sin(2 * math.pi * k / seg), z)))
                      for k in range(seg)])
    top = []
    for k in range(seg):
        th = 2 * math.pi * k / seg
        z = z1 - 0.55 * (0.5 + 0.5 * math.sin(th * 1 + 0.7)) - rng.uniform(0, 0.35)
        rr = R - 0.03 * max(0, math.cos(20 * th))
        top.append(bm.verts.new(Vector((rr * math.cos(th), rr * math.sin(th), z))))
    rings.append(top)
    s = TSIZE['MarbleWarm']
    for i in range(len(rings) - 1):
        for k in range(seg):
            k2 = (k + 1) % seg
            f = bm.faces.new([rings[i][k], rings[i][k2], rings[i + 1][k2], rings[i + 1][k]])
            for l in f.loops:
                c = l.vert.co
                l[uvl].uv = (math.atan2(c.y, c.x) / (2 * math.pi) * 2 * math.pi * R / s, c.z / s)
            f.material_index = mat_index('MarbleWarm'); f.smooth = True
    # broken top surface: fan to an off-centre rough peak
    peak = bm.verts.new(Vector((0.08, -0.05, z1 - 0.35)))
    for k in range(seg):
        f = bm.faces.new([top[k], top[(k + 1) % seg], peak])
        f.material_index = mat_index('MarbleWarm'); box_uv(f, 'MarbleWarm')
    # fragments at its foot
    for (x, y, sz) in [(1.1, -0.5, 0.45), (-0.9, -0.9, 0.35), (0.6, 1.0, 0.28)]:
        blob((x, y, sz * 0.35), (sz, sz * 0.8, sz * 0.55), 'MarbleWarm', subdiv=2, rough=0.3, seedoff=x, flat=0.5, facets=4)


def boulder(kind):
    if kind == 'A':
        blob((0, 0, 0.75), (1.35, 1.05, 0.95), 'SandstoneTan', subdiv=4, rough=0.2, seedoff=3.1, flat=0.75, facets=5)
    else:
        blob((0, 0, 0.55), (0.9, 0.75, 0.75), 'Cliff', subdiv=3, rough=0.12, seedoff=7.7, flat=0.7, facets=7)


def haystack():
    prof = [(1.55, 0.0), (1.62, 0.35), (1.55, 0.9), (1.35, 1.5), (0.95, 2.05), (0.45, 2.4), (0.06, 2.55)]
    lathe(prof, 'Thatch', seg=28, wob=0.07)
    # loose straw skirt
    lathe([(1.95, 0.0), (1.6, 0.18)], 'Thatch', seg=28, wob=0.15)
    prism((0.05, 0.02, 1.8), (0.1, 0.05, 3.0), 0.06, 0.045, 'Oak', sides=6)


def mudbrick():
    W, D, H = 6.0, 4.6, 2.9
    _, fs = cube(Vector((0, 0, H / 2)), (W, D, H), 'Adobe')
    # roof parapet lip and straw/pole roof
    cube(Vector((0, 0, H + 0.08)), (W - 0.3, D - 0.3, 0.16), 'Thatch')
    for i in range(9):
        x = -W / 2 + 0.4 + i * (W - 0.8) / 8
        prism((x, -D / 2 - 0.35, H - 0.15), (x, D / 2 + 0.35, H - 0.15), 0.08, 0.08, 'Oak', sides=6)
    # doorway (dark recess) and plank door, a tiny window
    cube(Vector((-0.9, -D / 2 - 0.005, 0.95)), (1.0, 0.04, 1.9), 'Oak')
    cube(Vector((-0.9, -D / 2 - 0.05, 1.95)), (1.3, 0.12, 0.14), 'Oak')
    cube(Vector((1.4, -D / 2 - 0.005, 1.75)), (0.5, 0.04, 0.45), 'Oak')
    cube(Vector((W / 2 + 0.005, 0.6, 1.7)), (0.04, 0.45, 0.4), 'Oak')
    # low mud bench and a few jars
    cube(Vector((1.3, -D / 2 - 0.3, 0.22)), (1.8, 0.5, 0.44), 'Adobe')


def levant_house_b():
    W, D = 8.0, 6.0
    H1, H2 = 3.3, 2.9
    cube(Vector((0, 0, 0.25)), (W + 0.2, D + 0.2, 0.5), 'Fieldstone')  # plinth
    cube(Vector((0, 0, 0.5 + (H1 - 0.5) / 2)), (W, D, H1 - 0.5), 'IvoryAshlar')
    # parapet on the lower roof
    for (c, s) in [((0, -D / 2 + 0.1, H1 + 0.3), (W, 0.2, 0.6)), ((0, D / 2 - 0.1, H1 + 0.3), (W, 0.2, 0.6)),
                   ((-W / 2 + 0.1, 0, H1 + 0.3), (0.2, D, 0.6))]:
        cube(Vector(c), s, 'IvoryAshlar')
    # upper storey on the right half
    UW = 4.2
    cube(Vector((W / 2 - UW / 2, 0, H1 + H2 / 2)), (UW, D, H2), 'IvoryAshlar')
    cube(Vector((W / 2 - UW / 2, 0, H1 + H2 + 0.25)), (UW + 0.15, D + 0.15, 0.5), 'IvoryAshlar')
    cube(Vector((W / 2 - UW / 2, 0, H1 + H2 + 0.52)), (UW - 0.4, D - 0.4, 0.06), 'IvoryAshlar')
    # outside staircase along the left (-X) wall up to the lower roof
    n = 11
    for i in range(n):
        h = (i + 1) * H1 / n
        cube(Vector((-W / 2 - 0.55, D / 2 - 0.6 - i * 0.42, h / 2)), (1.1, 0.42, h), 'Fieldstone')
    # doors and windows (dark wood insets), arched lintels as stone blocks
    cube(Vector((-1.2, -D / 2 - 0.02, 1.4)), (1.2, 0.05, 1.8), 'Oak')
    cube(Vector((-1.2, -D / 2 - 0.08, 2.45)), (1.6, 0.16, 0.3), 'IvoryAshlar')
    for x in (1.0, 2.8):
        cube(Vector((x, -D / 2 - 0.02, 1.9)), (0.55, 0.05, 0.8), 'Oak')
    for x in (W / 2 - UW + 0.9, W / 2 - 0.9):
        cube(Vector((x, -D / 2 - 0.02, H1 + 1.4)), (0.6, 0.05, 0.9), 'Oak')
    cube(Vector((W / 2 - UW / 2, -D / 2 - 0.02, H1 + 0.9)), (1.0, 0.05, 1.8), 'Oak')
    cube(Vector((W / 2 + 0.02, 0.8, 1.9)), (0.05, 0.55, 0.8), 'Oak')



def wheel(x, y, z, r):
    seg = 18
    rim_w, rim_d = 0.09, 0.12
    for k in range(seg):
        a0, a1 = 2 * math.pi * k / seg, 2 * math.pi * (k + 1) / seg
        p0 = Vector((x, y + r * math.cos(a0), z + r * math.sin(a0)))
        p1 = Vector((x, y + r * math.cos(a1), z + r * math.sin(a1)))
        prism(p0, p1, rim_w * 0.6, rim_w * 0.6, 'Oak', sides=4, cap=False)
    for k in range(8):
        a_ = 2 * math.pi * k / 8
        prism((x, y, z), (x, y + (r - 0.05) * math.cos(a_), z + (r - 0.05) * math.sin(a_)), 0.035, 0.03, 'Oak', sides=4, cap=False)
    prism((x - 0.14, y, z), (x + 0.14, y, z), 0.12, 0.12, 'Oak', sides=8)


def farm_cart():
    L, W, r = 2.4, 1.45, 0.62
    z = r + 0.18
    cube(Vector((0, 0.1, z)), (W, L, 0.08), 'Boards')
    for sx in (-1, 1):
        cube(Vector((sx * (W / 2 - 0.03), 0.1, z + 0.28)), (0.06, L, 0.5), 'Boards')
        cube(Vector((sx * (W / 2 - 0.03), 0.1, z + 0.55)), (0.1, L + 0.05, 0.06), 'Oak')
        # shafts reaching forward (-Y) to the yoke
        prism((sx * 0.45, L / 2 + 0.1, z - 0.06), (sx * 0.38, -L / 2 - 1.7, z - 0.25), 0.05, 0.04, 'Oak', sides=6)
    cube(Vector((0, L / 2 + 0.1 - 0.03, z + 0.28)), (W, 0.06, 0.5), 'Boards')
    cube(Vector((0, -L / 2 + 0.1 + 0.03, z + 0.2)), (W, 0.06, 0.34), 'Boards')
    prism((-W / 2 - 0.2, 0.35, r), (W / 2 + 0.2, 0.35, r), 0.05, 0.05, 'Oak', sides=6)
    for sx in (-1, 1):
        wheel(sx * (W / 2 + 0.12), 0.35, r, r)
    # a couple of sacks in the bed
    blob((-0.25, 0.6, z + 0.25), (0.35, 0.28, 0.22), 'Plaster', subdiv=2, rough=0.08)
    blob((0.3, -0.1, z + 0.22), (0.3, 0.3, 0.2), 'Plaster', subdiv=2, rough=0.08)


def dead_tree():
    segs = []

    def grow(p, d, length, radius, depth):
        n = 3
        q = p
        for i in range(n):
            d = (d + Vector((rng.uniform(-0.35, 0.35), rng.uniform(-0.35, 0.35), rng.uniform(-0.1, 0.25)))).normalized()
            q2 = q + d * length / n
            r0 = radius * (1 - 0.25 * i / n)
            r1 = radius * (1 - 0.25 * (i + 1) / n)
            segs.append((q.copy(), q2.copy(), r0, r1))
            q = q2
        if depth == 0 or radius < 0.04:
            return
        k = 2 if depth < 3 else 3
        for j in range(k):
            ang = 2 * math.pi * j / k + rng.uniform(-0.5, 0.5)
            nd = (d * 0.6 + Vector((math.cos(ang), math.sin(ang), 0)) * rng.uniform(0.55, 0.9)).normalized()
            grow(q, nd, length * rng.uniform(0.55, 0.75), radius * 0.78 * 0.75, depth - 1)

    # flared root base + twisted trunk
    for k in range(5):
        a_ = 2 * math.pi * k / 5 + 0.3
        prism((math.cos(a_) * 0.75, math.sin(a_) * 0.75, -0.05), (math.cos(a_) * 0.05, math.sin(a_) * 0.05, 0.6), 0.1, 0.18, 'Bark', sides=5)
    grow(Vector((0, 0, 0)), Vector((0.05, 0.02, 1)).normalized(), 2.6, 0.34, 3)
    for (p0, p1, r0, r1) in segs:
        sides = 8 if r0 > 0.15 else (6 if r0 > 0.07 else 4)
        prism(p0, p1, r0, r1, 'Bark', sides=sides, cap=(r1 < 0.05))
    print('DEADTREE segs', len(segs))


# ------------------------------------------------------------------------------------------------ P2 builders
def box(c, size, key, rx=0.0, ry=0.0, rz=0.0):
    r = bmesh.ops.create_cube(bm, size=1.0)
    M = Matrix.Translation(Vector(c)) @ Euler((rx, ry, rz)).to_matrix().to_4x4() @ Matrix.Diagonal((*size, 1))
    bmesh.ops.transform(bm, matrix=M, verts=r['verts'])
    fs = list({f for v in r['verts'] for f in v.link_faces})
    for f in fs:
        f.normal_update()
    assign(fs, key)
    return fs


def jar(x, y, h=0.6, key='Terracotta', z=0.0):
    r = h * 0.36
    prof = [(0.0, 0.0), (r * 0.55, 0.0), (r, h * 0.35), (r * 0.95, h * 0.6), (r * 0.45, h * 0.85), (r * 0.33, h * 0.92),
            (r * 0.45, h), (0.0, h * 0.97)]
    lathe(prof, key, seg=12, center=(x, y, z))


def village_well():
    R = 0.95
    lathe([(R, 0.0), (R + 0.03, 0.45), (R, 0.85)], 'Fieldstone', seg=20, wob=0.03)
    lathe([(R, 0.85), (R - 0.3, 0.85)], 'IvoryAshlar', seg=20)
    lathe([(R - 0.3, 0.85), (R - 0.3, 0.3)], 'Fieldstone', seg=20)
    lathe([(R - 0.3, 0.3), (0.0, 0.3)], 'Iron', seg=20)  # dark water surface
    for sx in (-1, 1):
        prism((sx * (R + 0.12), 0, 0), (sx * (R + 0.1), 0, 2.25), 0.08, 0.07, 'Oak', sides=6)
    prism((-R - 0.3, 0, 2.1), (R + 0.3, 0, 2.1), 0.07, 0.07, 'Oak', sides=6)
    wheel(0.0, 0.0, 1.86, 0.17)
    prism((0.0, 0.17, 1.86), (0.0, 0.17, 1.17), 0.015, 0.015, 'Oak', sides=4, cap=False)
    lathe([(0.0, 0.95), (0.12, 0.95), (0.15, 1.17), (0.135, 1.17), (0.11, 0.99)], 'Oak', seg=10, center=(0, 0.17, 0))
    # stone trough + a water jar
    box((1.75, 0.35, 0.25), (0.5, 1.3, 0.5), 'IvoryAshlar')
    jar(-1.45, -0.55, 0.62)


def crusader_graves():
    for i, (x, dy) in enumerate(((-1.2, 0.08), (0.0, -0.05), (1.2, 0.12))):
        blob((x, dy, 0.0), (0.48, 1.05, 0.3), 'Earth', subdiv=3, rough=0.12, seedoff=i * 3.3, flat=0.05)
        for k in range(6):  # edging stones along the mound
            side = -1 if k % 2 else 1
            yy = dy - 0.85 + (k // 2) * 0.85
            blob((x + side * 0.5 + rng.uniform(-0.05, 0.05), yy, 0.05), (rng.uniform(0.12, 0.18), rng.uniform(0.12, 0.2), 0.1),
                 'Fieldstone', subdiv=2, rough=0.2, seedoff=i * 5 + k, flat=0.4)
        # plain wooden cross at the head (+Y, the graves face the viewer at -Y)
        lean = rng.uniform(-0.06, 0.06)
        box((x, dy + 1.18, 0.5), (0.09, 0.07, 1.0), 'Oak', ry=lean)
        box((x + lean * 0.7, dy + 1.18, 0.72), (0.52, 0.07, 0.08), 'Oak', ry=lean)
    # a dented nasal helm hung on the middle cross
    hz = 0.9
    lathe([(0.118, 0.0), (0.122, 0.07), (0.105, 0.15), (0.055, 0.24), (0.0, 0.275)], 'Iron', seg=12, center=(0.0, 1.13, hz))
    box((0.0, 1.13 - 0.12, hz - 0.03), (0.035, 0.015, 0.13), 'Iron')


def market_stall():
    W, D = 3.0, 1.6
    for sx in (-1, 1):
        prism((sx * W / 2, -D / 2, 0), (sx * W / 2, -D / 2, 2.25), 0.055, 0.05, 'Oak', sides=6)
        prism((sx * W / 2, D / 2, 0), (sx * W / 2, D / 2, 2.6), 0.055, 0.05, 'Oak', sides=6)
    # sloped awning (thin slab) with a short valance in front
    y0, y1, z0, z1 = -D / 2 - 0.55, D / 2 + 0.1, 2.2, 2.62
    ang = math.atan2(z1 - z0, y1 - y0)
    L = math.hypot(z1 - z0, y1 - y0)
    box((0, (y0 + y1) / 2, (z0 + z1) / 2 + 0.03), (W + 0.3, L, 0.03), 'Awning', rx=ang)
    box((0, y0 + 0.01, z0 - 0.12), (W + 0.3, 0.02, 0.24), 'Awning')
    box((0, -D / 2 + 0.05, 0.93), (W - 0.1, 0.75, 0.07), 'Oak')       # counter top
    box((0, -D / 2 - 0.3, 0.45), (W - 0.1, 0.04, 0.86), 'Oak')        # counter front
    box((0, D / 2 - 0.1, 0.55), (W - 0.2, 0.5, 0.05), 'Oak')          # back shelf
    for i, x in enumerate((-1.0, -0.35, 0.35, 1.0)):
        lathe([(0.0, 0.0), (0.17, 0.0), (0.25, 0.13), (0.235, 0.15)], 'Thatch', seg=12, center=(x, -D / 2 + 0.05, 0.965))
        blob((x, -D / 2 + 0.05, 1.07), (0.22, 0.22, 0.09), 'Produce', subdiv=2, rough=0.15, seedoff=i * 2.1, flat=0.3)
    for k, (x, y, h) in enumerate(((1.75, -0.4, 0.7), (1.85, 0.25, 0.55), (-1.8, 0.1, 0.62))):
        jar(x, y, h)
    for x in (-0.6, 0.5):
        jar(x, D / 2 - 0.1, 0.38, z=0.58)


def water_wheel(x, y, z, r, width):
    seg = 16
    for side in (-1, 1):
        xx = x + side * width / 2
        for k in range(seg):
            a0, a1 = 2 * math.pi * k / seg, 2 * math.pi * (k + 1) / seg
            prism((xx, y + r * math.cos(a0), z + r * math.sin(a0)), (xx, y + r * math.cos(a1), z + r * math.sin(a1)),
                  0.07, 0.07, 'Oak', sides=4, cap=False)
        for k in range(8):
            a_ = 2 * math.pi * k / 8 + math.pi / 16
            prism((xx, y, z), (xx, y + (r - 0.05) * math.cos(a_), z + (r - 0.05) * math.sin(a_)), 0.05, 0.045, 'Oak', sides=4,
                  cap=False)
    for k in range(seg):
        a_ = 2 * math.pi * (k + 0.5) / seg
        box((x, y + (r - 0.22) * math.cos(a_), z + (r - 0.22) * math.sin(a_)), (width, 0.45, 0.04), 'Boards', rx=a_)
    prism((x - width / 2 - 0.5, y, z), (x + width / 2 + 0.15, y, z), 0.13, 0.13, 'Oak', sides=8)


def watermill():
    W, D, H = 6.0, 5.0, 4.4
    box((0, 0, H / 2), (W, D, H), 'IvoryAshlar')
    for (c, sz) in (((0, -D / 2 + 0.15, H + 0.2), (W, 0.3, 0.4)), ((0, D / 2 - 0.15, H + 0.2), (W, 0.3, 0.4)),
                    ((-W / 2 + 0.15, 0, H + 0.2), (0.3, D, 0.4)), ((W / 2 - 0.15, 0, H + 0.2), (0.3, D, 0.4))):
        box(c, sz, 'IvoryAshlar')
    box((0, 0, H + 0.02), (W - 0.5, D - 0.5, 0.05), 'Earth')            # packed-earth roof
    box((-1.0, -D / 2 - 0.01, 1.05), (1.1, 0.04, 2.1), 'Oak')          # door
    box((-1.0, -D / 2 - 0.06, 2.2), (1.5, 0.14, 0.18), 'Oak')          # lintel
    for x, z in ((1.3, 2.9), (-1.0, 3.5), (1.3, 1.4)):
        box((x, -D / 2 - 0.01, z), (0.55, 0.04, 0.6), 'Oak')
    box((-W / 2 - 0.01, 0.5, 3.0), (0.04, 0.6, 0.6), 'Oak')
    # overshot wheel on the +X wall, fed by a wooden flume on posts from behind
    wx, wz, wr, ww = W / 2 + 0.55, 2.15, 2.1, 0.7
    water_wheel(wx, 0.0, wz, wr, ww)
    fy0, fy1, fz0, fz1 = 0.1, D / 2 + 3.2, wz + wr + 0.2, wz + wr + 0.45
    ang = math.atan2(fz1 - fz0, fy1 - fy0)
    L = math.hypot(fz1 - fz0, fy1 - fy0)
    cy, cz = (fy0 + fy1) / 2, (fz0 + fz1) / 2
    box((wx, cy, cz), (ww + 0.1, L, 0.06), 'Boards', rx=ang)
    for sx in (-1, 1):
        box((wx + sx * (ww / 2 + 0.05), cy, cz + 0.18), (0.05, L, 0.36), 'Boards', rx=ang)
    for y in (D / 2 + 0.8, D / 2 + 2.6):
        zt = fz0 + (y - fy0) * math.tan(ang)
        for sx in (-1, 1):
            prism((wx + sx * 0.35, y, 0.0), (wx + sx * 0.35, y, zt - 0.03), 0.08, 0.07, 'Oak', sides=6)
    for k, (x, y) in enumerate(((-2.4, -D / 2 - 0.5), (-2.0, -D / 2 - 0.75))):
        blob((x, y, 0.28), (0.32, 0.27, 0.3), 'Plaster', subdiv=2, rough=0.08, seedoff=k, flat=0.9)


B = {'RuinedColumn': ruined_column, 'DesertBoulder_A': lambda: boulder('A'), 'DesertBoulder_B': lambda: boulder('B'),
     'Haystack': haystack, 'MudBrickHouse': mudbrick, 'LevantHouse_B': levant_house_b, 'FarmCart': farm_cart,
     'DeadTree': dead_tree, 'VillageWell': village_well, 'CrusaderGraves': crusader_graves,
     'MarketStall': market_stall, 'Watermill': watermill}
B[NAME]()

# ------------------------------------------------------------------------------------------------ mesh + materials
bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-5)
bmesh.ops.triangulate(bm, faces=bm.faces[:])
me = bpy.data.meshes.new(NAME)
bm.to_mesh(me); bm.free()
ob = bpy.data.objects.new(NAME, me)
bpy.context.scene.collection.objects.link(ob)
vs = [v.co for v in me.vertices]
zmin = min(v.z for v in vs)
if NAME == 'DeadTree':
    S = 5.0 / (max(v.z for v in vs) - zmin)
    me.transform(Matrix.Translation((0, 0, -zmin)))
    me.transform(Matrix.Scale(S, 4))
else:
    me.transform(Matrix.Translation((0, 0, -zmin)))
if NAME in ('VillageWell', 'CrusaderGraves', 'MarketStall', 'Watermill'):  # P2: origin at the footprint centre
    xs = [v.co.x for v in me.vertices]; ys = [v.co.y for v in me.vertices]
    me.transform(Matrix.Translation((-(min(xs) + max(xs)) / 2, -(min(ys) + max(ys)) / 2, 0)))
smooth_keys = {'Marble', 'Sandstone', 'Cliff', 'Thatch', 'Bark', 'Oak', 'Terracotta', 'Produce', 'Earth', 'Iron'}
for key in MATS:
    m = bpy.data.materials.new(NAME + '_' + key)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes['Principled BSDF']
    tex = nt.nodes.new('ShaderNodeTexImage')
    tex.image = bpy.data.images.load(TEX[key], check_existing=True)
    nt.links.new(tex.outputs['Color'], bsdf.inputs['Base Color'])
    bsdf.inputs['Roughness'].default_value = 0.88
    bsdf.inputs['Metallic'].default_value = 0.0
    m.use_backface_culling = True
    me.materials.append(m)
# smooth shading for organic parts, flat for masonry
for p in me.polygons:
    p.use_smooth = MATS[p.material_index] in smooth_keys and NAME not in ('MudBrickHouse', 'LevantHouse_B', 'Watermill')
vs = [v.co for v in me.vertices]
mn = Vector((min(v.x for v in vs), min(v.y for v in vs), min(v.z for v in vs)))
mx = Vector((max(v.x for v in vs), max(v.y for v in vs), max(v.z for v in vs)))
size = [round(mx.x - mn.x, 3), round(mx.z - mn.z, 3), round(mx.y - mn.y, 3)]
low = [v for v in vs if v.z < (1.0 if NAME == 'DeadTree' else 1.5)]
st = {'tris': len(me.polygons), 'size': size, 'radius': round(max(math.hypot(v.x, v.y) for v in low), 2),
      'canopy_radius': round(max(math.hypot(v.x, v.y) for v in vs), 2), 'materials': len(MATS)}
if NAME == 'DeadTree':
    st['radius'] = round(min(st['radius'], 0.6), 2)
json.dump(st, open(STATS, 'w'))
print('STATS', NAME, st)
for o in bpy.context.scene.objects:
    o.select_set(o is ob)
bpy.context.view_layer.objects.active = ob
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
bpy.ops.mesh.primitive_cylinder_add(radius=0.25, depth=1.8, location=(size[0] * 0.5 + 1.0, 0, 0.9))
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
target = Vector((0, 0, size[1] * 0.4))
for dist, path, res in [(max(size) * 2.2 + 2.5, PREVIEW + '_near.png', (640, 640)), (100.0, PREVIEW + '_far100.png', (256, 256))]:
    d = Vector((0.75, -1.0, 0.32)).normalized()
    cam.location = target + d * dist
    cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
