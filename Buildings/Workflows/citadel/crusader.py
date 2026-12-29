"""Crusader (Frankish Levant, c. 1187) buildings. Front = +Z. Sizes are the Defs footprints."""
import math
from kit import L, STRUCT, ROOF, DECOR, TIMBERWORK, CLOTH, FOLIAGE
from arch import (CRUSADER as ST, side, sides, arch_wall, window, slit, door, string_course, battlement, machicolation,
                  hoarding, gable_roof, hip_roof, pyramid_roof, cone_roof, dome, talus, tower_square, tower_round, curtain,
                  corbels, merlon, buttress, opening_poly)
import props as P

PI = math.pi
W = ST['wall']
TR = ST['trim']


def twin_window(K, x, y, w=1.9, h=2.4, frame=TR):
    """Romanesque twin light under a relieving arch, with a colonnette."""
    lw = w * 0.36
    window(K, x - w * 0.24, y, lw, h, 'round', frame=frame, sill=False)
    window(K, x + w * 0.24, y, lw, h, 'round', frame=frame, sill=False)
    K.block(x - 0.07, x + 0.07, y, y + h - lw * 0.5, 0.0, 0.14, L['Marble'], solid=False)
    K.block(x - w / 2 - 0.25, x + w / 2 + 0.25, y - 0.16, y, -0.02, 0.18, frame, solid=False)


def lancet(K, x, y, w=0.7, h=2.6, frame=TR, glass=None):
    window(K, x, y, w, h, 'pointed', frame=frame, glass=glass if glass is not None else L['Void'])


def chapel(K, x, z, length, width, wall_h, yaw=0.0, apse=True, belfry=True):
    """Small Romanesque/early-Gothic chapel: nave, apse to +X, lancets, tile roof, bell-cote, cross."""
    with K.at(x, 0, z, yaw):
        K.box(0, -0.8, 0, length + 0.5, 1.0, width + 0.5, ST['base'])
        K.box(0, 0, 0, length, wall_h, width, W)
        K.mass_rect(0, 0, length, width, 0, wall_h)
        gable_roof(K, 0, 0, length, width, wall_h, width * 0.42, ST['roof'], gable_layer=W, over=0.35)
        for w, wd in sides(K, length, width, ('front', 'back')):
            n = max(2, int(length / 2.6))
            for i in range(n):
                xx = -length / 2 + length * (i + 0.5) / n
                if w == 'front' and i == 0:
                    door(K, xx, 1.4, 2.8, 'pointed', frame=TR, ring=0.32)
                    continue
                lancet(K, xx, wall_h * 0.42, 0.55, wall_h * 0.42)
            for i in range(1, n):
                xx = -length / 2 + length * i / n
                buttress(K, xx, 0.6, wall_h * 0.7, 0.5, W)
            string_course(K, -length / 2, length / 2, wall_h - 0.3, TR)
        if apse:
            r = width * 0.42
            pts = [(length / 2 - 0.05, 0.0)]
            for i in range(9):
                a = -PI / 2 + PI * i / 8
                pts.append((length / 2 + math.cos(a) * r, math.sin(a) * r))
            K.prism_y([(px, pz) for px, pz in pts], 0, wall_h * 0.85, W)
            with K.cls_as(ROOF):
                prof = [(r + 0.3, wall_h * 0.85 - 0.1), (0.0, wall_h * 0.85 + r * 0.7)]
                K.lathe(length / 2, 0, [(r + 0.3, wall_h * 0.85 - 0.2), (r + 0.3, wall_h * 0.85), (0.05, wall_h * 0.85 + r * 0.7)], 16, ST['roof'], cls=ROOF)
            with K.at(length / 2 + r, 0, 0, PI / 2):
                lancet(K, 0, wall_h * 0.35, 0.45, wall_h * 0.35)
        with K.at(-length / 2, 0, 0, -PI / 2):
            # west front: oculus with a stone ring
            K.quad([(math.cos(a) * 0.55, wall_h + 0.9 + math.sin(a) * 0.55, 0.03) for a in [2 * PI * i / 12 for i in range(12)]], L['Glass'])
        if belfry:
            # bell-cote on the west gable: a pierced stone wall with the bell and a cross
            bx = -length / 2 + 0.3
            bh = wall_h + width * 0.42
            with K.at(bx, 0, 0, -PI / 2):
                arch_wall(K, -1.1, 1.1, bh + 2.4, 0, 1.0, bh + 0.5, -0.35, 0.35, W, ring_layer=TR, kind='round', ring=0.22)
                K.prism([(-1.2, bh + 2.4), (1.2, bh + 2.4), (0, bh + 3.0)], -0.4, 0.4, TR)
            with K.cls_as(DECOR):
                K.lathe(bx, 0, [(0.05, bh + 0.75), (0.32, bh + 0.85), (0.22, bh + 1.25), (0.0, bh + 1.45)], 8, L['Brass'], solid=False)
                cross(K, bx, bh + 3.0, 0, 1.2)


def cross(K, x, y, z, h, yaw=0.0):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            K.block(-0.07, 0.07, y, y + h, -0.07, 0.07, L['Iron'], solid=False)
            K.block(-h * 0.32, h * 0.32, y + h * 0.62, y + h * 0.74, -0.07, 0.07, L['Iron'], solid=False)


def yard(K, x0, x1, z0, z1, layer=L['Cobbles'], y=0.08, tint=(1, 1, 1)):
    with K.cls_as(DECOR):
        K.block(x0, x1, -0.3, y, z0, z1, layer, solid=False, tint=tint)


# =============================================================================================
# Shared helpers for the smaller buildings (all in metres; facade helpers work in a facade frame:
# plane z = 0, outside +Z, x along the wall, y up)
# =============================================================================================
FS = L['Fieldstone']
LR = L['LimeRender']
TIM = L['Timber']
BRD = L['Boards']
TILE = L['OldTile']
IRON = L['Iron']
VOID = L['Void']
from arch import _hull_solid, arch_curve, battlement_round, box_machicolation  # noqa: E402
from contextlib import contextmanager  # noqa: E402


def hull2(pts):
    """2D convex hull (monotone chain), counter-clockwise."""
    p = sorted(set((round(a, 5), round(b, 5)) for a, b in pts))
    if len(p) < 3:
        return p

    def cr(o, a, b):
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])
    lo, up = [], []
    for q in p:
        while len(lo) >= 2 and cr(lo[-2], lo[-1], q) <= 0:
            lo.pop()
        lo.append(q)
    for q in reversed(p):
        while len(up) >= 2 and cr(up[-2], up[-1], q) <= 0:
            up.pop()
        up.append(q)
    return lo[:-1] + up[:-1]


@contextmanager
def facade(K, x0, x1, z0, z1, which):
    """Facade frame on one face of the rectangle [x0, x1] x [z0, z1] (yields its width)."""
    with K.at((x0 + x1) / 2, 0, (z0 + z1) / 2):
        with side(K, which, x1 - x0, z1 - z0) as width:
            yield width


@contextmanager
def wall_frame(K, x0, z0, x1, z1):
    """Frame on the straight line a->b: local x along it (centred), local +z = outside (left of a->b seen
    from above with +Z towards the viewer: front walls run -x -> +x). Yields the length."""
    dx, dz = x1 - x0, z1 - z0
    with K.at((x0 + x1) / 2, 0, (z0 + z1) / 2, math.atan2(-dz, dx)):
        yield math.hypot(dx, dz)


def patch(K, cx, cy, rx, ry, layer=LR, z=0.018, n=8, tint=None):
    """Irregular convex patch (render, plaster, stains) on a facade."""
    r = K.rng
    pts = []
    for i in range(n):
        a = 2 * PI * i / n + r.uniform(-0.2, 0.2)
        k = r.uniform(0.8, 1.0)
        pts.append((cx + math.cos(a) * rx * k, cy + math.sin(a) * ry * k))
    K.quad([(a, b, z) for a, b in hull2(pts)], layer, tint=tint or K.tint(0.06))


def quoins(K, x, z, y0, y1, sx, sz, layer=TR, course=0.42):
    """Dressed corner stones (alternating long/short) on a rubble corner at (x, z); sx, sz = outward signs."""
    y, i = y0, 0
    while y < y1 - 0.15:
        h = min(course, y1 - y) - 0.02
        a, b = (0.75, 0.42) if i % 2 == 0 else (0.42, 0.75)
        K.block(min(x - sx * a, x + sx * 0.035), max(x - sx * a, x + sx * 0.035), y, y + h,
                min(z - sz * b, z + sz * 0.035), max(z - sz * b, z + sz * 0.035), layer, solid=False, tint=K.tint(0.07))
        y += course
        i += 1


def rubble(K, x0, x1, z0, z1, h, layer=FS, render=3, quoin=True, plinth=None, top_layer=None, mass=True,
           faces=('front', 'right', 'back', 'left'), render_layer=LR, ql=None):
    """Rubble-built block with a plinth, dressed quoins and patches of lime render."""
    K.block(x0 - 0.14, x1 + 0.14, -1.2, 0.32, z0 - 0.14, z1 + 0.14, plinth if plinth is not None else layer)
    K.block(x0, x1, 0.0, h, z0, z1, layer, top_layer=top_layer)
    if mass:
        K.mass_rect((x0 + x1) / 2, (z0 + z1) / 2, x1 - x0, z1 - z0, 0, h)
    if quoin:
        for (x, sx_) in ((x0, -1), (x1, 1)):
            for (z, sz_) in ((z0, -1), (z1, 1)):
                quoins(K, x, z, 0.32, h, sx_, sz_, ql if ql is not None else TR)
    if render:
        for w in faces:
            with facade(K, x0, x1, z0, z1, w) as width:
                for i in range(render):
                    rx = K.rng.uniform(0.8, 1.7)
                    ry = K.rng.uniform(0.6, 1.3)
                    if width < 2 * rx + 1.0 or h < 2 * ry + 1.0:
                        continue
                    cx = K.rng.uniform(-width / 2 + rx + 0.5, width / 2 - rx - 0.5)
                    cy = K.rng.uniform(ry + 0.4, h - ry - 0.3)
                    patch(K, cx, cy, rx, ry, render_layer, n=11, tint=(0.8, 0.76, 0.68))


def small_window(K, x, y, w=0.7, h=0.95, shutter=True, grille=False, lintel=TIM, frame=TR, ang=None):
    """Small rectangular window: dark opening, lintel, sill, jamb stones and board shutters."""
    K.quad([(x - w / 2, y, 0.03), (x + w / 2, y, 0.03), (x + w / 2, y + h, 0.03), (x - w / 2, y + h, 0.03)], VOID)
    K.block(x - w / 2 - 0.28, x + w / 2 + 0.28, y + h, y + h + 0.2, -0.02, 0.09, lintel, solid=False)
    K.block(x - w / 2 - 0.12, x + w / 2 + 0.12, y - 0.1, y, -0.02, 0.13, frame, solid=False)
    for s in (-1, 1):
        K.block(min(x + s * w / 2, x + s * (w / 2 + 0.13)), max(x + s * w / 2, x + s * (w / 2 + 0.13)), y, y + h, -0.02, 0.06, frame, solid=False)
    if grille:
        for k in range(1, 3):
            gx = x - w / 2 + w * k / 3
            K.block(gx - 0.018, gx + 0.018, y, y + h, 0.035, 0.07, IRON, solid=False)
    if shutter:
        with K.cls_as(DECOR):
            for s in (-1, 1):
                a = K.rng.uniform(0.0, 0.9) if ang is None else ang
                with K.at(x + s * (w / 2 + 0.15), 0, 0.07, -s * a):
                    K.block(min(0, s * w / 2), max(0, s * w / 2), y + 0.02, y + h - 0.02, 0.0, 0.05, BRD, solid=False)
                    K.block(min(0, s * w / 2) + 0.03, max(0, s * w / 2) - 0.03, y + h * 0.2, y + h * 0.2 + 0.06, 0.05, 0.07, IRON, solid=False)
                    K.block(min(0, s * w / 2) + 0.03, max(0, s * w / 2) - 0.03, y + h * 0.75, y + h * 0.75 + 0.06, 0.05, 0.07, IRON, solid=False)


def portal(K, x, w=1.3, h=2.3, kind='round', frame=TR, depth=0.32, ring=0.3, leaf=BRD, y=0.0, open_=0.0, side=0.12,
           studs=True, voussoirs=None):
    """Doorway with a proud dressed surround; the board leaf sits on the wall plane (so it reads recessed).
    open_ > 0 swings the right-hand leaf in by that angle and shows the dark interior."""
    with K.at(0, y, 0):
        ap_ = _apex_of(kind, w)
        spring = max(0.3, h - ap_)
        top = spring + ap_ + ring + 0.12
        arch_wall(K, x - w / 2 - ring - side, x + w / 2 + ring + side, top, x, w, spring, 0.0, depth, frame,
                  ring_layer=voussoirs if voussoirs is not None else frame, kind=kind, ring=ring, n=8)
        poly = opening_poly('rect' if kind == 'flat' else kind, w, h if kind != 'flat' else spring)
        if open_ > 0:
            K.quad([(px + x, py, 0.02) for px, py in poly], VOID)
            with K.cls_as(DECOR):
                with K.at(x + w / 2, 0, 0.03, open_):
                    K.block(-w / 2, 0, 0, spring + ap_ * 0.5, -0.08, 0.0, leaf, solid=False)
        else:
            K.quad([(px + x, py, 0.02) for px, py in poly], leaf)
            if studs:
                for yy in (0.45, spring * 0.55 + 0.2, spring + ap_ * 0.3):
                    K.block(x - w / 2 + 0.05, x + w / 2 - 0.05, yy, yy + 0.08, 0.02, 0.05, IRON, solid=False)
                K.block(x - 0.025, x + 0.025, 0.0, spring + ap_ * 0.6, 0.02, 0.045, VOID, solid=False)
        # threshold
        K.block(x - w / 2 - 0.15, x + w / 2 + 0.15, -0.3, 0.1, -0.05, depth + 0.35, frame, solid=False)
    return y + spring + ap_


def joist_ends(K, x0, x1, y, n, proj=0.28, s=0.2):
    with K.cls_as(DECOR):
        for i in range(n):
            xx = x0 + (x1 - x0) * (i + 0.5) / n
            K.block(xx - s / 2, xx + s / 2, y, y + s, -0.05, proj, TIM, solid=False)


def spouts(K, x0, x1, y, n, layer=TR):
    for i in range(n):
        xx = x0 + (x1 - x0) * (i + 0.5) / n
        K.block(xx - 0.12, xx + 0.12, y, y + 0.16, -0.05, 0.6, layer, solid=False)


def pent_roof(K, x0, x1, y, depth, drop, layer=TILE, thick=0.16, back=0.3, frame=True):
    """Lean-to roof against the facade: high edge at the wall (height y), sloping out to z = depth."""
    with K.cls_as(ROOF):
        b = [(x0, y, -back), (x1, y, -back), (x1, y - drop, depth), (x0, y - drop, depth)]
        t = [(x0, y + thick, -back), (x1, y + thick, -back), (x1, y - drop + thick, depth), (x0, y - drop + thick, depth)]
        K.hexa(b, t, layer)


def chimney(K, x, z, y0, y1, w=0.8, d=0.7, layer=FS, cap=TR):
    K.block(x - w / 2, x + w / 2, y0, y1, z - d / 2, z + d / 2, layer)
    K.block(x - w / 2 - 0.08, x + w / 2 + 0.08, y1, y1 + 0.14, z - d / 2 - 0.08, z + d / 2 + 0.08, cap, solid=False)
    for sx_ in (-1, 1):
        K.block(x + sx_ * (w / 2 - 0.1) - 0.09, x + sx_ * (w / 2 - 0.1) + 0.09, y1 + 0.14, y1 + 0.5, z - 0.09, z + 0.09, cap, solid=False)
    K.block(x - w / 2 - 0.05, x + w / 2 + 0.05, y1 + 0.5, y1 + 0.64, z - d / 2 - 0.05, z + d / 2 + 0.05, cap, solid=False)
    K.quad([(x - w / 2 + 0.12, y1 + 0.145, z + d / 2 - 0.12), (x + w / 2 - 0.12, y1 + 0.145, z + d / 2 - 0.12),
            (x + w / 2 - 0.12, y1 + 0.145, z - d / 2 + 0.12), (x - w / 2 + 0.12, y1 + 0.145, z - d / 2 + 0.12)], VOID)


def stair(K, xa, xb, H, d=1.1, layer=TR, z0=0.0, wall=True, steps=None):
    """Straight external stone stair along a facade, rising from x = xa (ground) to x = xb (height H)."""
    n = steps or max(4, int(round(H / 0.27)))
    s = (xb - xa) / n
    for i in range(n):
        a, b = xa + s * i, xa + s * (i + 1)
        K.block(min(a, b), max(a, b), -0.6, H * (i + 1) / n, z0, z0 + d, layer, top_layer=L['Flagstones'])
    if wall:
        k = 1 if xb > xa else -1
        poly = [(xa, 0.0), (xb, H), (xb, H + 0.85), (xa, 0.85)]
        K.prism(hull2(poly), z0 + d - 0.22, z0 + d + 0.02, TR, solid=False)


def parapet(K, x0, x1, z0, z1, y, h=0.85, t=0.32, layer=FS, coping=TR, sides_=('front', 'right', 'back', 'left'), gaps=None):
    """Low parapet around a flat roof terrace (inside the rectangle)."""
    segs = {'front': (x0, x1, z1 - t, z1), 'back': (x0, x1, z0, z0 + t), 'left': (x0, x0 + t, z0, z1), 'right': (x1 - t, x1, z0, z1)}
    for s_ in sides_:
        a, b, c, d = segs[s_]
        K.block(a, b, y, y + h, c, d, layer)
        K.block(a - 0.04, b + 0.04, y + h, y + h + 0.1, c - 0.04, d + 0.04, coping, solid=False)


def yard_wall(K, x0, z0, x1, z1, h=2.6, t=0.6, layer=FS, coping=TR, ext=0.3, crenel=False, plinth=True):
    """Free-standing yard / enclosure wall from a to b (extended by ext at both ends) with a coping."""
    with wall_frame(K, x0, z0, x1, z1) as ln:
        a, b = -ln / 2 - ext, ln / 2 + ext
        if plinth:
            K.block(a, b, -1.2, 0.25, -t / 2 - 0.1, t / 2 + 0.1, layer)
        K.block(a, b, 0.0, h, -t / 2, t / 2, layer)
        if crenel:
            with K.at(0, 0, t / 2):
                battlement(K, b - a, h, ST, t=min(t, 0.55), parapet=0.0, mh=1.3, mw=1.1, gap=0.65, slits=False)
        else:
            K.prism([(a - 0.05, h), (b + 0.05, h), (b + 0.05, h + 0.12), (a - 0.05, h + 0.12)], -t / 2 - 0.07, t / 2 + 0.07, coping, solid=False)
            K.prism([(a, h + 0.12), (b, h + 0.12), (b, h + 0.2), (a, h + 0.2)], -t / 2 + 0.05, t / 2 - 0.05, coping, solid=False)
        K.mass_rect(0, 0, b - a, t, 0, h)


def wall_gate(K, x0, z0, x1, z1, gx, gw, gh, h=2.6, t=0.6, layer=FS, coping=TR, ext=0.3, kind='round', ring=0.35,
              top=None, crenel=False, leaves=0.9, gate_layer=TR):
    """Yard wall from a to b pierced by an arched gateway centred at gx (local, from the middle)."""
    with wall_frame(K, x0, z0, x1, z1) as ln:
        a, b = -ln / 2 - ext, ln / 2 + ext
        gt = top or (h + 1.2)
        K.block(a, b, -1.2, 0.25, -t / 2 - 0.1, t / 2 + 0.1, layer)
        xl, xr = gx - gw / 2 - ring - 0.5, gx + gw / 2 + ring + 0.5
        if xl - a > 0.05:
            K.block(a, xl, 0, h, -t / 2, t / 2, layer)
            K.prism([(a - 0.05, h), (xl, h), (xl, h + 0.12), (a - 0.05, h + 0.12)], -t / 2 - 0.07, t / 2 + 0.07, coping, solid=False)
        if b - xr > 0.05:
            K.block(xr, b, 0, h, -t / 2, t / 2, layer)
            K.prism([(xr, h), (b + 0.05, h), (b + 0.05, h + 0.12), (xr, h + 0.12)], -t / 2 - 0.07, t / 2 + 0.07, coping, solid=False)
        ap = _apex_of(kind, gw)
        spring = gh - ap
        arch_wall(K, xl, xr, gt, gx, gw, spring, -t / 2 - 0.15, t / 2 + 0.15, gate_layer, ring_layer=TR, kind=kind, ring=ring, n=8)
        if crenel:
            with K.at(0, 0, t / 2 + 0.15):
                battlement(K, xr - xl, gt, ST, t=t + 0.3, parapet=0.4, mh=1.3, mw=1.0, gap=0.6, slits=False)
                for x_ in (xl, xr):
                    pass
        else:
            K.prism([(xl - 0.08, gt), (xr + 0.08, gt), (xr + 0.08, gt + 0.14), (xl - 0.08, gt + 0.14)], -t / 2 - 0.22, t / 2 + 0.22, coping, solid=False)
            K.prism([(xl, gt + 0.14), (xr, gt + 0.14), (gx, gt + 0.8)], -t / 2 - 0.1, t / 2 + 0.1, coping)
        K.mass_rect(0, 0, b - a, t, 0, h)
        # two leaves standing open (inwards, i.e. to -z)
        with K.cls_as(DECOR):
            for s in (-1, 1):
                hx = gx + s * gw / 2
                with K.at(hx, 0, -t / 2 - 0.1, s * leaves):
                    K.block(min(0, -s * gw / 2), max(0, -s * gw / 2), 0.05, spring + ap * 0.4, -0.08, 0.0, BRD, solid=False)
                    for yy in (0.5, spring * 0.7):
                        K.block(min(0, -s * gw / 2) + 0.05, max(0, -s * gw / 2) - 0.05, yy, yy + 0.08, -0.11, -0.08, IRON, solid=False)
        return ln


def _apex_of(kind, w):
    if kind == 'flat':
        return 0.0
    if kind == 'round':
        return w / 2
    e = w * 0.18
    return math.sqrt((w / 2 + e) ** 2 - e * e)


def arcade(K, x0, x1, n, top, spring, span, z0, z1, layer=W, ring_layer=TR, kind='round', ring=0.22, arch_n=6,
           imposts=True, impost_layer=TR):
    """Row of n arches between x0 and x1 (wall panel z0..z1); returns the bay centres."""
    pitch = (x1 - x0) / n
    cs = []
    for i in range(n):
        xa = x0 + pitch * i
        xc = xa + pitch / 2
        arch_wall(K, xa, xa + pitch, top, xc, span, spring, z0, z1, layer, ring_layer=ring_layer, kind=kind, ring=ring, n=arch_n)
        cs.append(xc)
    if imposts:
        for i in range(n + 1):
            xp = x0 + pitch * i
            K.block(xp - (pitch - span) / 2 - 0.08, xp + (pitch - span) / 2 + 0.08, spring - 0.16, spring, z0 - 0.06, z1 + 0.06,
                    impost_layer, solid=False)
    return cs


def cloth_awning(K, x0, x1, y, depth, drop=0.6, tint=(0.92, 0.84, 0.7)):
    with K.cls_as(DECOR):
        K.quad([(x0, y, 0.05), (x1, y, 0.05), (x1, y - drop, depth), (x0, y - drop, depth)], L['Canvas'], two_sided=True, sway=0.12, tint=tint)
        for xx in (x0 + 0.08, x1 - 0.08):
            K.beam((xx, 0, depth), (xx, y - drop + 0.05, depth), 0.08, 0.08, TIM, solid=False)
        K.beam((x0, y - drop, depth), (x1, y - drop, depth), 0.07, 0.07, TIM, solid=False)


def trestle(K, x, z, yaw=0.0, length=1.8, loaves=False):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            K.block(-length / 2, length / 2, 0.78, 0.86, -0.38, 0.38, BRD, solid=False)
            for s in (-1, 1):
                K.beam((s * (length / 2 - 0.2), 0, -0.32), (s * (length / 2 - 0.2), 0.8, 0.0), 0.07, 0.07, TIM, solid=False)
                K.beam((s * (length / 2 - 0.2), 0, 0.32), (s * (length / 2 - 0.2), 0.8, 0.0), 0.07, 0.07, TIM, solid=False)
            if loaves:
                for i in range(7):
                    K.blob(-length / 2 + 0.25 + i * (length - 0.5) / 6, 0.92, (i % 2) * 0.26 - 0.13, 0.15, 0.07, 0.15, L['Canvas'], n=6, rough=0.08,
                           tint=(0.78, 0.56, 0.32))


def bench(K, x, z, yaw=0.0, length=1.6, layer=TR):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            K.block(-length / 2, length / 2, 0.38, 0.48, -0.2, 0.2, layer, solid=False)
            for s in (-1, 1):
                K.block(s * (length / 2 - 0.2) - 0.1, s * (length / 2 - 0.2) + 0.1, 0, 0.38, -0.15, 0.15, layer, solid=False)


def pergola(K, x0, x1, z0, z1, y0, h=2.1, mat=L['Straw']):
    """Reed / vine shade on four posts (roof terraces, yards)."""
    with K.cls_as(DECOR):
        for x in (x0, x1):
            for z in (z0, z1):
                K.beam((x, y0, z), (x, y0 + h, z), 0.12, 0.12, TIM, solid=False)
        for z in (z0, z1):
            K.beam((x0 - 0.2, y0 + h, z), (x1 + 0.2, y0 + h, z), 0.1, 0.12, TIM, solid=False)
        n = max(3, int((x1 - x0) / 0.45))
        for i in range(n + 1):
            x = x0 + (x1 - x0) * i / n
            K.beam((x, y0 + h + 0.1, z0 - 0.25), (x, y0 + h + 0.1, z1 + 0.25), 0.06, 0.06, TIM, solid=False)
        K.quad([(x0 - 0.1, y0 + h + 0.15, z1 + 0.2), (x1 + 0.1, y0 + h + 0.15, z1 + 0.2), (x1 + 0.1, y0 + h + 0.15, z0 - 0.2), (x0 - 0.1, y0 + h + 0.15, z0 - 0.2)],
               mat, two_sided=True, sway=0.05, tint=(0.95, 0.9, 0.75))


def pell(K, x, z, h=1.9):
    """Pell: a stout post for sword drill, with a straw dummy on some."""
    with K.cls_as(DECOR):
        K.beam((x, -0.3, z), (x, h, z), 0.24, 0.24, TIM, solid=False)
        K.blob(x, h * 0.72, z, 0.26, 0.42, 0.2, L['Straw'], n=6, rough=0.15)


def weapon_rack(K, x, z, yaw=0.0, kind='spear'):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            for s in (-0.9, 0.9):
                K.beam((s, 0, 0), (s, 1.4, 0), 0.1, 0.1, TIM, solid=False)
            K.beam((-1.0, 1.3, 0), (1.0, 1.3, 0), 0.08, 0.1, TIM, solid=False)
            K.beam((-1.0, 0.3, 0.12), (1.0, 0.3, 0.12), 0.06, 0.08, TIM, solid=False)
            for i in range(6):
                xx = -0.75 + i * 0.3
                if kind == 'spear':
                    K.beam((xx, 0.0, 0.16), (xx, 3.2, -0.05), 0.045, 0.045, TIM, solid=False)
                    K.beam((xx, 3.2, -0.05), (xx, 3.5, -0.07), 0.06, 0.02, IRON, solid=False)
                else:
                    K.block(xx - 0.2, xx + 0.2, 0.25, 1.0, 0.08, 0.14, L['Canvas'], solid=False, tint=(0.9, 0.85, 0.8))


def shield_row(K, x0, x1, y, n, z=0.06):
    """Shields hung on a wall (team colour cloth faces) - a cheap, readable military cue."""
    with K.cls_as(CLOTH):
        for i in range(n):
            xx = x0 + (x1 - x0) * (i + 0.5) / n
            K.quad([(xx - 0.32, y + 0.55, z), (xx - 0.32, y + 0.05, z), (xx, y - 0.4, z), (xx + 0.32, y + 0.05, z), (xx + 0.32, y + 0.55, z)],
                   L['Canvas'], sway=0.0)


def grindstone(K, x, z, yaw=0.0, r=0.55):
    """Treadle grindstone on a timber frame over a water trough."""
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            for s in (-1, 1):
                K.beam((s * 0.3, 0, -0.55), (s * 0.3, 1.0, 0), 0.1, 0.1, TIM, solid=False)
                K.beam((s * 0.3, 0, 0.55), (s * 0.3, 1.0, 0), 0.1, 0.1, TIM, solid=False)
            K.block(-0.26, 0.26, 0.0, 0.32, -0.45, 0.45, BRD, solid=False)            # trough
            poly = [(math.cos(2 * PI * i / 12) * r, 1.0 + math.sin(2 * PI * i / 12) * r) for i in range(12)]
            with K.at(0, 0, 0, PI / 2):
                K.prism(poly, -0.1, 0.1, W, solid=False)
            K.beam((-0.5, 1.0, 0), (0.5, 1.0, 0), 0.06, 0.06, IRON, solid=False)
            K.beam((0.5, 1.0, 0), (0.5, 0.75, 0.25), 0.04, 0.04, IRON, solid=False)    # crank


def shield_rack(K, x, z, yaw=0.0, n=4):
    """Freshly made kite shields leaning on a rail (team-colour faces)."""
    with K.at(x, 0, z, yaw):
        with K.cls_as(DECOR):
            for s in (-1, 1):
                K.beam((s * n * 0.33, 0, -0.2), (s * n * 0.33, 1.0, -0.2), 0.08, 0.08, TIM, solid=False)
            K.beam((-n * 0.33, 0.95, -0.2), (n * 0.33, 0.95, -0.2), 0.07, 0.07, TIM, solid=False)
        with K.cls_as(CLOTH):
            for i in range(n):
                xx = -n * 0.33 + 0.33 + i * 0.66
                K.quad([(xx - 0.3, 1.15, -0.1), (xx - 0.3, 0.55, -0.02), (xx, 0.05, 0.047), (xx + 0.3, 0.55, -0.02), (xx + 0.3, 1.15, -0.1)],
                       L['Canvas'], two_sided=True, sway=0.0)


def ladder(K, p0, p1, w=0.5):
    with K.cls_as(DECOR):
        a, b = p0, p1
        import numpy as _np
        d = _np.array(b, float) - _np.array(a, float)
        ln = float(_np.linalg.norm(d))
        side_ = _np.array([w / 2, 0, 0])
        for s in (-1, 1):
            K.beam(tuple(_np.array(a) + s * side_), tuple(_np.array(b) + s * side_), 0.07, 0.07, TIM, solid=False)
        n = max(2, int(ln / 0.4))
        for i in range(1, n):
            p = _np.array(a) + d * i / n
            K.beam(tuple(p - side_), tuple(p + side_), 0.04, 0.04, TIM, solid=False)


def bread_oven(K, x, z, r=1.25, yaw=0.0, flue=True):
    """Domed bread oven (tannur/furn): stone plinth, mud-rendered dome, an arched stone mouth facing +Z."""
    with K.at(x, 0, z, yaw):
        K.cyl(0, 0, r + 0.22, -0.4, 0.85, 14, FS, smooth=True)
        K.lathe(0, 0, [(r, 0.85), (r * 0.97, 1.3), (r * 0.82, 1.75), (r * 0.5, 2.1), (0.0, 2.24)], 14, L['MudRender'],
                tint=(0.84, 0.76, 0.66), cls=STRUCT)
        # mouth: a dressed stone frame projecting from the dome, dark arched opening
        K.block(-0.62, 0.62, 0.85, 1.95, r * 0.55, r + 0.35, TR)
        K.quad([(px, py + 0.95, r + 0.36) for px, py in opening_poly('round', 0.6, 0.62)], VOID)
        K.block(-0.7, 0.7, 0.8, 0.92, r + 0.1, r + 0.55, TR, solid=False)          # ash ledge
        if flue:
            K.cyl(-r * 0.25, -r * 0.35, 0.18, 1.6, 2.75, 8, L['Brick'], smooth=False)
        with K.cls_as(DECOR):
            K.beam((0.9, 0.0, r + 0.7), (0.75, 2.3, r + 0.35), 0.05, 0.05, TIM, solid=False)      # peel
            K.block(0.5, 1.0, 0.0, 0.04, r + 0.55, r + 0.95, L['Brick'], solid=False, tint=(0.5, 0.45, 0.4))


def breteche(K, x, y, w=2.3, d=0.9, h=1.6, layer=W):
    """Bretèche: a small box machicolation on corbels over a door (facade frame)."""
    for k in (-w / 2 + 0.35, w / 2 - 0.35):
        for j in range(3):
            K.block(x + k - 0.18, x + k + 0.18, y - 0.35 * (3 - j), y - 0.35 * (2 - j), 0, d * (j + 1) / 3, TR)
    K.block(x - w / 2, x + w / 2, y, y + h, 0, d, layer)
    K.block(x - w / 2 - 0.05, x + w / 2 + 0.05, y + h, y + h + 0.14, -0.05, d + 0.05, TR, solid=False)
    with K.at(0, 0, d):
        slit(K, x, y + 0.35, h * 0.55, frame=TR)


def wheel(K, x, y, z, r, t=0.24, axis='x', layer=BRD, n=10):
    """Solid plank wheel, axle along world x (axis='x') or z, centre height y."""
    with K.at(x, 0, z, PI / 2 if axis == 'x' else 0.0):
        poly = [(math.cos(2 * PI * i / n + PI / n) * r, y + math.sin(2 * PI * i / n + PI / n) * r) for i in range(n)]
        K.prism(poly, -t / 2, t / 2, layer, solid=False)
        hub = [(math.cos(2 * PI * i / 6) * r * 0.22, y + math.sin(2 * PI * i / 6) * r * 0.22) for i in range(6)]
        K.prism(hub, -t / 2 - 0.08, t / 2 + 0.08, IRON, solid=False)
        K.prism([(math.cos(2 * PI * i / n + PI / n) * (r + 0.03), y + math.sin(2 * PI * i / n + PI / n) * (r + 0.03)) for i in range(n)],
                -t / 2 + 0.03, t / 2 - 0.03, IRON, solid=False)


def siege_tower_frame(K, x, z, s=4.6, h=11.6, yaw=0.0):
    """A belfry (siege tower) half-built: tapering frame, girts, braces, part-clad lower storey, wheels."""
    hs = s / 2
    tp = hs * 0.8
    lv = (0.95, 4.5, 8.05, h)

    def C(cx, cz, y):
        k = hs + (tp - hs) * (y / h)
        return (cx * k, y, cz * k)
    with K.at(x, 0, z, yaw), K.cls_as(TIMBERWORK):
        for c in (-1, 1):
            K.beam((-hs - 0.45, 0.8, c * hs), (hs + 0.45, 0.8, c * hs), 0.36, 0.36, TIM, solid=False)
            K.beam((c * hs, 0.8, -hs - 0.3), (c * hs, 0.8, hs + 0.3), 0.3, 0.3, TIM, solid=False)
            for zz in (-hs * 0.55, hs * 0.55):
                K.beam((c * (hs - 0.2), 0.75, zz), (c * (hs + 0.65), 0.75, zz), 0.14, 0.14, IRON, solid=False)
        for c in (-1, 1):
            for zz in (-hs * 0.55, hs * 0.55):
                wheel(K, c * (hs + 0.45), 0.75, zz, 0.72, axis='x')
        corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        for i, (cx, cz) in enumerate(corners):
            yt = h if i in (0, 1) else lv[2] + 1.2
            K.beam(C(cx, cz, 0.95), C(cx, cz, yt), 0.3, 0.3, TIM, solid=False)
        for (cx, cz), (dx, dz) in zip(corners, corners[1:] + corners[:1]):
            for k, y in enumerate(lv):
                if k == 3 and (cz > 0 or dz > 0) and not (cz < 0 and dz < 0):
                    continue
                K.beam(C(cx, cz, y), C(dx, dz, y), 0.24, 0.26, TIM, solid=False)
            # middle post and X braces on the two lower storeys
            mx, mz = (cx + dx) / 2, (cz + dz) / 2
            K.beam(C(mx, mz, 0.95), C(mx, mz, lv[2]), 0.22, 0.22, TIM, solid=False)
            for a, b in ((0, 1), (1, 2)):
                K.beam(C(cx, cz, lv[a]), C(mx, mz, lv[b]), 0.16, 0.16, TIM, solid=False)
                K.beam(C(dx, dz, lv[a]), C(mx, mz, lv[b]), 0.16, 0.16, TIM, solid=False)
        # floors
        for y in (lv[1], lv[2]):
            k = hs + (tp - hs) * (y / h)
            K.block(-k + 0.1, k - 0.1, y + 0.13, y + 0.2, -k + 0.1, k * 0.2, BRD, solid=False)
        # cladding of planks (and wet hides) going on the lower storey, front and left faces
        k0, k1 = hs + 0.17, hs + (tp - hs) * (lv[1] / h) + 0.17
        K.hexa([(-k0, 1.1, k0), (k0 * 0.2, 1.1, k0), (k1 * 0.2, lv[1], k1), (-k1, lv[1], k1)],
               [(-k0, 1.1, k0 - 0.07), (k0 * 0.2, 1.1, k0 - 0.07), (k1 * 0.2, lv[1], k1 - 0.07), (-k1, lv[1], k1 - 0.07)], BRD, solid=False)
        K.hexa([(-k0, 1.1, -k0), (-k0, 1.1, k0), (-k1, lv[1], k1), (-k1, lv[1], -k1)],
               [(-k0 + 0.07, 1.1, -k0), (-k0 + 0.07, 1.1, k0), (-k1 + 0.07, lv[1], k1), (-k1 + 0.07, lv[1], -k1)], BRD, solid=False)
        with K.cls_as(DECOR):
            K.quad([(-k0 - 0.03, 1.4, -k0 * 0.2), (-k0 - 0.03, 1.4, k0 * 0.7), (-k1 - 0.03, lv[1] - 0.3, k1 * 0.7), (-k1 - 0.03, lv[1] - 0.3, -k1 * 0.2)],
                   L['Canvas'], two_sided=True, tint=(0.55, 0.42, 0.32), sway=0.05)
        ladder(K, (0.6, 0.95, -0.4), (0.6, lv[1] + 0.2, -1.2))
        ladder(K, (-0.6, lv[1] + 0.2, -0.6), (-0.6, lv[2] + 0.2, -1.2))


def ram_sow(K, x, z, yaw=0.0, length=6.2, w=2.7, h=3.1):
    """Battering ram in its 'sow': a wheeled gabled shed covered in hides, the iron-headed log slung inside."""
    hl, hw = length / 2, w / 2
    with K.at(x, 0, z, yaw), K.cls_as(TIMBERWORK):
        for c in (-1, 1):
            K.beam((-hl, 0.7, c * hw), (hl, 0.7, c * hw), 0.3, 0.32, TIM, solid=False)
        for xx in (-hl + 0.7, 0.0, hl - 0.7):
            K.beam((xx, 0.62, -hw - 0.45), (xx, 0.62, hw + 0.45), 0.14, 0.14, IRON, solid=False)
            for c in (-1, 1):
                wheel(K, xx, 0.62, c * (hw + 0.3), 0.62, axis='z')
        n = 5
        for i in range(n):
            xx = -hl + 0.2 + (length - 0.4) * i / (n - 1)
            for c in (-1, 1):
                K.beam((xx, 0.8, c * hw), (xx, 1.9, c * hw), 0.2, 0.2, TIM, solid=False)
                K.beam((xx, 1.85, c * (hw + 0.1)), (xx, h, 0.0), 0.18, 0.18, TIM, solid=False)
            K.beam((xx, 1.9, -hw), (xx, 1.9, hw), 0.16, 0.18, TIM, solid=False)
        K.beam((-hl, h - 0.05, 0), (hl, h - 0.05, 0), 0.2, 0.2, TIM, solid=False)
        for c in (-1, 1):
            K.beam((-hl, 1.9, c * hw), (hl, 1.9, c * hw), 0.18, 0.18, TIM, solid=False)
        # hide covering: on the back (-z) slope full, on the front slope half (work in progress shows the frame)
        for c, x1_ in ((-1, hl + 0.2), (1, 0.4)):
            b = [(-hl - 0.2, 1.75, c * (hw + 0.25)), (x1_, 1.75, c * (hw + 0.25)), (x1_, h + 0.08, 0.0), (-hl - 0.2, h + 0.08, 0.0)]
            t = [(p[0], p[1] + 0.1, p[2]) for p in b]
            K.hexa(b, t, L['Canvas'], solid=False, tint=(0.5, 0.38, 0.28))
        # the ram: a great log with an iron head, slung on chains
        K.beam((-hl - 0.3, 1.35, 0), (hl + 1.1, 1.35, 0), 0.5, 0.5, TIM, solid=False)
        K.beam((hl + 0.9, 1.35, 0), (hl + 1.6, 1.35, 0), 0.62, 0.62, IRON, solid=False)
        for xx in (-hl * 0.5, hl * 0.4):
            K.beam((xx, 1.6, 0), (xx, h - 0.1, 0), 0.05, 0.05, IRON, solid=False)


def tread_crane(K, x, z, yaw=0.0, r=1.9, mast=10.2, reach=5.5):
    """Permanent treadwheel crane: wheel on a trestle, mast, inclined jib reaching towards +z."""
    with K.at(x, 0, z, yaw), K.cls_as(TIMBERWORK):
        ax = r + 0.45
        for c in (-1, 1):
            K.beam((c * 0.95, 0.15, -1.4), (c * 0.95, 0.15, 1.4), 0.32, 0.3, TIM, solid=False)
            K.beam((c * 0.95, 0.1, 0.0), (c * 0.95, ax + 0.2, 0.0), 0.24, 0.24, TIM, solid=False)
            K.beam((c * 0.95, 0.2, -1.3), (c * 0.95, ax, 0.0), 0.16, 0.16, TIM, solid=False)
            K.beam((c * 0.95, 0.2, 1.3), (c * 0.95, ax, 0.0), 0.16, 0.16, TIM, solid=False)
        K.beam((-1.2, ax, 0), (1.2, ax, 0), 0.2, 0.2, TIM, solid=False)
        n = 14
        for s_ in (-0.62, 0.62):
            for i in range(n):
                a0, a1 = 2 * PI * i / n, 2 * PI * (i + 1) / n
                K.beam((s_, ax + math.sin(a0) * r, math.cos(a0) * r), (s_, ax + math.sin(a1) * r, math.cos(a1) * r), 0.14, 0.16, TIM, solid=False)
            for i in range(4):
                a0 = PI * i / 4
                K.beam((s_, ax - math.sin(a0) * r, -math.cos(a0) * r), (s_, ax + math.sin(a0) * r, math.cos(a0) * r), 0.1, 0.1, TIM, solid=False)
        for i in range(n):
            a0 = 2 * PI * (i + 0.5) / n
            K.beam((-0.62, ax + math.sin(a0) * (r - 0.05), math.cos(a0) * (r - 0.05)), (0.62, ax + math.sin(a0) * (r - 0.05), math.cos(a0) * (r - 0.05)),
                   0.08, 0.22, BRD, solid=False)
        # mast with raking struts, jib, rope and hook block
        mx = 1.6
        K.beam((mx, -0.3, 0.0), (mx, mast, 0.0), 0.32, 0.32, TIM, solid=False)
        K.beam((mx, 0.1, -2.2), (mx, mast * 0.55, 0.0), 0.2, 0.2, TIM, solid=False)
        K.beam((mx + 1.6, 0.1, 0.0), (mx, mast * 0.5, 0.0), 0.18, 0.18, TIM, solid=False)
        K.beam((mx, mast - 1.4, -1.2), (mx, mast + 1.3, reach), 0.24, 0.24, TIM, solid=False)
        K.beam((mx, mast + 0.2, 0.0), (mx, mast + 1.3, reach - 0.3), 0.1, 0.1, TIM, solid=False)
        K.beam((mx, mast + 1.25, reach), (mx, 3.2, reach), 0.04, 0.04, L['Straw'], solid=False)
        K.beam((mx, mast + 1.0, reach * 0.4), (0.62, ax, 0.1), 0.04, 0.04, L['Straw'], solid=False)
        K.block(mx - 0.15, mx + 0.15, 2.8, 3.2, reach - 0.15, reach + 0.15, TIM, solid=False)
        K.block(mx - 0.4, mx + 0.4, 1.9, 2.8, reach - 0.35, reach + 0.35, FS, solid=False)


def shot_pile(K, x, z, n=3, r=0.32, layer=None):
    """Pyramid of round stone shot (trebuchet / mangonel balls)."""
    lay = layer if layer is not None else ST['wall']
    with K.cls_as(DECOR):
        y = r
        for lvl in range(n):
            m = n - lvl
            for i in range(m):
                for j in range(m):
                    K.blob(x + (i - (m - 1) / 2) * 2 * r, y, z + (j - (m - 1) / 2) * 2 * r, r, r, r, lay, n=7, rough=0.06, tint=(0.92, 0.9, 0.86))
            y += r * 1.41


def timber_stack(K, x, z, length=6.0, rows=3, cols=4, yaw=0.0, s=0.32):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            for c in (-length * 0.35, 0.0, length * 0.35):
                K.block(c - 0.15, c + 0.15, 0, 0.18, -cols * s * 0.6 - 0.1, cols * s * 0.6 + 0.1, TIM, solid=False)
            for r_ in range(rows):
                for i in range(cols - r_ % 2):
                    zz = -cols * s * 0.55 + s * 0.6 + i * s * 1.1 + (r_ % 2) * s * 0.55
                    K.beam((-length / 2 + r_ * 0.15, 0.18 + s / 2 + r_ * s, zz), (length / 2 - r_ * 0.2, 0.18 + s / 2 + r_ * s, zz), s, s, TIM, solid=False)


def archery_butt(K, x, z, yaw=0.0, r=0.62, y=1.15):
    """Upright straw boss with painted rings on a raking stand, facing +Z in its frame."""
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            n = 12
            ring = lambda rr, zz: [(math.cos(2 * PI * i / n) * rr, y + math.sin(2 * PI * i / n) * rr, zz) for i in range(n)]
            K.prism([(p[0], p[1]) for p in ring(r, 0)], -0.32, 0.0, L['Straw'], solid=False, tint=(1.05, 0.95, 0.75))
            K.quad(ring(r * 0.72, 0.01), L['Canvas'], tint=(0.95, 0.9, 0.8))
            K.quad(ring(r * 0.5, 0.02), L['Canvas'], tint=(0.55, 0.12, 0.1))
            K.quad(ring(r * 0.24, 0.03), L['Canvas'], tint=(0.95, 0.9, 0.8))
            for s in (-1, 1):
                K.beam((s * 0.5, 0.0, 0.35), (s * 0.3, y + 0.35, -0.2), 0.08, 0.08, TIM, solid=False)
            K.beam((0.0, 0.0, -0.9), (0.0, y + 0.2, -0.3), 0.08, 0.08, TIM, solid=False)


def corbel_table(K, x0, x1, y, step=0.75, layer=TR):
    """Romanesque corbel table under the eaves: a row of small corbels carrying a moulding."""
    n = max(2, int((x1 - x0) / step))
    for i in range(n + 1):
        xx = x0 + (x1 - x0) * i / n
        K.block(xx - 0.1, xx + 0.1, y - 0.32, y, -0.02, 0.2, layer, solid=False)
    K.block(x0 - 0.1, x1 + 0.1, y, y + 0.16, -0.02, 0.24, layer, solid=False)


def bell_tower(K, x, z, s, h, rise, belfry_y=None, roof=TILE, door=False, cross_=True, sz=None):
    """Romanesque square bell tower: corner pilasters, string courses, twin belfry openings, pyramid roof."""
    sz = sz or s
    by = belfry_y if belfry_y is not None else h - 3.6
    K.block(x - s / 2 - 0.15, x + s / 2 + 0.15, -1.2, 0.4, z - sz / 2 - 0.15, z + sz / 2 + 0.15, ST['base'])
    K.block(x - s / 2, x + s / 2, 0, h, z - sz / 2, z + sz / 2, W)
    K.mass_rect(x, z, s, sz, 0, h)
    with K.at(x, 0, z):
        for w, wd in sides(K, s, sz):
            for cx in (-wd / 2 + 0.3, wd / 2 - 0.3):
                K.block(cx - 0.3, cx + 0.3, 0.0, h - 0.2, -0.02, 0.16, W)
            string_course(K, -wd / 2, wd / 2, by - 0.35, TR, h=0.25, proj=0.2)
            corbel_table(K, -wd / 2 + 0.6, wd / 2 - 0.6, h - 0.15, step=0.55)
            # twin belfry openings under a relieving arch
            bw = min(1.0, (wd - 1.6) * 0.3)
            for sx_ in (-1, 1):
                window(K, sx_ * (bw * 0.62), by, bw, 2.2, 'round', frame=TR, sill=False, depth=0.3)
            K.block(-0.07, 0.07, by, by + 2.2 - bw * 0.5, 0.0, 0.14, L['Marble'], solid=False)
            K.block(-bw * 1.45, bw * 1.45, by - 0.2, by, -0.02, 0.2, TR, solid=False)
            window(K, 0.0, by - 3.6, 0.45, 1.5, 'round', frame=TR)
        pyramid_roof(K, 0, 0, s + 0.1, h + 0.05, rise, roof, over=0.35, sz=sz + 0.1)
        if cross_:
            cross(K, 0, h + rise - 0.05, 0, 1.5)


def apse(K, x, z, r, h, yaw=0.0, roof=TILE, windows=3, n=10):
    """Semicircular apse (convex half-prism) projecting to local +x, with a half-cone roof and lancets."""
    with K.at(x, 0, z, yaw):
        pts = [(math.cos(-PI / 2 + PI * i / n) * r, math.sin(-PI / 2 + PI * i / n) * r) for i in range(n + 1)]
        K.prism_y([(-0.05, -r), ] + pts[1:-1] + [(-0.05, r)], -1.0, h, W)
        K.mass_round(0, 0, r, 0, h)
        ro = r + 0.35
        rp = [(-0.05, h - 0.25, -ro)] + [(math.cos(-PI / 2 + PI * i / n) * ro, h - 0.25, math.sin(-PI / 2 + PI * i / n) * ro) for i in range(1, n)] + [(-0.05, h - 0.25, ro)]
        _hull_solid(K, rp + [(-0.05, h + r * 0.62, 0.0)] + [(p[0], p[1] - 0.2, p[2]) for p in rp], roof, ROOF)
        for i in range(windows):
            a = -PI / 2 + PI * (i + 1) / (windows + 1)
            with K.at(math.cos(a) * r, 0, math.sin(a) * r, PI / 2 - a):
                window(K, 0.0, h * 0.38, 0.5, h * 0.36, 'round', frame=TR)
        # string course and corbels follow the curve (as short tangent pieces)
        for i in range(n):
            a = -PI / 2 + PI * (i + 0.5) / n
            with K.at(math.cos(a) * r, 0, math.sin(a) * r, PI / 2 - a):
                seg = 2 * r * math.sin(PI / n / 2) + 0.05
                K.block(-seg / 2, seg / 2, h - 0.5, h - 0.3, -0.02, 0.18, TR, solid=False)


def cloister_walk(K, ln, n, arc_h=3.3, spring=1.95, depth=2.4, outer=None, outer_h=4.6, ext=(0.0, 0.0), roof_h=None,
                  entrance=None):
    """One walk of a cloister, in a frame whose arcade line is z = 0 facing +Z (the garth); the walk runs back
    to z = -depth. outer: build the walk's outer wall. Returns nothing."""
    a, b = -ln / 2, ln / 2
    pitch = ln / n
    span = pitch - 0.62
    cs = arcade(K, a, b, n, arc_h, spring, span, -0.45, 0.0, W, kind='round', ring=0.2, arch_n=6, impost_layer=L['Marble'])
    for i, xc in enumerate(cs):
        if entrance is not None and i == entrance:
            continue
        K.block(xc - span / 2, xc + span / 2, 0.0, 0.6, -0.4, -0.05, W)
        K.block(xc - span / 2 - 0.02, xc + span / 2 + 0.02, 0.6, 0.7, -0.45, 0.0, TR, solid=False)
        # paired colonnettes carrying the arch
        for s in (-1, 1):
            K.cyl(xc + s * (span / 2 - 0.12), -0.22, 0.08, 0.7, spring - 0.16, 6, L['Marble'], solid=False)
    K.block(a - ext[0], b + ext[1], arc_h, arc_h + 0.12, -0.5, 0.06, TR, solid=False)
    rh = roof_h if roof_h is not None else outer_h - 0.15
    with K.at(0, 0, -depth - 0.45):
        if outer:
            K.block(a - ext[0], b + ext[1], -1.0, outer_h, -0.55, 0.0, W)
            K.block(a - ext[0] - 0.03, b + ext[1] + 0.03, outer_h, outer_h + 0.12, -0.6, 0.05, TR, solid=False)
        pent_roof(K, a - ext[0], b + ext[1], rh, depth + 0.85, rh - arc_h - 0.05, TILE, back=0.1)


def quintain(K, x, z, yaw=0.0):
    """Quintain for lance practice: post with a pivoting arm, a shield on one end and a sandbag on the other."""
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            K.beam((0, -0.3, 0), (0, 2.6, 0), 0.24, 0.24, TIM, solid=False)
            K.beam((-1.5, 2.45, 0), (1.3, 2.45, 0), 0.12, 0.14, TIM, solid=False)
            K.beam((1.25, 2.45, 0), (1.25, 1.6, 0), 0.03, 0.03, L['Straw'], solid=False)
            K.blob(1.25, 1.45, 0, 0.22, 0.3, 0.22, L['Canvas'], n=6, rough=0.1, tint=(0.75, 0.68, 0.55))
        with K.at(x, 0, z, yaw), K.cls_as(CLOTH):
            K.quad([(-1.85, 2.75, 0.08), (-1.85, 2.0, 0.08), (-1.55, 1.6, 0.08), (-1.25, 2.0, 0.08), (-1.25, 2.75, 0.08)], L['Canvas'])
            K.quad([(-1.25, 2.75, 0.06), (-1.25, 2.0, 0.06), (-1.55, 1.6, 0.06), (-1.85, 2.0, 0.06), (-1.85, 2.75, 0.06)], L['Canvas'])


def skep(K, x, z, y=0.55):
    """Straw beehive on a little stand."""
    with K.cls_as(DECOR):
        K.block(x - 0.3, x + 0.3, 0.0, y, z - 0.3, z + 0.3, TIM, solid=False)
        K.lathe(x, z, [(0.3, y), (0.3, y + 0.25), (0.22, y + 0.5), (0.0, y + 0.62)], 8, L['Straw'], solid=False, tint=(1.0, 0.9, 0.7))


def cross_banner(K, x, y, z, w=1.2, h=2.8, yaw=0.0, sway=0.35, templar=False, pole=True):
    """Hanging banner with a cross, built as a coplanar mosaic so the cross can never drift off the cloth
    under wind sway. Default: white cross on the team colour; templar=True: team-colour cross on white."""
    a, c = w * 0.1, w * 0.36                     # half widths of the upright and the arms
    b0, b1 = h * 0.56, h * 0.68                  # arm band
    y0, y1 = h * 0.14, h * 0.88                  # upright extent
    xs = [-w / 2, -c, -a, a, c, w / 2]
    ys = [0.0, y0, b0, b1, y1, h]
    white = (1.45, 1.4, 1.3)
    with K.at(x, y, z, yaw):
        if pole:
            with K.cls_as(DECOR):
                K.beam((-w / 2 - 0.12, h + 0.04, 0.02), (w / 2 + 0.12, h + 0.04, 0.02), 0.07, 0.07, TIM, solid=False)
        for i in range(5):
            for j in range(5):
                cx_, cy_ = (xs[i] + xs[i + 1]) / 2, (ys[j] + ys[j + 1]) / 2
                in_cross = (abs(cx_) < a and y0 < cy_ < y1) or (abs(cx_) < c and b0 < cy_ < b1)
                pts = [(xs[i], ys[j], 0.04), (xs[i + 1], ys[j], 0.04), (xs[i + 1], ys[j + 1], 0.04), (xs[i], ys[j + 1], 0.04)]
                cloth = (not in_cross) if not templar else in_cross
                if cloth:
                    with K.cls_as(CLOTH):
                        K.quad(pts, L['Canvas'], two_sided=True, sway=sway)
                else:
                    with K.cls_as(DECOR):
                        K.quad(pts, L['Canvas'], two_sided=True, sway=sway, tint=white)


def gothic_tower(K, x, z, s, h, spire, stages=(9.0, 16.0), roof=L['Lead']):
    """Square west tower: angle buttresses, string courses, lancet stages, tall twin belfry openings,
    corbel table, stone spire with corner pinnacles and a cross."""
    K.block(x - s / 2 - 0.25, x + s / 2 + 0.25, -1.2, 0.45, z - s / 2 - 0.25, z + s / 2 + 0.25, ST['base'])
    K.block(x - s / 2, x + s / 2, 0, h, z - s / 2, z + s / 2, W)
    K.mass_rect(x, z, s + 1.6, s + 1.6, 0, h + 1.5)
    with K.at(x, 0, z):
        for w, wd in sides(K, s, s):
            for cx_ in (-wd / 2 + 0.42, wd / 2 - 0.42):
                buttress(K, cx_, 0.84, h * 0.8, 0.85, W, steps=3)
            for sy in stages:
                string_course(K, -wd / 2, wd / 2, sy, TR, h=0.28, proj=0.2)
            lancet(K, 0.0, stages[0] + 1.6, 0.65, 3.4)
            for sx_ in (-1, 1):
                window(K, sx_ * 0.68, stages[1] + 1.2, 0.95, h - stages[1] - 2.6, 'pointed', frame=TR, depth=0.3)
            K.block(-0.08, 0.08, stages[1] + 1.2, h - 2.2, 0.0, 0.16, L['Marble'], solid=False)
            K.block(-1.5, 1.5, stages[1] + 1.0, stages[1] + 1.2, -0.02, 0.22, TR, solid=False)
            corbel_table(K, -wd / 2 + 0.5, wd / 2 - 0.5, h - 0.15, step=0.5)
        K.block(-s / 2 - 0.12, s / 2 + 0.12, h, h + 0.35, -s / 2 - 0.12, s / 2 + 0.12, TR)
        pyramid_roof(K, 0, 0, s - 0.9, h + 0.35, spire, roof, over=0.1)
        for cx_ in (-1, 1):
            for cz_ in (-1, 1):
                px, pz = cx_ * (s / 2 - 0.45), cz_ * (s / 2 - 0.45)
                K.box(px, h + 0.35, pz, 0.75, 1.1, 0.75, W)
                _hull_solid(K, [(px - 0.42, h + 1.45, pz - 0.42), (px + 0.42, h + 1.45, pz - 0.42), (px + 0.42, h + 1.45, pz + 0.42),
                                (px - 0.42, h + 1.45, pz + 0.42), (px, h + 3.3, pz)], roof, ROOF)
        cross(K, 0, h + 0.35 + spire - 0.15, 0, 1.8)


def rose_window(K, x, y, r, spokes=12):
    """Rose window on the facade: glass disc, moulded rim, hub, radiating tracery and a ring of oculi."""
    n = 24
    K.quad([(x + math.cos(2 * PI * i / n) * r, y + math.sin(2 * PI * i / n) * r, 0.04) for i in range(n)], L['Glass'])
    for i in range(n):
        a0, a1 = 2 * PI * i / n, 2 * PI * (i + 1) / n
        for (r0, r1, d) in ((r, r + 0.42, 0.34), (r + 0.42, r + 0.62, 0.2)):
            poly = [(x + math.cos(a0) * r0, y + math.sin(a0) * r0), (x + math.cos(a1) * r0, y + math.sin(a1) * r0),
                    (x + math.cos(a1) * r1, y + math.sin(a1) * r1), (x + math.cos(a0) * r1, y + math.sin(a0) * r1)]
            K.prism(hull2(poly), 0.0, d, TR, solid=False)
    hub = [(x + math.cos(2 * PI * i / 10) * r * 0.24, y + math.sin(2 * PI * i / 10) * r * 0.24) for i in range(10)]
    K.prism(hub, 0.0, 0.22, TR, solid=False)
    for i in range(spokes):
        a = 2 * PI * (i + 0.5) / spokes
        K.beam((x + math.cos(a) * r * 0.22, y + math.sin(a) * r * 0.22, 0.12), (x + math.cos(a) * r * 1.0, y + math.sin(a) * r * 1.0, 0.12),
               0.11, 0.14, TR, solid=False, roll_up=(0, 0, 1))
    for i in range(spokes):
        a = 2 * PI * i / spokes
        cx_, cy_ = x + math.cos(a) * r * 0.72, y + math.sin(a) * r * 0.72
        rr = r * 0.17
        for k in range(8):
            b0, b1 = 2 * PI * k / 8, 2 * PI * (k + 1) / 8
            poly = [(cx_ + math.cos(b0) * rr, cy_ + math.sin(b0) * rr), (cx_ + math.cos(b1) * rr, cy_ + math.sin(b1) * rr),
                    (cx_ + math.cos(b1) * (rr + 0.07), cy_ + math.sin(b1) * (rr + 0.07)), (cx_ + math.cos(b0) * (rr + 0.07), cy_ + math.sin(b0) * (rr + 0.07))]
            K.prism(hull2(poly), 0.06, 0.16, TR, solid=False)


def gate_leaves(K, z, w, spring, kind='pointed', t=0.18):
    """Two arch-shaped door leaves for a gate passage (LeftDoor at +x, RightDoor at -x, hinged at the jambs,
    the game swings them towards -z). Leaves stand in the plane z (their front face at z)."""
    ap = _apex_of(kind, w)
    pts, halves = arch_curve(kind, w, n=10)
    e = w * 0.18
    Rr = w / 2 + e

    def top_at(xx):                                            # leaf height at |x| = xx
        if kind == 'round':
            return spring + math.sqrt(max((w / 2) ** 2 - xx * xx, 0.0))
        return spring + math.sqrt(max(Rr * Rr - (xx + e) ** 2, 0.0))
    for name, sgn in (('LeftDoor', 1), ('RightDoor', -1)):
        hx = sgn * w / 2
        K.mark_node(name, (hx, 0, z - t / 2))
        with K.node_as(name):
            curve = [(px, py + spring) for px, py in (halves[1] if sgn > 0 else halves[0])]
            poly = [(sgn * 0.012, 0.0), (hx, 0.0)] + [(px if abs(px) > 0.012 else sgn * 0.012, py) for px, py in curve]
            K.prism(hull2(poly), z - t, z, BRD, solid=False)
            for yy in (0.7, spring * 0.55 + 0.6, spring + 0.3, spring + ap * 0.55):
                xm = 0.0
                for k in range(60):
                    xx = w / 2 * k / 59
                    if top_at(xx) > yy + 0.2:
                        xm = xx
                if xm < 0.3:
                    continue
                x0_, x1_ = sorted((sgn * min(xm, w / 2 - 0.06), sgn * 0.08))
                K.block(x0_, x1_, yy, yy + 0.12, z, z + 0.04, IRON, solid=False)
            for yy in (0.9, spring + 0.6):
                x0_, x1_ = sorted((hx - sgn * 0.05, hx - sgn * 0.75))
                K.block(x0_, x1_, yy - 0.12, yy + 0.12, z, z + 0.05, IRON, solid=False)
            # wicket door outline on the left leaf
            if sgn > 0:
                K.block(0.6, 0.66, 0.1, 2.0, z, z + 0.03, IRON, solid=False)
                K.block(1.5, 1.56, 0.1, 2.0, z, z + 0.03, IRON, solid=False)
                K.block(0.6, 1.56, 1.98, 2.04, z, z + 0.03, IRON, solid=False)


def battlement_arc(K, x, z, r, y, a0, a1, t=0.6, parapet=1.0, mh=1.5, mw=1.25, gap=0.8, n=None):
    """Battlement along an arc of a round tower (angles a0..a1, measured from +x towards +z)."""
    arc = (a1 - a0) * r
    m = n or max(2, int(arc / (mw + gap)))
    seg = max(6, int(arc / 0.9))
    for i in range(seg):
        b0, b1 = a0 + (a1 - a0) * i / seg, a0 + (a1 - a0) * (i + 1) / seg
        poly = [(x + math.cos(b0) * (r - t), z + math.sin(b0) * (r - t)), (x + math.cos(b1) * (r - t), z + math.sin(b1) * (r - t)),
                (x + math.cos(b1) * r, z + math.sin(b1) * r), (x + math.cos(b0) * r, z + math.sin(b0) * r)]
        K.prism_y(hull2(poly), y, y + parapet, W)
    for i in range(m):
        a = a0 + (a1 - a0) * (i + 0.5) / m
        with K.at(x + math.cos(a) * r, 0, z + math.sin(a) * r, PI / 2 - a):
            merlon(K, 0, y + parapet, min(mw, arc / m - 0.35), mh, t, ST, slitted=(i % 2 == 0))


def tile_roof(K, x0, x1, z0, z1, y, rise, along='x', layer=TILE, gable=None, over=0.4, thick=0.22):
    gable_roof(K, (x0 + x1) / 2, (z0 + z1) / 2, x1 - x0, z1 - z0, y, rise, layer, gable_layer=gable, over=over, thick=thick, along=along)


# =============================================================================================
# Royal Keep: Frankish donjon (Chastel Blanc / Kerak / Jerusalem's citadel) with corner turrets,
# talus, hoardings, a forebuilding with the stair to the first-floor door, and a chapel.
# =============================================================================================
def royal_keep(K):
    yard(K, -13, 13, -12, 12)
    dz = -3.0
    sx, sz, h = 15.0, 13.5, 23.5
    with K.at(0, 0, dz):
        talus(K, 0, 0, sx, sz, 4.5, 1.25, ST['base'])
        K.box(0, 4.5, 0, sx, h - 4.5, sz, W, top_layer=ST['walk'])
        K.mass_rect(0, 0, sx + 2.5, sz + 2.5, 0, h + 1.5)
        for w, width in sides(K, sx, sz):
            string_course(K, -width / 2, width / 2, 4.5, TR, h=0.3, proj=0.18)
            string_course(K, -width / 2, width / 2, 10.2, TR)
            string_course(K, -width / 2, width / 2, 16.6, TR)
            for i in range(3):
                slit(K, -width * 0.25 + width * 0.25 * i, 6.2, 1.6, frame=TR)
            if w == 'front':
                twin_window(K, -2.6, 12.0, 2.0, 2.6)
                twin_window(K, 2.6, 12.0, 2.0, 2.6)
                twin_window(K, 0, 18.0, 2.4, 3.0)
            else:
                twin_window(K, -2.0 if width > 14 else 0, 18.0, 2.0, 2.6)
                if width > 14:
                    twin_window(K, 2.6, 18.0, 2.0, 2.6)
                slit(K, 0 if width > 14 else -2.2, 12.0, 1.8, frame=TR)
            inner = width - 3.6
            with K.at(0, 0, 0):
                battlement(K, inner, h, ST, t=0.7)
                hoarding(K, inner - 0.4, h + 1.0, depth=1.3, roof=ST['shingle'])
        # corner turrets (pilaster towers carried up as bartizans)
        for cx in (-1, 1):
            for cz in (-1, 1):
                tx, tz = cx * (sx / 2 - 0.9), cz * (sz / 2 - 0.9)
                K.box(tx, 4.5, tz, 3.8, h + 3.2 - 4.5, 3.8, W, top_layer=ST['walk'])
                with K.at(tx, 0, tz):
                    for w, width in sides(K, 3.8, 3.8):
                        string_course(K, -width / 2, width / 2, h + 0.2, TR)
                        battlement(K, width, h + 3.2, ST, t=0.5, mw=1.0, gap=0.6, slits=False)
                        slit(K, 0, 13.5, 1.5, frame=TR)
                        slit(K, 0, 20.5, 1.5, frame=TR)
                    pyramid_roof(K, 0, 0, 3.8, h + 3.2 + 1.0, 3.6, ST['roof'], over=0.25)
                    K.mass_rect(0, 0, 3.8, 3.8, 0, h + 3.2 + 1.6)
        hip_roof(K, 0, 0, sx - 3.0, sz - 3.0, h + 0.6, 4.6, ST['roof'], over=0.2)
        P.flag(K, sx / 2 - 0.9, h + 3.2 + 4.6, sz / 2 - 0.9, h=4.0, w=2.4)
        with K.at(0, 0, sz / 2):
            cross_banner(K, -3.6, 14.3, 0.22, w=1.5, h=4.0, sway=0.3)
            cross_banner(K, 3.6, 14.3, 0.22, w=1.5, h=4.0, sway=0.3)
    # forebuilding with the stair to the first floor (front left)
    fx0, fx1, fz0, fz1, fh = -7.4, -0.6, 4.2, 9.6, 11.0
    K.block(fx0 - 0.4, fx1 + 0.4, -1.0, 0.4, fz0, fz1 + 0.4, ST['base'])
    K.block(fx0, fx1, 0.0, fh, fz0, fz1, W, top_layer=ST['walk'])
    K.mass_rect((fx0 + fx1) / 2, (fz0 + fz1) / 2, fx1 - fx0, fz1 - fz0, 0, fh + 1.5)
    with K.at((fx0 + fx1) / 2, 0, (fz0 + fz1) / 2):
        for w, width in sides(K, fx1 - fx0, fz1 - fz0, ('front', 'right', 'left')):
            string_course(K, -width / 2, width / 2, fh - 0.3, TR)
            battlement(K, width, fh, ST, t=0.55)
            if w == 'front':
                door(K, 0.4, 2.0, 3.6, 'pointed', frame=TR, ring=0.42)
                slit(K, -2.0, 6.0, 1.6, frame=TR)
                slit(K, 2.2, 6.0, 1.6, frame=TR)
                P.banner(K, -2.3, 2.6, 0.15, w=0.9, h=2.4, cross='white')
            else:
                slit(K, 0, 6.5, 1.6, frame=TR)
    # chapel (front right) - apse to the east
    chapel(K, 6.4, 8.0, 8.4, 5.6, 7.2)
    # yard: well, cart, stores, hay, woodpile
    P.well(K, -10.6, 9.6, ST['base'])
    P.cart(K, 10.8, -4.5, yaw=0.3, load='sacks')
    P.barrels(K, -9.6, 5.2, n=4, yaw=0.4)
    P.crates(K, 1.0, 10.6, yaw=-0.2)
    P.sacks(K, 3.0, 11.0, n=5)
    P.haystack(K, 11.0, -9.6, r=1.3, h=2.2)
    P.woodpile(K, -11.4, -2.0, length=2.6, yaw=PI / 2)
    P.stone_pile(K, -11.0, -8.5, ST['wall'], yaw=0.4)
    P.cypress(K, -11.6, 11.0, h=8.5)
    P.cypress(K, 12.0, 11.2, h=7.0)
    P.olive(K, 11.2, 2.6, h=4.6, r=2.0)


# =============================================================================================
# Village bakehouse: a Frankish casale house (rubble, render patches, vaulted ground floor, upper
# room reached by an outside stair over an arched landing), the communal bakehouse annex with its
# roof terrace and domed oven, a fenced yard with a vegetable plot.
# =============================================================================================
def village_bakehouse(K):
    yard(K, -6.4, 6.4, -0.9, 5.4, L['Earth'], y=0.05, tint=(0.92, 0.86, 0.78))
    yard(K, -2.6, 1.0, 0.6, 2.4, L['Flagstones'], y=0.07)
    # --- main house: two storeys, gabled tile roof ------------------------------------------------
    x0, x1, z0, z1, eave = -6.2, 0.8, -5.2, 0.6, 6.5
    rubble(K, x0, x1, z0, z1, eave, render=3)
    with facade(K, x0, x1, z0, z1, 'front'):
        # (facade x = world x + 2.7)
        X = lambda wx: wx + 2.7
        stair(K, X(-6.0), X(-2.6), 3.25, d=1.15, layer=FS)
        # landing on an arch over the ground-floor door
        K.block(X(-2.6), X(-0.4), 3.0, 3.3, 0.0, 1.3, TR)
        arch_wall(K, X(-2.75), X(-0.25), 3.0, X(-1.5), 1.5, 1.6, 0.85, 1.3, FS, ring_layer=TR, kind='round', ring=0.22, n=8)
        K.block(X(-0.6), X(-0.4), 3.3, 4.15, 1.12, 1.3, FS)
        portal(K, X(-1.5), 1.05, 2.25, 'round', ring=0.2, depth=0.22, side=0.05)
        portal(K, X(-1.5), 1.0, 2.05, 'flat', y=3.3, ring=0.18, depth=0.2, side=0.08, leaf=BRD)
        small_window(K, X(-4.7), 4.0, 0.7, 0.9)
        small_window(K, X(0.0), 4.0, 0.6, 0.85, shutter=False, grille=True)
        small_window(K, X(-4.6), 0.9, 0.45, 0.55, shutter=False, grille=True)
        joist_ends(K, -3.2, 3.2, 3.15, 6)
        spouts(K, -3.0, 3.0, eave - 0.05, 2)
    with facade(K, x0, x1, z0, z1, 'left') as wd:
        small_window(K, -0.8, 4.1, 0.6, 0.8)
        small_window(K, 1.6, 1.2, 0.45, 0.5, shutter=False, grille=True)
    with facade(K, x0, x1, z0, z1, 'back'):
        small_window(K, 1.5, 4.1, 0.6, 0.8)
        small_window(K, -1.8, 4.1, 0.6, 0.8)
    tile_roof(K, x0, x1, z0, z1, eave, 2.3, gable=FS, over=0.42)
    chimney(K, -4.4, -3.9, 6.0, 9.3, 0.8, 0.7)
    # --- bakehouse annex: vaulted, flat roof terrace with a parapet ----------------------------------
    a0, a1, b0, b1, ah = 0.8, 6.2, -5.2, -0.9, 3.7
    rubble(K, a0, a1, b0, b1, ah, render=2, faces=('front', 'right', 'back'), top_layer=L['MudRender'])
    parapet(K, a0, a1, b0, b1, ah, h=0.75, t=0.3, sides_=('front', 'right', 'back'))
    with facade(K, a0, a1, b0, b1, 'front'):
        # broad shop arch (bread is handed out here) and a door
        portal(K, -1.2, 1.9, 2.3, 'round', ring=0.24, depth=0.26, open_=1.2, leaf=BRD)
        small_window(K, 1.0, 1.4, 0.6, 0.7, shutter=True, ang=0.2)
        spouts(K, -2.4, 2.4, ah - 0.1, 2)
        cloth_awning(K, -2.4, 0.0, 2.95, 1.3, drop=0.55)
    with facade(K, a0, a1, b0, b1, 'right'):
        small_window(K, 0.0, 1.5, 0.5, 0.6, shutter=False, grille=True)
    # domed bread oven against the annex, with its flue through the terrace
    bread_oven(K, 4.45, 0.45, r=1.25, flue=False)
    K.block(3.75, 5.15, 0.0, 2.6, -0.95, 0.0, FS)
    chimney(K, 4.45, -1.45, ah - 0.5, 5.7, 0.7, 0.7, layer=FS)
    # terrace life: reed shade, jars, drying sacks
    pergola(K, 1.3, 3.4, -4.7, -2.3, ah, h=2.0)
    P.jars(K, 1.5, -1.9, n=3)
    P.sack(K, 3.0, -4.6, y=ah)
    P.sack(K, 2.5, -4.6, y=ah)
    # --- yard ---------------------------------------------------------------------------------
    P.fence(K, -6.2, 5.25, -1.3, 5.25, h=1.15)
    P.fence(K, 1.7, 5.25, 6.25, 5.25, h=1.15)
    P.fence(K, -6.25, 0.9, -6.25, 5.25, h=1.15)
    P.fence(K, 6.25, -0.7, 6.25, 5.25, h=1.15)
    with K.cls_as(DECOR):
        for s in (-1.3, 1.7):
            K.beam((s, -0.2, 5.25), (s, 1.7, 5.25), 0.16, 0.16, TIM, solid=False)
    P.garden_bed(K, -3.9, 3.6, 3.4, 2.4, kind='veg')
    P.woodpile(K, 5.3, 2.6, length=2.0, yaw=PI / 2)
    P.woodpile(K, 3.6, 4.3, length=1.8)
    trestle(K, 1.9, 1.5, yaw=0.15, loaves=True)
    P.sacks(K, 0.5, -0.1, n=4)
    P.barrel(K, -0.15, 1.2)
    P.jar(K, 0.35, 1.55, h=0.9)
    bench(K, -0.2, 3.9, yaw=PI / 2)
    P.citrus(K, -5.4, 1.6, h=3.4, r=1.0)
    P.trough(K, 5.2, 4.8, length=1.6)


# =============================================================================================
# Ducal manor: a lord's fortified manor (Aqua Bella / al-Ram type): two-storey hall over a vaulted
# undercroft with an outside stair, a crenellated solar tower with a bretèche, a walled courtyard
# with a gatehouse arch, well, garden and a stable lean-to.
# =============================================================================================
def ducal_manor(K):
    yard(K, -8.3, 8.3, -1.4, 6.6, L['Cobbles'])
    # --- hall ------------------------------------------------------------------------------------
    x0, x1, z0, z1, eave = -8.2, 2.6, -6.8, -1.4, 8.6
    K.block(x0 - 0.2, x1 + 0.2, -1.2, 0.4, z0 - 0.2, z1 + 0.2, ST['base'])
    K.block(x0, x1, 0, eave, z0, z1, W)
    K.mass_rect((x0 + x1) / 2, (z0 + z1) / 2, x1 - x0, z1 - z0, 0, eave)
    tile_roof(K, x0, x1, z0, z1, eave, 2.7, gable=W, over=0.35)
    with facade(K, x0, x1, z0, z1, 'front') as wd:
        X = lambda wx: wx - (x0 + x1) / 2
        string_course(K, -wd / 2, wd / 2, 4.0, TR)
        string_course(K, -wd / 2, wd / 2, eave - 0.3, TR, h=0.3, proj=0.18)
        stair(K, X(-7.9), X(-4.0), 4.0, d=1.35)
        K.block(X(-4.0), X(-1.9), -0.6, 4.0, 0.0, 1.35, TR)
        portal(K, X(-3.0), 1.3, 2.6, 'pointed', y=4.0, ring=0.26, depth=0.26)
        with K.cls_as(TIMBERWORK):
            for xx in (X(-4.0), X(-2.0)):
                K.beam((xx, 6.3, 0.0), (xx, 7.6, 0.0), 0.14, 0.14, TIM, solid=False)
                K.beam((xx, 6.4, 0.0), (xx, 7.35, 1.3), 0.12, 0.12, TIM, solid=False)
        pent_roof(K, X(-4.2), X(-1.8), 7.65, 1.45, 0.45, TILE)
        for wx in (-6.2, -0.4, 1.7):
            twin_window(K, X(wx), 5.4, 1.5, 2.1)
        portal(K, X(0.6), 1.5, 2.5, 'round', ring=0.28, depth=0.3, open_=1.0)
        buttress(K, X(-1.5), 0.7, 3.8, 0.45, W)
    with facade(K, x0, x1, z0, z1, 'back') as wd:
        string_course(K, -wd / 2, wd / 2, eave - 0.3, TR, h=0.3, proj=0.18)
        for xx in (-3.5, 0.5, 3.8):
            lancet(K, xx, 5.3, 0.55, 2.0)
            slit(K, xx, 1.2, 1.2, frame=TR)
    with facade(K, x0, x1, z0, z1, 'left') as wd:
        lancet(K, 0, 5.4, 0.6, 2.2)
        slit(K, 0, 1.3, 1.2, frame=TR)
    # wall chimney on the back of the hall
    K.block(-4.6, -3.4, 0.0, eave + 3.6, z0 - 0.55, z0 + 0.3, W)
    chimney(K, -4.0, z0 - 0.15, eave + 2.8, eave + 3.7, 1.2, 0.8, layer=W)
    # --- solar tower -----------------------------------------------------------------------------
    tx0, tx1, tz0, tz1, th = 2.6, 8.2, -6.8, -1.2, 13.0
    talus(K, (tx0 + tx1) / 2, (tz0 + tz1) / 2, tx1 - tx0, tz1 - tz0, 1.8, 0.35, ST['base'])
    K.block(tx0, tx1, 1.8, th, tz0, tz1, W, top_layer=ST['walk'])
    K.mass_rect((tx0 + tx1) / 2, (tz0 + tz1) / 2, tx1 - tx0 + 0.7, tz1 - tz0 + 0.7, 0, th + 2.5)
    with K.at((tx0 + tx1) / 2, 0, (tz0 + tz1) / 2):
        for w, wd in sides(K, tx1 - tx0, tz1 - tz0):
            string_course(K, -wd / 2, wd / 2, 4.4, TR)
            string_course(K, -wd / 2, wd / 2, 9.0, TR)
            battlement(K, wd, th, ST, t=0.5, mw=1.2, gap=0.7)
            if w == 'front':
                portal(K, 0.2, 1.2, 2.4, 'pointed', ring=0.24, depth=0.26, y=0.0)
                twin_window(K, 0, 6.0, 1.6, 2.2)
                twin_window(K, 0, 10.2, 1.7, 2.3)
                # bretèche: box machicolation over the door
                for k in (-0.8, 0.8):
                    for j in range(3):
                        K.block(k - 0.18, k + 0.18, 11.0 - 0.35 * (3 - j), 11.0 - 0.35 * (2 - j), 0, 0.85 * (j + 1) / 3, TR)
                K.block(-1.15, 1.15, 11.0, 12.6, 0, 0.9, W)
                K.block(-1.2, 1.2, 12.6, 12.75, -0.05, 0.95, TR, solid=False)
                with K.at(0, 0, 0.9):
                    slit(K, 0, 11.4, 0.9, frame=TR)
            else:
                slit(K, -1.0, 2.6, 1.2, frame=TR)
                slit(K, 0.6, 6.0, 1.4, frame=TR)
                window(K, 0, 10.0, 0.6, 1.8, 'pointed', frame=TR)
        # flag on the tower
        P.flag(K, 1.8, th, -1.8, h=4.2, w=2.0)
        with K.cls_as(DECOR):
            K.block(-2.0, -0.8, th, th + 1.6, -2.0, -0.8, W, solid=False)   # stair-hatch head
    # --- courtyard walls, gatehouse arch ---------------------------------------------------------
    wall_gate(K, -8.2, 6.6, 8.2, 6.6, 0.8, 2.6, 3.4, h=3.0, t=0.6, layer=W, ext=0.3, kind='round', top=4.6, crenel=True,
              gate_layer=W)
    yard_wall(K, -7.9, -1.2, -7.9, 6.6, h=3.0, layer=W)
    yard_wall(K, 7.9, 6.6, 7.9, -1.2, h=3.0, layer=W)
    # stable lean-to against the left yard wall
    with K.at(-7.6, 0, 3.6, PI / 2):
        with K.cls_as(TIMBERWORK):
            for i in range(4):
                xx = -2.6 + i * 1.73
                K.beam((xx, 0.0, 2.6), (xx, 2.45, 2.6), 0.2, 0.2, TIM, solid=False)
                K.beam((xx, 2.4, 2.65), (xx, 3.25, -0.2), 0.14, 0.18, TIM, solid=False)
            K.beam((-2.8, 2.42, 2.6), (2.8, 2.42, 2.6), 0.2, 0.22, TIM, solid=False)
        pent_roof(K, -2.9, 2.9, 3.3, 2.95, 1.0, TILE)
        with K.cls_as(DECOR):
            K.block(-2.6, 2.6, 0.0, 0.9, 0.05, 0.75, BRD, solid=False)        # manger
            K.block(-2.6, 2.6, 0.9, 1.0, 0.05, 0.85, TIM, solid=False)
            for i in range(3):
                K.beam((-1.73 + i * 1.73, 0, 0.3), (-1.73 + i * 1.73, 1.15, 2.3), 0.12, 0.12, TIM, solid=False)
    P.trough(K, -4.0, 3.6, length=1.8, yaw=PI / 2)
    P.haystack(K, -6.7, 5.4, r=0.7, h=1.5)
    # well, garden, cart, stores
    P.well(K, 3.4, 2.3, ST['base'])
    P.garden_bed(K, 5.6, 4.8, 3.6, 2.4, kind='herb')
    P.garden_bed(K, 5.6, 1.9, 3.6, 1.6, kind='veg')
    P.citrus(K, 3.8, 5.6, h=3.0, r=1.0)
    P.cypress(K, 7.2, 0.0, h=7.5, r=0.8)
    P.cart(K, -2.2, 3.9, yaw=-0.6, load='wood')
    P.barrels(K, -3.3, 0.35, n=3)
    P.crates(K, 2.0, -0.1)
    bench(K, 4.2, -0.65, layer=TR)
    with K.at(0, 0, 6.6 + 0.3):
        P.banner(K, -1.7, 1.4, 0.05, w=0.9, h=2.0, cross='white')
        P.banner(K, 3.3, 1.4, 0.05, w=0.9, h=2.0, cross='white')


# =============================================================================================
# Harvest farm: a farmstead set in its fields: thatched stone barn with a cart door, small tiled
# farmhouse with its oven-chimney, threshing floor, haystacks, cart, wattle pens.
# =============================================================================================
def harvest_farm(K):
    yard(K, -6.4, 6.4, -4.9, 4.9, L['Earth'], y=0.04, tint=(0.9, 0.84, 0.74))
    # --- barn ------------------------------------------------------------------------------------
    x0, x1, z0, z1, eave = -6.2, 0.4, -4.8, 0.4, 4.6
    rubble(K, x0, x1, z0, z1, eave, render=1)
    gable_roof(K, (x0 + x1) / 2, (z0 + z1) / 2, x1 - x0, z1 - z0, eave, 3.3, L['Thatch'], gable_layer=FS, over=0.45, thick=0.4,
               along='z')
    with facade(K, x0, x1, z0, z1, 'front') as wd:
        portal(K, 0.0, 2.8, 3.3, 'round', ring=0.3, depth=0.3, open_=1.3, voussoirs=TR)
        # hay loft door in the gable, hoist beam above it
        K.quad([(-0.55, eave + 0.35, 0.03), (0.55, eave + 0.35, 0.03), (0.55, eave + 1.45, 0.03), (-0.55, eave + 1.45, 0.03)], VOID)
        K.block(-0.75, 0.75, eave + 1.45, eave + 1.62, -0.02, 0.1, TIM, solid=False)
        K.block(-0.7, 0.7, eave + 0.22, eave + 0.35, -0.02, 0.16, TR, solid=False)
        with K.cls_as(DECOR):
            K.beam((0.0, eave + 2.0, -0.4), (0.0, eave + 2.0, 1.0), 0.16, 0.16, TIM, solid=False)
            K.beam((0.0, eave + 1.95, 0.9), (0.0, 1.6, 0.9), 0.02, 0.02, L['Straw'], solid=False)
            K.block(-0.25, 0.25, 1.1, 1.6, 0.65, 1.15, L['Straw'], solid=False)
    with facade(K, x0, x1, z0, z1, 'left'):
        for xx in (-1.6, 0.0, 1.6):
            slit(K, xx, 1.8, 1.0, w=0.12, frame=TR)
    with facade(K, x0, x1, z0, z1, 'back'):
        for xx in (-2.0, 0.0, 2.0):
            slit(K, xx, 1.8, 1.0, w=0.12, frame=TR)
    # --- farmhouse -------------------------------------------------------------------------------
    h0, h1, hz0, hz1, he = 1.2, 6.2, -4.8, -0.9, 3.9
    rubble(K, h0, h1, hz0, hz1, he, render=3)
    tile_roof(K, h0, h1, hz0, hz1, he, 1.6, gable=FS, over=0.38)
    chimney(K, 5.2, -3.6, 3.4, 6.4, 0.7, 0.65)
    with facade(K, h0, h1, hz0, hz1, 'front'):
        portal(K, -0.7, 1.05, 2.15, 'flat', ring=0.22, depth=0.2, side=0.1, open_=0.0)
        small_window(K, 1.3, 1.3, 0.6, 0.75)
        with K.cls_as(DECOR):
            for xx in (-2.2, 0.8):
                K.beam((xx, 0, 1.6), (xx, 2.6, 1.6), 0.12, 0.12, TIM, solid=False)
            K.beam((-2.4, 2.6, 1.6), (1.0, 2.6, 1.6), 0.1, 0.12, TIM, solid=False)
    with K.at(3.7, 0, -0.9):
        with K.cls_as(DECOR):
            for xx in (-2.3, -0.3):
                K.beam((xx, 0, 1.7), (xx, 2.6, 1.7), 0.12, 0.12, TIM, solid=False)
            K.beam((-2.5, 2.6, 1.7), (-0.1, 2.6, 1.7), 0.1, 0.12, TIM, solid=False)
            for i in range(6):
                xx = -2.4 + i * 0.42
                K.beam((xx, 2.7, 0.1), (xx, 2.62, 1.85), 0.06, 0.06, TIM, solid=False)
            # vine canopy
            with K.cls_as(FOLIAGE):
                for i in range(4):
                    K.blob(-2.2 + i * 0.6, 2.85, 1.0 + (i % 2) * 0.3, 0.5, 0.2, 0.75, L['Leaf'], n=7, rough=0.3, sway=0.3, tint=(0.5, 0.68, 0.4))
                K.blob(-2.3, 1.3, 1.7, 0.2, 1.3, 0.2, L['Leaf'], n=6, rough=0.3, sway=0.2, tint=(0.5, 0.64, 0.4))
    with facade(K, h0, h1, hz0, hz1, 'right'):
        small_window(K, 0.6, 1.4, 0.5, 0.6)
    with facade(K, h0, h1, hz0, hz1, 'back'):
        small_window(K, 0.0, 1.4, 0.5, 0.6)
    # --- threshing floor ------------------------------------------------------------------------
    with K.cls_as(DECOR):
        K.cyl(3.6, 2.7, 2.2, -0.25, 0.1, 18, L['Flagstones'], solid=False, smooth=False)
        for i in range(16):
            a = 2 * PI * i / 16
            K.box(3.6 + math.cos(a) * 2.25, -0.1, 2.7 + math.sin(a) * 2.25, 0.5, 0.36, 0.3, FS, yaw=-a + PI / 2, solid=False)
        K.lathe(3.0, 2.4, [(1.0, 0.1), (0.75, 0.45), (0.0, 0.75)], 10, L['Straw'], solid=False)
        K.lathe(4.5, 3.2, [(0.7, 0.1), (0.45, 0.35), (0.0, 0.5)], 9, L['Straw'], tint=(1.1, 1.0, 0.8), solid=False)
        # threshing sledge with a seat
        with K.at(4.2, 0, 1.8, 0.5):
            K.block(-0.5, 0.5, 0.1, 0.22, -0.8, 0.8, BRD, solid=False)
            K.beam((0, 0.2, 0.8), (0, 0.35, 2.3), 0.08, 0.08, TIM, solid=False)
    # --- stacks, cart, pens ---------------------------------------------------------------------
    P.haystack(K, -5.0, 3.5, r=1.25, h=2.6)
    P.haystack(K, -2.6, 3.9, r=1.0, h=2.1)
    P.cart(K, -0.2, 2.6, yaw=0.35, load='sacks')
    P.sacks(K, 1.6, 0.5, n=5)
    P.fence(K, -6.3, 1.2, -6.3, 4.8, h=1.1)
    P.fence(K, -6.3, 4.85, -0.9, 4.85, h=1.1)
    P.fence(K, 6.3, 0.0, 6.3, 4.8, h=1.0, wattle=False)
    P.fence(K, 1.3, 4.85, 6.3, 4.85, h=1.0, wattle=False)
    P.trough(K, -3.4, 1.3, length=1.8)
    P.barrel(K, 0.8, -0.2 + 0.1)
    P.jars(K, 6.0 - 0.3, -0.2, n=2)
    P.cypress(K, 6.0, -0.35, h=5.2, r=0.55)
    P.bush(K, 6.0, 1.0, r=0.6)


# =============================================================================================
# Pike barracks: a two-storey dormitory range with a ground-floor arcade (loggia) carrying the
# upper walk, a battlemented training yard with pells and spear racks, and a gate tower.
# =============================================================================================
def pike_barracks(K):
    yard(K, -9.8, 9.8, -0.6, 7.3, L['Earth'], y=0.05, tint=(0.95, 0.88, 0.78))
    yard(K, -9.8, 9.8, -2.7, -0.2, L['Flagstones'], y=0.08)
    # --- dormitory range --------------------------------------------------------------------------
    x0, x1, z0, z1, eave = -9.7, 9.7, -7.2, -2.6, 7.6
    K.block(x0 - 0.2, x1 + 0.2, -1.2, 0.35, z0 - 0.2, z1 + 0.2, ST['base'])
    K.block(x0, x1, 0, eave, z0, z1, W)
    K.mass_rect(0, (z0 + z1) / 2, x1 - x0, z1 - z0, 0, eave)
    tile_roof(K, x0, x1, z0, z1, eave, 2.5, gable=W, over=0.4)
    with facade(K, x0, x1, z0, z1, 'front') as wd:
        string_course(K, -wd / 2, wd / 2, eave - 0.3, TR, h=0.3, proj=0.16)
        for i, xx in enumerate((-8.1, -4.85, -1.6, 1.6, 4.85, 8.1)):
            if i % 2 == 0:
                portal(K, xx, 1.2, 2.4, 'round', ring=0.22, depth=0.2, side=0.08)
            else:
                small_window(K, xx, 1.3, 0.6, 0.9, shutter=False, grille=True)
            if i in (1, 4):
                portal(K, xx, 1.1, 2.3, 'flat', y=4.0, ring=0.2, depth=0.18, side=0.08)
            else:
                small_window(K, xx, 5.0, 0.75, 1.2, frame=TR, lintel=TR)
    with facade(K, x0, x1, z0, z1, 'back') as wd:
        string_course(K, -wd / 2, wd / 2, eave - 0.3, TR, h=0.3, proj=0.16)
        for xx in (-7.5, -4.5, -1.5, 1.5, 4.5, 7.5):
            slit(K, xx, 1.4, 1.4, frame=TR)
            small_window(K, xx, 5.0, 0.6, 1.0, frame=TR, lintel=TR, shutter=False)
        for xx in (-6.0, 0.0, 6.0):
            buttress(K, xx, 0.8, 4.5, 0.6, W)
    for w in ('left', 'right'):
        with facade(K, x0, x1, z0, z1, w):
            slit(K, -1.0, 1.6, 1.4, frame=TR)
            window(K, 0.0, 5.0, 0.7, 1.9, 'round', frame=TR)
    chimney(K, -5.6, -5.2, 8.0, 10.6, 0.9, 0.8, layer=W)
    chimney(K, 4.6, -5.2, 8.0, 10.6, 0.9, 0.8, layer=W)
    # --- loggia: arcade of pointed arches carrying the upper walk -----------------------------------
    lz0, lz1, lh = -1.25, -0.6, 4.0
    K.block(x0 - 0.2, x1 + 0.2, -1.2, 0.3, lz0 - 0.2, lz1 + 0.2, ST['base'])
    with K.at(0, 0, lz1):
        arcade(K, x0, x1, 6, lh, 1.8, 2.3, lz0 - lz1, 0.0, W, kind='pointed', ring=0.3, arch_n=8)
        string_course(K, x0, x1, lh - 0.12, TR, h=0.2, proj=0.14)
    K.block(x0, x1, lh - 0.32, lh, z1, lz0, W, top_layer=ST['walk'])               # vault / walk slab
    K.block(x0, x1, lh, lh + 1.05, lz0, lz1, W)                                   # walk parapet
    K.block(x0 - 0.04, x1 + 0.04, lh + 1.05, lh + 1.17, lz0 - 0.05, lz1 + 0.05, TR, solid=False)
    with K.at(0, 0, lz1):
        shield_row(K, x0 + 0.6, x1 - 0.6, lh + 0.35, 11, z=0.03)
    # --- gate tower (front right) with a passage into the yard -----------------------------------
    gx0, gx1, gz0, gz1, gh = 5.3, 9.7, 3.3, 7.4, 9.0
    gxc = (gx0 + gx1) / 2
    K.block(gx0 - 0.25, gx1 + 0.25, -1.2, 0.0, gz0 - 0.25, gz1 + 0.25, ST['base'])
    arch_wall(K, gx0, gx1, gh, gxc, 2.5, 2.2, gz0, gz1, W, ring_layer=TR, kind='pointed', ring=0.5, n=10)
    K.mass_rect(gxc, (gz0 + gz1) / 2, gx1 - gx0, gz1 - gz0, 0, gh + 2.5)
    with K.at(gxc, 0, (gz0 + gz1) / 2):
        for w, wd in sides(K, gx1 - gx0, gz1 - gz0):
            string_course(K, -wd / 2, wd / 2, 4.6, TR)
            battlement(K, wd, gh, ST, t=0.5, mw=1.1, gap=0.65)
            if w in ('front', 'back'):
                slit(K, -1.4, 5.4, 1.4, frame=TR)
                slit(K, 1.4, 5.4, 1.4, frame=TR)
            else:
                slit(K, 0, 2.2, 1.3, frame=TR)
                slit(K, 0, 6.2, 1.4, frame=TR)
            if w == 'front':
                breteche(K, 0, 7.0, w=2.1, d=0.85, h=1.5)
        P.flag(K, 1.4, gh, -1.4, h=4.0, w=2.0)
    with K.cls_as(DECOR):
        for s in (-1, 1):
            with K.at(gxc + s * 1.25, 0, gz1 - 0.6, -s * 1.35):
                K.block(min(0, -s * 1.25), max(0, -s * 1.25), 0.05, 3.0, -0.09, 0.0, BRD, solid=False)
    # --- yard walls ------------------------------------------------------------------------------
    yard_wall(K, -9.7, 7.1, gx0, 7.1, h=2.1, t=0.6, layer=W, ext=0.0)
    yard_wall(K, -9.4, -0.6, -9.4, 7.4, h=2.1, t=0.6, layer=W, ext=0.0)
    yard_wall(K, 9.4, gz0, 9.4, -0.6, h=2.1, t=0.6, layer=W, ext=0.0)
    for (fx, fz) in ((-9.4, 7.1), (-2.2, 7.1)):
        K.block(fx - 0.45, fx + 0.45, 0.0, 2.6, fz - 0.4, fz + 0.4, W)
        K.block(fx - 0.5, fx + 0.5, 2.6, 2.74, fz - 0.45, fz + 0.45, TR, solid=False)
        P.flag(K, fx, 2.74, fz, h=3.4, w=1.5, yaw=0.3)
    with K.at(gx0, 0, (gz0 + gz1) / 2, -PI / 2):
        P.banner(K, 0.0, 4.6, 0.02, w=1.2, h=2.8, cross='white')
    # --- training yard ---------------------------------------------------------------------------
    for i, xx in enumerate((-6.8, -4.6, -2.4, -0.2)):
        pell(K, xx, 3.7 + (i % 2) * 0.5, h=1.9)
    weapon_rack(K, -8.55, 1.6, yaw=PI / 2)
    weapon_rack(K, -8.55, 4.4, yaw=PI / 2)
    weapon_rack(K, 2.6, 0.2, yaw=0.0, kind='shield')
    with K.cls_as(DECOR):
        # target dummy on a cross-post (thrusting practice for pikemen)
        for dz in (3.4, 5.4):
            K.beam((2.8, -0.2, dz), (2.8, 2.3, dz), 0.18, 0.18, TIM, solid=False)
            K.beam((2.2, 1.7, dz), (3.4, 1.7, dz), 0.12, 0.12, TIM, solid=False)
            K.blob(2.8, 1.75, dz, 0.34, 0.55, 0.26, L['Straw'], n=7, rough=0.15)
            K.blob(2.8, 2.45, dz, 0.2, 0.22, 0.2, L['Canvas'], n=6, rough=0.1, tint=(0.8, 0.72, 0.6))
        # pikes laid on trestles
        for i in range(5):
            K.beam((-6.8, 0.95 + i * 0.0, 1.6 + i * 0.12), (-1.0, 0.95, 1.6 + i * 0.12), 0.05, 0.05, TIM, solid=False)
    trestle(K, -5.8, 1.8, yaw=0.0, length=1.0)
    trestle(K, -2.0, 1.8, yaw=0.0, length=1.0)
    P.barrels(K, 7.4, 1.0, n=4, yaw=0.3)
    P.trough(K, 4.6, 2.4, length=2.0, yaw=PI / 2)
    P.crates(K, -8.4, 6.4, yaw=0.4)
    bench(K, -3.8, -0.3 + 0.75, yaw=0.0, length=2.0)
    bench(K, 0.4, -0.3 + 0.75, yaw=0.0, length=2.0)


# =============================================================================================
# Smithy & siege works: a forge hall with two great chimneys and an open arcade on its hearths,
# an open timber workshop shed, and the assembly yard: a half-built siege tower, a battering ram
# in its hide-covered sow, a treadwheel crane, a trebuchet beam on trestles, timber and shot.
# =============================================================================================
def axe_smithy(K):
    yard(K, -10.4, 10.4, -8.3, 8.4, L['Earth'], y=0.04, tint=(0.82, 0.76, 0.68))
    # --- forge hall (open front arcade, interior visible) ----------------------------------------
    x0, x1, z0, z1, eave = -10.2, -1.6, -8.2, -2.4, 6.2
    t = 0.8
    K.block(x0 - 0.2, x1 + 0.2, -1.2, 0.3, z0 - 0.2, z1 + 0.2, FS)
    K.block(x0, x1, 0, eave, z0, z0 + t, W)
    K.block(x0, x0 + t, 0, eave, z0 + t, z1, W)
    K.block(x1 - t, x1, 0, eave, z0 + t, z1, W)
    K.mass_rect((x0 + x1) / 2, (z0 + z1) / 2, x1 - x0, z1 - z0, 0, eave)
    with K.at(0, 0, z1):
        arcade(K, x0 + t, x1 - t, 2, eave, 2.4, 2.9, -t, 0.0, W, kind='pointed', ring=0.4, arch_n=10)
        string_course(K, x0, x1, eave - 0.3, TR, h=0.3, proj=0.15)
    K.block(x0 + t, x1 - t, eave - 0.25, eave, z0 + t, z1 - t, BRD, solid=False)      # loft floor (hides the void)
    tile_roof(K, x0, x1, z0, z1, eave, 2.6, gable=W, over=0.35)
    with K.cls_as(DECOR):
        K.block(x0 + t, x1 - t, 0.0, 0.06, z0 + t, z1, L['Earth'], solid=False, tint=(0.5, 0.45, 0.4))
    for fx in (-8.0, -4.0):
        P.forge(K, fx, z0 + t + 0.75, W)
        K.block(fx - 0.75, fx + 0.75, 4.6, eave + 5.6, z0 - 0.45, z0 + t + 0.5, W)
        chimney(K, fx, z0 + 0.2, eave + 5.0, eave + 5.6, 1.5, 1.1, layer=W)
        P.anvil(K, fx + 0.9, z0 + 3.4)
    P.trough(K, -6.0, z0 + 2.2, length=1.4, yaw=0.0, layer=W)
    P.barrel(K, -2.9, z0 + 1.4)
    # finished arms in front of the forge: spears, kite shields, a grindstone
    weapon_rack(K, -7.4, -1.25, yaw=0.0, kind='spear')
    shield_rack(K, -4.6, -1.3, yaw=0.0, n=4)
    grindstone(K, -2.6, -0.4, yaw=0.4)
    with facade(K, x0, x1, z0, z1, 'left'):
        small_window(K, 0.0, 2.0, 0.6, 0.9, shutter=False, grille=True)
    with facade(K, x0, x1, z0, z1, 'right'):
        small_window(K, 0.4, 2.0, 0.6, 0.9, shutter=False, grille=True)
    # --- open timber workshop shed ----------------------------------------------------------------
    sx0, sx1, sz0, sz1, se = -0.9, 10.2, -8.2, -3.7, 4.0
    K.block(sx0, sx1, -1.0, 1.6, sz0, sz0 + 0.6, FS)                                  # low back wall
    K.mass_rect((sx0 + sx1) / 2, (sz0 + sz1) / 2, sx1 - sx0, sz1 - sz0, 0, se)
    with K.cls_as(TIMBERWORK):
        n = 5
        for i in range(n):
            xx = sx0 + 0.2 + (sx1 - sx0 - 0.4) * i / (n - 1)
            for zz in (sz0 + 0.3, sz1 - 0.15):
                K.beam((xx, -0.2, zz), (xx, se, zz), 0.26, 0.26, TIM, solid=False)
                K.box(xx, -0.1, zz, 0.5, 0.35, 0.5, FS, solid=False)
            K.beam((xx, se - 0.1, sz0 + 0.1), (xx, se - 0.1, sz1 + 0.1), 0.2, 0.24, TIM, solid=False)
            K.beam((xx, se - 0.05, (sz0 + sz1) / 2), (xx, se + 2.0, (sz0 + sz1) / 2), 0.16, 0.16, TIM, solid=False)
            for zz in (sz0 + 0.3, sz1 - 0.15):
                K.beam((xx, se - 0.9, zz), (xx + (0.8 if i < n - 1 else -0.8), se - 0.1, zz), 0.12, 0.12, TIM, solid=False)
        for zz in (sz0 + 0.3, sz1 - 0.15):
            K.beam((sx0, se, zz), (sx1, se, zz), 0.24, 0.26, TIM, solid=False)
    gable_roof(K, (sx0 + sx1) / 2, (sz0 + sz1) / 2, sx1 - sx0, sz1 - sz0, se, 2.1, L['Shingle'], over=0.45)
    trestle(K, 1.8, -5.4, yaw=0.0, length=2.4)
    trestle(K, 6.8, -5.6, yaw=0.0, length=2.4)
    with K.cls_as(DECOR):
        # saw-horse with a log, wheel rims leaning on the back wall, planks
        K.beam((3.5, 0.9, -6.4), (5.6, 0.9, -6.0), 0.45, 0.45, TIM, solid=False)
        for xx in (3.9, 5.2):
            K.beam((xx, 0, -6.6), (xx + 0.05, 0.9, -6.2), 0.1, 0.1, TIM, solid=False)
            K.beam((xx, 0, -5.8), (xx + 0.05, 0.9, -6.2), 0.1, 0.1, TIM, solid=False)
        for i in range(3):
            with K.at(0.0 + i * 0.35, 0, -7.35):
                wheel(K, 0, 0.66, 0, 0.66, axis='z', t=0.14)
        for i in range(6):
            K.beam((8.2 + i * 0.06, 0.0, -7.4), (8.0 + i * 0.06, 3.2, -7.6), 0.3, 0.06, BRD, solid=False)
    P.barrels(K, 9.2, -5.0, n=3, yaw=PI / 2)
    # --- assembly yard: siege tower, crane, ram, trebuchet beam, timber, shot ---------------------
    siege_tower_frame(K, 6.0, 3.0, s=4.6, h=11.8, yaw=0.0)
    tread_crane(K, 1.0, 1.0, yaw=PI / 2 - 0.25, r=1.7, mast=9.4, reach=4.6)
    ram_sow(K, -5.6, 3.6, yaw=0.0)
    with K.cls_as(DECOR):
        # a trebuchet throwing beam on trestles, being dressed
        K.beam((-9.4, 1.05, 7.2), (-1.4, 1.0, 7.0), 0.55, 0.62, TIM, solid=False)
        K.beam((-6.6, 1.0, 6.4), (-6.6, 1.0, 7.8), 0.16, 0.16, IRON, solid=False)
        for xx in (-8.6, -3.0):
            for s in (-1, 1):
                K.beam((xx + s * 0.4, 0, 6.6), (xx, 0.72, 7.1), 0.1, 0.1, TIM, solid=False)
                K.beam((xx + s * 0.4, 0, 7.6), (xx, 0.72, 7.1), 0.1, 0.1, TIM, solid=False)
    timber_stack(K, 1.2, 7.3, length=5.2, rows=3, cols=4)
    shot_pile(K, 9.0, 7.4, n=3, r=0.34)
    shot_pile(K, 9.4, 5.2, n=2, r=0.34)
    P.stone_pile(K, -9.2, 0.4, W, yaw=PI / 2)
    P.woodpile(K, -1.0, -1.2, length=2.4)
    P.cart(K, 3.0, 5.3, yaw=PI / 2 + 0.3, load='stone')
    # side walls of the yard
    yard_wall(K, -10.2, -2.0, -10.2, 8.3, h=2.4, t=0.55, layer=FS, ext=0.0)
    yard_wall(K, 10.2, 8.3, 10.2, -3.5, h=2.4, t=0.55, layer=FS, ext=0.0)


# =============================================================================================
# Fletcher's range: a stone workshop with an open timber gallery where shafts and staves dry,
# a small square tower, drying racks, a fletching bench, and archery butts against an earth bank.
# =============================================================================================
def fletchers_range(K):
    yard(K, -8.4, 8.4, -1.4, 6.4, L['Earth'], y=0.04, tint=(0.9, 0.86, 0.76))
    # --- workshop ------------------------------------------------------------------------------
    x0, x1, z0, z1, eave = -8.2, 1.4, -6.2, -1.6, 6.6
    K.block(x0 - 0.2, x1 + 0.2, -1.2, 0.35, z0 - 0.2, z1 + 0.2, ST['base'])
    K.block(x0, x1, 0, eave, z0, z1, W)
    K.mass_rect((x0 + x1) / 2, (z0 + z1) / 2, x1 - x0, z1 - z0, 0, eave)
    tile_roof(K, x0, x1, z0, z1, eave, 2.4, gable=W, over=0.4)
    with facade(K, x0, x1, z0, z1, 'front') as wd:
        string_course(K, -wd / 2, wd / 2, 3.6, TR)
        string_course(K, -wd / 2, wd / 2, eave - 0.28, TR, h=0.28, proj=0.14)
        # broad workshop arches (shutters lowered as counters)
        for xx in (-2.6, 1.0):
            portal(K, xx, 2.2, 2.6, 'round', ring=0.26, depth=0.28, open_=0.0, leaf=VOID, studs=False)
            with K.cls_as(DECOR):
                K.block(xx - 1.05, xx + 1.05, 0.9, 1.0, 0.3, 0.95, BRD, solid=False)
                for s in (-1, 1):
                    K.beam((xx + s * 0.9, 0.0, 0.85), (xx + s * 0.9, 0.9, 0.85), 0.08, 0.08, TIM, solid=False)
                for i in range(9):
                    K.beam((xx - 0.8 + i * 0.2, 1.02, 0.45), (xx - 0.75 + i * 0.2, 1.02, 0.9), 0.025, 0.025, TIM, solid=False)
        portal(K, 3.8, 1.2, 2.4, 'round', ring=0.22, depth=0.22, side=0.08)
        # upper gallery (cantilevered on brackets, shingle pent roof)
        gx0, gx1, gy, gd = -4.4, 3.6, 3.8, 1.45
        portal(K, -0.4, 1.0, 2.1, 'flat', y=gy, ring=0.18, depth=0.16, side=0.08)
        small_window(K, -3.0, 4.4, 0.6, 0.9, shutter=False, frame=TR)
        small_window(K, 2.2, 4.4, 0.6, 0.9, shutter=False, frame=TR)
        with K.cls_as(TIMBERWORK):
            n = 6
            for i in range(n + 1):
                xx = gx0 + (gx1 - gx0) * i / n
                K.beam((xx, gy - 0.1, -0.3), (xx, gy - 0.1, gd + 0.15), 0.18, 0.22, TIM, solid=False)
                K.beam((xx, gy - 1.3, 0.0), (xx, gy - 0.2, gd * 0.8), 0.14, 0.14, TIM, solid=False)
                K.beam((xx, gy, gd - 0.05), (xx, gy + 2.45, gd - 0.05), 0.14, 0.14, TIM, solid=False)
                K.beam((xx, gy + 0.05, gd - 0.05), (xx, gy + 1.0, gd - 0.05), 0.08, 0.08, TIM, solid=False)
            K.block(gx0 - 0.1, gx1 + 0.1, gy - 0.04, gy + 0.05, 0.0, gd + 0.1, BRD, solid=False)
            K.beam((gx0, gy + 1.0, gd - 0.05), (gx1, gy + 1.0, gd - 0.05), 0.1, 0.12, TIM, solid=False)
            K.beam((gx0, gy + 0.5, gd - 0.05), (gx1, gy + 0.5, gd - 0.05), 0.06, 0.06, TIM, solid=False)
            K.beam((gx0, gy + 2.4, gd - 0.05), (gx1, gy + 2.4, gd - 0.05), 0.14, 0.16, TIM, solid=False)
            for i in range(n * 3):
                xx = gx0 + 0.15 + (gx1 - gx0 - 0.3) * i / (n * 3 - 1)
                K.beam((xx, gy + 0.06, gd - 0.05), (xx, gy + 1.0, gd - 0.05), 0.04, 0.04, TIM, solid=False)
        pent_roof(K, gx0 - 0.3, gx1 + 0.3, gy + 2.95, gd + 0.35, 0.65, L['Shingle'])
        with K.cls_as(DECOR):
            # bundles of shafts hung to dry from the gallery plate
            for i in range(12):
                xx = gx0 + 0.3 + (gx1 - gx0 - 0.6) * i / 11
                K.beam((xx, gy + 2.3, gd - 0.25), (xx + 0.05, gy + 1.15, gd - 0.3), 0.09, 0.09, TIM, solid=False, tint=(1.25, 1.1, 0.85))
    with facade(K, x0, x1, z0, z1, 'back') as wd:
        for xx in (-3.0, 0.0, 3.0):
            small_window(K, xx, 4.4, 0.55, 0.85, shutter=False, frame=TR, grille=True)
            slit(K, xx, 1.4, 1.2, frame=TR)
    with facade(K, x0, x1, z0, z1, 'left') as wd:
        window(K, 0.0, 4.2, 0.6, 1.6, 'round', frame=TR)
    chimney(K, -6.6, -3.0, 7.0, 9.4, 0.75, 0.7, layer=W)
    # --- small square tower ------------------------------------------------------------------------
    tx0, tx1, tz0, tz1, th = 2.0, 6.0, -6.2, -2.2, 8.2
    txc, tzc = (tx0 + tx1) / 2, (tz0 + tz1) / 2
    talus(K, txc, tzc, tx1 - tx0, tz1 - tz0, 1.4, 0.3, ST['base'])
    K.block(tx0, tx1, 1.4, th, tz0, tz1, W, top_layer=ST['walk'])
    K.mass_rect(txc, tzc, tx1 - tx0 + 0.6, tz1 - tz0 + 0.6, 0, th + 2.4)
    with K.at(txc, 0, tzc):
        for w, wd in sides(K, tx1 - tx0, tz1 - tz0):
            string_course(K, -wd / 2, wd / 2, 4.2, TR)
            battlement(K, wd, th, ST, t=0.45, mw=1.0, gap=0.6)
            if w == 'front':
                portal(K, 0.0, 1.1, 2.3, 'pointed', ring=0.22, depth=0.24)
                window(K, 0.0, 5.0, 0.55, 1.6, 'pointed', frame=TR)
            else:
                slit(K, 0.0, 2.4, 1.2, frame=TR)
                slit(K, 0.0, 5.4, 1.4, frame=TR)
        P.flag(K, -1.2, th, -1.2, h=3.8, w=1.9)
    # --- yard: butts against an earth bank, drying racks, fletching bench ------------------------
    with K.at(-7.6, 0, 2.5, PI / 2):
        with K.cls_as(DECOR):
            K.prism([(-3.9, -0.3), (3.9, -0.3), (3.6, 0.9), (-3.6, 0.9)], -0.75, 0.75, L['Earth'], solid=False, tint=(0.66, 0.6, 0.48))
            K.prism([(-3.6, 0.9), (3.6, 0.9), (3.3, 1.55), (-3.3, 1.55)], -0.55, 0.45, L['Earth'], solid=False, tint=(0.62, 0.58, 0.46))
            K.quad([(-3.3, 1.56, 0.45), (3.3, 1.56, 0.45), (3.3, 1.56, -0.55), (-3.3, 1.56, -0.55)], L['Leaf'], tint=(0.55, 0.62, 0.38))
            for zz in (-2.4, 0.0, 2.4):
                archery_butt(K, zz, 1.25, 0.0)
    # racks of staves and shafts drying
    with K.cls_as(DECOR):
        for (rx, rz) in ((6.4, 1.0), (6.4, 3.4)):
            with K.at(rx, 0, rz, 0.0):
                for s in (-1.2, 1.2):
                    K.beam((s, 0, -0.5), (s, 1.9, 0.0), 0.09, 0.09, TIM, solid=False)
                    K.beam((s, 0, 0.5), (s, 1.9, 0.0), 0.09, 0.09, TIM, solid=False)
                K.beam((-1.4, 1.85, 0), (1.4, 1.85, 0), 0.09, 0.09, TIM, solid=False)
                for i in range(14):
                    xx = -1.15 + i * 0.18
                    sd = 1 if i % 2 else -1
                    K.beam((xx, 0.0, sd * 0.55), (xx, 1.95, 0.0), 0.04, 0.04, TIM, solid=False, tint=(1.2, 1.05, 0.8))
    trestle(K, 2.6, 2.4, yaw=0.1, length=2.0)
    with K.cls_as(DECOR):
        for i in range(10):
            K.beam((1.9 + i * 0.06, 0.88, 2.2 + (i % 3) * 0.08), (3.3 + i * 0.06, 0.88, 2.3 + (i % 3) * 0.08), 0.02, 0.02, TIM, solid=False)
    bench(K, 2.6, 3.4, yaw=0.1, length=1.6)
    # arrow barrels (quivers of shafts standing in casks), stave pile
    for (bx, bz) in ((-0.8, 0.4), (-0.1, 0.6), (-0.5, 1.2)):
        P.barrel(K, bx, bz, r=0.34, h=0.85)
        with K.cls_as(DECOR):
            for i in range(6):
                a = 2 * PI * i / 6
                K.beam((bx + math.cos(a) * 0.12, 0.5, bz + math.sin(a) * 0.12), (bx + math.cos(a) * 0.2, 1.55, bz + math.sin(a) * 0.2), 0.03, 0.03, TIM,
                       solid=False, tint=(1.2, 1.05, 0.8))
    timber_stack(K, 3.4, 5.6, length=3.0, rows=2, cols=3, s=0.12)
    P.sacks(K, 0.9, -0.9 + 0.2, n=3)
    P.fence(K, -8.3, 6.3, 8.3, 6.3, h=1.1, wattle=False)
    P.fence(K, -8.35, -1.2, -8.35, 6.3, h=1.1, wattle=False)
    P.cypress(K, 7.8, -5.6, h=7.0, r=0.75)
    P.citrus(K, 7.5, 5.5, h=3.0, r=0.9)


# =============================================================================================
# Chapter house: a Templar commandery. Battlemented enclosure with front corner turrets and a
# gate tower, vaulted stable ranges with arched stalls on both sides of the yard, the refectory
# and a chapel with a squat bell tower along the back; quintain, trough and well in the yard.
# =============================================================================================
def chapter_house(K):
    yard(K, -10.0, 10.0, -8.0, 8.0, L['Cobbles'])
    WH = 5.6
    # --- enclosure walls ---------------------------------------------------------------------------
    ext = 0.5
    FH = 4.2
    curtain(K, -10.6 - ext, 8.1, -2.4, 8.1, FH, 1.0, ST, talus_h=1.4, batter=0.4)
    curtain(K, 2.4, 8.1, 10.6 + ext, 8.1, FH, 1.0, ST, talus_h=1.4, batter=0.4)
    curtain(K, 10.1, 8.6 + ext, 10.1, -8.6 - ext, WH, 1.0, ST, talus_h=1.4, batter=0.4)
    curtain(K, 10.6 + ext, -8.1, -10.6 - ext, -8.1, WH, 1.0, ST, talus_h=1.4, batter=0.4)
    curtain(K, -10.1, -8.6 - ext, -10.1, 8.6 + ext, WH, 1.0, ST, talus_h=1.4, batter=0.4)
    # front corner turrets
    for sx_ in (-1, 1):
        tower_square(K, sx_ * 9.15, 7.15, 2.9, 2.9, WH + 1.6, ST, talus_h=1.4, batter=0.4, slit_rows=((3.0, 1),),
                     courses=(FH,), crenel=True, slit_faces=('front', 'right' if sx_ > 0 else 'left'))
        P.flag(K, sx_ * 9.15, WH + 1.6, 7.15, h=3.6, w=1.8)
    # --- gate tower -----------------------------------------------------------------------------
    gx0, gx1, gz0, gz1, gh = -2.6, 2.6, 5.8, 9.0, 10.2
    K.block(gx0 - 0.3, gx1 + 0.3, -1.2, 0.0, gz0 - 0.3, gz1 + 0.3, ST['base'])
    arch_wall(K, gx0, gx1, gh, 0.0, 3.0, 2.4, gz0, gz1, W, ring_layer=TR, kind='pointed', ring=0.55, n=10)
    K.mass_rect(0, (gz0 + gz1) / 2, gx1 - gx0, gz1 - gz0, 0, gh + 2.5)
    with K.at(0, 0, (gz0 + gz1) / 2):
        for w, wd in sides(K, gx1 - gx0, gz1 - gz0):
            string_course(K, -wd / 2, wd / 2, 5.4, TR)
            battlement(K, wd, gh, ST, t=0.55, mw=1.15, gap=0.7)
            if w == 'front':
                breteche(K, 0.0, 7.4, w=2.4, d=0.9, h=1.6)
                cross_banner(K, -1.75, 3.9, 0.2, w=1.1, h=2.9, templar=True)
                cross_banner(K, 1.75, 3.9, 0.2, w=1.1, h=2.9, templar=True)
            elif w in ('left', 'right'):
                slit(K, 0.0, 6.4, 1.4, frame=TR)
        P.flag(K, 1.6, gh, -0.8, h=4.2, w=2.2)
    with K.cls_as(DECOR):
        for s in (-1, 1):
            with K.at(s * 1.5, 0, gz0 + 0.6, s * 1.3):
                K.block(min(0, -s * 1.5), max(0, -s * 1.5), 0.05, 3.3, -0.1, 0.0, BRD, solid=False)
    # --- back range: refectory, bell tower, chapel -------------------------------------------------
    rx0, rx1, rz0, rz1, rh = -9.6, -1.8, -7.6, -3.0, 8.2
    K.block(rx0, rx1, -1.0, rh, rz0, rz1, W)
    K.mass_rect((rx0 + rx1) / 2, (rz0 + rz1) / 2, rx1 - rx0, rz1 - rz0, 0, rh)
    tile_roof(K, rx0, rx1, rz0, rz1, rh, 2.4, gable=W, over=0.35)
    with facade(K, rx0, rx1, rz0, rz1, 'front') as wd:
        string_course(K, -wd / 2, wd / 2, 3.6, TR)
        corbel_table(K, -wd / 2 + 0.3, wd / 2 - 0.3, rh - 0.12, step=0.7)
        portal(K, 1.6, 1.5, 2.7, 'pointed', ring=0.28, depth=0.3)
        for xx in (-2.6, 0.2, 3.0):
            lancet(K, xx, 4.4, 0.6, 2.4)
        buttress(K, -1.25, 0.6, 3.4, 0.45, W)
        # refectory pulpit: a corbelled bay on the wall
        K.block(-1.4, -0.4, 4.0, 6.2, 0.0, 0.7, W)
        for j in range(3):
            K.block(-1.3, -0.5, 4.0 - 0.3 * (3 - j), 4.0 - 0.3 * (2 - j), 0.0, 0.7 * (j + 1) / 3, TR)
        pyramid_roof(K, -0.9, 0.35, 1.0, 6.2, 0.6, TILE, over=0.1, sz=0.7)
        small_window(K, -2.6, 1.2, 0.5, 0.7, shutter=False, grille=True)
    chimney(K, -7.6, -6.4, rh, rh + 3.0, 0.9, 0.8, layer=W)
    bell_tower(K, 0.4, -5.3, 4.4, 13.6, 3.8, sz=4.6)
    # chapel
    cx0, cx1, cz0, cz1, ch = 2.6, 7.4, -7.3, -3.3, 7.4
    K.block(cx0, cx1, -1.0, ch, cz0, cz1, W)
    K.mass_rect((cx0 + cx1) / 2, (cz0 + cz1) / 2, cx1 - cx0, cz1 - cz0, 0, ch)
    tile_roof(K, cx0 - 0.2, cx1, cz0, cz1, ch, 2.0, gable=W, over=0.3)
    apse(K, cx1, (cz0 + cz1) / 2, 1.75, ch - 0.6, roof=TILE, windows=1)
    with facade(K, cx0, cx1, cz0, cz1, 'front') as wd:
        corbel_table(K, -wd / 2 + 0.3, wd / 2 - 0.3, ch - 0.12, step=0.6)
        portal(K, -0.9, 1.3, 2.6, 'round', ring=0.3, depth=0.35, voussoirs=TR)
        lancet(K, 1.3, 3.4, 0.55, 2.6)
        buttress(K, 0.3, 0.55, 4.0, 0.45, W)
        cross(K, -0.9, 3.4, 0.36, 0.7)
    cross(K, cx1 - 0.3, ch + 2.0 + 0.2, (cz0 + cz1) / 2, 1.1)
    # --- stable ranges with arched stalls ---------------------------------------------------------
    for sgn in (-1, 1):
        xi = sgn * 6.2                   # arcade line
        xw = sgn * 9.6                   # inner face of the enclosure
        zc, ln = 3.1, 9.0                # stalls from z = -1.4 to 7.6
        yaw = PI / 2 if sgn < 0 else -PI / 2
        with K.at(xi, 0, zc, yaw):
            K.block(-ln / 2, ln / 2, -1.0, 0.25, -3.6, 0.1, ST['base'])
            cs = arcade(K, -ln / 2, ln / 2, 4, 4.0, 1.7, 1.9, -0.6, 0.0, W, kind='pointed', ring=0.28, arch_n=8)
            string_course(K, -ln / 2, ln / 2, 3.85, TR, h=0.2, proj=0.12)
            with K.cls_as(DECOR):
                for i, xc in enumerate(cs):
                    # half-doors, hay racks and stall partitions in the dark stalls
                    if i % 2 == 0:
                        K.block(xc - 0.95, xc - 0.05, 0.0, 1.3, -0.45, -0.38, BRD, solid=False)
                    K.beam((xc + 1.15, 0.0, -0.7), (xc + 1.15, 1.6, -0.7), 0.12, 0.12, TIM, solid=False)
        with K.at(xw, 0, zc, yaw):
            K.quad([(-ln / 2, 0.0, 0.03), (ln / 2, 0.0, 0.03), (ln / 2, 3.9, 0.03), (-ln / 2, 3.9, 0.03)], VOID)
            K.block(-ln / 2, ln / 2, 3.9, 4.05, 0.0, 3.4, BRD, solid=False)
            pent_roof(K, -ln / 2 - 0.1, ln / 2 + 0.6, WH - 0.35, 3.85, WH - 0.35 - 3.95, TILE, back=0.05)
    # --- yard --------------------------------------------------------------------------------------
    P.well(K, -3.2, 1.0, ST['base'])
    P.trough(K, 3.0, -0.8, length=2.6, layer=W)
    quintain(K, 2.8, 3.4, yaw=0.3)
    with K.cls_as(DECOR):
        # hitching rail and a mounting block
        for xx in (-4.4, -1.8):
            K.beam((xx, -0.2, 4.6), (xx, 1.15, 4.6), 0.14, 0.14, TIM, solid=False)
        K.beam((-4.6, 1.1, 4.6), (-1.6, 1.1, 4.6), 0.1, 0.1, TIM, solid=False)
        K.block(4.9, 5.7, 0.0, 0.5, -2.2, -1.4, TR, solid=False)
        K.block(4.9, 5.4, 0.5, 0.9, -2.2, -1.4, TR, solid=False)
    weapon_rack(K, -5.3, -1.6 + 0.0, yaw=0.0)
    P.haystack(K, 5.2, 5.6, r=0.8, h=1.7)
    P.barrels(K, -5.2, 6.4, n=3, yaw=0.2)
    P.olive(K, -2.0, -1.9, h=4.2, r=1.5)


# =============================================================================================
# Monastery: a Romanesque abbey. Church with a west bell tower over the portal and an apse to the
# back, a cloister with round-arched arcades on paired colonnettes around a garth with a well,
# the monks' range (chapter house below, dormitory above) and a walled herb garden in front.
# =============================================================================================
def monastery(K):
    # --- church: aisle-less nave along z, apse to the back, west tower at the front ----------------
    nx0, nx1, nz0, nz1, nh = -10.4, -4.4, -6.6, 5.0, 10.2
    K.block(nx0 - 0.2, nx1 + 0.2, -1.2, 0.35, nz0 - 0.2, nz1 + 0.2, ST['base'])
    K.block(nx0, nx1, 0, nh, nz0, nz1, W)
    K.mass_rect((nx0 + nx1) / 2, (nz0 + nz1) / 2, nx1 - nx0, nz1 - nz0, 0, nh)
    tile_roof(K, nx0, nx1, nz0 - 0.2, nz1, nh, 3.1, along='z', gable=W, over=0.35)
    for w in ('left', 'right'):
        with facade(K, nx0, nx1, nz0, nz1, w) as wd:
            corbel_table(K, -wd / 2 + 0.3, wd / 2 - 0.3, nh - 0.12, step=0.7)
            n = 4
            for i in range(n):
                xx = -wd / 2 + wd * (i + 0.5) / n
                window(K, xx, 6.2, 0.75, 2.6, 'round', frame=TR)
                if w == 'left':
                    window(K, xx, 1.8, 0.55, 1.6, 'round', frame=TR)
            for i in range(1, n):
                buttress(K, -wd / 2 + wd * i / n, 0.8, 7.5, 0.5, W)
    apse(K, (nx0 + nx1) / 2, nz0, 2.6, 8.0, yaw=PI / 2, roof=TILE, windows=3)
    with facade(K, nx0, nx1, nz0, nz1, 'back') as wd:
        window(K, 0.0, nh + 0.4, 0.9, 1.6, 'round', frame=TR)
    # west tower over the portal
    tx, tz, ts, th = (nx0 + nx1) / 2, 6.5, 5.4, 16.8
    bell_tower(K, tx, tz, ts, th, 4.4, belfry_y=th - 3.5, sz=5.2)
    with K.at(tx, 0, tz + 2.6):
        # deep Romanesque portal: three receding orders, tympanum, steps
        for k, (w_, r_) in enumerate(((2.9, 0.55), (2.3, 0.42), (1.8, 0.3))):
            with K.at(0, 0, 0.75 - k * 0.25):
                arch_wall(K, -w_ / 2 - r_ - 0.25, w_ / 2 + r_ + 0.25, 1.8 + w_ / 2 + r_ + 0.3, 0.0, w_, 1.8, 0.0, 0.26, W,
                          ring_layer=TR, kind='round', ring=r_, n=10)
        K.quad([(px, py + 0.0, 0.27) for px, py in opening_poly('round', 1.8, 1.8 + 0.9)], BRD)
        K.block(-0.95, 0.95, 1.75, 1.95, 0.25, 0.35, TR, solid=False)
        K.block(-1.9, 1.9, -0.4, 0.15, 0.6, 1.3, TR, solid=False)
        K.block(-1.6, 1.6, 0.15, 0.3, 0.6, 1.0, TR, solid=False)
        window(K, 0.0, 6.6, 0.8, 2.2, 'round', frame=TR)
    # --- monks' range -------------------------------------------------------------------------------
    mx0, mx1, mz0, mz1, mh = 6.4, 10.6, -9.6, 2.8, 8.0
    K.block(mx0 - 0.2, mx1 + 0.2, -1.2, 0.35, mz0 - 0.2, mz1 + 0.2, ST['base'])
    K.block(mx0, mx1, 0, mh, mz0, mz1, W)
    K.mass_rect((mx0 + mx1) / 2, (mz0 + mz1) / 2, mx1 - mx0, mz1 - mz0, 0, mh)
    tile_roof(K, mx0, mx1, mz0, mz1, mh, 2.3, along='z', gable=W, over=0.35)
    chimney(K, 9.6, -2.0, mh, mh + 3.0, 0.8, 0.8, layer=W)
    with facade(K, mx0, mx1, mz0, mz1, 'right') as wd:
        string_course(K, -wd / 2, wd / 2, 4.0, TR)
        for i in range(6):
            xx = -wd / 2 + wd * (i + 0.5) / 6
            small_window(K, xx, 5.0, 0.55, 1.0, shutter=False, frame=TR, lintel=TR)
            window(K, xx, 1.5, 0.45, 1.3, 'round', frame=TR)
    with facade(K, mx0, mx1, mz0, mz1, 'front') as wd:
        portal(K, -0.6, 1.2, 2.4, 'round', ring=0.24, depth=0.26)
        window(K, 0.6, 4.8, 0.6, 1.8, 'round', frame=TR)
    with facade(K, mx0, mx1, mz0, mz1, 'left') as wd:
        for i in range(6):
            xx = -wd / 2 + wd * (i + 0.5) / 6
            small_window(K, xx, 5.0, 0.5, 0.9, shutter=False, frame=TR, lintel=TR)
        # chapter-house front onto the cloister: door between twin openings (visible over the walk roof only in part)
        portal(K, 1.0, 1.3, 2.6, 'round', ring=0.26, depth=0.3)
    # --- cloister -------------------------------------------------------------------------------------
    gx0, gx1, gz0, gz1 = -1.6, 3.6, -6.8, 0.0
    dep = 2.35
    # north (back) walk: arcade faces +z, outer wall at the back
    with wall_frame(K, gx0, gz0, gx1, gz0) as ln:
        cloister_walk(K, ln, 3, depth=dep, outer=True, ext=(dep + 0.45, dep + 0.45 + 0.4))
    # south (front) walk: arcade faces -z, outer wall faces the garden
    with wall_frame(K, gx1, gz1, gx0, gz1) as ln:
        cloister_walk(K, ln, 3, depth=dep, outer=True, ext=(dep + 0.45 + 0.4, dep + 0.45), outer_h=4.0)
    # west walk (against the nave) and east walk (against the monks' range)
    with wall_frame(K, gx0, gz1, gx0, gz0) as ln:
        cloister_walk(K, ln, 4, depth=dep, outer=False, ext=(0.0, 0.0))
    with wall_frame(K, gx1, gz0, gx1, gz1) as ln:
        cloister_walk(K, ln, 4, depth=dep, outer=False, ext=(0.0, 0.0))
    # garth: cross paths, central well, box hedges
    with K.cls_as(DECOR):
        K.block(gx0 + 0.1, gx1 - 0.1, -0.2, 0.06, (gz0 + gz1) / 2 - 0.45, (gz0 + gz1) / 2 + 0.45, L['Flagstones'], solid=False, tint=(1, 1, 1))
        K.block((gx0 + gx1) / 2 - 0.45, (gx0 + gx1) / 2 + 0.45, -0.2, 0.06, gz0 + 0.1, gz1 - 0.1, L['Flagstones'], solid=False, tint=(1, 1, 1))
    P.well(K, (gx0 + gx1) / 2, (gz0 + gz1) / 2, ST['base'])
    for qx in (-1, 1):
        for qz in (-1, 1):
            P.bush(K, (gx0 + gx1) / 2 + qx * 1.5, (gz0 + gz1) / 2 + qz * 2.0, r=0.55)
    P.cypress(K, gx0 + 0.6, gz0 + 0.6, h=6.0, r=0.6)
    # walk floors
    # --- herb garden in front, walled ----------------------------------------------------------------
    hz0, hz1, hx0, hx1 = 3.4, 9.7, -3.9, 10.6
    yard_wall(K, hx0, 9.7, hx1, 9.7, h=1.3, t=0.45, layer=W, ext=0.0)
    yard_wall(K, hx1 - 0.22, 9.7, hx1 - 0.22, 3.0, h=1.3, t=0.45, layer=W, ext=0.0)
    with K.cls_as(DECOR):
        K.block(hx0 + 0.2, hx1 - 0.4, -0.2, 0.05, 6.3, 7.0, L['Flagstones'], solid=False, tint=(1, 1, 1))
        K.block(-2.6, -1.8, -0.2, 0.05, 3.2, 9.5, L['Flagstones'], solid=False, tint=(1, 1, 1))
    for i, bx in enumerate((-0.2, 2.9, 6.0)):
        P.garden_bed(K, bx + 0.3, 4.9, 2.4, 1.9, kind='herb' if i % 2 == 0 else 'veg')
        P.garden_bed(K, bx + 0.3, 8.3, 2.4, 1.9, kind='veg' if i % 2 == 0 else 'herb')
    P.garden_bed(K, 9.1, 4.9 + 0.0, 1.8, 1.9, kind='herb')
    for i in range(3):
        skep(K, 9.6, 7.5 + i * 0.7, y=0.5)
    P.citrus(K, -3.1, 4.2, h=3.4, r=1.1)
    bench(K, 4.4, 6.65, yaw=0.0, length=1.6)
    P.cypress(K, -10.6 + 0.6, 9.4, h=7.5, r=0.75)
    P.cypress(K, -3.6, 9.3, h=6.5, r=0.7)
    # graves with simple crosses behind the apse
    for i in range(3):
        cross(K, -9.6 + i * 1.3, 0.0, -9.4, 1.0)
        with K.cls_as(DECOR):
            K.block(-10.0 + i * 1.3, -9.2 + i * 1.3, -0.1, 0.18, -9.3, -8.1, TR, solid=False)


# =============================================================================================
# Cathedral: a Crusader cathedral (Tortosa / St Anne's / Holy Sepulchre) on a stepped podium:
# three-aisled basilica with buttresses, lancets and a clerestory, twin west towers with stone
# spires, a gabled west portal under a rose window, a domed crossing on a windowed drum and a
# triple apse to the east.
# =============================================================================================
def cathedral(K):
    PH = 0.9
    # podium and steps of the parvis
    K.block(-10.8, 10.8, -1.2, PH, -17.6, 14.4, ST['base'], top_layer=L['Flagstones'])
    for i, (z0_, z1_) in enumerate(((14.4, 15.5), (15.5, 16.6), (16.6, 17.7))):
        K.block(-8.6, 8.6, -1.2, PH * (3 - i) / 4, z0_, z1_, ST['base'], top_layer=L['Flagstones'])
    with K.at(0, PH, 0):
        NW, AW = 4.6, 10.4                # nave half width, aisle outer half width
        NZ0, NZ1 = -4.0, 12.0             # nave (west part)
        CZ0 = -13.2                       # crossing / east end
        NH, AH, CH = 19.0, 10.0, 21.5     # nave walls, aisle walls, crossing tower
        # --- nave --------------------------------------------------------------------------------
        K.block(-NW, NW, 0, NH, NZ0, NZ1, W)
        K.mass_rect(0, (NZ0 + NZ1) / 2, 2 * NW, NZ1 - NZ0, 0, NH)
        tile_roof(K, -NW, NW, NZ0, NZ1, NH, 4.2, along='z', gable=W, over=0.35)
        for w in ('left', 'right'):
            with facade(K, -NW, NW, NZ0, NZ1, w) as wd:
                corbel_table(K, -wd / 2 + 0.3, wd / 2 - 0.3, NH - 0.12, step=0.7)
                for i in range(4):
                    xx = -wd / 2 + wd * (i + 0.5) / 4
                    for sx_ in (-1, 1):
                        lancet(K, xx + sx_ * 0.62, 13.9, 0.7, 3.4)
                for i in range(5):
                    xx = -wd / 2 + wd * i / 4
                    K.block(xx - 0.4, xx + 0.4, 12.6, NH - 0.45, -0.02, 0.35, W)
        # --- crossing tower with drum and dome -----------------------------------------------------
        K.block(-NW, NW, 0, CH, CZ0, NZ0, W)
        K.mass_rect(0, (CZ0 + NZ0) / 2, 2 * NW, NZ0 - CZ0, 0, CH)
        with K.at(0, 0, (CZ0 + NZ0) / 2):
            for w, wd in sides(K, 2 * NW, NZ0 - CZ0):
                corbel_table(K, -wd / 2 + 0.3, wd / 2 - 0.3, CH - 0.12, step=0.7)
                K.block(-wd / 2 - 0.06, wd / 2 + 0.06, CH, CH + 0.7, -0.55, 0.06, W)
                K.block(-wd / 2 - 0.1, wd / 2 + 0.1, CH + 0.7, CH + 0.84, -0.6, 0.1, TR, solid=False)
                if w in ('left', 'right'):
                    rose_window(K, 0.0, 16.9, 1.35, spokes=8)
                elif w == 'back':
                    for sx_ in (-1, 1):
                        lancet(K, sx_ * 1.4, 18.0, 0.7, 2.6)
            for cx_ in (-1, 1):
                for cz_ in (-1, 1):
                    px, pz = cx_ * (NW - 0.4), cz_ * ((NZ0 - CZ0) / 2 - 0.4)
                    K.box(px, CH, pz, 0.8, 1.6, 0.8, W)
                    _hull_solid(K, [(px - 0.45, CH + 1.6, pz - 0.45), (px + 0.45, CH + 1.6, pz - 0.45), (px + 0.45, CH + 1.6, pz + 0.45),
                                    (px - 0.45, CH + 1.6, pz + 0.45), (px, CH + 3.6, pz)], L['Lead'], ROOF)
            top = dome(K, 0, 0, 3.7, CH, L['Lead'], kind='hemi', n=20, drum=3.4, drum_layer=W, drum_n=16, windows=8, finial=False)
            cross(K, 0, top - 0.1, 0, 1.9)
        # --- aisles ------------------------------------------------------------------------------------
        for sgn in (-1, 1):
            ax0, ax1 = (-AW, -NW) if sgn < 0 else (NW, AW)
            az0, az1 = CZ0, 7.2
            K.block(ax0, ax1, 0, AH, az0, az1, W)
            K.block(min(sgn * NW, sgn * 5.45), max(sgn * NW, sgn * 5.45), 0, 12.7, az1, NZ1, W)
            K.mass_rect((ax0 + ax1) / 2, (az0 + az1) / 2, ax1 - ax0, az1 - az0, 0, AH)
            with facade(K, ax0, ax1, az0, az1, 'right' if sgn > 0 else 'left') as wd:
                string_course(K, -wd / 2, wd / 2, 3.2, TR, h=0.25, proj=0.15)
                corbel_table(K, -wd / 2 + 0.3, wd / 2 - 0.3, AH - 0.12, step=0.7)
                nb = 5
                for i in range(nb):
                    xx = -wd / 2 + wd * (i + 0.5) / nb
                    lancet(K, xx, 4.0, 0.9, 4.2)
                for i in range(nb + 1):
                    xx = -wd / 2 + wd * i / nb
                    xx = max(-wd / 2 + 0.5, min(wd / 2 - 0.5, xx))
                    buttress(K, xx, 0.95, AH - 0.6, 1.1, W, steps=3)
            # lean-to aisle roof from the clerestory wall
            with facade(K, -NW, NW, az0, NZ1, 'right' if sgn > 0 else 'left') as wd:
                # facade x runs along -z for 'right' and +z for 'left'; cover z in [az0, az1]
                xa, xb = (-(az1 - (az0 + NZ1) / 2), -(az0 - (az0 + NZ1) / 2)) if sgn > 0 else ((az0 - (az0 + NZ1) / 2), (az1 - (az0 + NZ1) / 2))
                pent_roof(K, xa - 0.3, xb + 0.3, 12.9, (AW - NW) + 0.4, (12.9 - AH) * (AW - NW + 0.4) / (AW - NW), TILE, back=0.25)
            # side apse at the east end of the aisle
            apse(K, sgn * 7.5, CZ0, 2.3, 8.6, yaw=PI / 2, roof=TILE, windows=1)
        apse(K, 0.0, CZ0, 3.9, 14.6, yaw=PI / 2, roof=TILE, windows=3)
        # --- west towers --------------------------------------------------------------------------------
        TZ, TS, TH = 9.8, 5.2, 24.2
        for sgn in (-1, 1):
            gothic_tower(K, sgn * 8.0, TZ, TS, TH, 8.4, stages=(9.6, 16.8))
            with K.at(sgn * 8.0, 0, TZ + TS / 2):
                portal(K, 0.0, 1.5, 3.2, 'pointed', ring=0.32, depth=0.32)
                cross_banner(K, 0.0, 5.6, 0.25, w=1.5, h=3.6, sway=0.3)
        # --- west front between the towers ---------------------------------------------------------------
        with K.at(0, 0, NZ1):
            # gabled portal porch with receding orders
            arch_wall(K, -3.4, 3.4, 8.4, 0.0, 2.9, 3.4, 0.0, 1.95, W, ring_layer=L['FineAshlar'], kind='pointed', ring=0.5, n=12)
            for k, (sp, zz) in enumerate(((2.4, 1.35), (1.95, 0.75))):
                arch_wall(K, -1.45, 1.45, 3.4 + _apex_of('pointed', 2.9) - 0.02, 0.0, sp, 3.4, 0.0, zz, L['FineAshlar'], ring_layer=L['FineAshlar'],
                          kind='pointed', ring=0.22, n=10)
            for s in (-1, 1):
                K.block(s * 3.4 - 0.45, s * 3.4 + 0.45, 0.0, 8.9, 0.2, 2.15, W)
                K.box(s * 3.4, 8.9, 1.2, 0.8, 0.9, 0.8, L['FineAshlar'])
                _hull_solid(K, [(s * 3.4 - 0.45, 9.8, 0.75), (s * 3.4 + 0.45, 9.8, 0.75), (s * 3.4 + 0.45, 9.8, 1.65), (s * 3.4 - 0.45, 9.8, 1.65),
                                (s * 3.4, 11.6, 1.2)], L['Lead'], ROOF)
                for s in (-1, 1):
                    K.cyl(s * (sp / 2 + 0.12), zz - 0.12, 0.11, 0.0, 3.4, 8, L['Marble'], solid=False)
            K.quad([(px, py, 0.03) for px, py in opening_poly('pointed', 1.95, 3.4 + _apex_of('pointed', 1.95))], BRD)
            K.block(-0.14, 0.14, 0.0, 3.3, 0.03, 0.3, L['FineAshlar'], solid=False)          # trumeau
            K.block(-0.98, 0.98, 3.3, 3.55, 0.03, 0.3, L['FineAshlar'], solid=False)         # lintel under the tympanum
            for yy in (0.8, 2.0, 3.2):
                K.block(-0.95, 0.95, yy, yy + 0.08, 0.03, 0.06, IRON, solid=False)
            K.prism([(-3.0, 8.4), (3.0, 8.4), (0.0, 11.0)], 0.0, 2.0, W)
            K.prism(hull2([(-3.25, 8.3), (0.0, 11.3), (0.0, 10.9), (-2.75, 8.3)]), 0.0, 2.08, L['FineAshlar'], solid=False)
            K.prism(hull2([(3.25, 8.3), (2.75, 8.3), (0.0, 10.9), (0.0, 11.3)]), 0.0, 2.08, L['FineAshlar'], solid=False)
            cross(K, 0.0, 11.05, 1.0, 1.3)
            with K.at(0, 0, 2.0):
                window(K, 0.0, 8.7, 0.9, 0.9, 'round', frame=L['FineAshlar'], glass=L['Glass'], sill=False)
            # flanking blind lancets, arcade gallery, rose window, gable oculus
            for s in (-1, 1):
                lancet(K, s * 4.2, 3.0, 0.6, 3.2)
            for i in range(7):
                xx = -4.2 + i * 1.4
                if abs(xx) < 3.3:
                    continue
                window(K, xx, 9.6, 0.7, 2.0, 'pointed', frame=TR, glass=L['Void'])
            string_course(K, -NW, NW, 11.75, TR, h=0.28, proj=0.2)
            rose_window(K, 0.0, 14.8, 2.15, spokes=12)
            string_course(K, -NW, NW, NH - 0.3, TR, h=0.3, proj=0.2)
            window(K, 0.0, 20.0, 0.7, 1.4, 'round', frame=TR)
            cross(K, 0.0, NH + 4.35, -0.3, 1.6)
        # --- parvis -------------------------------------------------------------------------------
        P.cypress(K, -9.9, 13.6, h=8.0, r=0.8)
        P.cypress(K, 9.9, 13.6, h=8.0, r=0.8)
        with K.cls_as(DECOR):
            # a stone calvary cross on the parvis
            K.block(-6.2, -5.4, 0.0, 0.5, 13.0, 13.8, TR, solid=False)
            K.block(-5.92, -5.68, 0.5, 3.4, 13.28, 13.52, TR, solid=False)
            K.block(-6.45, -5.15, 2.6, 2.85, 13.28, 13.52, TR, solid=False)
    P.cypress(K, -10.1, -16.8, h=7.0, r=0.7)
    P.cypress(K, 10.1, -16.8, h=7.0, r=0.7)


# =============================================================================================
# Baron's tower: a square burj on a high talus: slit-pierced shaft, a lord's twin window, timber
# hoardings on two faces, a stair turret rising over the terrace, and a fortified entrance porch.
# =============================================================================================
def barons_tower(K):
    yard(K, -5.9, 5.9, -5.9, 5.9, L['Cobbles'])
    s, th, tal, bat = 8.2, 17.4, 4.2, 1.15
    talus(K, 0, 0, s, s, tal, bat, ST['base'])
    K.block(-s / 2, s / 2, tal, th, -s / 2, s / 2, W, top_layer=ST['walk'])
    K.mass_rect(0, 0, s + 2 * bat, s + 2 * bat, 0, th + 2.6)
    for w, wd in sides(K, s, s):
        string_course(K, -wd / 2, wd / 2, tal, TR, h=0.3, proj=0.2)
        string_course(K, -wd / 2, wd / 2, 9.8, TR)
        string_course(K, -wd / 2, wd / 2, th - 0.35, TR, h=0.3, proj=0.16)
        for xx in (-2.0, 2.0):
            slit(K, xx, 6.0, 1.6, frame=TR)
        if w == 'front':
            twin_window(K, 0.0, 12.0, 1.8, 2.4)
        else:
            slit(K, 0.0, 11.6, 1.6, frame=TR)
            window(K, 0.0, 14.6, 0.5, 1.4, 'pointed', frame=TR)
        battlement(K, wd, th, ST, t=0.6)
        if w in ('front', 'right'):
            hoarding(K, wd - 0.5, th + 1.0, depth=1.25, roof=ST['shingle'])
    # stair turret over the back-left corner
    tx, tz, ts = -s / 2 + 1.35, -s / 2 + 1.35, 2.7
    K.block(tx - ts / 2, tx + ts / 2, th, th + 3.2, tz - ts / 2, tz + ts / 2, W, top_layer=ST['walk'])
    with K.at(tx, 0, tz):
        for w, wd in sides(K, ts, ts):
            string_course(K, -wd / 2, wd / 2, th + 3.0, TR, h=0.2)
            battlement(K, wd, th + 3.2, ST, t=0.45, parapet=0.8, mh=1.3, mw=0.9, gap=0.55, slits=False)
            if w in ('front', 'right'):
                slit(K, 0.0, th + 1.0, 1.2, frame=TR)
    P.flag(K, tx, th + 3.2, tz, h=4.6, w=2.4)
    # gabled stone porch at the foot of the talus (tiled roof so it reads against the masonry)
    pz0, pz1, pw, ph = s / 2 + 0.2, 5.9, 3.6, 3.7
    K.block(-pw / 2, pw / 2, -1.2, ph, pz0, pz1, W, top_layer=ST['walk'])
    K.mass_rect(0, (pz0 + pz1) / 2, pw, pz1 - pz0, 0, ph + 1.4)
    K.prism([(-pw / 2, ph), (pw / 2, ph), (0.0, ph + 1.35)], pz0, pz1, W)
    tile_roof(K, -pw / 2, pw / 2, pz0 - 0.3, pz1, ph, 1.35, along='z', over=0.3)
    with facade(K, -pw / 2, pw / 2, pz0, pz1, 'front') as wd:
        portal(K, 0.0, 1.5, 2.7, 'pointed', ring=0.3, depth=0.22)
        string_course(K, -wd / 2, wd / 2, ph - 0.18, TR, h=0.18)
        cross(K, 0.0, ph + 1.4, -0.2, 0.8)
    for w in ('left', 'right'):
        with facade(K, -pw / 2, pw / 2, pz0, pz1, w) as wd:
            slit(K, 0.0, 1.7, 1.0, frame=TR)
    cross_banner(K, 0.0, 6.0, s / 2 + 0.22, w=1.4, h=3.7, sway=0.3)
    P.barrels(K, -4.6, 4.4, n=3, yaw=0.5)
    P.stone_pile(K, 4.4, 5.0, W, yaw=-0.3)
    P.cart(K, 4.9, -2.6, yaw=0.2, load='stone')


# =============================================================================================
# Banner gate: twin-towered gatehouse. Two D-shaped towers on talus bases flank a pointed passage
# 5.2 m wide and ~5.8 m high running through the whole depth; the gate front is recessed between
# the towers under a machicolated gallery; a half-raised portcullis; LeftDoor/RightDoor leaves.
# =============================================================================================
def banner_gate(K):
    PW, SPR = 5.2, 2.4                          # passage width, springing height (apex ~5.8 m)
    R, TX, TZ, TH = 3.1, 5.85, 3.4, 16.2        # tower radius, centre x, round-front centre z, height
    ZB, ZF = -6.4, 2.4                          # back face, gate front (recessed between the towers)
    yard(K, -2.75, 2.75, -6.5, 6.5, L['Cobbles'])
    for sgn in (-1, 1):
        cx = sgn * TX
        # round front with a low talus (kept slim on the passage side)
        K.cyl(cx, TZ, R + 0.35, -1.2, 0.0, 24, ST['base'])
        K.cyl(cx, TZ, R + 0.3, 0.0, 2.2, 24, ST['base'], r_top=R)
        K.cyl(cx, TZ, R, 2.2, TH, 24, W, top_layer=ST['walk'])
        K.mass_round(cx, TZ, R + 0.3, 0, TH + 2.5)
        # rectangular rear part
        K.block(cx - R, cx + R, -1.2, 0.3, ZB - 0.15, TZ, ST['base'])
        K.block(cx - R, cx + R, 0.0, TH, ZB, TZ, W, top_layer=ST['walk'])
        K.mass_rect(cx, (ZB + TZ) / 2, 2 * R, TZ - ZB, 0, TH + 2.5)
        for cy in (2.2, 8.6, TH - 0.4):
            K.cyl(cx, TZ, R + 0.13, cy, cy + 0.24, 24, TR, solid=False)
        # slits on the round front
        for (yy, nn, a0, a1) in ((4.0, 3, 0.15, PI - 0.15), (10.2, 3, 0.35, PI - 0.35), (13.2, 2, 0.6, PI - 0.6)):
            for i in range(nn):
                a = a0 + (a1 - a0) * (i + 0.5) / nn
                with K.at(cx + math.cos(a) * R, 0, TZ + math.sin(a) * R, PI / 2 - a):
                    slit(K, 0, yy, 1.5, frame=TR)
        battlement_arc(K, cx, TZ, R, TH, 0.0, PI, t=0.6)
        # battlements on the rear part: outer side and back
        with facade(K, cx - R, cx + R, ZB, TZ, 'right' if sgn > 0 else 'left') as wd:
            battlement(K, wd, TH, ST, t=0.6)
            string_course(K, -wd / 2, wd / 2, TH - 0.4, TR, h=0.24)
            slit(K, 0.0, 5.0, 1.5, frame=TR)
            slit(K, 0.0, 10.5, 1.5, frame=TR)
        with facade(K, cx - R, cx + R, ZB, TZ, 'back') as wd:
            battlement(K, wd, TH, ST, t=0.6)
            window(K, 0.0, 9.0, 0.6, 1.8, 'pointed', frame=TR)
            portal(K, -sgn * 0.6, 1.1, 2.3, 'pointed', ring=0.22, depth=0.22)
        P.flag(K, cx + sgn * 1.2, TH, TZ - 1.6, h=4.2, w=2.2)
        cross_banner(K, cx, 5.0, TZ + R + 0.24, w=1.3, h=3.3, sway=0.3)
    # --- central block over the passage ---------------------------------------------------------
    CT = 12.4
    ring = 0.65
    arch_wall(K, -PW / 2 - ring, PW / 2 + ring, CT, 0.0, PW, SPR, ZB, ZF, W, ring_layer=TR, kind='pointed', ring=ring, n=12)
    K.mass_rect(0, (ZB + ZF) / 2, PW + 1.0, ZF - ZB, 0, CT + 2.5)
    # passage floor kerbs and the outer order of the gate arch
    with K.at(0, 0, ZF):
        arch_wall(K, -PW / 2 - 1.1, PW / 2 + 1.1, SPR + _apex_of('pointed', PW + 0.5) + 0.75, 0.0, PW + 0.5, SPR, 0.0, 0.45, W,
                  ring_layer=TR, kind='pointed', ring=0.45, n=12)
        machicolation(K, PW + 0.9, 9.8, ST, proj=0.9, mh=1.4)
        cross_banner(K, 0.0, 6.75, 0.5, w=1.6, h=2.4, sway=0.25)
    # back face: battlement and the inner arch order
    with K.at(0, 0, ZB, PI):
        battlement(K, PW + 0.4, CT, ST, t=0.6)
        arch_wall(K, -PW / 2 - 0.8, PW / 2 + 0.8, SPR + _apex_of('pointed', PW + 0.3) + 0.55, 0.0, PW + 0.3, SPR, 0.0, 0.35, W,
                  ring_layer=TR, kind='pointed', ring=0.35, n=12)
    K.block(-PW / 2 - 0.4, PW / 2 + 0.4, CT, CT + 0.3, ZB, ZF, W, top_layer=ST['walk'])
    # portcullis, half raised in its slot just behind the gate front
    pz = ZF - 0.8
    K.block(-PW / 2 - 0.05, PW / 2 + 0.05, SPR + 3.2, SPR + 3.6, pz - 0.12, pz + 0.12, VOID, solid=False)
    ap = _apex_of('pointed', PW)
    e = PW * 0.18
    Rr = PW / 2 + e

    def arch_y(xx):
        d = abs(xx)
        return SPR + math.sqrt(max(Rr * Rr - (d + e) ** 2, 0.0))
    yb = 4.55
    with K.cls_as(DECOR):
        for i in range(-8, 9):
            xx = i * 0.3
            if arch_y(xx) - 0.05 < yb + 0.25:
                continue
            K.block(xx - 0.05, xx + 0.05, yb - 0.25, arch_y(xx) + 0.2, pz - 0.06, pz + 0.06, TIM, solid=False)
            _hull_solid(K, [(xx - 0.05, yb - 0.25, pz - 0.05), (xx + 0.05, yb - 0.25, pz - 0.05), (xx + 0.05, yb - 0.25, pz + 0.05),
                            (xx - 0.05, yb - 0.25, pz + 0.05), (xx, yb - 0.55, pz)], IRON, DECOR)
        for yy in (yb, yb + 0.55, yb + 1.1):
            half = 0.0
            for i in range(0, 90):
                xx = i * 0.03
                if arch_y(xx) < yy + 0.1:
                    break
                half = xx
            if half > 0.2:
                K.block(-half, half, yy, yy + 0.1, pz - 0.08, pz + 0.08, IRON, solid=False)
    # the gate leaves, in the passage behind the portcullis
    gate_leaves(K, ZF - 2.4, PW - 0.1, SPR)
    # stone kerbs (chasse-roues) at the passage edges
    with K.cls_as(DECOR):
        for s in (-1, 1):
            for zz in (ZF - 0.3, ZB + 0.3):
                K.block(s * (PW / 2 - 0.25) - 0.2, s * (PW / 2 - 0.25) + 0.2, 0.0, 0.6, zz - 0.2, zz + 0.2, TR, solid=False)


def placeholder(height):
    def f(K):
        K.box(0, 0, 0, 8, height, 8, W)
        K.mass_rect(0, 0, 8, 8, 0, height)
    return f


# name -> (builder, footprint (x, z)). Footprints are the Defs sizes (nav, collision, placement).
TABLE = {
    'RoyalKeep': (royal_keep, (26.0, 24.0)),
    'VillageBakehouse': (village_bakehouse, (13.0, 11.0)),
    'DucalManor': (ducal_manor, (17.0, 14.0)),
    'HarvestFarm': (harvest_farm, (13.0, 10.0)),
    'PikeBarracks': (pike_barracks, (20.0, 15.0)),
    'AxeSmithy': (axe_smithy, (21.0, 17.0)),
    'FletchersRange': (fletchers_range, (17.0, 13.0)),
    'ChapterHouse': (chapter_house, (22.0, 18.0)),
    'Monastery': (monastery, (22.0, 20.0)),
    'Cathedral': (cathedral, (22.0, 36.0)),
    'BaronsTower': (barons_tower, (12.0, 12.0)),
    'BannerGate': (banner_gate, (18.0, 13.0)),
}
