"""Geometry kernel for the citadel building set (pure Python + numpy, no Blender needed).

Coordinates are Godot's: metres, +Y up, the entrance faces +Z, origin at ground level in the
centre of the footprint. A building is a list of pieces; each piece is a list of planar convex
polygons ("faces") carrying a texture layer, a construction class, a UV rule and a normal rule.
Solids are closed convex polyhedra (they can be cut by the Voronoi fracture); details are any
faces (attached whole to the nearest chunk). See README.md in this folder.
"""
import math, json, struct, random
import numpy as np
from contextlib import contextmanager

# --------------------------------------------------------------------------------------------
# Texture layers of the shared Texture2DArray (order is the array slice index) and the metres
# one texture tile covers. pbr.py builds the arrays from this table.
# --------------------------------------------------------------------------------------------
LAYERS = [
    ('FrankAshlar', 4.8), ('Bossage', 5.2), ('FineAshlar', 3.4), ('Basalt', 3.2), ('Fieldstone', 2.8),
    ('LimeRender', 3.6), ('MudRender', 3.6), ('Flagstones', 4.6), ('Earth', 5.0), ('OldTile', 2.8),
    ('Shingle', 2.6), ('Lead', 3.2), ('Timber', 1.9), ('Boards', 2.3), ('Thatch', 2.8),
    ('Canvas', 1.6), ('Marble', 2.8), ('Mosaic', 1.4), ('Brick', 2.6), ('Cobbles', 2.6),
    ('RubbleCore', 2.4), ('Slate', 3.0), ('Iron', 1.0), ('Brass', 1.0), ('Void', 1.0),
    ('Leaf', 1.4), ('Water', 3.0), ('Clay', 1.2), ('Glass', 1.2), ('Straw', 1.5),
]
L = {n: i for i, (n, _) in enumerate(LAYERS)}
SCALE = {i: s for i, (_, s) in enumerate(LAYERS)}

# construction classes (UV2.y): when each part appears while the building rises
STRUCT, ROOF, DECOR, TIMBERWORK, CLOTH, FOLIAGE = 0, 1, 2, 3, 4, 5

UP = np.array([0.0, 1.0, 0.0])


def _norm(v):
    n = np.linalg.norm(v)
    return v / n if n > 1e-12 else v


class Face:
    __slots__ = ('p', 'layer', 'cls', 'uv', 'nf', 'sway', 'tint', 'inner', 'n')

    def __init__(self, p, layer, cls=STRUCT, uv=None, nf=None, sway=0.0, tint=(1.0, 1.0, 1.0), inner=False):
        self.p = np.asarray(p, dtype=np.float64)
        self.layer = layer
        self.cls = cls
        self.uv = uv        # None planar | ('axis', vec) | ('cyl', cx, cz, r) | ('sph', c, r) | ('off', du, dv)
        self.nf = nf        # None flat | ('cyl', cx, cz) | ('sph', c, sy) | ('cone', cx, cz, k)
        self.sway = sway
        self.tint = tint
        self.inner = inner
        self.n = None

    def normal(self):
        if self.n is None:
            p = self.p
            n = np.zeros(3)
            for i in range(len(p)):
                a, b = p[i], p[(i + 1) % len(p)]
                n += np.array([(a[1] - b[1]) * (a[2] + b[2]), (a[2] - b[2]) * (a[0] + b[0]), (a[0] - b[0]) * (a[1] + b[1])])
            self.n = _norm(n)
        return self.n

    def copy_with(self, p, inner=None):
        f = Face(p, self.layer, self.cls, self.uv, self.nf, self.sway, self.tint, self.inner if inner is None else inner)
        return f


class Piece:
    __slots__ = ('faces', 'solid', 'node', 'tag')

    def __init__(self, faces, solid, node='Main', tag=''):
        self.faces = faces
        self.solid = solid
        self.node = node
        self.tag = tag

    def points(self):
        return np.concatenate([f.p for f in self.faces])

    def aabb(self):
        p = self.points()
        return p.min(0), p.max(0)

    def volume(self):
        lo, hi = self.aabb()
        d = hi - lo
        return float(d[0] * d[1] * d[2])

    def centroid(self):
        return self.points().mean(0)


def orient_outward(faces):
    """Make every face of a closed convex solid wind counter-clockwise seen from outside."""
    c = np.concatenate([f.p for f in faces]).mean(0)
    for f in faces:
        f.n = None
        if np.dot(f.normal(), f.p.mean(0) - c) < 0:
            f.p = f.p[::-1].copy()
            f.n = None
    return faces


# --------------------------------------------------------------------------------------------
# Kit: the builder every building script uses
# --------------------------------------------------------------------------------------------
class Kit:
    def __init__(self, name, seed=1):
        self.name = name
        self.pieces = []
        self.rng = random.Random(seed)
        self._R = np.eye(3)
        self._t = np.zeros(3)
        self._yaw = 0.0
        self.cls = STRUCT          # default class for new faces
        self.node = 'Main'
        self.tint_jitter = 0.05
        self.frames = []           # roof frames for the construction site: (kind, params in world space)
        self.masses = []           # major masses for scaffolding: dict(kind, ...)
        self.nodes = {}            # special node name -> origin (doors, wheels)
        self.no_scaffold = False
        self.crane = None          # (x, z, yaw) or None for automatic
        self.yards = []            # (x, z) spots for builders' material piles (optional)

    # -- transforms ---------------------------------------------------------------------------
    @contextmanager
    def at(self, x=0.0, y=0.0, z=0.0, yaw=0.0):
        R0, t0, y0 = self._R, self._t, self._yaw
        c, s = math.cos(yaw), math.sin(yaw)
        Ry = np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
        self._t = t0 + R0 @ np.array([x, y, z], dtype=float)
        self._R = R0 @ Ry
        self._yaw = y0 + yaw
        try:
            yield
        finally:
            self._R, self._t, self._yaw = R0, t0, y0

    @contextmanager
    def cls_as(self, cls):
        c0 = self.cls
        self.cls = cls
        try:
            yield
        finally:
            self.cls = c0

    @contextmanager
    def node_as(self, node):
        n0 = self.node
        self.node = node
        try:
            yield
        finally:
            self.node = n0

    def W(self, p):
        """local point(s) -> world"""
        p = np.asarray(p, dtype=float)
        return p @ self._R.T + self._t

    def Wd(self, d):
        return np.asarray(d, dtype=float) @ self._R.T

    def tint(self, amount=None):
        a = self.tint_jitter if amount is None else amount
        r = self.rng
        k = 1.0 + r.uniform(-a, a)
        return (k * (1 + r.uniform(-a, a) * 0.3), k, k * (1 + r.uniform(-a, a) * 0.3))

    def add(self, faces, solid, tag=''):
        node = self.node
        if node == 'Main' and faces and faces[0].cls == DECOR:
            p = np.concatenate([f.p for f in faces])
            d = p.max(0) - p.min(0)
            if d[0] * d[1] * d[2] < 4.0 and max(d) < 4.0:
                node = 'Detail'      # small yard props: drawn up to visuals.DETAIL_RANGE only
        pc = Piece(faces, solid, node, tag)
        self.pieces.append(pc)
        return pc

    def _cls(self, cls):
        return self.cls if cls is None else cls

    # -- convex solids --------------------------------------------------------------------------
    def hexa(self, bot, top, layer, cls=None, top_layer=None, bot_face=True, uv=None, solid=True, tint=None, tag='', side_layers=None):
        """Convex hexahedron from 4 bottom + 4 top local points (same winding)."""
        b = self.W(bot)
        t = self.W(top)
        tn = tint or self.tint()
        cl = self._cls(cls)
        faces = [Face(t, top_layer if top_layer is not None else layer, cl, uv, tint=tn)]
        if bot_face:
            faces.append(Face(b[::-1], layer, cl, uv, tint=tn))
        for i in range(4):
            j = (i + 1) % 4
            lay = layer if side_layers is None else side_layers[i]
            faces.append(Face(np.array([b[i], b[j], t[j], t[i]]), lay, cl, uv, tint=tn))
        orient_outward(faces)
        return self.add(faces, solid, tag)

    def box(self, x, y, z, sx, sy, sz, layer, cls=None, batter=0.0, batter_z=None, top_layer=None, solid=True, tint=None, tag='', yaw=0.0, uv=None, side_layers=None):
        """Box centred on (x, z), bottom at y. batter shrinks the top by that much on each side (talus)."""
        bx = batter
        bz = batter if batter_z is None else batter_z
        hx, hz = sx * 0.5, sz * 0.5
        c, s = math.cos(yaw), math.sin(yaw)

        def P(px, py, pz):
            return (x + px * c + pz * s, py, z - px * s + pz * c)
        bot = [P(-hx, y, -hz), P(hx, y, -hz), P(hx, y, hz), P(-hx, y, hz)]
        top = [P(-hx + bx, y + sy, -hz + bz), P(hx - bx, y + sy, -hz + bz), P(hx - bx, y + sy, hz - bz), P(-hx + bx, y + sy, hz - bz)]
        return self.hexa(bot, top, layer, cls, top_layer, uv=uv, solid=solid, tint=tint, tag=tag, side_layers=side_layers)

    def block(self, x0, x1, y0, y1, z0, z1, layer, **kw):
        return self.box((x0 + x1) * 0.5, y0, (z0 + z1) * 0.5, x1 - x0, y1 - y0, z1 - z0, layer, **kw)

    def prism(self, poly, z0, z1, layer, cls=None, solid=True, tint=None, uv=None, tag='', cap_layer=None):
        """Extrude a convex polygon given in local (x, y) along local z from z0 to z1."""
        poly = [(float(a), float(b)) for a, b in poly]
        f0 = self.W([(a, b, z0) for a, b in poly])
        f1 = self.W([(a, b, z1) for a, b in poly])
        tn = tint or self.tint()
        cl = self._cls(cls)
        cl_lay = layer if cap_layer is None else cap_layer
        faces = [Face(f0, cl_lay, cl, uv, tint=tn), Face(f1, cl_lay, cl, uv, tint=tn)]
        n = len(poly)
        for i in range(n):
            j = (i + 1) % n
            faces.append(Face(np.array([f0[i], f0[j], f1[j], f1[i]]), layer, cl, uv, tint=tn))
        orient_outward(faces)
        return self.add(faces, solid, tag)

    def prism_y(self, poly, y0, y1, layer, cls=None, solid=True, tint=None, top_layer=None, uv=None, tag=''):
        """Extrude a convex polygon given in local (x, z) vertically from y0 to y1."""
        b = self.W([(a, y0, c) for a, c in poly])
        t = self.W([(a, y1, c) for a, c in poly])
        tn = tint or self.tint()
        cl = self._cls(cls)
        faces = [Face(t, top_layer if top_layer is not None else layer, cl, uv, tint=tn), Face(b, layer, cl, uv, tint=tn)]
        n = len(poly)
        for i in range(n):
            j = (i + 1) % n
            faces.append(Face(np.array([b[i], b[j], t[j], t[i]]), layer, cl, uv, tint=tn))
        orient_outward(faces)
        return self.add(faces, solid, tag)

    def lathe(self, x, z, profile, n, layer, cls=None, solid=True, smooth=True, tint=None, phase=0.0, top_layer=None, tag='', uv=None, sway=0.0):
        """Solid of revolution about the local vertical through (x, z). profile = [(r, y), ...]
        bottom to top. Convex when r(y) is concave. r == 0 at an end closes it to a point."""
        tn = tint or self.tint()
        cl = self._cls(cls)
        c = self.W([x, 0, z])
        cx, cz = float(c[0]), float(c[2])
        rings = []
        for r, yy in profile:
            ring = [(x + r * math.cos(phase + 2 * math.pi * k / n), yy, z + r * math.sin(phase + 2 * math.pi * k / n)) for k in range(n)]
            rings.append(self.W(ring))
        rmax = max(r for r, _ in profile)
        uvr = uv or ('cyl', cx, cz, max(rmax, 0.05), n)
        faces = []
        for i in range(len(profile) - 1):
            r0, r1 = profile[i][0], profile[i + 1][0]
            A, B = rings[i], rings[i + 1]
            dr = r1 - r0
            dy = profile[i + 1][1] - profile[i][1]
            k = -dr / dy if abs(dy) > 1e-9 else 0.0
            nf = ('cone', cx, cz, k) if smooth else None
            if abs(dy) < 1e-9:
                nf = None
            for j in range(n):
                jj = (j + 1) % n
                if r0 < 1e-6:
                    poly = [A[j], B[jj], B[j]]
                elif r1 < 1e-6:
                    poly = [A[j], A[jj], B[j]]
                else:
                    poly = [A[j], A[jj], B[jj], B[j]]
                faces.append(Face(np.array(poly), layer, cl, uvr, nf, sway=sway, tint=tn))
        if profile[0][0] > 1e-6:
            faces.append(Face(rings[0][::-1], layer, cl, None, tint=tn, sway=sway))
        if profile[-1][0] > 1e-6:
            faces.append(Face(rings[-1], top_layer if top_layer is not None else layer, cl, None, tint=tn, sway=sway))
        if smooth:
            # smooth side faces must still wind outward
            pass
        orient_outward(faces)
        return self.add(faces, solid, tag)

    def cyl(self, x, z, r, y0, y1, n, layer, r_top=None, **kw):
        rt = r if r_top is None else r_top
        return self.lathe(x, z, [(r, y0), (rt, y1)], n, layer, **kw)

    def beam(self, p0, p1, w, h, layer, cls=None, solid=True, tint=None, roll_up=None, tag=''):
        """Rectangular timber between two local points; texture grain runs along it."""
        a = self.W(p0)
        b = self.W(p1)
        ax = _norm(b - a)
        up = np.array([0.0, 1.0, 0.0]) if roll_up is None else _norm(self.Wd(roll_up))
        if abs(np.dot(up, ax)) > 0.95:
            up = self.Wd([0, 0, 1.0])
        s = _norm(np.cross(ax, up))
        u = _norm(np.cross(s, ax))
        hw, hh = w * 0.5, h * 0.5
        corners = [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)]
        bot = np.array([a + s * cx + u * cy for cx, cy in corners])
        top = np.array([b + s * cx + u * cy for cx, cy in corners])
        tn = tint or self.tint(0.08)
        cl = self._cls(cls)
        uv = ('axis', ax)
        faces = [Face(bot[::-1], layer, cl, None, tint=tn), Face(top, layer, cl, None, tint=tn)]
        for i in range(4):
            j = (i + 1) % 4
            faces.append(Face(np.array([bot[i], bot[j], top[j], top[i]]), layer, cl, uv, tint=tn))
        orient_outward(faces)
        return self.add(faces, solid, tag)

    def quad(self, pts, layer, cls=None, two_sided=False, uv=None, sway=0.0, tint=None):
        """Open polygon (detail). Local points, counter-clockwise seen from the front."""
        p = self.W(pts)
        tn = tint or (1.0, 1.0, 1.0)
        cl = self._cls(cls)
        faces = [Face(p, layer, cl, uv, sway=sway, tint=tn)]
        if two_sided:
            faces.append(Face(p[::-1].copy(), layer, cl, uv, sway=sway, tint=tn))
        return self.add(faces, False)

    def blob(self, x, y, z, rx, ry, rz, layer, cls=None, n=8, rough=0.18, sway=0.0, tint=None):
        """Lumpy ellipsoid (foliage, sacks, rubble). Detail, smooth-shaded."""
        tn = tint or self.tint(0.1)
        cl = self._cls(cls)
        rng = self.rng
        rings = max(4, n // 2)
        pts = {}
        noise = [[1.0 + rng.uniform(-rough, rough) for _ in range(n)] for _ in range(rings + 1)]
        for i in range(rings + 1):
            th = math.pi * i / rings
            for j in range(n):
                ph = 2 * math.pi * j / n
                k = noise[i][j] if 0 < i < rings else 1.0
                pts[(i, j)] = (x + rx * k * math.sin(th) * math.cos(ph), y + ry * k * math.cos(th), z + rz * k * math.sin(th) * math.sin(ph))
        c = self.W([x, y, z])
        faces = []
        for i in range(rings):
            for j in range(n):
                jj = (j + 1) % n
                if i == 0:
                    poly = [pts[(0, 0)], pts[(1, jj)], pts[(1, j)]]
                elif i == rings - 1:
                    poly = [pts[(i, j)], pts[(i, jj)], pts[(rings, 0)]]
                else:
                    poly = [pts[(i, j)], pts[(i, jj)], pts[(i + 1, jj)], pts[(i + 1, j)]]
                    # split into triangles: lumpy quads are not planar
                    for tri in ([poly[0], poly[1], poly[2]], [poly[0], poly[2], poly[3]]):
                        faces.append(Face(self.W(tri), layer, cl, ('sph', c, max(rx, rz)), ('sph', c, ry / max(rx, rz)), sway=sway, tint=tn))
                    continue
                faces.append(Face(self.W(poly), layer, cl, ('sph', c, max(rx, rz)), ('sph', c, ry / max(rx, rz)), sway=sway, tint=tn))
        for f in faces:
            if np.dot(f.normal(), f.p.mean(0) - c) < 0:
                f.p = f.p[::-1].copy()
                f.n = None
        return self.add(faces, False)

    # -- bookkeeping for the construction site -------------------------------------------------
    def mass_rect(self, x, z, sx, sz, y0, y1, yaw=0.0):
        c = self.W([x, 0, z])
        self.masses.append(dict(kind='rect', x=float(c[0]), z=float(c[2]), sx=sx, sz=sz, yaw=self._yaw + yaw, y0=float(c[1] + y0), y1=float(c[1] + y1)))

    def mass_round(self, x, z, r, y0, y1):
        c = self.W([x, 0, z])
        self.masses.append(dict(kind='round', x=float(c[0]), z=float(c[2]), r=r, y0=float(c[1] + y0), y1=float(c[1] + y1)))

    def frame(self, kind, **params):
        """Roof framing shown before the covering goes on. Positions are local; stored in world."""
        p = dict(params)
        for k in ('c', 'a', 'b'):
            if k in p:
                p[k] = [float(v) for v in self.W(p[k])]
        p['yaw'] = self._yaw + p.get('yaw', 0.0)
        p['kind'] = kind
        self.frames.append(p)

    def mark_node(self, name, origin):
        self.nodes[name] = [float(v) for v in self.W(origin)]


# --------------------------------------------------------------------------------------------
# Tessellation: faces -> triangle arrays with UVs, normals, layer/class and tint
# --------------------------------------------------------------------------------------------
def _basis(n):
    if abs(n[1]) > 0.92:
        t = np.array([1.0, 0.0, 0.0])
        b = np.array([0.0, 0.0, -1.0]) if n[1] > 0 else np.array([0.0, 0.0, 1.0])
        return t, b
    t = _norm(np.array([n[2], 0.0, -n[0]]))
    b = np.cross(n, t)
    if b[1] < 0:
        b = -b
        t = -t
    return t, b


def _clip2(poly, axis, val, keep_less):
    out = []
    n = len(poly)
    for i in range(n):
        a, b = poly[i], poly[(i + 1) % n]
        da = (a[axis] - val) if keep_less else (val - a[axis])
        db = (b[axis] - val) if keep_less else (val - b[axis])
        ina, inb = da <= 1e-9, db <= 1e-9
        if ina:
            out.append(a)
        if ina != inb:
            t = da / (da - db)
            out.append(a + (b - a) * t)
    return out


def _uv(face, P, n):
    s = SCALE[face.layer]
    u = face.uv
    if u is None or u[0] == 'off':
        t, b = _basis(n)
        uv = np.stack([P @ t, P @ b], 1)
        if u is not None:
            uv = uv + np.array([u[1], u[2]])
    elif u[0] == 'axis':
        ax = np.asarray(u[1])
        side = _norm(np.cross(n, ax))
        if np.linalg.norm(side) < 1e-6:
            side = _basis(n)[0]
        uv = np.stack([P @ side, P @ ax], 1)
    elif u[0] == 'cyl':
        _, cx, cz, r, nseg = u
        ang = np.arctan2(P[:, 2] - cz, P[:, 0] - cx)
        # unwrap within the face so a seam face does not smear the whole texture
        a0 = ang[0]
        ang = a0 + (ang - a0 + np.pi) % (2 * np.pi) - np.pi
        circ = 2 * np.pi * r
        reps = max(1, round(circ / s))
        uv = np.stack([ang / (2 * np.pi) * reps * s, P[:, 1]], 1)
    elif u[0] == 'sph':
        _, c, r = u
        d = P - np.asarray(c)
        ang = np.arctan2(d[:, 2], d[:, 0])
        a0 = ang[0]
        ang = a0 + (ang - a0 + np.pi) % (2 * np.pi) - np.pi
        el = np.arctan2(d[:, 1], np.hypot(d[:, 0], d[:, 2]))
        uv = np.stack([ang * r, el * r], 1)
    else:
        raise ValueError(u)
    return uv / s


def _normals(face, P, n):
    nf = face.nf
    if nf is None:
        return np.repeat(n[None, :], len(P), 0)
    if nf[0] == 'cyl' or nf[0] == 'cone':
        cx, cz = nf[1], nf[2]
        k = nf[3] if nf[0] == 'cone' else 0.0
        d = np.stack([P[:, 0] - cx, np.zeros(len(P)), P[:, 2] - cz], 1)
        ln = np.linalg.norm(d, axis=1, keepdims=True)
        d = np.where(ln > 1e-9, d / np.maximum(ln, 1e-9), n[None, :])
        d[:, 1] = k
        d = d / np.linalg.norm(d, axis=1, keepdims=True)
        # keep the smooth normal on the same side as the flat one
        flip = (d @ n) < 0
        d[flip] = -d[flip]
        return d
    if nf[0] == 'sph':
        c, sy = np.asarray(nf[1]), nf[2]
        d = P - c
        d[:, 1] /= max(sy * sy, 1e-3)
        d = d / np.maximum(np.linalg.norm(d, axis=1, keepdims=True), 1e-9)
        flip = (d @ n) < 0
        d[flip] = -d[flip]
        return d
    return np.repeat(n[None, :], len(P), 0)


def tessellate(faces, cell=(3.0, 1.5)):
    """Faces -> dict of flat arrays (one vertex per triangle corner, deduplicated later)."""
    pos, nor, uv, lay, tin, sw, inner = [], [], [], [], [], [], []
    for f in faces:
        p = f.p
        if len(p) < 3:
            continue
        n = f.normal()
        if not np.all(np.isfinite(n)) or np.linalg.norm(n) < 0.5:
            continue
        t, b = _basis(n)
        o = p[0]
        q = np.stack([(p - o) @ t, (p - o) @ b], 1)
        lo, hi = q.min(0), q.max(0)
        su, sv = cell
        polys = []
        if f.nf is None and (hi[0] - lo[0] > su * 1.3 or hi[1] - lo[1] > sv * 1.3) and f.cls != CLOTH:
            nu = max(1, int(math.ceil((hi[0] - lo[0]) / su)))
            nv = max(1, int(math.ceil((hi[1] - lo[1]) / sv)))
            base = [q[i] for i in range(len(q))]
            for iu in range(nu):
                u0 = lo[0] + (hi[0] - lo[0]) * iu / nu
                u1 = lo[0] + (hi[0] - lo[0]) * (iu + 1) / nu
                cu = _clip2(base, 0, u0, False)
                cu = _clip2(cu, 0, u1, True) if len(cu) >= 3 else []
                if len(cu) < 3:
                    continue
                for iv in range(nv):
                    v0 = lo[1] + (hi[1] - lo[1]) * iv / nv
                    v1 = lo[1] + (hi[1] - lo[1]) * (iv + 1) / nv
                    cv = _clip2(cu, 1, v0, False)
                    cv = _clip2(cv, 1, v1, True) if len(cv) >= 3 else []
                    if len(cv) >= 3:
                        polys.append(np.array([o + t * a[0] + b * a[1] for a in cv]))
        else:
            polys.append(p)
        for P in polys:
            k = len(P)
            idx = []
            for i in range(1, k - 1):
                idx += [0, i, i + 1]
            T = P[idx]
            pos.append(T)
            nor.append(_normals(f, T, n))
            uv.append(_uv(f, T, n))
            m = len(T)
            lay.append(np.tile([float(f.layer), float(f.cls)], (m, 1)))
            tin.append(np.tile(f.tint, (m, 1)))
            sw.append(np.full(m, f.sway))
            inner.append(np.full(m, 1 if f.inner else 0, dtype=np.int8))
    if not pos:
        return None
    return dict(pos=np.concatenate(pos), nor=np.concatenate(nor), uv=np.concatenate(uv), uv2=np.concatenate(lay),
                tint=np.concatenate(tin), sway=np.concatenate(sw), inner=np.concatenate(inner))


# --------------------------------------------------------------------------------------------
# Ambient occlusion baked into vertex colours (ray casts against solid AABBs + the ground)
# --------------------------------------------------------------------------------------------
def _dirs(nr=14, seed=3):
    rng = np.random.default_rng(seed)
    out = []
    for i in range(nr):
        u1 = (i + 0.5) / nr
        u2 = (i * 0.618034) % 1.0
        r = math.sqrt(u1)
        th = 2 * math.pi * u2
        out.append((r * math.cos(th), math.sqrt(max(0.0, 1 - u1)), r * math.sin(th)))
    return np.array(out)


def bake_ao(pos, nor, boxes, maxd=4.5, strength=0.85, ground=True):
    """pos/nor (N,3); boxes (M,2,3). Returns occlusion factor 0..1 (1 = open)."""
    N = len(pos)
    if N == 0:
        return np.ones(0)
    D = _dirs()
    R = len(D)
    out = np.ones(N)
    if len(boxes) == 0 and not ground:
        return out
    blo = boxes[:, 0, :] if len(boxes) else np.zeros((0, 3))
    bhi = boxes[:, 1, :] if len(boxes) else np.zeros((0, 3))
    order = np.lexsort((pos[:, 2], pos[:, 0]))
    CH = 768
    for s in range(0, N, CH):
        ids = order[s:s + CH]
        P = pos[ids] + nor[ids] * 0.04
        Nn = nor[ids]
        # tangent frames
        a = np.where(np.abs(Nn[:, 1:2]) < 0.9, np.array([[0, 1.0, 0]]), np.array([[1.0, 0, 0]]))
        T = np.cross(a, Nn)
        T /= np.linalg.norm(T, axis=1, keepdims=True)
        B = np.cross(Nn, T)
        dirs = D[None, :, 0:1] * T[:, None, :] + D[None, :, 1:2] * Nn[:, None, :] + D[None, :, 2:3] * B[:, None, :]  # (n,R,3)
        hit = np.zeros(dirs.shape[:2], dtype=bool)
        if ground:
            dy = dirs[:, :, 1]
            tg = np.where(dy < -1e-4, -P[:, None, 1] / np.minimum(dy, -1e-4), np.inf)
            hit |= (tg > 0) & (tg < maxd)
        if len(blo):
            clo, chi = P.min(0) - maxd, P.max(0) + maxd
            sel = np.all(bhi >= clo, 1) & np.all(blo <= chi, 1)
            if sel.any():
                lo = blo[sel][None, None, :, :]
                hi = bhi[sel][None, None, :, :]
                o = P[:, None, None, :]
                d = dirs[:, :, None, :]
                inv = 1.0 / np.where(np.abs(d) < 1e-9, 1e-9, d)
                t0 = (lo - o) * inv
                t1 = (hi - o) * inv
                tmin = np.minimum(t0, t1).max(-1)
                tmax = np.maximum(t0, t1).min(-1)
                h = (tmin > 0.0) & (tmin <= tmax) & (tmin < maxd)
                hit |= h.any(-1)
        occ = hit.mean(1)
        out[ids] = 1.0 - strength * occ
    return out


# --------------------------------------------------------------------------------------------
# Assembly: pieces -> merged node meshes
# --------------------------------------------------------------------------------------------
def occluder_boxes(pieces, min_vol=0.25):
    bx = []
    for pc in pieces:
        if not pc.solid:
            continue
        lo, hi = pc.aabb()
        if np.prod(hi - lo) < min_vol:
            continue
        bx.append((lo, hi))
    return np.array(bx) if bx else np.zeros((0, 2, 3))


def finish_arrays(arr, boxes, ao=True):
    if arr is None:
        return None
    if ao:
        occ = bake_ao(arr['pos'], arr['nor'], boxes)
    else:
        occ = np.ones(len(arr['pos']))
    col = arr['tint'] * occ[:, None]
    col = np.clip(col, 0.0, 1.0)
    rgba = np.concatenate([col, arr['sway'][:, None]], 1)
    arr['col'] = rgba
    return arr


def dedupe(arr):
    """Index the triangle soup (merge identical vertices)."""
    keys = np.concatenate([np.round(arr['pos'], 4), np.round(arr['nor'], 3), np.round(arr['uv'], 4), arr['uv2'],
                           np.round(arr['col'], 3)], 1)
    uniq, inv = np.unique(keys, axis=0, return_inverse=True)
    inv = inv.reshape(-1)
    first = np.zeros(len(uniq), dtype=np.int64)
    first[inv[::-1]] = np.arange(len(inv))[::-1]
    out = {k: arr[k][first] for k in ('pos', 'nor', 'uv', 'uv2', 'col')}
    out['idx'] = inv.astype(np.uint32)
    return out


def concat(arrs):
    arrs = [a for a in arrs if a is not None]
    if not arrs:
        return None
    return {k: np.concatenate([a[k] for a in arrs]) for k in arrs[0]}


# --------------------------------------------------------------------------------------------
# GLB writer
# --------------------------------------------------------------------------------------------
class Glb:
    def __init__(self):
        self.j = dict(asset=dict(version='2.0', generator='TheLastCrusade citadel kit'), scenes=[dict(nodes=[])], scene=0,
                      nodes=[], meshes=[], accessors=[], bufferViews=[], buffers=[], materials=[])
        self.bin = bytearray()
        self.mat = {}

    def material(self, name):
        if name not in self.mat:
            self.mat[name] = len(self.j['materials'])
            self.j['materials'].append(dict(name=name, pbrMetallicRoughness=dict(baseColorFactor=[0.7, 0.66, 0.6, 1.0], metallicFactor=0.0, roughnessFactor=0.9)))
        return self.mat[name]

    def _view(self, data, target=None):
        while len(self.bin) % 4:
            self.bin.append(0)
        off = len(self.bin)
        self.bin += data
        v = dict(buffer=0, byteOffset=off, byteLength=len(data))
        if target:
            v['target'] = target
        self.j['bufferViews'].append(v)
        return len(self.j['bufferViews']) - 1

    def _acc(self, arr, comp, typ, target=34962, normalized=False, minmax=False):
        data = np.ascontiguousarray(arr).tobytes()
        v = self._view(data, target)
        a = dict(bufferView=v, componentType=comp, count=int(arr.shape[0]), type=typ)
        if normalized:
            a['normalized'] = True
        if minmax:
            a['min'] = [float(x) for x in arr.min(0)]
            a['max'] = [float(x) for x in arr.max(0)]
        self.j['accessors'].append(a)
        return len(self.j['accessors']) - 1

    def mesh(self, name, prims):
        """prims: list of (material name, deduped arrays)."""
        ps = []
        for mname, a in prims:
            if a is None or len(a['idx']) == 0:
                continue
            attrs = dict(POSITION=self._acc(a['pos'].astype(np.float32), 5126, 'VEC3', minmax=True),
                         NORMAL=self._acc(a['nor'].astype(np.float32), 5126, 'VEC3'),
                         TEXCOORD_0=self._acc(a['uv'].astype(np.float32), 5126, 'VEC2'),
                         TEXCOORD_1=self._acc(a['uv2'].astype(np.float32), 5126, 'VEC2'),
                         COLOR_0=self._acc(np.round(np.clip(a['col'], 0, 1) * 255).astype(np.uint8), 5121, 'VEC4', normalized=True))
            idx = a['idx']
            if idx.max() < 65535:
                ia = self._acc(idx.astype(np.uint16), 5123, 'SCALAR', target=34963)
            else:
                ia = self._acc(idx.astype(np.uint32), 5125, 'SCALAR', target=34963)
            ps.append(dict(attributes=attrs, indices=ia, material=self.material(mname), mode=4))
        if not ps:
            return None
        self.j['meshes'].append(dict(name=name, primitives=ps))
        return len(self.j['meshes']) - 1

    def node(self, name, mesh=None, translation=None, parent=None):
        nd = dict(name=name)
        if mesh is not None:
            nd['mesh'] = mesh
        if translation is not None:
            nd['translation'] = [float(x) for x in translation]
        self.j['nodes'].append(nd)
        i = len(self.j['nodes']) - 1
        if parent is None:
            self.j['scenes'][0]['nodes'].append(i)
        else:
            self.j['nodes'][parent].setdefault('children', []).append(i)
        return i

    def write(self, path):
        while len(self.bin) % 4:
            self.bin.append(0)
        self.j['buffers'] = [dict(byteLength=len(self.bin))]
        if not self.j['materials']:
            del self.j['materials']
        js = json.dumps(self.j, separators=(',', ':')).encode()
        while len(js) % 4:
            js += b' '
        total = 12 + 8 + len(js) + 8 + len(self.bin)
        with open(path, 'wb') as fh:
            fh.write(struct.pack('<III', 0x46546C67, 2, total))
            fh.write(struct.pack('<II', len(js), 0x4E4F534A))
            fh.write(js)
            fh.write(struct.pack('<II', len(self.bin), 0x004E4942))
            fh.write(bytes(self.bin))


def shift(arr, d):
    a = dict(arr)
    a['pos'] = arr['pos'] - np.asarray(d)
    return a
