"""Architectural components. Facade helpers work in the current frame: the facade plane is z = 0,
its outside faces +Z, x runs along it, y is up. Use sides() to visit the four faces of a block."""
import math
from contextlib import contextmanager
import numpy as np
from kit import Kit, L, STRUCT, ROOF, DECOR, TIMBERWORK, CLOTH, FOLIAGE

PI = math.pi

CRUSADER = dict(wall=L['FrankAshlar'], trim=L['FrankAshlar'], base=L['FrankAshlar'], walk=L['Flagstones'],
                roof=L['OldTile'], shingle=L['Shingle'], merlon='frank', render=L['LimeRender'], culture='crusader',
                dark=L['Basalt'])
AYYUBID = dict(wall=L['Bossage'], trim=L['FineAshlar'], base=L['Bossage'], walk=L['Flagstones'],
               roof=L['Lead'], shingle=L['Shingle'], merlon='ayyubid', render=L['LimeRender'], culture='sultanate',
               dark=L['Basalt'])


@contextmanager
def side(K, which, sx, sz):
    """Frame on one face of a centred sx * sz block: 'front' (+Z), 'back', 'right' (+X), 'left'."""
    if which == 'front':
        ctx = K.at(0, 0, sz * 0.5, 0)
    elif which == 'back':
        ctx = K.at(0, 0, -sz * 0.5, PI)
    elif which == 'right':
        ctx = K.at(sx * 0.5, 0, 0, PI * 0.5)
    else:
        ctx = K.at(-sx * 0.5, 0, 0, -PI * 0.5)
    with ctx:
        yield sx if which in ('front', 'back') else sz


def sides(K, sx, sz, which=('front', 'right', 'back', 'left')):
    for w in which:
        with side(K, w, sx, sz) as width:
            yield w, width


# --------------------------------------------------------------------------------------------
# Curves
# --------------------------------------------------------------------------------------------
def arch_curve(kind, span, rise=None, n=10, off=0.0):
    """Points (x, y) of an arch intrados (off=0) or a parallel curve (off>0 = extrados), from the
    left springing to the right springing, springing at y = 0, centred on x = 0."""
    h = span * 0.5
    pts = []
    if kind == 'round':
        R = h + off
        for i in range(n + 1):
            a = PI - PI * i / n
            pts.append((R * math.cos(a), R * math.sin(a)))
        return pts, [pts[:n // 2 + 1], pts[n // 2:]]
    if kind == 'flat':
        return [(-h - off, 0), (-h - off, off), (h + off, off), (h + off, 0)], None
    # pointed: two arcs, centres at +-e
    e = span * (0.18 if kind == 'pointed' else 0.32)
    R = h + e
    Ro = R + off
    apex_a = math.acos(e / R)           # angle (from the centre at +e) where the left arc meets x = 0
    left = []
    m = n // 2
    a0 = PI
    a1 = PI - apex_a
    for i in range(m + 1):
        a = a0 + (a1 - a0) * i / m
        left.append((e + Ro * math.cos(a), Ro * math.sin(a)))
    # the extrados apex: both arcs meet at x = 0
    if off > 0:
        y_apex = math.sqrt(max(Ro * Ro - e * e, 0))
        left[-1] = (0.0, y_apex)
    right = [(-x, y) for x, y in reversed(left)]
    return left + right[1:], [left, right]


def _apex(kind, span):
    h = span * 0.5
    if kind == 'round':
        return h
    if kind == 'flat':
        return 0.0
    e = span * (0.18 if kind == 'pointed' else 0.32)
    R = h + e
    return math.sqrt(R * R - e * e)


def arch_wall(K, x0, x1, top, xc, span, spring, z0, z1, layer, ring_layer=None, ring_b=None, kind='pointed',
              ring=0.55, n=10, cls=None, jamb_layer=None, keystone=None):
    """Wall panel [x0, x1] x [0, top] x [z0, z1] pierced by an arched opening of width span centred
    at xc, springing at height spring. Built from convex pieces (piers, jambs, voussoirs, spandrels).
    ring_b alternates voussoir layers (ablaq). Returns the apex height of the intrados."""
    rl = ring_layer if ring_layer is not None else layer
    jl = jamb_layer if jamb_layer is not None else rl
    h = span * 0.5
    ap = _apex(kind, span)
    outer = h + ring
    # piers left / right of the ring, full height
    if xc - outer - x0 > 0.05:
        K.block(x0, xc - outer, 0, top, z0, z1, layer, cls=cls)
    if x1 - (xc + outer) > 0.05:
        K.block(xc + outer, x1, 0, top, z0, z1, layer, cls=cls)
    # jambs below the springing
    if spring > 0.05:
        K.block(xc - outer, xc - h, 0, spring, z0, z1, jl, cls=cls)
        K.block(xc + h, xc + outer, 0, spring, z0, z1, jl, cls=cls)
    if kind == 'flat':
        K.block(xc - outer, xc + outer, spring, spring + ring, z0, z1, rl, cls=cls)
        if top > spring + ring + 0.05:
            K.block(xc - outer, xc + outer, spring + ring, top, z0, z1, layer, cls=cls)
        return spring
    inner, halves_i = arch_curve(kind, span, n=n)
    outer_c, halves_o = arch_curve(kind, span, n=n, off=ring)
    k = 0
    for hi, ho in zip(halves_i, halves_o):
        for i in range(len(hi) - 1):
            a, b = hi[i], hi[i + 1]
            c, d = ho[i], ho[i + 1]
            poly = [(a[0] + xc, a[1] + spring), (b[0] + xc, b[1] + spring), (d[0] + xc, d[1] + spring), (c[0] + xc, c[1] + spring)]
            lay = rl if (ring_b is None or k % 2 == 0) else ring_b
            if keystone is not None and ((hi is halves_i[0] and i == len(hi) - 2) or (hi is halves_i[1] and i == 0)):
                lay = keystone
            K.prism(_convex(poly), z0, z1, lay, cls=cls)
            k += 1
            # spandrel above this voussoir up to the panel top
            if top > spring + max(c[1], d[1]) + 0.03:
                sp = [(c[0] + xc, c[1] + spring), (d[0] + xc, d[1] + spring), (d[0] + xc, top), (c[0] + xc, top)]
                if abs(d[0] - c[0]) > 0.02:
                    K.prism(_convex(sp), z0, z1, layer, cls=cls)
    return spring + ap


def _convex(poly):
    """Order a small polygon counter-clockwise (input is a quad that may be bow-tied)."""
    p = np.array(poly, dtype=float)
    c = p.mean(0)
    a = np.arctan2(p[:, 1] - c[1], p[:, 0] - c[0])
    p = p[np.argsort(a)]
    # drop duplicate points
    out = []
    for q in p:
        if not out or np.hypot(*(q - out[-1])) > 1e-4:
            out.append(q)
    if len(out) > 2 and np.hypot(*(out[0] - out[-1])) < 1e-4:
        out.pop()
    return [tuple(q) for q in out]


# --------------------------------------------------------------------------------------------
# Small facade elements (details)
# --------------------------------------------------------------------------------------------
def opening_poly(kind, w, h, n=8):
    """Polygon (x, y) of an opening w wide and h tall standing on y = 0 (convex)."""
    if kind == 'rect':
        return [(-w / 2, 0), (w / 2, 0), (w / 2, h), (-w / 2, h)]
    ap = _apex(kind if kind != 'lancet' else 'pointed', w)
    spring = max(0.0, h - ap)
    pts, _ = arch_curve('round' if kind == 'round' else 'pointed', w, n=n)
    poly = [(-w / 2, 0), (w / 2, 0)]
    poly += [(x, y + spring) for x, y in reversed(pts)]
    out = []
    for q in poly:
        if not out or math.hypot(q[0] - out[-1][0], q[1] - out[-1][1]) > 1e-4:
            out.append(q)
    return out


def window(K, x, y, w, h, kind='pointed', frame=L['FineAshlar'], depth=0.25, sill=True, glass=L['Void'], grille=False, shutters=None):
    """Recessed window: dark/glass pane set back, a proud stone frame and a sill."""
    poly = opening_poly(kind, w, h)
    K.quad([(px + x, py + y, 0.03) for px, py in poly], glass, cls=STRUCT)
    fr = 0.16
    ap = _apex('round' if kind == 'round' else 'pointed', w) if kind != 'rect' else 0.0
    spring = max(0.0, h - ap)
    # jambs
    K.block(x - w / 2 - fr, x - w / 2, y, y + spring + 0.02, 0, 0.09, frame, solid=False)
    K.block(x + w / 2, x + w / 2 + fr, y, y + spring + 0.02, 0, 0.09, frame, solid=False)
    if kind == 'rect':
        K.block(x - w / 2 - fr, x + w / 2 + fr, y + h, y + h + 0.22, 0, 0.1, frame, solid=False)
    else:
        inner, halves = arch_curve('round' if kind == 'round' else 'pointed', w, n=8)
        outer, halves_o = arch_curve('round' if kind == 'round' else 'pointed', w, n=8, off=fr)
        for hi, ho in zip(halves, halves_o):
            for i in range(len(hi) - 1):
                a, b = hi[i], hi[i + 1]
                c, d = ho[i], ho[i + 1]
                poly2 = [(a[0] + x, a[1] + y + spring), (b[0] + x, b[1] + y + spring), (d[0] + x, d[1] + y + spring), (c[0] + x, c[1] + y + spring)]
                K.prism(_convex(poly2), 0, 0.09, frame, solid=False)
    if sill:
        K.block(x - w / 2 - 0.22, x + w / 2 + 0.22, y - 0.12, y, -0.02, 0.16, frame, solid=False)
    if grille:
        for k in range(1, 4):
            gx = x - w / 2 + w * k / 4
            K.block(gx - 0.02, gx + 0.02, y, y + spring + ap * 0.7, 0.03, 0.06, L['Iron'], solid=False)
    if shutters:
        for s in (-1, 1):
            sx0 = x + s * (w / 2 + 0.02)
            K.block(min(sx0, sx0 + s * w / 2), max(sx0, sx0 + s * w / 2), y, y + max(spring, h * 0.8), 0.04, 0.09, shutters, solid=False)


def slit(K, x, y, h=1.5, w=0.13, frame=L['FineAshlar'], cross=False):
    """Arrow slit with a dressed surround."""
    K.quad([(x - w / 2, y, 0.02), (x + w / 2, y, 0.02), (x + w / 2, y + h, 0.02), (x - w / 2, y + h, 0.02)], L['Void'])
    K.block(x - w / 2 - 0.16, x - w / 2, y - 0.05, y + h + 0.05, 0, 0.05, frame, solid=False)
    K.block(x + w / 2, x + w / 2 + 0.16, y - 0.05, y + h + 0.05, 0, 0.05, frame, solid=False)
    K.block(x - w / 2 - 0.16, x + w / 2 + 0.16, y + h, y + h + 0.16, 0, 0.05, frame, solid=False)
    K.block(x - w / 2 - 0.16, x + w / 2 + 0.16, y - 0.16, y, 0, 0.05, frame, solid=False)
    if cross:
        K.quad([(x - 0.3, y + h * 0.62, 0.025), (x + 0.3, y + h * 0.62, 0.025), (x + 0.3, y + h * 0.62 + 0.1, 0.025), (x - 0.3, y + h * 0.62 + 0.1, 0.025)], L['Void'])


def door(K, x, w, h, kind='pointed', leaf=L['Boards'], frame=L['FineAshlar'], recess=0.35, studs=True, ring=0.4,
         ablaq=None, open_=False, node_prefix=None, hinge_z=None):
    """Doorway on the facade: a proud arched frame, a recessed timber door with ironwork.
    With node_prefix the two leaves become LeftDoor/RightDoor nodes hinged at the jambs."""
    zf, zb = 0.0, 0.45
    ap = _apex(kind, w)
    spring = max(0.3, h - ap)
    arch_wall(K, x - w / 2 - ring - 0.35, x + w / 2 + ring + 0.35, spring + ap + ring + 0.25, x, w, spring, zf, zb, frame,
              ring_layer=frame, ring_b=ablaq, kind=kind, ring=ring, n=10, cls=STRUCT)
    # leaves
    zl = zf - recess
    poly = opening_poly(kind if kind != 'flat' else 'rect', w, h)
    if node_prefix:
        for name, sgn in (('LeftDoor', 1), ('RightDoor', -1)):
            hx = x + sgn * w / 2
            K.mark_node(name, (hx, 0, zl + 0.08 if hinge_z is None else hinge_z))
            with K.node_as(name):
                K.block(min(hx, x), max(hx, x), 0, spring + ap * 0.55, zl, zl + 0.16, leaf, solid=False)
                for yy in (0.6, spring * 0.5 + 0.8, spring + ap * 0.35):
                    K.block(min(hx, x) + 0.05, max(hx, x) - 0.05, yy, yy + 0.09, zl + 0.16, zl + 0.2, L['Iron'], solid=False)
    else:
        K.quad([(px + x, py, zl) for px, py in poly], leaf)
        for yy in (0.5, h * 0.45, h * 0.75):
            K.block(x - w / 2 + 0.05, x + w / 2 - 0.05, yy, yy + 0.08, zl, zl + 0.04, L['Iron'], solid=False)
        K.block(x - 0.02, x + 0.02, 0, h * 0.85, zl, zl + 0.03, L['Iron'], solid=False)
    # reveal (dark) behind the frame
    K.quad([(px + x, py, zl - 0.02) for px, py in poly], L['Void'])
    for s in (-1, 1):
        K.block(x + s * w / 2 - (0.02 if s > 0 else -0.02) * 0, x + s * w / 2 + s * 0.02, 0, spring, zl, zf, frame, solid=False)
    return spring + ap


def string_course(K, x0, x1, y, layer, h=0.22, proj=0.12):
    K.block(x0 - proj, x1 + proj, y, y + h, -0.02, proj, layer, solid=False, tint=K.tint(0.03))


def buttress(K, x, w, h, depth, layer, steps=2):
    y = 0.0
    d = depth
    for i in range(steps):
        hh = h * (0.55 if i == 0 else 0.45 / max(1, steps - 1))
        K.block(x - w / 2, x + w / 2, y, y + hh, -0.1, d, layer)
        y += hh
        d *= 0.6
    K.box(x, y, d * 0.5 - 0.05, w, 0.35, d + 0.1, layer, batter=0.0, batter_z=d * 0.45)


# --------------------------------------------------------------------------------------------
# Battlements, machicolations, hoardings
# --------------------------------------------------------------------------------------------
def merlon(K, x, y, w, h, t, st, slitted=False):
    lay = st['wall'] if st['merlon'] == 'frank' else st['trim']
    K.block(x - w / 2, x + w / 2, y, y + h, -t, 0, lay)
    if st['merlon'] == 'ayyubid':
        # pyramidal cap (Aleppo/Damascus)
        K.prism([(x - w / 2, y + h), (x + w / 2, y + h), (x, y + h + w * 0.42)], -t, 0, lay)
    else:
        K.block(x - w / 2 - 0.04, x + w / 2 + 0.04, y + h, y + h + 0.12, -t - 0.04, 0.04, st['trim'], solid=False)
    if slitted:
        K.quad([(x - 0.06, y + 0.25, 0.012), (x + 0.06, y + 0.25, 0.012), (x + 0.06, y + h - 0.3, 0.012), (x - 0.06, y + h - 0.3, 0.012)], L['Void'])


def battlement(K, width, y, st, t=0.6, parapet=1.0, mh=1.5, mw=None, gap=None, ends=True, slits=True):
    """Parapet along the facade top (x from -width/2 to width/2), outer face at z = 0."""
    mw = mw or (1.35 if st['merlon'] == 'frank' else 1.0)
    gap = gap or (0.8 if st['merlon'] == 'frank' else 0.55)
    K.block(-width / 2, width / 2, y, y + parapet, -t, 0, st['wall'])
    K.block(-width / 2 - 0.05, width / 2 + 0.05, y + parapet - 0.12, y + parapet, -t - 0.05, 0.05, st['trim'], solid=False)
    n = max(1, int((width + gap) / (mw + gap)))
    pitch = width / n
    for i in range(n):
        cx = -width / 2 + pitch * (i + 0.5)
        merlon(K, cx, y + parapet, min(mw, pitch - 0.3), mh, t, st, slitted=slits and (i % 2 == 0))


def battlement_round(K, x, z, r, y, st, t=0.6, parapet=1.0, mh=1.5):
    n = max(6, int(2 * PI * r / (1.35 + 0.8 if st['merlon'] == 'frank' else 1.0 + 0.55)))
    K.cyl(x, z, r, y, y + parapet, 24, st['wall'], smooth=True)
    for i in range(n):
        a = 2 * PI * (i + 0.5) / n
        with K.at(x + math.cos(a) * r, 0, z + math.sin(a) * r, PI / 2 - a):
            merlon(K, 0, y + parapet, min(1.2, 2 * PI * r / n - 0.45), mh, t, st, slitted=(i % 2 == 0))


def corbels(K, x0, x1, y, proj, step=1.1, layer=L['FineAshlar']):
    n = max(1, int((x1 - x0) / step))
    for i in range(n + 1):
        cx = x0 + (x1 - x0) * i / n
        for k in range(3):
            K.block(cx - 0.22, cx + 0.22, y - 0.45 * (3 - k), y - 0.45 * (2 - k), 0, proj * (k + 1) / 3, layer)


def machicolation(K, width, y, st, proj=0.9, mh=1.4):
    """Continuous machicolated parapet carried on corbels (later 12th c. / Montfort, Aleppo)."""
    corbels(K, -width / 2, width / 2, y, proj, layer=st['trim'])
    with K.at(0, 0, proj):
        K.block(-width / 2 - proj, width / 2 + proj, y, y + 0.3, -proj - 0.2, 0, st['trim'])
        battlement(K, width + 2 * proj, y + 0.3, st, t=0.5, parapet=0.9, mh=mh)


def box_machicolation(K, x, y, st, w=2.6, d=1.1, h=2.4):
    """Ayyubid box machicolation over a gate or along a curtain."""
    for k in (-1, 0, 1):
        cx = x + k * (w / 2 - 0.25)
        for j in range(3):
            K.block(cx - 0.2, cx + 0.2, y - 0.4 * (3 - j), y - 0.4 * (2 - j), 0, d * (j + 1) / 3, st['trim'])
    K.block(x - w / 2, x + w / 2, y, y + h, 0, d, st['trim'])
    K.prism([(x - w / 2, y + h), (x + w / 2, y + h), (x + w / 2 - 0.2, y + h + 0.35), (x - w / 2 + 0.2, y + h + 0.35)], 0, d, st['trim'])
    with K.at(0, 0, d):
        slit(K, x - 0.55, y + 0.45, 1.2)
        slit(K, x + 0.55, y + 0.45, 1.2)


def hoarding(K, width, y, depth=1.25, h=2.3, roof=L['Shingle']):
    """Timber gallery cantilevered out from the parapet top (class TIMBERWORK)."""
    with K.cls_as(TIMBERWORK):
        n = max(2, int(width / 1.2))
        for i in range(n + 1):
            x = -width / 2 + width * i / n
            K.beam((x, y - 0.25, -1.4), (x, y - 0.25, depth + 0.2), 0.22, 0.22, L['Timber'])
            K.beam((x, y - 0.1, depth), (x, y + h, depth), 0.16, 0.16, L['Timber'])
            K.beam((x, y - 1.4, -0.05), (x, y - 0.3, depth * 0.85), 0.14, 0.14, L['Timber'])
        K.block(-width / 2 - 0.1, width / 2 + 0.1, y - 0.12, y, 0, depth, L['Boards'], solid=False)
        K.block(-width / 2, width / 2, y, y + h, depth - 0.06, depth + 0.02, L['Boards'], solid=False)
        # loops in the boarding
        for i in range(n):
            x = -width / 2 + width * (i + 0.5) / n
            K.quad([(x - 0.08, y + 0.7, depth + 0.03), (x + 0.08, y + 0.7, depth + 0.03), (x + 0.08, y + 1.5, depth + 0.03), (x - 0.08, y + 1.5, depth + 0.03)], L['Void'])
    with K.cls_as(ROOF):
        K.hexa([(-width / 2 - 0.3, y + h, depth + 0.45), (width / 2 + 0.3, y + h, depth + 0.45), (width / 2 + 0.3, y + h + 1.35, -0.6), (-width / 2 - 0.3, y + h + 1.35, -0.6)],
               [(-width / 2 - 0.3, y + h + 0.12, depth + 0.45), (width / 2 + 0.3, y + h + 0.12, depth + 0.45), (width / 2 + 0.3, y + h + 1.47, -0.6), (-width / 2 - 0.3, y + h + 1.47, -0.6)], roof)


# --------------------------------------------------------------------------------------------
# Roofs and domes
# --------------------------------------------------------------------------------------------
def gable_roof(K, x, z, sx, sz, y, rise, layer, gable_layer=None, over=0.45, thick=0.22, along='x', ridge=True, frame=True):
    """Pitched roof over an sx * sz rectangle (ridge along x or z), eaves at height y."""
    with K.at(x, 0, z, 0 if along == 'x' else PI / 2):
        L_ = sx if along == 'x' else sz
        W = sz if along == 'x' else sx
        hl = L_ / 2 + over
        hw = W / 2 + over
        drop = rise * over / (W / 2)
        ye = y - drop
        with K.cls_as(ROOF):
            for s in (-1, 1):
                b = [(-hl, ye, s * hw), (hl, ye, s * hw), (hl, y + rise, 0), (-hl, y + rise, 0)]
                t = [(-hl, ye + thick, s * hw), (hl, ye + thick, s * hw), (hl, y + rise + thick, 0), (-hl, y + rise + thick, 0)]
                K.hexa(b, t, layer)
            if ridge:
                K.beam((-hl, y + rise + thick * 0.6, 0), (hl, y + rise + thick * 0.6, 0), 0.32, 0.26, layer)
        if gable_layer is not None:
            for s in (-1, 1):
                with K.at(s * (L_ / 2 - 0.3), 0, 0, PI / 2):
                    K.prism([(-W / 2, y), (W / 2, y), (0, y + rise)], -0.3, 0.3, gable_layer)
        if frame:
            K.frame('gable', a=(-L_ / 2, y + rise, 0), b=(L_ / 2, y + rise, 0), half=W / 2, eave=y)


def hip_roof(K, x, z, sx, sz, y, rise, layer, over=0.4):
    """Hipped roof (convex solid) over a rectangle; ridge along the longer side."""
    hx, hz = sx / 2 + over, sz / 2 + over
    drop = rise * over / (min(sx, sz) / 2)
    ye = y - drop
    with K.at(x, 0, z):
        if sx >= sz:
            rl = max(0.0, hx - hz)
            ring = [(-hx, ye, -hz), (hx, ye, -hz), (hx, ye, hz), (-hx, ye, hz)]
            top = [(-rl, y + rise, 0), (rl, y + rise, 0)]
        else:
            rl = max(0.0, hz - hx)
            ring = [(-hx, ye, -hz), (hx, ye, -hz), (hx, ye, hz), (-hx, ye, hz)]
            top = [(0, y + rise, -rl), (0, y + rise, rl)]
        _hull_solid(K, ring + top + [(p[0], p[1] - 0.2, p[2]) for p in ring], layer, ROOF)
        K.frame('pyramid', c=(0, y, 0), r=min(sx, sz) * 0.55, h=rise)


def pyramid_roof(K, x, z, s, y, rise, layer, over=0.35, n=4, sz=None):
    hz = (sz if sz else s) / 2 + over
    hx = s / 2 + over
    with K.at(x, 0, z):
        pts = [(-hx, y - 0.1, -hz), (hx, y - 0.1, -hz), (hx, y - 0.1, hz), (-hx, y - 0.1, hz), (0, y + rise, 0)]
        _hull_solid(K, pts + [(p[0], p[1] - 0.25, p[2]) for p in pts[:4]], layer, ROOF)
        K.frame('pyramid', c=(0, y, 0), r=s * 0.55, h=rise)


def cone_roof(K, x, z, r, y, rise, layer, over=0.35, n=20):
    K.lathe(x, z, [(r + over, y - 0.25), (r + over, y), (0.0, y + rise)], n, layer, cls=ROOF)
    K.frame('cone', c=(x, y, z), r=r, h=rise)


def dome(K, x, z, r, y, layer, kind='pointed', n=20, drum=0.0, drum_layer=None, drum_n=None, windows=0, finial=True, frame=True, cls=ROOF):
    """Masonry or lead dome on an optional drum. kind: 'hemi', 'pointed' (Ayyubid ogival), 'low'."""
    dl = drum_layer if drum_layer is not None else layer
    yb = y
    if drum > 0:
        dn = drum_n or 16
        K.cyl(x, z, r + 0.12, y, y + drum, dn, dl, smooth=dn > 12)
        if windows:
            for i in range(windows):
                a = 2 * PI * (i + 0.5) / windows
                with K.at(x + math.cos(a) * (r + 0.12), 0, z + math.sin(a) * (r + 0.12), PI / 2 - a):
                    window(K, 0, y + drum * 0.25, min(0.7, r * 0.35), drum * 0.55, 'round' if kind == 'hemi' else 'pointed', frame=dl, sill=False)
        K.cyl(x, z, r + 0.22, y + drum, y + drum + 0.18, dn, L['FineAshlar'], smooth=dn > 12)
        yb = y + drum + 0.18
    prof = []
    m = 9
    for i in range(m + 1):
        t = i / m
        if kind == 'hemi':
            a = t * PI / 2
            prof.append((r * math.cos(a), yb + r * math.sin(a)))
        elif kind == 'low':
            a = t * PI / 2
            prof.append((r * math.cos(a), yb + r * 0.55 * math.sin(a)))
        else:
            # ogival: arcs centred at -e from the axis -> pointed top
            e = r * 0.28
            R = r + e
            a = t * math.acos(e / R)
            prof.append((max(0.0, R * math.cos(a) - e), yb + R * math.sin(a)))
    prof[-1] = (0.0, prof[-1][1])
    K.lathe(x, z, prof, n, layer, cls=cls)
    top = prof[-1][1]
    if finial:
        with K.cls_as(DECOR):
            K.cyl(x, z, 0.05, top - 0.05, top + 0.9, 6, L['Brass'], smooth=False, solid=False)
            K.lathe(x, z, [(0.0, top + 0.35), (0.16, top + 0.45), (0.0, top + 0.6)], 8, L['Brass'], solid=False)
    if frame:
        K.frame('dome', c=(x, yb, z), r=r, h=top - yb)
    return top


def _hull_solid(K, pts, layer, cls):
    """Convex hull of local points as one solid (small n, brute force)."""
    P = K.W(pts)
    faces = []
    n = len(P)
    seen = set()
    from kit import Face, orient_outward
    c = P.mean(0)
    for i in range(n):
        for j in range(i + 1, n):
            for k in range(j + 1, n):
                nrm = np.cross(P[j] - P[i], P[k] - P[i])
                ln = np.linalg.norm(nrm)
                if ln < 1e-9:
                    continue
                nrm /= ln
                d = nrm @ P[i]
                s = P @ nrm - d
                if np.all(s <= 1e-6) or np.all(s >= -1e-6):
                    if np.all(s >= -1e-6):
                        nrm, d, s = -nrm, -d, -s
                    on = tuple(sorted(np.nonzero(np.abs(s) <= 1e-6)[0]))
                    if on in seen:
                        continue
                    seen.add(on)
                    q = P[list(on)]
                    qc = q.mean(0)
                    from kit import _basis
                    t, b = _basis(nrm)
                    ang = np.arctan2((q - qc) @ b, (q - qc) @ t)
                    q = q[np.argsort(ang)]
                    faces.append(Face(q, layer, cls, tint=K.tint()))
    orient_outward(faces)
    return K.add(faces, True)


# --------------------------------------------------------------------------------------------
# Masses: walls and towers
# --------------------------------------------------------------------------------------------
def talus(K, x, z, sx, sz, h, batter, layer, yaw=0.0, skirt=1.2):
    """Battered glacis/talus base (bigger at the bottom), going below ground to hide slopes."""
    K.box(x, -skirt, z, sx + 2 * batter * (1 + skirt / max(h, 0.1)), skirt, sz + 2 * batter * (1 + skirt / max(h, 0.1)), layer, yaw=yaw,
          batter=batter * skirt / max(h, 0.1))
    K.box(x, 0, z, sx + 2 * batter, h, sz + 2 * batter, layer, batter=batter, yaw=yaw)


def tower_square(K, x, z, sx, sz, h, st, talus_h=0.0, batter=0.0, slit_rows=(), courses=(), crenel=True,
                 hoard=False, roof=None, roof_rise=None, machic=False, walk_layer=None, yaw=0.0, mass=True, top_layer=None,
                 slit_faces=('front', 'right', 'back', 'left'), windows=None):
    """Square tower or keep shaft. Returns the wall-walk height."""
    with K.at(x, 0, z, yaw):
        if talus_h > 0:
            talus(K, 0, 0, sx, sz, talus_h, batter, st['base'])
            K.box(0, talus_h, 0, sx, h - talus_h, sz, st['wall'], top_layer=walk_layer or st['walk'])
        else:
            K.box(0, -1.0, 0, sx + 0.3, 1.25, sz + 0.3, st['base'])
            K.box(0, 0, 0, sx, h, sz, st['wall'], top_layer=walk_layer or st['walk'])
        if mass:
            K.mass_rect(0, 0, sx + 2 * batter, sz + 2 * batter, 0, h + (1.6 if crenel else 0))
        for w, width in sides(K, sx, sz):
            for cy in courses:
                string_course(K, -width / 2, width / 2, cy, st['trim'])
            if w in slit_faces:
                for (yy, nn) in slit_rows:
                    for i in range(nn):
                        xx = -width / 2 + width * (i + 0.5) / nn
                        slit(K, xx, yy, 1.4 if yy > 1 else 1.0, frame=st['trim'])
            if windows and w in windows:
                for (xx, yy, ww, hh, kind) in windows[w]:
                    window(K, xx, yy, ww, hh, kind, frame=st['trim'])
            if machic:
                with K.at(0, 0, 0):
                    corbels(K, -width / 2 + 0.3, width / 2 - 0.3, h, 0.8, layer=st['trim'])
            if crenel:
                if machic:
                    with K.at(0, 0, 0.8):
                        K.block(-width / 2 - 0.8, width / 2 + 0.8, h - 0.05, h + 0.25, -1.4, 0, st['trim'])
                        battlement(K, width + 1.6, h + 0.25, st)
                else:
                    battlement(K, width + 0.0, h, st)
            if hoard:
                hoarding(K, width + 0.2, h + 1.0, roof=st['shingle'])
        if roof:
            rr = roof_rise or max(sx, sz) * 0.55
            ry = h + (3.3 if hoard else 0.9)
            if roof == 'pyramid':
                pyramid_roof(K, 0, 0, sx + (2.4 if hoard else 0.4), ry, rr, st['shingle'] if hoard else st['roof'], sz=sz + (2.4 if hoard else 0.4))
            elif roof == 'hip':
                hip_roof(K, 0, 0, sx + 0.4, sz + 0.4, ry, rr, st['roof'])
    return h


def tower_round(K, x, z, r, h, st, talus_h=0.0, batter=0.0, slit_rows=(), courses=(), crenel=True, hoard=False,
                roof=None, roof_rise=None, n=22, mass=True, slit_arc=(0, 2 * PI)):
    """Round flanking tower with a battered base."""
    if talus_h > 0:
        K.cyl(x, z, r + batter * (1 + 1.2 / talus_h), -1.2, 0, n, st['base'], r_top=r + batter)
        K.cyl(x, z, r + batter, 0, talus_h, n, st['base'], r_top=r)
    else:
        K.cyl(x, z, r + 0.2, -1.0, 0.25, n, st['base'])
    K.cyl(x, z, r, talus_h, h, n, st['wall'], top_layer=st['walk'])
    if mass:
        K.mass_round(x, z, r + batter, 0, h + 1.6)
    for cy in courses:
        K.cyl(x, z, r + 0.12, cy, cy + 0.22, n, st['trim'], solid=False)
    for (yy, nn) in slit_rows:
        for i in range(nn):
            a = slit_arc[0] + (slit_arc[1] - slit_arc[0]) * (i + 0.5) / nn
            with K.at(x + math.cos(a) * r, 0, z + math.sin(a) * r, PI / 2 - a):
                slit(K, 0, yy, 1.4 if yy > 1 else 1.0, frame=st['trim'])
    if crenel:
        battlement_round(K, x, z, r, h, st)
    if hoard:
        with K.cls_as(TIMBERWORK):
            nb = max(8, int(2 * PI * r / 1.3))
            ro = r + 1.2
            for i in range(nb):
                a0 = 2 * PI * i / nb
                a1 = 2 * PI * (i + 1) / nb
                p0 = (x + math.cos(a0) * ro, h + 1.0, z + math.sin(a0) * ro)
                p1 = (x + math.cos(a1) * ro, h + 1.0, z + math.sin(a1) * ro)
                K.beam((x + math.cos(a0) * (r - 1.0), h + 0.75, z + math.sin(a0) * (r - 1.0)), (x + math.cos(a0) * (ro + 0.2), h + 0.75, z + math.sin(a0) * (ro + 0.2)), 0.2, 0.2, L['Timber'])
                K.beam(p0, (p0[0], h + 3.3, p0[2]), 0.15, 0.15, L['Timber'])
                K.beam((p0[0], h + 1.0, p0[2]), (p1[0], h + 1.0, p1[2]), 0.12, 0.12, L['Timber'])
            K.cyl(x, z, ro + 0.05, h + 1.0, h + 3.3, nb, L['Boards'], r_top=ro + 0.05, smooth=False, solid=False)
    if roof == 'cone':
        rr = roof_rise or r * 1.6
        cone_roof(K, x, z, r + (1.3 if hoard else 0.1), h + (3.3 if hoard else 1.0), rr, st['shingle'] if hoard else st['roof'])
    return h


def curtain(K, x0, z0, x1, z1, h, thick, st, talus_h=2.5, batter=0.7, slits=True, walk=True, inner_parapet=True, hoard=False, crenel=True):
    """Curtain wall between two points (outer face on the left of the a->b direction... built so the
    battlemented face points to -normal where normal = (dz, -dx))."""
    dx, dz = x1 - x0, z1 - z0
    Lw = math.hypot(dx, dz)
    yaw = math.atan2(dx, dz) - PI / 2
    cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
    with K.at(cx, 0, cz, yaw):
        # local x along the wall, outer face at +z
        if talus_h > 0:
            K.box(0, -1.2, thick * 0.5 * 0 + batter * 0.5, Lw, 1.2, thick + batter + 0.4, st['base'])
            K.hexa([(-Lw / 2, 0, -thick / 2), (Lw / 2, 0, -thick / 2), (Lw / 2, 0, thick / 2 + batter), (-Lw / 2, 0, thick / 2 + batter)],
                   [(-Lw / 2, talus_h, -thick / 2), (Lw / 2, talus_h, -thick / 2), (Lw / 2, talus_h, thick / 2), (-Lw / 2, talus_h, thick / 2)], st['base'])
        K.block(-Lw / 2, Lw / 2, talus_h, h, -thick / 2, thick / 2, st['wall'], top_layer=st['walk'])
        K.mass_rect(0, 0, Lw, thick + batter, 0, h + 1.5)
        with K.at(0, 0, thick / 2):
            string_course(K, -Lw / 2, Lw / 2, h - 0.25, st['trim'])
            if crenel:
                battlement(K, Lw, h, st)
            if slits:
                n = max(1, int(Lw / 3.2))
                for i in range(n):
                    slit(K, -Lw / 2 + Lw * (i + 0.5) / n, h * 0.45, 1.5, frame=st['trim'])
            if hoard:
                hoarding(K, Lw, h + 1.0, roof=st['shingle'])
        if inner_parapet:
            with K.at(0, 0, -thick / 2, PI):
                K.block(-Lw / 2, Lw / 2, h, h + 1.0, -0.45, 0, st['wall'])
