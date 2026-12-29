"""Ayyubid (Syria and Egypt, c. 1187) buildings. Front = +Z. Sizes are the Defs footprints.

Vocabulary: rusticated bossage on fortifications (Damascus, Aleppo, Bosra, Ajloun), finely dressed ashlar
on palaces and mosques, ablaq (alternating basalt / pale limestone courses and voussoirs), pointed arches,
muqarnas hoods, iwans, courtyards with basins, flat terraces with parapets, stone or plastered domes,
square minarets, wooden lattice grilles. Geometric and vegetal ornament only: no script of any kind,
no crosses, no crescent finials (plain brass knobs)."""
import math
from contextlib import contextmanager
from kit import L, STRUCT, ROOF, DECOR, TIMBERWORK, CLOTH, FOLIAGE, Face
import numpy as np
from arch import (AYYUBID as ST, side, sides, arch_wall, window, slit, door, string_course, battlement, machicolation,
                  box_machicolation, hoarding, gable_roof, hip_roof, pyramid_roof, cone_roof, dome, talus, tower_square,
                  tower_round, curtain, corbels, merlon, buttress, opening_poly, arch_curve, _apex, _convex)
import props as P

PI = math.pi
W = ST['wall']
TR = ST['trim']
FA, BS, BO = L['FineAshlar'], L['Basalt'], L['Bossage']
LR, MR, FL = L['LimeRender'], L['MudRender'], L['Flagstones']
WOOD, TIM, IRON, VOID = L['Boards'], L['Timber'], L['Iron'], L['Void']
WATER, MARB, MOS, BRASS, LEAD = L['Water'], L['Marble'], L['Mosaic'], L['Brass'], L['Lead']
EARTH, COB, FS, CAN = L['Earth'], L['Cobbles'], L['Fieldstone'], L['Canvas']
SHADE = (0.58, 0.56, 0.53)       # tint of recessed (shadowed) stone: niche backs, muqarnas cells


# =============================================================================================
# Helpers
# =============================================================================================
def _face(K, pts, layer, want, tint=None, cls=None):
    """Planar polygon from local points, wound to face the local direction `want`."""
    P_ = K.W(pts)
    f = Face(P_, layer, K._cls(cls), tint=tint or (1.0, 1.0, 1.0))
    if np.dot(f.normal(), K.Wd(want)) < 0:
        f.p = P_[::-1].copy()
        f.n = None
    return f


def open_box(K, x0, x1, y0, y1, z0, z1, layer, faces='ftblr', tint=None, cls=None):
    """Detail box with only the listed faces (f front +z, k back, t top, b bottom, l left, r right)."""
    tn = tint or K.tint(0.04)
    F = []
    if 'f' in faces:
        F.append(_face(K, [(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)], layer, (0, 0, 1), tn, cls))
    if 'k' in faces:
        F.append(_face(K, [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0)], layer, (0, 0, -1), tn, cls))
    if 't' in faces:
        F.append(_face(K, [(x0, y1, z0), (x1, y1, z0), (x1, y1, z1), (x0, y1, z1)], layer, (0, 1, 0), tn, cls))
    if 'b' in faces:
        F.append(_face(K, [(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1)], layer, (0, -1, 0), tn, cls))
    if 'l' in faces:
        F.append(_face(K, [(x0, y0, z0), (x0, y1, z0), (x0, y1, z1), (x0, y0, z1)], layer, (-1, 0, 0), tn, cls))
    if 'r' in faces:
        F.append(_face(K, [(x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (x1, y0, z1)], layer, (1, 0, 0), tn, cls))
    return K.add(F, False)


def arch_frame(K, xc, spring, span, fw, z0, z1, layer, b=None, n=4, kind='pointed', tint=None):
    """Cheap proud arch frame: front faces and intrados of the voussoirs only (b alternates: ablaq)."""
    inner, hi = arch_curve(kind, span, n=n)
    outer, ho = arch_curve(kind, span, n=n, off=fw)
    tn = tint or K.tint(0.03)
    F = {}
    k = 0
    for h1, h2 in zip(hi, ho):
        for i in range(len(h1) - 1):
            p, q = h1[i], h1[i + 1]
            r, t = h2[i], h2[i + 1]
            lay = layer if (b is None or k % 2 == 0) else b
            P0 = [(p[0] + xc, p[1] + spring, z1), (q[0] + xc, q[1] + spring, z1), (t[0] + xc, t[1] + spring, z1), (r[0] + xc, r[1] + spring, z1)]
            F.setdefault(lay, []).append(_face(K, P0, lay, (0, 0, 1), tn))
            mx, my = (p[0] + q[0]) / 2, (p[1] + q[1]) / 2
            F[lay].append(_face(K, [(p[0] + xc, p[1] + spring, z0), (q[0] + xc, q[1] + spring, z0), (q[0] + xc, q[1] + spring, z1), (p[0] + xc, p[1] + spring, z1)],
                                lay, (-mx, -my if my > 0.01 else -0.2, 0), tn))
            k += 1
    for lay, fs in F.items():
        K.add(fs, False)


def spans(x0, x1, maxlen=3.0):
    """Split [x0, x1] into pieces no longer than maxlen (long thin details fracture with their wall)."""
    n = max(1, int(math.ceil((x1 - x0) / maxlen - 1e-6)))
    return [(x0 + (x1 - x0) * i / n, x0 + (x1 - x0) * (i + 1) / n) for i in range(n)]


def course(K, x0, x1, y, layer=FA, h=0.22, proj=0.12, z=0.0):
    """String course / moulding on the facade (segmented)."""
    for a, b in spans(x0 - proj, x1 + proj):
        open_box(K, a, b, y, y + h, z - 0.03, z + proj, layer, 'ftblr', tint=K.tint(0.03))


def ablaq(K, x0, x1, y0, n, h=0.4, a=BS, b=FA, proj=0.025, start=0, z=0.0):
    """n alternating courses of dark basalt and pale limestone laid as a skin on the facade."""
    for i in range(n):
        lay = a if (i + start) % 2 == 0 else b
        for u, v in spans(x0, x1):
            open_box(K, u, v, y0 + i * h, y0 + (i + 1) * h, z - 0.03, z + proj, lay, 'f' + ('t' if i == n - 1 else ''), tint=K.tint(0.025))


def hw_pointed(span, y):
    """Intrados half-width of a pointed arch of this span at height y above the springing."""
    h = span * 0.5
    e = span * 0.18
    R = h + e
    if y <= 0:
        return h
    if y >= math.sqrt(R * R - e * e):
        return 0.0
    return math.sqrt(R * R - y * y) - e


def ring(K, xc, spring, span, ring_w=0.3, z0=0.0, z1=0.08, a=FA, b=None, n=8, kind='pointed', cls=None, solid=False):
    """Arch ring (voussoirs only) proud of the facade; b alternates (ablaq)."""
    inner, hi = arch_curve(kind, span, n=n)
    outer, ho = arch_curve(kind, span, n=n, off=ring_w)
    k = 0
    for h1, h2 in zip(hi, ho):
        for i in range(len(h1) - 1):
            p, q = h1[i], h1[i + 1]
            r, s = h2[i], h2[i + 1]
            poly = [(p[0] + xc, p[1] + spring), (q[0] + xc, q[1] + spring), (s[0] + xc, s[1] + spring), (r[0] + xc, r[1] + spring)]
            lay = a if (b is None or k % 2 == 0) else b
            K.prism(_convex(poly), z0, z1, lay, solid=solid, cls=cls)
            k += 1


def niche(K, x, y, w, h, frame=FA, fw=0.16, depth=0.1, back=None, shade=SHADE, slit_h=0.0, sill=True, n=4):
    """Tall pointed niche: a shadowed back panel inside a proud dressed frame (optionally an arrow slit)."""
    poly = opening_poly('pointed', w, h, n=n)
    K.quad([(px + x, py + y, 0.012) for px, py in poly], back if back is not None else W, tint=shade)
    ap = _apex('pointed', w)
    sp = max(0.0, h - ap)
    open_box(K, x - w / 2 - fw, x - w / 2, y, y + sp + 0.02, -0.02, depth, frame, 'fr')
    open_box(K, x + w / 2, x + w / 2 + fw, y, y + sp + 0.02, -0.02, depth, frame, 'fl')
    arch_frame(K, x, y + sp, w, fw, -0.02, depth, frame, n=n)
    if sill:
        open_box(K, x - w / 2 - fw - 0.06, x + w / 2 + fw + 0.06, y - 0.14, y, -0.03, depth + 0.06, frame, 'ftblr')
    if slit_h > 0:
        sw = 0.12
        K.quad([(x - sw / 2, y + 0.2, 0.03), (x + sw / 2, y + 0.2, 0.03), (x + sw / 2, y + 0.2 + slit_h, 0.03), (x - sw / 2, y + 0.2 + slit_h, 0.03)], VOID)


def lattice(K, x, y, w, h, z=0.05, cell=0.24, bar=0.045, layer=WOOD, kind='rect'):
    """Wooden lattice grille (mashrabiya-like grid) over a dark opening."""
    poly = opening_poly(kind, w, h, n=6) if kind != 'rect' else [(-w / 2, 0), (w / 2, 0), (w / 2, h), (-w / 2, h)]
    K.quad([(px + x, py + y, z - 0.03) for px, py in poly], VOID)
    top = h if kind == 'rect' else max(0.0, h - _apex('pointed', w)) + _apex('pointed', w) * 0.6
    nx = max(1, int(round(w / cell)))
    ny = max(1, int(round(top / cell)))
    tn = (0.62, 0.5, 0.4)
    for i in range(1, nx):
        xx = x - w / 2 + w * i / nx
        open_box(K, xx - bar / 2, xx + bar / 2, y, y + top, z - 0.02, z + 0.02, layer, 'flr', tint=tn)
    for j in range(1, ny):
        yy = y + top * j / ny
        open_box(K, x - w / 2, x + w / 2, yy - bar / 2, yy + bar / 2, z - 0.02, z + 0.025, layer, 'ftb', tint=tn)
    K.block(x - w / 2 - 0.06, x + w / 2 + 0.06, y - 0.06, y, z - 0.03, z + 0.04, layer, solid=False, tint=tn)


def lattice_window(K, x, y, w, h, frame=FA, kind='rect', box=True):
    """Window with a projecting wooden lattice (as on Damascene and Cairene houses)."""
    if box:
        with K.cls_as(DECOR):
            K.block(x - w / 2 - 0.12, x + w / 2 + 0.12, y - 0.25, y - 0.1, -0.02, 0.42, WOOD, solid=False, tint=(0.6, 0.48, 0.38))
            K.block(x - w / 2 - 0.16, x + w / 2 + 0.16, y + h, y + h + 0.14, -0.02, 0.5, WOOD, solid=False, tint=(0.6, 0.48, 0.38))
            for s in (-1, 1):
                K.block(x + s * (w / 2 + 0.06) - 0.06, x + s * (w / 2 + 0.06) + 0.06, y - 0.1, y + h, 0.3, 0.42, WOOD, solid=False, tint=(0.6, 0.48, 0.38))
            lattice(K, x, y - 0.1, w, h + 0.1, z=0.38, kind='rect')
            for s in (-1, 1):
                with K.at(x + s * (w / 2 + 0.06), 0, 0.2, s * PI / 2):
                    lattice(K, 0, y - 0.1, 0.36, h + 0.1, z=0.0, cell=0.2, kind='rect')
    else:
        K.block(x - w / 2 - 0.15, x + w / 2 + 0.15, y - 0.12, y, -0.02, 0.14, frame, solid=False)
        K.block(x - w / 2 - 0.15, x + w / 2 + 0.15, y + h, y + h + 0.18, -0.02, 0.12, frame, solid=False)
        lattice(K, x, y, w, h, z=0.05, kind=kind)


def merlons(K, width, y, t=0.6, parapet=1.0, mh=1.5, mw=1.0, gap=0.55, slits=True, layer=None):
    """Ayyubid parapet: plain wall + coping + tall merlons with pyramidal caps (outer face z = 0)."""
    lay = layer if layer is not None else W
    K.block(-width / 2, width / 2, y, y + parapet, -t, 0, lay)
    course(K, -width / 2 + 0.05, width / 2 - 0.05, y + parapet - 0.14, TR, h=0.14, proj=0.06)
    n = max(1, int((width + gap) / (mw + gap)))
    pitch = width / n
    for i in range(n):
        cx = -width / 2 + pitch * (i + 0.5)
        merlon(K, cx, y + parapet, min(mw, pitch - 0.3), mh, t, ST, slitted=slits and (i % 2 == 0))


def parapet(K, width, y, h=0.9, t=0.3, layer=LR, cap=FA, stepped=False, tint=None):
    """Low parapet of a flat roof terrace (optionally with small stepped cresting)."""
    for a, b in spans(-width / 2, width / 2, 4.0):
        K.block(a, b, y, y + h, -t, 0, layer, tint=_wt(K, tint))
    for a, b in spans(-width / 2 - 0.04, width / 2 + 0.04, 3.0):
        K.block(a, b, y + h, y + h + 0.1, -t - 0.04, 0.04, cap, solid=False)
    if stepped:
        n = max(1, int(width / 0.9))
        for i in range(n):
            cx = -width / 2 + width * (i + 0.5) / n
            K.block(cx - 0.24, cx + 0.24, y + h + 0.1, y + h + 0.42, -t + 0.03, -0.03, cap, solid=False)
            K.block(cx - 0.12, cx + 0.12, y + h + 0.42, y + h + 0.62, -t + 0.06, -0.06, cap, solid=False)


def flat_roof(K, x, z, sx, sz, y, layer=LR, par_h=0.9, par_layer=None, cap=FA, stepped=False, which=('front', 'right', 'back', 'left'),
              slab=0.35, spouts=True):
    """Flat terrace roof: a slab with a render top, parapets, timber spouts; roof frame for the construction site."""
    pl = par_layer if par_layer is not None else layer
    with K.at(x, 0, z):
        K.box(0, y - slab, 0, sx, slab, sz, layer, top_layer=layer)
        for w, width in sides(K, sx, sz, which):
            parapet(K, width, y, par_h, 0.3, pl, cap, stepped)
            if spouts and width > 5:
                with K.cls_as(DECOR):
                    K.beam((width * 0.27, y + 0.08, -0.2), (width * 0.27, y + 0.02, 0.55), 0.14, 0.12, TIM, solid=False)
        K.frame('flat', c=(0, y - slab, 0), sx=sx, sz=sz)


def steps(K, x, z, w, n, rise=0.18, run=0.32, layer=FA, yaw=0.0):
    """Flight of n steps rising towards -Z (in its frame), front edge at z."""
    with K.at(x, 0, z, yaw):
        for i in range(n):
            K.block(-w / 2, w / 2, -0.3, rise * (i + 1), -run * (i + 1), -run * i, layer, solid=False)


def basin(K, x, z, r=1.1, h=0.55, layer=MARB, rim=FA, n=8, jet=True):
    """Octagonal courtyard basin with a central jet."""
    with K.cls_as(DECOR):
        K.cyl(x, z, r, -0.2, h, n, rim, smooth=False, solid=False, phase=PI / n)
        K.cyl(x, z, r - 0.18, h - 0.06, h - 0.04, n, WATER, smooth=False, solid=False, phase=PI / n)
        K.cyl(x, z, r + 0.08, h, h + 0.1, n, rim, smooth=False, solid=False, phase=PI / n)
        K.cyl(x, z, r - 0.1, h, h + 0.1, n, WATER, smooth=False, solid=False, phase=PI / n)
        if jet:
            K.cyl(x, z, 0.14, 0.2, h + 0.35, 8, layer, solid=False)
            K.lathe(x, z, [(0.0, h + 0.3), (0.26, h + 0.42), (0.0, h + 0.56)], 8, layer, solid=False)


def pool(K, x, z, sx, sz, h=0.35, rim=FA):
    """Rectangular pool / tank with a dressed rim."""
    with K.cls_as(DECOR):
        K.box(x, -0.2, z, sx, h + 0.2, sz, rim, solid=False)
        K.box(x, h - 0.05, z, sx - 0.5, 0.06, sz - 0.5, WATER, solid=False, tint=(1, 1, 1))


def paving(K, x0, x1, z0, z1, layer=FL, y=0.06, tint=(1.0, 1.0, 1.0)):
    with K.cls_as(DECOR):
        for a, b in spans(x0, x1, 4.0):
            for c, d in spans(z0, z1, 4.0):
                K.block(a, b, -0.25, y, c, d, layer, solid=False, tint=tint)


def star_panel(K, x, y, s, z=0.03, ground=MARB, star=BS):
    """Square marble panel with an inlaid eight-pointed star (two overlapping squares)."""
    K.quad([(x - s / 2, y - s / 2, z), (x + s / 2, y - s / 2, z), (x + s / 2, y + s / 2, z), (x - s / 2, y + s / 2, z)], ground)
    r = s * 0.36
    for a0 in (0.0, PI / 4):
        pts = [(x + r * math.cos(a0 + PI / 4 + k * PI / 2), y + r * math.sin(a0 + PI / 4 + k * PI / 2), z + 0.01 + a0 * 0.005) for k in range(4)]
        K.quad(pts, star)


def banner(K, x, y, z=0.25, w=1.3, h=4.0, yaw=0.0):
    """Team-colour hanging banner (no device)."""
    P.banner(K, x, y, z, w=w, h=h, cross=None, yaw=yaw, tails=True)


def wall_with_door(K, x0, x1, y0, y1, z0, z1, dx, dw, dh, layer, top_layer=None):
    """Solid wall block pierced by a rectangular passage (dx centre, dw wide, dh high)."""
    K.block(x0, dx - dw / 2, y0, y1, z0, z1, layer, top_layer=top_layer)
    K.block(dx + dw / 2, x1, y0, y1, z0, z1, layer, top_layer=top_layer)
    K.block(dx - dw / 2, dx + dw / 2, dh, y1, z0, z1, layer, top_layer=top_layer)


# ---------------------------------------------------------------------------------------------
# Muqarnas
# ---------------------------------------------------------------------------------------------
def mq_cell(K, x, y, w, h, s, layer=FA, shade=(0.46, 0.44, 0.42), sp=0.4, lip=True):
    """One muqarnas cell (frame: cell back at z = 0, hood projects to z = s): a shadowed niche with a
    pointed head and the spandrels that carry the next tier."""
    spy = y + h * sp
    hh = h * (1 - sp)
    # pointed head: springing (+-w/2, spy) -> shoulder -> apex (x, y + h)
    sh = [(-w / 2, spy), (-w * 0.36, spy + hh * 0.62), (0.0, y + h - 0.02)]
    head = sh + [(-px, py) for px, py in reversed(sh[:-1])]
    poly = [(x - w / 2, y), (x + w / 2, y)] + [(x + px, py) for px, py in reversed(head)]
    K.quad([(px, py, 0.0) for px, py in poly], layer, tint=shade)
    for sg in (-1, 1):
        a, b, c = [(x + sg * -px, py) for px, py in sh]
        K.prism(_convex([a, b, (b[0], y + h), (a[0], y + h)]), 0.0, s, layer, solid=False)
        K.prism(_convex([b, c, (c[0], y + h), (b[0], y + h)]), 0.0, s, layer, solid=False)
    if lip:
        K.block(x - w / 2, x + w / 2, y + h - 0.05, y + h, s, s + 0.03, layer, solid=False, tint=(1.05, 1.04, 1.0))


def muqarnas(K, span, depth, spring, y0, tiers, layer=FA, cw=0.46, filler=True):
    """Muqarnas hood filling a pointed-arched recess. Frame: recess back wall at z = 0, open front at
    z = depth, arch of this span springing at `spring` (pointed vault over the recess). Tiers of
    cells corbel forward from the back wall up to the apex, staggered tier by tier."""
    ap = spring + _apex('pointed', span)
    th = (ap - y0) / tiers
    s = depth / tiers
    for t in range(tiers):
        yb = y0 + t * th
        hw = min(span / 2, hw_pointed(span, yb + th - spring))
        if hw < 0.1:
            break
        n = max(1, int(round(2 * hw / cw)))
        if n % 2 != t % 2:
            n = n + 1 if n == 1 or 2 * hw / (n + 1) > cw * 0.7 else n - 1
        w = 2 * hw / n
        if filler and t > 0:
            hb = min(span / 2, hw_pointed(span, yb - spring))
            K.block(-hb, hb, yb, yb + th, 0.0, t * s - 0.012, layer, solid=False)
        with K.at(0, 0, t * s):
            for i in range(n):
                mq_cell(K, -hw + w * (i + 0.5), yb, w, th, s, layer)


def portal(K, xc, D, Wr, spring, top, x0, x1, door_w=2.4, door_h=3.8, tiers=6, wall=None, doors=True, passage=3.2,
           ring_w=0.55, frame=True, benches=True, tymp=True, ablaq_back=True):
    """Monumental muqarnas portal in the facade frame (front plane z = 0): a skin x0..x1, z -D..0, with a
    pointed recess of span Wr springing at `spring` (ablaq voussoirs over the full depth); at the back
    (z = -D) a rectangular door with a joggled ablaq lintel, a relieving arch over a star-inlaid tympanum,
    stone benches, marble colonnettes and the muqarnas hood. The caller leaves a passage door_w x door_h
    in the wall behind z = -D. With doors the leaves are the LeftDoor/RightDoor nodes."""
    wl = wall if wall is not None else W
    arch_wall(K, x0, x1, top, xc, Wr, spring, -D, 0.0, wl, ring_layer=MARB, ring_b=BS, kind='pointed', ring=ring_w, n=12,
              jamb_layer=FA)
    arch_frame(K, xc, spring, Wr + 2 * ring_w, 0.18, -0.02, 0.08, FA, n=8)
    zb = -D
    y0 = spring - 0.7
    with K.at(xc, 0, zb):
        # back wall dressing: pale ashlar facing up to the hood
        K.block(-Wr / 2, -door_w / 2 - 0.3, 0.0, y0, -0.02, 0.03, FA, solid=False)
        K.block(door_w / 2 + 0.3, Wr / 2, 0.0, y0, -0.02, 0.03, FA, solid=False)
        K.block(-door_w / 2 - 0.3, door_w / 2 + 0.3, door_h, y0, -0.02, 0.03, FA, solid=False)
        if ablaq_back:
            ablaq(K, -Wr / 2, Wr / 2, y0 - 0.8, 2, h=0.4, proj=0.05, z=0.02)
        # door jambs, joggled lintel, relieving arch, tympanum
        for s in (-1, 1):
            K.block(s * door_w / 2 - (0.3 if s < 0 else 0), s * door_w / 2 + (0.3 if s > 0 else 0), 0.0, door_h, -0.02, 0.1, FA, solid=False)
        nv = 7
        lw = door_w + 0.6
        for i in range(nv):
            a = -lw / 2 + lw * i / nv
            b = -lw / 2 + lw * (i + 1) / nv
            K.block(a, b, door_h, door_h + 0.55, -0.02, 0.1, BS if i % 2 == 0 else MARB, solid=False)
            # joggle: small interlocking tab
            K.block((a + b) / 2 - 0.07, (a + b) / 2 + 0.07, door_h + 0.18, door_h + 0.37, 0.1, 0.12, MARB if i % 2 == 0 else BS, solid=False)
        rs = door_h + 0.75
        if tymp:
            K.block(-door_w / 2, door_w / 2, door_h + 0.55, rs, -0.02, 0.05, FA, solid=False)
            ring(K, 0, rs, door_w, 0.32, -0.02, 0.11, BS, MARB, n=8)
            tp = opening_poly('pointed', door_w, _apex('pointed', door_w), n=8)
            K.quad([(px, py + rs, 0.04) for px, py in tp], FA, tint=(0.8, 0.78, 0.74))
            star_panel(K, 0, rs + _apex('pointed', door_w) * 0.42, 0.85, z=0.05)
        if benches:
            for s in (-1, 1):
                K.block(s * (door_w / 2 + 0.45), s * (Wr / 2), 0.0, 0.55, 0.0, 0.62, FA, solid=False)
                K.block(s * (door_w / 2 + 0.4), s * (Wr / 2), 0.55, 0.62, 0.0, 0.68, MARB, solid=False)
        # colonnettes at the recess mouth
        for s in (-1, 1):
            cx = s * (Wr / 2 - 0.16)
            K.cyl(cx, D - 0.2, 0.12, 0.0, spring - 0.25, 8, MARB, solid=False)
            K.box(cx, spring - 0.3, D - 0.2, 0.36, 0.3, 0.36, FA, solid=False, batter=-0.04)
            K.box(cx, 0.0, D - 0.2, 0.34, 0.25, 0.34, FA, solid=False)
        with K.at(0, 0, 0.035):
            muqarnas(K, Wr, D - 0.08, spring, y0, tiers)
        # dark passage and the leaves
        if doors:
            K.quad([(-door_w / 2, 0.0, -passage), (door_w / 2, 0.0, -passage), (door_w / 2, door_h, -passage), (-door_w / 2, door_h, -passage)], VOID)
            K.block(-door_w / 2, door_w / 2, -0.25, 0.04, -passage, 0.0, FL, solid=False)
            zl = -0.22
            for name, sgn in (('LeftDoor', 1), ('RightDoor', -1)):
                hx = sgn * door_w / 2
                K.mark_node(name, (xc * 0 + hx, 0, zl + 0.07))
                with K.node_as(name):
                    a, b = min(hx, 0.0), max(hx, 0.0)
                    K.block(a + 0.01, b - 0.01, 0.0, door_h - 0.02, zl, zl + 0.14, WOOD, solid=False, tint=(0.55, 0.42, 0.32))
                    for yy in (0.45, door_h * 0.36, door_h * 0.64, door_h - 0.5):
                        K.block(a + 0.04, b - 0.04, yy, yy + 0.1, zl + 0.14, zl + 0.18, IRON, solid=False)
                    for j in range(6):
                        for i in range(3):
                            sx = a + (b - a) * (i + 0.5) / 3
                            sy = 0.75 + (door_h - 1.4) * j / 5
                            K.block(sx - 0.045, sx + 0.045, sy - 0.045, sy + 0.045, zl + 0.14, zl + 0.2, IRON, solid=False)
                    K.cyl(sgn * 0.3, zl + 0.22, 0.1, door_h * 0.5 - 0.1, door_h * 0.5 + 0.1, 8, BRASS, solid=False)
        else:
            K.quad([(-door_w / 2, 0.0, 0.03), (door_w / 2, 0.0, 0.03), (door_w / 2, door_h, 0.03), (-door_w / 2, door_h, 0.03)], WOOD, tint=(0.55, 0.42, 0.32))
            for yy in (0.45, door_h * 0.5, door_h - 0.45):
                open_box(K, -door_w / 2 + 0.05, door_w / 2 - 0.05, yy, yy + 0.08, 0.02, 0.06, IRON, 'ftb')
            K.quad([(-0.015, 0.05, 0.04), (0.015, 0.05, 0.04), (0.015, door_h - 0.05, 0.04), (-0.015, door_h - 0.05, 0.04)], IRON)
    if frame:
        # rectangular moulded frame around the pishtaq
        hw = Wr / 2 + ring_w + 0.25
        K.block(xc - hw - 0.22, xc - hw, 0.0, top - 0.2, -0.02, 0.1, FA, solid=False)
        K.block(xc + hw, xc + hw + 0.22, 0.0, top - 0.2, -0.02, 0.1, FA, solid=False)
        course(K, xc - hw - 0.22, xc + hw + 0.22, top - 0.42, FA, h=0.22, proj=0.1)


def quoins(K, width, y0, y1, ch=0.75, long=1.0, short=0.55, parity=0, layer=FA, proj=0.035):
    """Dressed corner stones (alternating long and short) at both ends of the facade."""
    n = max(1, int((y1 - y0) / ch))
    hc = (y1 - y0) / n
    for k in range(n):
        ln = long if (k + parity) % 2 == 0 else short
        yy = y0 + k * hc
        open_box(K, -width / 2 - 0.01, -width / 2 + ln, yy, yy + hc - 0.02, -0.03, proj, layer, 'fr')
        open_box(K, width / 2 - (short if (k + parity) % 2 == 0 else long), width / 2 + 0.01, yy, yy + hc - 0.02, -0.03, proj, layer, 'fl')


# ---------------------------------------------------------------------------------------------
# Fortification
# ---------------------------------------------------------------------------------------------
def ay_tower(K, x, z, sx, h, sz=None, talus_h=4.5, batter=0.85, niche_rows=((6.0, 2, 3.4),), machic=('front', 'right', 'back', 'left'),
             faces=('front', 'right', 'back', 'left'), windows=None, crenel=True, hut=False, talus_layer=None, courses=None, quoin=True):
    """Ayyubid square tower in rusticated bossage on a dressed talus: torus at the talus top, tall
    niches with arrow slits, box machicolations at parapet level, pyramid-capped merlons."""
    sz = sz or sx
    with K.at(x, 0, z):
        if talus_h > 0:
            talus(K, 0, 0, sx, sz, talus_h, batter, talus_layer if talus_layer is not None else FA)
        K.box(0, talus_h, 0, sx, h - talus_h, sz, W, top_layer=ST['walk'])
        K.mass_rect(0, 0, sx + 2 * batter, sz + 2 * batter, 0, h + 2.9)
        for fi, (w, width) in enumerate(sides(K, sx, sz)):
            if talus_h > 0:
                course(K, -width / 2, width / 2, talus_h - 0.05, FA, h=0.34, proj=0.18)
            if quoin:
                quoins(K, width, talus_h + 0.3, h, parity=fi % 2)
            for cy in (courses or ()):
                course(K, -width / 2, width / 2, cy, FA, h=0.24, proj=0.1)
            if w in faces:
                for (yy, nn, hh) in niche_rows:
                    for i in range(nn):
                        xx = -width / 2 + width * (i + 0.5) / nn
                        niche(K, xx, yy, 0.95, hh, slit_h=min(1.6, hh * 0.5))
            if windows and w in windows:
                for (xx, yy, ww, hh) in windows[w]:
                    niche(K, xx, yy, ww, hh, back=VOID, shade=(1, 1, 1), sill=True)
                    lattice(K, xx, yy, ww, hh, z=0.06, kind='pointed')
            if crenel:
                merlons(K, width, h, t=0.6)
            if w in machic:
                box_machicolation(K, 0, h - 0.15, ST, w=2.4, d=1.0, h=2.3)
        if hut:
            hs = min(sx, sz) * 0.3
            K.box(-sx / 2 + hs / 2 + 0.9, h, -sz / 2 + hs / 2 + 0.9, hs, 2.4, hs, W)
            with K.at(-sx / 2 + hs / 2 + 0.9, 0, -sz / 2 + hs / 2 + 0.9):
                with side(K, 'front', hs, hs):
                    K.quad([(-0.45, h, 0.02), (0.45, h, 0.02), (0.45, h + 1.9, 0.02), (-0.45, h + 1.9, 0.02)], VOID)
                K.box(0, h + 2.4, 0, hs + 0.2, 0.2, hs + 0.2, FA, solid=False)
    return h


def ay_curtain(K, x0, z0, x1, z1, h, thick, talus_h=4.5, batter=0.85, niches=True, crenel=True):
    """Curtain wall from (x0, z0) to (x1, z1); outer (battlemented) face on the right of a->b."""
    dx, dz = x1 - x0, z1 - z0
    Lw = math.hypot(dx, dz)
    yaw = math.atan2(-dz, dx)
    cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
    with K.at(cx, 0, cz, yaw):
        # local x along the wall, outer face at +z ... frame z local = right of a->b
        K.block(-Lw / 2, Lw / 2, -1.2, 0.0, -thick / 2, thick / 2 + batter * 1.25, FA)
        K.hexa([(-Lw / 2, 0, -thick / 2), (Lw / 2, 0, -thick / 2), (Lw / 2, 0, thick / 2 + batter), (-Lw / 2, 0, thick / 2 + batter)],
               [(-Lw / 2, talus_h, -thick / 2), (Lw / 2, talus_h, -thick / 2), (Lw / 2, talus_h, thick / 2), (-Lw / 2, talus_h, thick / 2)], FA)
        K.block(-Lw / 2, Lw / 2, talus_h, h, -thick / 2, thick / 2, W, top_layer=ST['walk'])
        K.mass_rect(0, 0, Lw, thick + batter, 0, h + 2.9)
        with K.at(0, 0, thick / 2):
            course(K, -Lw / 2, Lw / 2, talus_h - 0.05, FA, h=0.34, proj=0.18)
            if crenel:
                merlons(K, Lw, h, t=0.6)
            if niches:
                n = max(1, int(Lw / 3.4))
                for i in range(n):
                    niche(K, -Lw / 2 + Lw * (i + 0.5) / n, talus_h + 1.6, 0.9, 3.2, slit_h=1.5)
        with K.at(0, 0, -thick / 2, PI):
            K.block(-Lw / 2, Lw / 2, h, h + 1.0, -0.45, 0, W)
            course(K, -Lw / 2, Lw / 2, h + 1.0, FA, h=0.12, proj=0.05)


def finial(K, x, z, y, scale=1.0):
    """Brass finial: a short rod with stacked knobs (no crescent, nothing that reads as a cross)."""
    k = scale
    with K.cls_as(DECOR):
        K.cyl(x, z, 0.05 * k, y - 0.05, y + 0.62 * k, 6, BRASS, smooth=False, solid=False)
        K.lathe(x, z, [(0.0, y + 0.08 * k), (0.2 * k, y + 0.2 * k), (0.0, y + 0.34 * k)], 8, BRASS, solid=False)
        K.lathe(x, z, [(0.0, y + 0.4 * k), (0.13 * k, y + 0.5 * k), (0.0, y + 0.6 * k)], 8, BRASS, solid=False)
        K.lathe(x, z, [(0.0, y + 0.6 * k), (0.07 * k, y + 0.68 * k), (0.0, y + 0.78 * k)], 6, BRASS, solid=False)


def ay_dome(K, x, z, r, y, layer=FA, kind='pointed', n=20, drum=0.0, drum_layer=None, windows=0, fin=1.0, cls=ROOF):
    top = dome(K, x, z, r, y, layer, kind=kind, n=n, drum=drum, drum_layer=drum_layer, drum_n=16, windows=windows, finial=False, cls=cls)
    if fin:
        finial(K, x, z, top - 0.04, fin)
    return top


def palace_dome(K, x, z, r, y, layer=FA, drum_layer=FA, drum=1.2, windows=8, kind='pointed', ribs=False, zone=True, n=20):
    """Stone dome on a 16-sided drum over an octagonal zone of transition (squinch level)."""
    if zone:
        K.cyl(x, z, r * 1.22, y - 0.05, y + 0.9, 8, drum_layer, smooth=False, phase=PI / 8)
        K.cyl(x, z, r * 1.26, y + 0.9, y + 1.05, 8, FA, smooth=False, phase=PI / 8, solid=False)
        y = y + 1.05
    return ay_dome(K, x, z, r, y, layer, kind=kind, n=n, drum=drum, drum_layer=drum_layer, windows=windows, fin=max(0.8, r * 0.4))


def twin_arch(K, x, y, w, h, frame=FA, col=MARB, back=VOID, fw=0.12):
    """Twin pointed openings divided by a marble colonnette under a dressed frame (minaret stages)."""
    lw = w * 0.42
    for s in (-1, 1):
        niche(K, x + s * w * 0.25, y, lw, h, frame=frame, fw=fw, back=back, shade=(1, 1, 1), sill=False)
    K.block(x - 0.06, x + 0.06, y, y + h - lw * 0.6, 0.0, 0.12, col, solid=False)
    K.block(x - w / 2 - 0.2, x + w / 2 + 0.2, y - 0.16, y, -0.02, 0.16, frame, solid=False)


def minaret(K, x, z, s=2.6, shaft=20.0, stages=(0.0, 5.5, 10.5, 15.5), base=FA, ablaq_stage=2, pavilion=True):
    """Square Syrian stone minaret: a shaft in stages divided by mouldings, blind niches below and
    twin-arched openings above, a corbelled balcony with a parapet, and an open pavilion carrying a
    small ribbed dome with a brass knob finial."""
    with K.at(x, 0, z):
        K.box(0, -0.8, 0, s + 0.3, 1.1, s + 0.3, base)
        K.box(0, 0.3, 0, s, shaft - 0.3, s, base, top_layer=FL)
        K.mass_rect(0, 0, s, s, 0, shaft + 3.5)
        for w, width in sides(K, s, s):
            course(K, -width / 2, width / 2, 0.1, FA, h=0.3, proj=0.1)
            for i, y0 in enumerate(stages):
                y1 = stages[i + 1] if i + 1 < len(stages) else shaft - 1.3
                if i > 0:
                    course(K, -width / 2, width / 2, y0 - 0.25, FA, h=0.25, proj=0.12)
                hs = y1 - y0
                if i == ablaq_stage:
                    ablaq(K, -width / 2, width / 2, y0 + 0.1, 2, h=0.3, proj=0.03)
                if i == 0:
                    niche(K, 0, y0 + 1.6, s * 0.36, hs - 2.4, back=base)
                elif i == len(stages) - 1:
                    twin_arch(K, 0, y0 + 0.7, s * 0.62, hs - 1.2)
                else:
                    niche(K, 0, y0 + 0.6, s * 0.3, hs - 1.4, back=VOID if i >= 2 else base, shade=(1, 1, 1) if i >= 2 else SHADE)
            # balcony on three tiers of corbels
            for k in range(3):
                K.block(-width / 2 - 0.1 * k, width / 2 + 0.1 * k, shaft - 1.2 + k * 0.4, shaft - 0.8 + k * 0.4, -0.05, 0.18 * (k + 1), FA, solid=False)
        K.box(0, shaft, 0, s + 1.0, 0.22, s + 1.0, FA)
        for w, width in sides(K, s + 1.0, s + 1.0):
            K.block(-width / 2, width / 2, shaft + 0.22, shaft + 1.1, -0.16, 0.0, FA, solid=False)
            n = 4
            for i in range(n):
                xx = -width / 2 + width * (i + 0.5) / n
                K.quad([(xx - 0.12, shaft + 0.4, 0.012), (xx + 0.12, shaft + 0.4, 0.012), (xx + 0.12, shaft + 0.95, 0.012), (xx - 0.12, shaft + 0.95, 0.012)], VOID)
            K.block(-width / 2 - 0.03, width / 2 + 0.03, shaft + 1.1, shaft + 1.2, -0.2, 0.03, FA, solid=False)
        if pavilion:
            ps = s * 0.62
            ph = 2.6
            y0 = shaft + 0.22
            for cx in (-1, 1):
                for cz in (-1, 1):
                    K.box(cx * (ps / 2 - 0.15), y0, cz * (ps / 2 - 0.15), 0.3, ph, 0.3, FA)
            for w, width in sides(K, ps, ps):
                ring(K, 0, y0 + ph - 0.75, ps - 0.6, 0.18, -0.2, 0.0, FA, BS, n=6, solid=False)
                K.block(-width / 2, width / 2, y0 + ph - 0.05, y0 + ph + 0.3, -0.3, 0.0, FA)
            K.box(0, y0 + ph - 0.05, 0, ps, 0.35, ps, FA, solid=False)
            top = ay_dome(K, 0, 0, ps * 0.42, y0 + ph + 0.3, FA, kind='pointed', n=12, fin=0.7)
            return top
    return shaft + 1.2


def shelter(K, x0, x1, z0, z1, h=2.9, layer=CAN):
    """Timber lean-to with a canvas / board roof against a wall at z0 (opening toward z1)."""
    with K.cls_as(DECOR):
        n = max(2, int((x1 - x0) / 2.2) + 1)
        for i in range(n):
            xx = x0 + (x1 - x0) * i / (n - 1)
            K.beam((xx, 0, z1), (xx, h - 0.6, z1), 0.14, 0.14, TIM, solid=False)
            K.beam((xx, h - 0.55, z1 + 0.2), (xx, h + 0.1, z0), 0.12, 0.12, TIM, solid=False)
        K.beam((x0 - 0.1, h - 0.6, z1), (x1 + 0.1, h - 0.6, z1), 0.14, 0.14, TIM, solid=False)
        K.quad([(x0 - 0.2, h - 0.42, z1 + 0.35), (x1 + 0.2, h - 0.42, z1 + 0.35), (x1 + 0.2, h + 0.22, z0), (x0 - 0.2, h + 0.22, z0)][::-1], layer,
               two_sided=True, tint=(0.82, 0.74, 0.62))


# ---------------------------------------------------------------------------------------------
# Civic architecture: ranges, doors, iwans, arcades, lattices, fountains, gardens
# ---------------------------------------------------------------------------------------------
@contextmanager
def face(K, box, which):
    """Facade frame on one side of an axis-aligned block box = (x0, x1, z0, z1)."""
    x0, x1, z0, z1 = box
    with K.at((x0 + x1) / 2, 0, (z0 + z1) / 2):
        with side(K, which, x1 - x0, z1 - z0) as width:
            yield width


def _wt(K, tint):
    if tint is None:
        return None
    j = K.tint(0.035)
    return (tint[0] * j[0], tint[1] * j[1], tint[2] * j[2])


WARM = (0.94, 0.88, 0.78)        # lime render toned with ochre and dust
MUD = (0.86, 0.8, 0.74)          # mud plaster, a little less saturated


def range_block(K, box, h, layer=LR, socle=FA, socle_h=1.0, par_h=0.8, par=('front', 'right', 'back', 'left'), stepped=False,
                roof=LR, cap=FA, skirt=FA, beams=(), mass=True, tint='auto', y0=0.0):
    """Rendered (or stone) house range: solid block on a stone socle, flat roof terrace with parapets,
    timber beam ends below the parapet on the listed sides."""
    x0, x1, z0, z1 = box
    if tint == 'auto':
        tint = WARM if layer == LR else (MUD if layer == MR else None)
    if y0 <= 0:
        K.block(x0 - 0.08, x1 + 0.08, -1.0, 0.06, z0 - 0.08, z1 + 0.08, skirt)
    K.block(x0, x1, y0, h, z0, z1, layer, top_layer=roof, tint=_wt(K, tint))
    if mass:
        K.mass_rect((x0 + x1) / 2, (z0 + z1) / 2, x1 - x0, z1 - z0, 0, h + par_h)
    for w in ('front', 'right', 'back', 'left'):
        with face(K, box, w) as width:
            if socle is not None and socle != layer and socle_h > 0 and y0 <= 0:
                for a_, b_ in spans(-width / 2 - 0.04, width / 2 + 0.04):
                    open_box(K, a_, b_, 0.0, socle_h, -0.03, 0.04, socle, 'ft')
            if w in par:
                parapet(K, width, h, par_h, 0.3, layer, cap, stepped, tint=tint)
            if w in beams:
                n = max(2, int(width / 0.75))
                with K.cls_as(DECOR):
                    for i in range(n):
                        xx = -width / 2 + width * (i + 0.5) / n
                        open_box(K, xx - 0.08, xx + 0.08, h - 0.55, h - 0.38, 0.0, 0.3, TIM, 'ftblr', tint=(0.55, 0.45, 0.36))
    K.frame('flat', c=((x0 + x1) / 2, h - 0.3, (z0 + z1) / 2), sx=x1 - x0, sz=z1 - z0)


def house_door(K, x, w=1.2, h=2.3, frame=FA, step=True, bench=False, tymp=True, leaf_tint=(0.5, 0.38, 0.28), plain=False):
    """Damascene doorway: dressed jambs, joggled ablaq lintel, pointed relieving arch over a marble
    tympanum, a studded timber door with an iron knocker."""
    K.quad([(x - w / 2, 0.0, 0.02), (x + w / 2, 0.0, 0.02), (x + w / 2, h, 0.02), (x - w / 2, h, 0.02)], WOOD, tint=leaf_tint)
    K.quad([(x - 0.012, 0.05, 0.03), (x + 0.012, 0.05, 0.03), (x + 0.012, h - 0.05, 0.03), (x - 0.012, h - 0.05, 0.03)], IRON)
    for yy in (0.35, h * 0.5, h - 0.35):
        K.quad([(x - w / 2 + 0.05, yy, 0.03), (x + w / 2 - 0.05, yy, 0.03), (x + w / 2 - 0.05, yy + 0.07, 0.03), (x - w / 2 + 0.05, yy + 0.07, 0.03)], IRON)
    if plain:
        open_box(K, x - w / 2 - 0.2, x + w / 2 + 0.2, h, h + 0.22, -0.02, 0.16, TIM, 'ftblr', tint=(0.5, 0.4, 0.32))
        open_box(K, x - w / 2 - 0.12, x - w / 2, 0.0, h, -0.02, 0.06, frame, 'fr')
        open_box(K, x + w / 2, x + w / 2 + 0.12, 0.0, h, -0.02, 0.06, frame, 'fl')
        if step:
            open_box(K, x - w / 2 - 0.3, x + w / 2 + 0.3, -0.2, 0.14, -0.02, 0.4, FS, 'ftlr')
        return
    open_box(K, x - w / 2 - 0.26, x - w / 2, 0.0, h, -0.02, 0.12, frame, 'fr')
    open_box(K, x + w / 2, x + w / 2 + 0.26, 0.0, h, -0.02, 0.12, frame, 'fl')
    nv = 5
    lw = w + 0.52
    for i in range(nv):
        a_ = x - lw / 2 + lw * i / nv
        b_ = x - lw / 2 + lw * (i + 1) / nv
        open_box(K, a_, b_, h, h + 0.42, -0.02, 0.13, BS if i % 2 == 0 else MARB, 'ftb')
    if tymp:
        rs = h + 0.5
        arch_frame(K, x, rs, w, 0.22, -0.02, 0.1, BS, MARB, n=6)
        tp = opening_poly('pointed', w, _apex('pointed', w), n=6)
        K.quad([(px + x, py + rs, 0.03) for px, py in tp], MARB, tint=(0.92, 0.9, 0.86))
        open_box(K, x - w / 2, x + w / 2, h + 0.42, rs, -0.02, 0.05, FA, 'f')
    K.cyl(x + w * 0.22, 0.08, 0.07, h * 0.5 - 0.05, h * 0.5 + 0.05, 6, BRASS, solid=False)
    if step:
        open_box(K, x - w / 2 - 0.35, x + w / 2 + 0.35, -0.2, 0.16, -0.02, 0.45, FA, 'ftlr')
    if bench:
        for sg in (-1, 1):
            open_box(K, x + sg * (w / 2 + 0.3), x + sg * (w / 2 + 1.3), 0.0, 0.5, -0.02, 0.5, FA, 'ftlr')


def mashrabiya(K, x, y, w, h, d=0.55, roof=True):
    """Projecting timber oriel with lattice front and sides, on corbels, with a small board canopy."""
    tn = (0.55, 0.43, 0.33)
    with K.cls_as(DECOR):
        K.quad([(x - w / 2, y, 0.02), (x + w / 2, y, 0.02), (x + w / 2, y + h, 0.02), (x - w / 2, y + h, 0.02)], VOID)
        open_box(K, x - w / 2 - 0.08, x + w / 2 + 0.08, y - 0.18, y, -0.02, d + 0.06, WOOD, 'ftblr', tint=tn)
        for k in range(3):
            xx = x - w / 2 + 0.15 + (w - 0.3) * k / 2
            open_box(K, xx - 0.07, xx + 0.07, y - 0.75 + k * 0, y - 0.18, -0.02, d * 0.85, TIM, 'fblr', tint=tn)
        lattice(K, x, y, w, h, z=d, cell=0.2)
        for sg in (-1, 1):
            with K.at(x + sg * (w / 2), 0, d / 2, sg * PI / 2):
                lattice(K, 0, y, d, h, z=0.0, cell=0.2)
            open_box(K, x + sg * w / 2 - 0.05, x + sg * w / 2 + 0.05, y, y + h, 0.0, d + 0.05, WOOD, 'ftlr', tint=tn)
        if roof:
            K.hexa([(x - w / 2 - 0.2, y + h, -0.02), (x + w / 2 + 0.2, y + h, -0.02), (x + w / 2 + 0.2, y + h, d + 0.28), (x - w / 2 - 0.2, y + h, d + 0.28)],
                   [(x - w / 2 - 0.2, y + h + 0.42, -0.02), (x + w / 2 + 0.2, y + h + 0.42, -0.02), (x + w / 2 + 0.2, y + h + 0.1, d + 0.28), (x - w / 2 - 0.2, y + h + 0.1, d + 0.28)],
                   WOOD, solid=False, tint=tn)


def grille_window(K, x, y, w=0.6, h=0.9, frame=FA):
    """Small window with an iron grille (ground floor street windows)."""
    K.quad([(x - w / 2, y, 0.02), (x + w / 2, y, 0.02), (x + w / 2, y + h, 0.02), (x - w / 2, y + h, 0.02)], VOID)
    open_box(K, x - w / 2 - 0.15, x + w / 2 + 0.15, y - 0.12, y, -0.02, 0.12, frame, 'ftb')
    open_box(K, x - w / 2 - 0.15, x + w / 2 + 0.15, y + h, y + h + 0.16, -0.02, 0.12, frame, 'ftb')
    for i in range(1, 4):
        xx = x - w / 2 + w * i / 4
        open_box(K, xx - 0.018, xx + 0.018, y, y + h, 0.02, 0.06, IRON, 'flr')
    for j in range(1, 3):
        yy = y + h * j / 3
        open_box(K, x - w / 2, x + w / 2, yy - 0.018, yy + 0.018, 0.02, 0.06, IRON, 'ftb')


def sabil(K, x, w=1.7, h=2.8, bay=True):
    """Public drinking fountain on a street facade. With bay=True a projecting ashlar bay holds a tall
    ablaq-arched recess: marble back, a bronze-grilled window where cups were handed out, a marble
    trough with brass spouts, marble colonnettes and a step; otherwise a plain niche and basin."""
    if not bay:
        niche(K, x, 0.0, w, h, frame=FA, fw=0.22, depth=0.16, back=MARB, shade=(0.9, 0.9, 0.88), sill=False)
        open_box(K, x - w / 2 - 0.45, x + w / 2 + 0.45, h + 0.15, h + 0.45, -0.02, 0.2, FA, 'ftb')
        with K.cls_as(DECOR):
            K.block(x - w / 2 + 0.05, x + w / 2 - 0.05, 0.0, 0.75, 0.0, 0.55, MARB, solid=False)
            K.block(x - w / 2 + 0.15, x + w / 2 - 0.15, 0.7, 0.72, 0.08, 0.47, WATER, solid=False)
            K.beam((x, 1.35, 0.02), (x, 1.25, 0.3), 0.07, 0.07, BRASS, solid=False)
        return
    B, pj, top = w + 1.3, 0.36, h + 0.55
    K.block(x - B / 2, x + B / 2, 0.0, top, -0.05, pj, FA)
    with K.at(0, 0, pj):
        ap = _apex('pointed', w)
        sp = h - ap
        K.quad([(px + x, py + 0.12, 0.012) for px, py in opening_poly('pointed', w, h - 0.12, n=8)], MARB, tint=(0.86, 0.85, 0.82))
        arch_frame(K, x, sp, w, 0.26, -0.02, 0.1, FA, BS, n=8)
        arch_frame(K, x, sp, w + 0.52, 0.08, -0.02, 0.05, FA, n=8)
        open_box(K, x - w / 2 - 0.26, x - w / 2, 0.0, sp, -0.02, 0.1, FA, 'fr')
        open_box(K, x + w / 2, x + w / 2 + 0.26, 0.0, sp, -0.02, 0.1, FA, 'fl')
        ablaq(K, x - B / 2, x + B / 2, top - 0.5, 2, h=0.2, z=0.0)
        open_box(K, x - B / 2 - 0.08, x + B / 2 + 0.08, top - 0.08, top + 0.12, -0.4, 0.1, FA, 'ftblr')
        for sg in (-1, 1):
            star_panel(K, x + sg * (w / 2 + 0.42), h - 0.35, 0.36, z=0.02)
        # the grilled window and its bronze grille
        gw, gy, gh = w * 0.62, 1.15, sp - 0.95
        K.quad([(x - gw / 2, gy, 0.02), (x + gw / 2, gy, 0.02), (x + gw / 2, gy + gh, 0.02), (x - gw / 2, gy + gh, 0.02)], VOID)
        for i in range(1, 5):
            xx = x - gw / 2 + gw * i / 5
            open_box(K, xx - 0.02, xx + 0.02, gy, gy + gh, 0.02, 0.07, BRASS, 'flr', tint=(0.55, 0.45, 0.32))
        for j in range(1, 4):
            yy = gy + gh * j / 4
            open_box(K, x - gw / 2, x + gw / 2, yy - 0.02, yy + 0.02, 0.02, 0.07, BRASS, 'ftb', tint=(0.55, 0.45, 0.32))
        open_box(K, x - gw / 2 - 0.1, x + gw / 2 + 0.1, gy - 0.1, gy, -0.02, 0.12, MARB, 'ft')
        with K.cls_as(DECOR):
            for sg in (-1, 1):
                K.cyl(x + sg * (w / 2 - 0.07), 0.08, 0.07, 0.0, sp, 8, MARB, solid=False)
                K.box(x + sg * (w / 2 - 0.07), sp - 0.12, 0.08, 0.2, 0.12, 0.2, MARB, solid=False)
            K.block(x - w / 2 + 0.1, x + w / 2 - 0.1, 0.0, 0.8, -0.05, 0.55, MARB, solid=False)
            K.block(x - w / 2 + 0.2, x + w / 2 - 0.2, 0.74, 0.77, 0.05, 0.45, WATER, solid=False)
            for sg in (-1, 1):
                K.beam((x + sg * 0.3, 1.05, 0.02), (x + sg * 0.3, 0.92, 0.32), 0.06, 0.06, BRASS, solid=False)
                K.cyl(x + sg * 0.6, 0.45, 0.06, 0.8, 0.92, 8, BRASS, solid=False)
            K.block(x - B / 2 - 0.15, x + B / 2 + 0.15, 0.0, 0.14, -0.05, 0.4, FA, solid=False)


def iwan(K, w, d, h, span, spring, ring_w=0.55, layer=FA, ring_a=MARB, ring_b=BS, back='window', pishtaq=True, floor=0.35):
    """Iwan in the current frame: a vaulted hall open on its front (plane z = 0, facing +z), d deep,
    pointed vault of this span springing at `spring`, solid masonry up to h, ablaq front ring."""
    arch_wall(K, -w / 2, w / 2, h, 0.0, span, spring, -d + 0.45, -0.6, layer, ring_layer=layer, n=10, ring=ring_w * 0.8)
    arch_wall(K, -w / 2, w / 2, h, 0.0, span, spring, -0.6, 0.0, layer, ring_layer=ring_a, ring_b=ring_b, n=12, ring=ring_w)
    arch_frame(K, 0.0, spring, span + 2 * ring_w, 0.16, -0.02, 0.07, FA, n=8)
    K.block(-w / 2, w / 2, 0.0, h, -d, -d + 0.45, layer)
    if floor > 0:
        K.block(-span / 2, span / 2, 0.0, floor, -d + 0.45, 0.0, MARB, solid=False)
    with K.at(0, 0, -d + 0.45):
        if back == 'window':
            niche(K, 0, 1.0 + floor, min(1.2, span * 0.3), min(2.4, spring * 0.6), back=VOID, shade=(1, 1, 1))
            lattice(K, 0, 1.0 + floor, min(1.2, span * 0.3), min(2.4, spring * 0.6), z=0.06, kind='pointed')
        elif back == 'door':
            house_door(K, 0, 1.2, 2.4, step=False)
        elif back == 'niche':
            niche(K, 0, floor, min(1.4, span * 0.32), min(3.0, spring * 0.8), back=MARB, shade=(0.75, 0.74, 0.72), fw=0.2)
        # marble dado
        for sg in (-1, 1):
            open_box(K, sg * span / 2 - (0 if sg > 0 else -0.0) - sg * min(1.6, span * 0.3), sg * span / 2, floor, floor + 1.1, 0.0, 0.03, MARB, 'f')
    if pishtaq:
        hw = span / 2 + ring_w + 0.4
        top = min(h - 0.3, spring + _apex('pointed', span) + ring_w + 0.9)
        open_box(K, -hw - 0.2, -hw, 0.0, top, -0.02, 0.09, FA, 'flr')
        open_box(K, hw, hw + 0.2, 0.0, top, -0.02, 0.09, FA, 'flr')
        open_box(K, -hw - 0.2, hw + 0.2, top, top + 0.22, -0.02, 0.1, FA, 'ftb')


def arcade(K, x0, x1, n, h, spring, span_frac=0.68, depth=2.2, layer=FA, ring_a=FA, ring_b=BS, roof=LR, back_layer=None,
           doors=(), par=True, stepped=True, ring_w=0.3):
    """Riwaq: arcade of n pointed arches along local x (outer face z = 0), a covered walk `depth`
    deep with a flat roof, and a back wall at z = -depth (doors on the listed bay indices)."""
    bw = (x1 - x0) / n
    span = bw * span_frac
    for i in range(n):
        xa = x0 + bw * i
        arch_wall(K, xa, xa + bw, h, xa + bw / 2, span, spring, -0.55, 0.0, layer, ring_layer=ring_a, ring_b=ring_b, n=8, ring=ring_w)
    K.block(x0, x1, h - 0.35, h, -depth, -0.55, roof)
    K.block(x0 - 0.05, x1 + 0.05, -0.3, 0.12, -depth, 0.15, FL, solid=False)
    if par:
        parapet(K, x1 - x0, h, 0.6, 0.28, layer, FA, stepped)
    K.frame('flat', c=((x0 + x1) / 2, h - 0.35, -depth / 2), sx=x1 - x0, sz=depth)
    if back_layer is not None:
        K.block(x0, x1, 0.0, h - 0.35, -depth - 0.4, -depth, back_layer)
    with K.at(0, 0, -depth):
        for i in doors:
            house_door(K, x0 + bw * (i + 0.5), 1.1, 2.2, step=False, tymp=False)


def chahar_bagh(K, x, z, sx, sz, path=1.1, pool=True, trees=True):
    """Quartered garden: four sunken beds divided by paved paths, a basin at the crossing."""
    with K.at(x, 0, z):
        paving(K, -sx / 2, sx / 2, -path / 2, path / 2, FL)
        paving(K, -path / 2, path / 2, -sz / 2, sz / 2, FL)
        bx, bz = (sx - path) / 2, (sz - path) / 2
        for cx in (-1, 1):
            for cz in (-1, 1):
                P.garden_bed(K, cx * (path / 2 + bx / 2), cz * (path / 2 + bz / 2), bx - 0.4, bz - 0.4, kind='herb' if (cx * cz) > 0 else 'veg')
        if pool:
            basin(K, 0, 0, min(0.95, path * 0.9), h=0.45)


def ay_palm(K, x, z, h=9.0, lean=(0.4, 0.2), seed=0, crown=1.0):
    """Date palm: knobbly leaning trunk of old leaf bases, a skirt of dead fronds, three tiers of
    arching pinnate fronds (V-folded strips that taper and droop) and hanging date clusters."""
    rng = np.random.default_rng(int(abs(x * 13.1 + z * 7.7)) + seed)
    tr = (0.5, 0.4, 0.3)

    def trunk(t):
        return (x + lean[0] * t * t, h * t, z + lean[1] * t * t)
    with K.cls_as(FOLIAGE):
        n = 7
        prev = (x, -0.2, z)
        for i in range(1, n + 1):
            p = trunk(i / n)
            r = 0.27 - 0.07 * i / n
            K.beam(prev, p, r * 2, r * 2, TIM, solid=False, tint=tr)
            prev = p
        for i in range(3, 15):
            t = i / 15.0
            c = trunk(t)
            d = trunk(t + 0.02)
            r = 0.3 - 0.07 * t
            K.beam(c, d, r * 2.1, r * 2.1, TIM, solid=False, tint=(0.56, 0.45, 0.34))
        top = trunk(1.0)
        # dead fronds hanging against the trunk
        for i in range(7):
            a = 2 * PI * i / 7 + rng.uniform(-0.3, 0.3)
            dx, dz = math.cos(a), math.sin(a)
            p0 = (top[0] + dx * 0.25, top[1] - 0.3, top[2] + dz * 0.25)
            p1 = (top[0] + dx * 0.75, top[1] - 1.8 - rng.uniform(0, 0.6), top[2] + dz * 0.75)
            sx, sz = -dz * 0.2, dx * 0.2
            K.quad([(p0[0] - sx, p0[1], p0[2] - sz), (p0[0] + sx, p0[1], p0[2] + sz), (p1[0] + sx * 0.4, p1[1], p1[2] + sz * 0.4),
                    (p1[0] - sx * 0.4, p1[1], p1[2] - sz * 0.4)], L['Straw'], two_sided=True, sway=0.2, tint=(0.62, 0.5, 0.36))
        # green fronds: (count, rise angle, length)
        for tier, (cnt, ang, ln) in enumerate(((5, 1.05, 2.8 * crown), (7, 0.45, 3.4 * crown), (6, -0.1, 3.3 * crown))):
            for i in range(cnt):
                a = 2 * PI * (i + 0.5 * tier) / cnt + rng.uniform(-0.2, 0.2)
                dx, dz = math.cos(a), math.sin(a)
                el = ang + rng.uniform(-0.15, 0.15)
                L_ = ln * rng.uniform(0.85, 1.1)
                pts = []
                for k in range(5):
                    t = k / 4.0
                    hd = 0.1 + L_ * math.cos(el) * t + L_ * 0.18 * t * t
                    hy = L_ * math.sin(el) * t - 0.6 * L_ * t * t
                    pts.append((top[0] + dx * hd, top[1] + 0.1 + hy, top[2] + dz * hd))
                wid = (0.08, 0.42, 0.5, 0.36, 0.04)
                for k in range(4):
                    a0, a1 = pts[k], pts[k + 1]
                    w0, w1 = wid[k], wid[k + 1]
                    for sg in (-1, 1):
                        e0 = (a0[0] - dz * w0 * sg, a0[1] - w0 * 0.35, a0[2] + dx * w0 * sg)
                        e1 = (a1[0] - dz * w1 * sg, a1[1] - w1 * 0.35, a1[2] + dx * w1 * sg)
                        K.quad([a0, a1, e1, e0], L['Leaf'], two_sided=True, sway=0.7,
                               tint=(0.66 + 0.06 * tier, 0.74, 0.44) if tier < 2 else (0.72, 0.72, 0.44))
        # date clusters
        for i in range(3):
            a = 2 * PI * i / 3 + 0.4
            K.blob(top[0] + math.cos(a) * 0.55, top[1] - 0.55, top[2] + math.sin(a) * 0.55, 0.22, 0.32, 0.22, L['Straw'], n=6,
                   rough=0.3, sway=0.2, tint=(0.95, 0.6, 0.25))


# =============================================================================================
# Emir's Citadel: Ayyubid citadel (Aleppo / Damascus / Ajloun / Bosra) - a compact enclosure of
# massive bossage towers on a dressed talus, a projecting gate block with a muqarnas portal and box
# machicolations, a great tower, and inside a court with a domed mosque, an iwan hall and a basin.
# =============================================================================================
def emirs_fort(K):
    TH, TB = 4.5, 0.85
    # --- court paving and the approach --------------------------------------------------------
    paving(K, -9.6, 9.6, -8.6, 3.1)
    paving(K, -2.7, 2.7, 11.0, 12.0, FL, tint=(0.92, 0.9, 0.86))
    # --- great tower (rear left) ---------------------------------------------------------------
    gs, gh = 9.6, 25.5
    gx, gz = -13 + TB + gs / 2, -12 + TB + gs / 2
    ay_tower(K, gx, gz, gs, gh, talus_h=TH, batter=TB, niche_rows=((6.2, 3, 3.6), (12.6, 3, 3.4)), courses=(11.6, 18.2),
             windows={'front': [(-2.2, 19.0, 1.0, 2.2), (2.2, 19.0, 1.0, 2.2)], 'right': [(-2.2, 19.0, 1.0, 2.2), (2.2, 19.0, 1.0, 2.2)]},
             hut=True)
    with K.at(gx, 0, gz):
        P.flag(K, gs / 2 - 1.3, gh, gs / 2 - 1.3, h=7.0, w=2.8)
        with side(K, 'right', gs, gs):
            banner(K, 0, 16.6, 0.2, w=1.6, h=4.4)
        with side(K, 'front', gs, gs):
            banner(K, 0, 16.6, 0.2, w=1.6, h=4.4)
    # --- rear right tower -----------------------------------------------------------------------
    rs, rh = 7.0, 18.5
    rx, rz = 13 - TB - rs / 2, -12 + TB + rs / 2
    ay_tower(K, rx, rz, rs, rh, talus_h=TH, batter=TB, niche_rows=((6.2, 2, 3.4), (11.6, 2, 3.2)), courses=(10.8,), hut=True)
    # --- front towers ---------------------------------------------------------------------------
    fs, fh = 6.6, 16.0
    fz = 4.6
    for sgn in (-1, 1):
        fx = sgn * (13 - TB - fs / 2)
        ay_tower(K, fx, fz, fs, fh, talus_h=TH, batter=TB, niche_rows=((6.0, 2, 3.4), (10.8, 2, 3.0)), courses=(10.0,),
                 machic=('front', 'right' if sgn > 0 else 'left'))
        with K.at(fx, 0, fz):
            with side(K, 'front', fs, fs):
                banner(K, 0, 8.6, 0.2, w=1.4, h=4.0)
    # --- curtains ---------------------------------------------------------------------------------
    ch, ct = 12.0, 2.6
    xo = 13 - TB - ct / 2
    ay_curtain(K, xo, fz - fs / 2 + 0.05, xo, rz + rs / 2 - 0.05, ch, ct, talus_h=TH, batter=TB)
    ay_curtain(K, -xo, gz + gs / 2 - 0.05, -xo, fz - fs / 2 + 0.05, ch, ct, talus_h=TH, batter=TB, niches=False)
    zo = -12 + TB + ct / 2
    ay_curtain(K, rx - rs / 2 + 0.05, zo, gx + gs / 2 - 0.05, zo, ch, ct, talus_h=TH, batter=TB)
    gw = 9.2
    for sgn in (-1, 1):
        a = sgn * (gw / 2 - 0.1)
        b = sgn * (13 - TB - fs + 0.05)
        if sgn > 0:
            ay_curtain(K, a, 4.2, b, 4.2, ch, ct, talus_h=TH, batter=TB, niches=False)
        else:
            ay_curtain(K, b, 4.2, a, 4.2, ch, ct, talus_h=TH, batter=TB, niches=False)
    # --- gate block -------------------------------------------------------------------------------
    gb_h = 15.5
    z_back, z_front = 3.0, 11.0
    D = 1.7
    zc = z_front - D
    dw, dh = 2.5, 3.6
    for sgn in (-1, 1):
        xi, xo2 = sgn * gw / 2, sgn * (gw / 2 + TB)
        K.hexa([(xi, 0, z_back), (xi, 0, z_front + TB), (xo2, 0, z_front + TB), (xo2, 0, z_back)],
               [(xi, TH, z_back), (xi, TH, z_front), (xi + sgn * 0.01, TH, z_front), (xi + sgn * 0.01, TH, z_back)], FA)
        K.block(min(xi, xo2) - 0.1, max(xi, xo2) + 0.1, -1.2, 0.0, z_back, z_front + TB + 0.1, FA)
    wall_with_door(K, -gw / 2, gw / 2, 0.0, gb_h, z_back, zc, 0.0, dw, dh, W, top_layer=ST['walk'])
    K.mass_rect(0, (z_back + z_front) / 2, gw + 2 * TB, z_front - z_back + TB, 0, gb_h + 2.9)
    with K.at(0, 0, z_front):
        top = 12.4
        portal(K, 0.0, D, 4.3, 7.4, top, -gw / 2, gw / 2, door_w=dw, door_h=dh, tiers=6, passage=3.4, ablaq_back=False, wall=FA)
        # plinth of the pishtaq
        K.block(-gw / 2 - 0.05, -2.95, -0.3, 0.75, -0.05, 0.25, FA, solid=False)
        K.block(2.95, gw / 2 + 0.05, -0.3, 0.75, -0.05, 0.25, FA, solid=False)
        K.block(-gw / 2, gw / 2, top, gb_h, -D, 0.0, FA)
        course(K, -gw / 2, gw / 2, top, FA, h=0.3, proj=0.14)
        ablaq(K, -gw / 2, gw / 2, top + 0.3, 3, h=0.42, proj=0.04)
        ablaq(K, -gw / 2, -3.2, 4.6, 3, h=0.42, proj=0.04)
        ablaq(K, 3.2, gw / 2, 4.6, 3, h=0.42, proj=0.04)
        merlons(K, gw, gb_h, t=0.6)
        box_machicolation(K, 0, gb_h - 0.15, ST, w=3.0, d=1.1, h=2.3)
        for sgn in (-1, 1):
            niche(K, sgn * 3.9, 6.4, 0.6, 3.2, slit_h=1.4, fw=0.12, back=FA)
            banner(K, sgn * 3.75, 13.6, 0.2, w=1.0, h=3.4)
        K.block(-2.4, 2.4, -0.25, 0.12, 0.0, 0.7, FA, solid=False)
    zm = (z_back + z_front) / 2
    with K.at(0, 0, zm):
        for sgn, w in ((1, 'right'), (-1, 'left')):
            with side(K, w, gw, z_front - z_back):
                off = -sgn * 2.4
                course(K, -(z_front - z_back) / 2, (z_front - z_back) / 2, TH - 0.05, FA, h=0.34, proj=0.18)
                merlons(K, z_front - z_back, gb_h, t=0.6)
                niche(K, off, 6.0, 0.9, 3.4, slit_h=1.5)
                niche(K, off, 11.2, 0.9, 3.2, slit_h=1.5)
                box_machicolation(K, off, gb_h - 0.15, ST, w=2.2, d=0.9, h=2.3)
        with side(K, 'back', gw, z_front - z_back):
            K.block(-gw / 2, gw / 2, gb_h, gb_h + 1.0, -0.45, 0, W)
            course(K, -gw / 2, gw / 2, gb_h + 1.0, FA, h=0.12, proj=0.05)
            door(K, -2.3, 1.9, 3.3, 'pointed', frame=FA, ring=0.36, ablaq=BS)
            lattice_window(K, 1.8, 7.6, 1.0, 1.6, box=True)
            lattice_window(K, 1.8, 11.0, 1.0, 1.6, box=True)
            lattice_window(K, -2.3, 11.0, 1.0, 1.6, box=True)
    # --- mosque in the court (rear) ---------------------------------------------------------------
    mx0, mx1, mz0, mz1, mh = -1.55, 4.2, -8.55, -3.3, 7.0
    mcx, mcz = (mx0 + mx1) / 2, (mz0 + mz1) / 2
    msx, msz = mx1 - mx0, mz1 - mz0
    K.block(mx0, mx1, 0.0, mh, mz0, mz1, FA, top_layer=LR)
    K.mass_rect(mcx, mcz, msx, msz, 0, mh)
    with K.at(mcx, 0, mcz):
        for w, width in sides(K, msx, msz, ('front', 'right', 'left')):
            course(K, -width / 2, width / 2, mh - 0.5, FA, h=0.2, proj=0.08)
            parapet(K, width, mh, 0.7, 0.3, FA, FA, stepped=True)
            if w == 'front':
                ablaq(K, -width / 2, width / 2, 0.3, 2, h=0.35)
                door(K, 0.0, 1.4, 2.7, 'pointed', frame=FA, ring=0.32, ablaq=BS)
                for sx in (-1.95, 1.95):
                    niche(K, sx, 1.35, 0.85, 1.7, back=VOID, shade=(1, 1, 1), sill=True)
                    lattice(K, sx, 1.35, 0.85, 1.7, z=0.06, kind='pointed')
                star_panel(K, 0.0, 5.0, 0.8, z=0.03)
                for sx in (-1.95, 1.95):
                    niche(K, sx, 4.6, 0.7, 1.6, back=VOID, shade=(1, 1, 1))
                    lattice(K, sx, 4.6, 0.7, 1.6, z=0.06, kind='pointed')
        K.frame('flat', c=(0, mh - 0.3, 0), sx=msx, sz=msz)
    # raised dome chamber (qubba) over the mihrab bay
    qs, qh = 4.9, 11.0
    K.box(mcx, mh - 0.3, mcz - 0.1, qs, qh - mh + 0.3, qs, FA, top_layer=LR)
    with K.at(mcx, 0, mcz - 0.1):
        for w, width in sides(K, qs, qs):
            course(K, -width / 2, width / 2, qh - 0.35, FA, h=0.24, proj=0.1)
            ablaq(K, -width / 2, width / 2, mh + 0.6, 2, h=0.32)
            for sxw in (-1.2, 1.2):
                niche(K, sxw, mh + 1.4, 0.55, 1.3, back=VOID, shade=(1, 1, 1), sill=False)
                lattice(K, sxw, mh + 1.4, 0.55, 1.3, z=0.05, kind='pointed', cell=0.18)
    palace_dome(K, mcx, mcz - 0.1, 2.0, qh, layer=FA, drum=1.8, windows=8)
    with K.at(mcx, 0, mz1 + 1.6):
        pw = msx
        for i in range(3):
            xa = -pw / 2 + pw * i / 3
            xb = -pw / 2 + pw * (i + 1) / 3
            arch_wall(K, xa, xb, 4.2, (xa + xb) / 2, 1.15, 2.0, -0.2, 0.35, FA, ring_layer=FA, ring_b=BS, ring=0.26, n=8)
        K.block(-pw / 2, pw / 2, 4.2, 4.5, -1.6, 0.4, LR)
        with K.at(0, 0, 0.4):
            parapet(K, pw, 4.5, 0.5, 0.25, FA, FA, stepped=True)
        K.frame('flat', c=(0, 4.2, -0.6), sx=pw, sz=2.0)
    # --- minaret of the citadel mosque (right of the court, against the rear tower) ----------------
    minaret(K, 6.45, -2.75, s=2.5, shaft=23.5, stages=(0.0, 6.0, 11.5, 17.5))
    # --- lean-to stores along the right curtain -------------------------------------------------
    with K.at(8.6, 0, -1.4, -PI / 2):
        shelter(K, -1.8, 1.8, -0.9, 0.9, h=3.0)
    P.jars(K, 8.4, -0.4, n=4)
    P.sacks(K, 8.6, 0.0, n=3, yaw=PI / 2)
    # --- court life ------------------------------------------------------------------------------
    basin(K, 1.3, 0.6, 1.1)
    ay_palm(K, -0.9, 2.1, h=10.5, lean=(0.5, -0.3))
    P.citrus(K, 3.9, -0.6, h=3.0, r=1.0)
    P.jars(K, -7.6, -0.25, n=3)
    P.sacks(K, -4.6, -0.1, n=3, yaw=0.0)
    P.barrel(K, -3.3, 0.0)
    P.trough(K, 4.6, 2.2, length=1.6, yaw=0.0)
    # --- outside the walls -------------------------------------------------------------------------
    P.bush(K, 9.6, 10.9, r=0.8)
    P.bush(K, 11.2, 10.4, r=0.6)
    P.jars(K, 6.2, 10.6, n=3)
    P.sacks(K, -6.8, 10.8, n=4, yaw=-0.2)
    P.cart(K, -10.2, 10.0, yaw=1.45, load='stone')


# =============================================================================================
# Fountain House: Damascene courtyard house - plain rendered street walls on a stone socle, a
# street sabil, a bent entrance, a projecting lattice oriel, flat terraces; inside, a paved court
# with a basin, citrus trees and an iwan.
# =============================================================================================
def fountain_house(K):
    front = (-6.5, 6.5, 3.2, 5.5)
    left = (-6.5, -3.9, -2.5, 3.2)
    right = (5.1, 6.5, -2.5, 3.2)
    # court paving: pale limestone with basalt borders
    paving(K, -3.9, 3.9, -2.5, 3.2, FL, tint=(1.02, 1.0, 0.96))
    with K.cls_as(DECOR):
        for x0, x1, z0, z1 in ((-3.9, 3.9, -2.5, -2.2), (-3.9, 3.9, 2.9, 3.2), (-3.9, -3.6, -2.5, 3.2), (3.6, 3.9, -2.5, 3.2)):
            K.block(x0, x1, -0.2, 0.09, z0, z1, BS, solid=False)
    # --- street range: stone-socled ground floor, upper floor oversailing the street on joists ----
    range_block(K, front, 3.6, FA, None, 0, par=(), mass=False)
    up = (-6.5, 6.5, 3.2, 5.95)
    range_block(K, up, 7.0, LR, None, 0, par_h=0.8, y0=3.6, mass=False)
    K.mass_rect(0, 4.35, 13.0, 2.75, 0, 7.8)
    with face(K, front, 'front') as wd:
        house_door(K, -4.3, 1.2, 2.3, bench=True)
        ablaq(K, -wd / 2, wd / 2, 2.94, 2, h=0.2)
        sabil(K, 0.6, 1.6, 2.75)
        grille_window(K, 3.6, 1.9, 0.7, 0.9)
        grille_window(K, -2.0, 2.1, 0.5, 0.7)
        with K.cls_as(DECOR):
            for i in range(17):
                xx = -wd / 2 + 0.3 + (wd - 0.6) * i / 16
                open_box(K, xx - 0.07, xx + 0.07, 3.38, 3.6, -0.02, 0.5, TIM, 'fblr', tint=(0.5, 0.4, 0.32))
    with face(K, up, 'front') as wd:
        mashrabiya(K, 3.2, 4.1, 2.6, 1.9, d=0.24)
        lattice_window(K, -3.4, 4.5, 0.8, 1.2, box=True)
        lattice_window(K, -0.4, 4.6, 0.7, 1.0, box=False)
        with K.cls_as(DECOR):
            for i in range(14):
                xx = -wd / 2 + 0.4 + (wd - 0.8) * i / 13
                open_box(K, xx - 0.07, xx + 0.07, 6.45, 6.62, 0.0, 0.28, TIM, 'ftblr', tint=(0.5, 0.4, 0.32))
    with face(K, front, 'back') as wd:
        for xx in (-3.0, 0.0, 3.0):
            lattice_window(K, xx, 4.4, 0.9, 1.4, box=False)
        house_door(K, 0.0, 1.1, 2.2, step=False)
        grille_window(K, -2.6, 1.3, 0.8, 1.0)
        grille_window(K, 2.6, 1.3, 0.8, 1.0)
    # roof room (summer bedroom) on the street range
    rr = (-6.2, -3.6, 3.4, 5.6)
    range_block(K, rr, 9.4, LR, None, 0, par_h=0.35, y0=7.0, mass=False)
    with face(K, rr, 'right'):
        house_door(K, 0.0, 0.8, 1.8, step=False, tymp=False, plain=True)
    with face(K, rr, 'front'):
        grille_window(K, 0.0, 8.0, 0.5, 0.6)
    for w in ('left', 'right'):
        with face(K, up, w) as wd:
            grille_window(K, 0.0, 4.6, 0.5, 0.7)
    # --- back range with the iwan (the summer hall) ------------------------------------------
    bl, br = (-6.5, -2.45, -6.0, -2.5), (2.45, 6.5, -6.0, -2.5)
    range_block(K, bl, 8.4, LR, FA, 1.1, par_h=0.8, par=('front', 'back', 'left'))
    range_block(K, br, 8.4, LR, FA, 1.1, par_h=0.8, par=('front', 'right', 'back'))
    K.block(-2.45, 2.45, -1.0, 0.06, -6.0, -2.5, FA)
    K.mass_rect(0, -4.25, 4.9, 3.5, 0, 9.2)
    with K.at(0, 0, -2.5):
        iwan(K, 4.9, 3.5, 8.4, 3.0, 2.9, ring_w=0.45, back='niche', pishtaq=False)
        open_box(K, -2.45, 2.45, 0.0, 1.1, -0.02, 0.04, FA, 'ft')
        ablaq(K, -2.45, 2.45, 6.1, 3, h=0.34)
        parapet(K, 4.9, 8.4, 0.8, 0.3, LR, FA)
        for sg in (-1, 1):
            lattice_window(K, sg * 4.3, 4.9, 1.0, 1.5, box=True)
            house_door(K, sg * 4.3, 1.0, 2.2, step=False, tymp=False)
    with K.at(0, 0, -6.0, PI):
        parapet(K, 4.9, 8.4, 0.8, 0.3, LR, FA)
    K.frame('flat', c=(0, 8.1, -4.25), sx=4.9, sz=3.5)
    for bx, w in ((bl, 'left'), (br, 'right'), (bl, 'back'), (br, 'back')):
        with face(K, bx, w) as wd:
            grille_window(K, 0.0, 5.6, 0.5, 0.7)
    # --- side ranges -------------------------------------------------------------------------
    range_block(K, left, 4.3, LR, FA, 1.0, par_h=0.9, par=('front', 'right', 'left'), stepped=False)
    with face(K, left, 'right'):
        house_door(K, -1.2, 1.0, 2.1, step=False, tymp=False)
        lattice_window(K, 1.4, 1.3, 1.0, 1.4, box=True)
    range_block(K, right, 3.6, LR, FA, 1.0, par=(), mass=False)
    upper = (3.9, 6.5, -2.5, 3.2)
    K.block(upper[0], upper[1], 3.6, 7.0, upper[2], upper[3], LR, top_layer=LR)
    K.mass_rect(5.2, 0.35, 2.6, 5.7, 0, 7.8)
    K.frame('flat', c=(5.2, 6.7, 0.35), sx=2.6, sz=5.7)
    for w in ('front', 'right', 'left'):
        with face(K, upper, w) as wd:
            parapet(K, wd, 7.0, 0.8, 0.3, LR, FA)
    with face(K, upper, 'left'):
        arcade(K, -2.85, 2.85, 2, 3.6, 1.65, span_frac=0.72, depth=1.2, par=False, ring_w=0.24)
        open_box(K, -2.85, 2.85, 3.6, 3.78, -0.02, 0.1, FA, 'ftb')
        for xx in (-1.4, 1.4):
            lattice_window(K, xx, 4.4, 0.8, 1.3, box=False)
    with face(K, right, 'left'):
        house_door(K, 0.0, 1.0, 2.2, step=False, tymp=False)
    with face(K, upper, 'right'):
        grille_window(K, 0.0, 4.6, 0.5, 0.7)
    # --- roofs: a summer pergola, jars, a ladder -------------------------------------------------
    with K.cls_as(DECOR):
        for xx in (4.3, 6.1):
            for zz in (-2.2, 0.4, 2.9):
                K.beam((xx, 7.0, zz), (xx, 9.0, zz), 0.12, 0.12, TIM, solid=False)
        for zz in (-2.2, 0.4, 2.9):
            K.beam((4.1, 9.0, zz), (6.3, 9.0, zz), 0.12, 0.14, TIM, solid=False)
        K.quad([(4.0, 9.12, 3.1), (6.4, 9.12, 3.1), (6.4, 9.12, -2.4), (4.0, 9.12, -2.4)][::-1], CAN, two_sided=True, tint=(0.85, 0.76, 0.62))
        for zz in (2.25, 2.75):
            K.beam((-3.2, 0.0, zz), (-3.86, 4.7, zz), 0.08, 0.08, TIM, solid=False)
        for k in range(1, 8):
            yy = k * 0.56
            xx = -3.2 - 0.66 * yy / 4.7
            K.beam((xx, yy, 2.25), (xx, yy, 2.75), 0.05, 0.05, TIM, solid=False)
    P.jars(K, -5.8, -1.6, n=3)
    with K.at(0, 4.3, 0):
        P.jars(K, -5.6, 0.6, n=2)
    with K.at(0, 7.0, 0):
        P.sacks(K, 5.2, -1.2, n=3)
    # --- court life ----------------------------------------------------------------------------
    # vine trellis along the left range
    with K.cls_as(DECOR):
        for zz in (-1.8, 0.4, 2.6):
            K.beam((-2.4, 0.0, zz), (-2.4, 3.3, zz), 0.1, 0.1, TIM, solid=False)
            K.beam((-2.4, 3.3, zz), (-3.9, 3.5, zz), 0.08, 0.08, TIM, solid=False)
        K.beam((-2.4, 3.3, -2.0), (-2.4, 3.3, 2.8), 0.08, 0.08, TIM, solid=False)
    with K.cls_as(FOLIAGE):
        for zz in (-1.4, 0.0, 1.4, 2.5):
            K.blob(-3.1, 3.45, zz, 0.95, 0.32, 0.8, L['Leaf'], n=8, rough=0.3, sway=0.3, tint=(0.52, 0.72, 0.4))
        K.blob(-2.45, 1.6, 0.4, 0.25, 1.5, 0.3, L['Leaf'], n=6, rough=0.3, sway=0.15, tint=(0.5, 0.66, 0.38))
    basin(K, 0.4, 0.4, 1.0, h=0.5)
    for cx, cz in ((-1.3, 2.3), (2.6, 2.0), (2.7, -1.6)):
        with K.cls_as(DECOR):
            K.box(cx, 0.0, cz, 1.0, 0.5, 1.0, FA, solid=False)
        with K.at(0, 0.5, 0):
            P.citrus(K, cx, cz, h=2.8, r=0.9)
    P.jar(K, -1.6, -1.9, h=0.9)
    P.jar(K, 1.2, -2.0, h=1.1)
    # street: a mule's trough, sacks by the door
    P.trough(K, 3.4, 5.85, length=1.5)
    P.sacks(K, -1.6, 5.95, n=2)


# =============================================================================================
# Governor's Diwan: a grand courtyard residence - an ashlar street front with ablaq bands and a
# muqarnas portal, arcaded side ranges, a pool and quartered garden, the great iwan (the diwan)
# and a domed reception hall.
# =============================================================================================
def governors_diwan(K):
    front = (-8.5, 8.5, 4.3, 7.5)
    paving(K, -5.6, 5.6, -2.0, 4.3, FL, tint=(1.0, 0.98, 0.95))
    # --- street range ------------------------------------------------------------------------
    range_block(K, (-8.5, -2.6, 4.3, 7.5), 8.6, FA, None, 0, par_h=0.8, stepped=True, par=('front', 'left', 'back'))
    range_block(K, (2.6, 8.5, 4.3, 7.5), 8.6, FA, None, 0, par_h=0.8, stepped=True, par=('front', 'right', 'back'))
    for box, sgn in (((-8.5, -2.6, 4.3, 7.5), -1), ((2.6, 8.5, 4.3, 7.5), 1)):
        with face(K, box, 'front') as wd:
            ablaq(K, -wd / 2, wd / 2, 0.0, 3, h=0.4)
            ablaq(K, -wd / 2, wd / 2, 7.3, 2, h=0.36)
            course(K, -wd / 2, wd / 2, 3.9, FA, h=0.2, proj=0.1)
            grille_window(K, -sgn * 0.6, 1.6, 0.8, 1.1)
            grille_window(K, sgn * 1.7, 1.6, 0.8, 1.1)
            mashrabiya(K, sgn * 0.6, 4.6, 2.2, 1.9, d=0.22)
        with face(K, box, 'back') as wd:
            for xx in (-1.6, 1.4):
                lattice_window(K, xx, 4.8, 0.9, 1.5, box=False)
            house_door(K, 0.2, 1.0, 2.2, step=False, tymp=False)
        with face(K, box, 'right' if sgn > 0 else 'left'):
            grille_window(K, 0.0, 5.2, 0.6, 0.8)
    # portal block (pishtaq) rising above the street range
    with K.at(0, 0, 7.5):
        K.block(-2.6, 2.6, 0.0, 10.2, -3.2, -1.0, FA, top_layer=FL)
        K.mass_rect(0, -1.6, 5.2, 3.2, 0, 10.8)
        portal(K, 0.0, 1.0, 2.6, 4.3, 8.4, -2.6, 2.6, door_w=1.6, door_h=2.7, tiers=4, doors=False, passage=1.6, ring_w=0.42,
               benches=True, wall=FA)
        K.block(-2.6, 2.6, 8.4, 10.2, -1.0, 0.0, FA)
        ablaq(K, -2.6, 2.6, 8.6, 3, h=0.36)
        parapet(K, 5.2, 10.2, 0.5, 0.3, FA, FA, stepped=True)
        for sg in (-1, 1):
            star_panel(K, sg * 1.9, 6.9, 0.55, z=0.03)
    # --- side arcades (riwaqs) ----------------------------------------------------------------
    for sgn in (-1, 1):
        box = (-8.5, -6.9, -2.0, 4.3) if sgn < 0 else (6.9, 8.5, -2.0, 4.3)
        outer = (-8.5, -5.6, -2.0, 4.3) if sgn < 0 else (5.6, 8.5, -2.0, 4.3)
        range_block(K, box, 5.4, LR, FA, 1.0, par_h=0.7, par=('left',) if sgn < 0 else ('right',), stepped=True, mass=False)
        K.mass_rect(sgn * 7.05, 1.15, 2.9, 6.3, 0, 6.1)
        with face(K, outer, 'right' if sgn < 0 else 'left'):
            arcade(K, -3.15, 3.15, 3, 5.4, 2.1, span_frac=0.66, depth=1.3, par=True, ring_w=0.26, doors=(0, 2))
        with face(K, box, 'left' if sgn < 0 else 'right'):
            grille_window(K, -1.5, 2.8, 0.5, 0.7)
            grille_window(K, 1.5, 2.8, 0.5, 0.7)
    # --- the great iwan (diwan) ---------------------------------------------------------------
    ib = (-4.0, 4.0, -7.5, -2.0)
    K.block(-4.0, 4.0, -1.0, 0.06, -7.5, -2.0, FA)
    K.mass_rect(0, -4.75, 8.0, 5.5, 0, 11.0)
    with K.at(0, 0, -2.0):
        iwan(K, 8.0, 5.5, 11.0, 4.6, 4.4, ring_w=0.6, back='door')
        ablaq(K, -4.0, 4.0, 9.6, 3, h=0.36)
        parapet(K, 8.0, 11.0, 0.6, 0.3, FA, FA, stepped=True)
        for sg in (-1, 1):
            star_panel(K, sg * 3.25, 8.2, 0.6, z=0.03)
    with K.at(0, 0, -4.75):
        for w in ('right', 'left', 'back'):
            with side(K, w, 8.0, 5.5) as wd:
                parapet(K, wd, 11.0, 0.6, 0.3, FA, FA, stepped=True)
                course(K, -wd / 2, wd / 2, 9.6, FA, h=0.2, proj=0.08)
        K.frame('flat', c=(0, 10.7, 0), sx=8.0, sz=5.5)
    # --- domed reception hall (left) and the private wing (right) --------------------------------
    qb = (-8.5, -4.0, -7.5, -2.0)
    range_block(K, qb, 9.0, FA, None, 0, par_h=0.6, stepped=True, par=('front', 'left', 'back'))
    with face(K, qb, 'front') as wd:
        house_door(K, 0.0, 1.2, 2.5, step=True)
        ablaq(K, -wd / 2, wd / 2, 3.6, 2, h=0.34)
        niche(K, 0.0, 4.9, 0.9, 2.2, back=VOID, shade=(1, 1, 1))
        lattice(K, 0.0, 4.9, 0.9, 2.2, z=0.06, kind='pointed')
    with face(K, qb, 'left') as wd:
        for xx in (-1.4, 1.4):
            niche(K, xx, 4.4, 0.8, 1.9, back=VOID, shade=(1, 1, 1))
            lattice(K, xx, 4.4, 0.8, 1.9, z=0.06, kind='pointed')
    palace_dome(K, -6.25, -4.75, 1.85, 9.0, layer=FA, drum=1.3, windows=8)
    pb = (4.0, 8.5, -7.5, -2.0)
    range_block(K, pb, 8.6, LR, FA, 1.0, par_h=0.8, par=('front', 'right', 'back'))
    with face(K, pb, 'front'):
        house_door(K, -0.9, 1.0, 2.2, step=True, tymp=False)
        mashrabiya(K, 0.4, 4.4, 2.4, 1.8, d=0.5)
    with face(K, pb, 'right'):
        for xx in (-1.5, 1.5):
            lattice_window(K, xx, 4.6, 0.8, 1.3, box=True)
    # roof belvedere on the private wing
    with K.cls_as(DECOR):
        for xx in (4.6, 7.9):
            for zz in (-7.0, -4.8):
                K.beam((xx, 8.6, zz), (xx, 10.8, zz), 0.14, 0.14, TIM, solid=False)
        K.quad([(4.3, 10.9, -4.5), (8.2, 10.9, -4.5), (8.2, 10.9, -7.3), (4.3, 10.9, -7.3)], CAN, two_sided=True, tint=(0.86, 0.78, 0.64))
    # --- court: pool, quartered garden, trees ----------------------------------------------------
    pool(K, 0.0, 0.3, 2.2, 3.6, h=0.4)
    with K.cls_as(DECOR):
        K.cyl(0.0, 0.3, 0.1, 0.3, 0.95, 8, MARB, solid=False)
    for cx in (-1, 1):
        for cz in (-1, 1):
            P.garden_bed(K, cx * 3.4, 0.3 + cz * 1.55, 3.4, 2.1, kind='herb' if cx * cz > 0 else 'veg')
    ay_palm(K, -5.2, 3.6, h=9.5, lean=(0.4, -0.3), crown=0.85)
    ay_palm(K, 5.3, 3.5, h=8.5, lean=(-0.3, -0.4), crown=0.85)
    P.citrus(K, -3.3, -1.3, h=3.0, r=0.95)
    P.citrus(K, 3.3, -1.3, h=3.0, r=0.95)
    P.cypress(K, -1.7, 3.8, h=5.5, r=0.55)
    P.cypress(K, 1.7, 3.8, h=5.5, r=0.55)
    P.jars(K, 6.4, 3.4, n=2)
    banner(K, -2.2, 6.0, 7.75, w=0.9, h=2.8)
    banner(K, 2.2, 6.0, 7.75, w=0.9, h=2.8)


# =============================================================================================
# Waterwheel Farm: a Syrian noria (Hama) lifting water from a stone-lined channel into an aqueduct
# on a pointed arcade; a mud-brick farmhouse with a flat roof, a threshing floor, palms and jars.
# =============================================================================================
def waterwheel_farm(K):
    # the leat (stone-lined channel of the river) running along x under the wheel
    zc0, zc1 = -2.75, -0.35
    with K.cls_as(DECOR):
        K.block(-6.5, 6.5, -1.2, 0.3, zc0 - 0.3, zc0, FS, solid=False)
        K.block(-6.5, 6.5, -1.2, 0.3, zc1, zc1 + 0.3, FS, solid=False)
        K.block(-6.5, 6.5, -0.5, -0.12, zc0, zc1, WATER, solid=False, tint=(1, 1, 1))
        K.block(-6.5, 6.5, -1.2, -0.5, zc0, zc1, EARTH, solid=False)
    # noria: wheel plane along x, axle along z (world), dipping into the leat
    r = 4.45
    wx, wz = -1.85, -1.55
    ah = 8.05
    with K.at(wx, -0.5, wz, PI / 2):
        P.noria(K, 0.0, 0.0, r=r, yaw=0.0, node='Wheel')
    ay_ = r + 0.2 - 0.5
    # aqueduct along x behind the wheel, on a pointed arcade, with the head tower carrying the axle
    az = -4.35
    with K.at(0, 0, az):
        K.block(-6.5, 6.5, -1.0, 0.06, -0.9, 0.9, FA)
        K.mass_rect(0, 0, 13.0, 1.8, 0, ah + 0.5)
        x0, x1 = -1.2, 5.2
        n = 3
        bw = (x1 - x0) / n
        for i in range(n):
            xa = x0 + bw * i
            arch_wall(K, xa, xa + bw, ah - 0.4, xa + bw / 2, bw - 0.9, 2.3, -0.75, 0.75, FA, ring_layer=FA, ring_b=BS, n=8, ring=0.38)
        K.block(x0, x1, ah - 0.4, ah, -0.8, 0.8, FA)
        K.block(x0, x1, ah, ah + 0.45, 0.45, 0.8, FA)
        K.block(x0, x1, ah, ah + 0.45, -0.8, -0.45, FA)
        with K.cls_as(DECOR):
            K.block(x0, x1, ah, ah + 0.3, -0.45, 0.45, WATER, solid=False, tint=(1, 1, 1))
        # head tower (axle bearing) and the pier wall continuing to the left
        K.block(-3.0, x0, -1.0, ah + 1.3, -0.9, 0.9, FA)
        K.block(-3.1, x0 + 0.1, ah + 1.3, ah + 1.6, -1.0, 1.0, FA, solid=False)
        K.block(-6.5, -3.0, -1.0, 3.2, -0.7, 0.7, FS)
        # outlet tower dropping water to the fields
        K.block(x1, 6.5, -1.0, ah + 0.8, -0.9, 0.9, FA)
        K.block(x1 - 0.1, 6.5, ah + 0.8, ah + 1.05, -1.0, 1.0, FA, solid=False)
        with K.at(5.85, 0, 0.9):
            niche(K, 0.0, 3.2, 0.5, 1.4, back=VOID, shade=(1, 1, 1))
            with K.cls_as(DECOR):
                K.block(-0.5, 0.5, 0.0, 0.5, 0.0, 0.9, FA, solid=False)
                K.block(-0.4, 0.4, 0.45, 0.48, 0.1, 0.8, WATER, solid=False)
    with K.cls_as(DECOR):
        # axle running into the head tower, and the timber chute from the buckets into the channel
        K.beam((wx, ay_, wz + 1.0), (wx, ay_, az + 0.9), 0.28, 0.28, TIM, solid=False)
        K.beam((wx - 0.9, ay_ - 0.3, wz + 1.0), (wx + 0.9, ay_ - 0.3, wz + 1.0), 0.22, 0.22, TIM, solid=False)
        for sg in (-1, 1):
            K.beam((wx + sg * 0.8, -0.3, wz + 1.0), (wx + sg * 0.2, ay_ - 0.2, wz + 1.0), 0.2, 0.2, TIM, solid=False)
        K.beam((wx + 0.7, 2 * r - 0.55, wz - 0.2), (wx + 1.6, ah + 0.28, az + 0.3), 0.5, 0.14, WOOD, solid=False)
    # --- farmhouse (mud brick, flat roof, an upper room) -----------------------------------------
    hb = (-6.5, -1.4, 1.6, 5.25)
    range_block(K, hb, 3.6, MR, FS, 0.6, par_h=0.6, roof=MR, cap=MR, beams=('front',))
    with face(K, hb, 'front') as wd:
        grille_window(K, 1.2, 1.4, 0.6, 0.7, frame=MR)
        grille_window(K, -1.4, 1.4, 0.6, 0.7, frame=MR)
    with face(K, hb, 'right'):
        grille_window(K, 1.0, 1.5, 0.5, 0.6, frame=MR)
    with face(K, hb, 'back'):
        grille_window(K, 1.4, 1.5, 0.5, 0.6, frame=MR)
        house_door(K, -0.6, 1.0, 2.0, plain=True)
    ub = (-6.5, -4.1, 2.9, 5.25)
    range_block(K, ub, 5.9, MR, None, 0, par_h=0.45, roof=MR, cap=MR, y0=3.6, mass=False)
    with face(K, ub, 'right'):
        house_door(K, 0.0, 0.8, 1.7, step=False, plain=True)
    with K.cls_as(DECOR):
        for xx in (-3.8, -1.7):
            K.beam((xx, 3.6, 2.0), (xx, 5.5, 2.0), 0.1, 0.1, TIM, solid=False)
        K.quad([(-4.1, 5.55, 1.8), (-1.5, 5.55, 1.8), (-1.5, 5.5, 4.0), (-4.1, 5.5, 4.0)], L['Thatch'], two_sided=True, tint=(0.9, 0.8, 0.62))
        # outside stair to the roof
        for k in range(9):
            K.block(-1.4, -0.6, -0.3, 0.4 * (k + 1), 4.95 - 0.36 * (k + 1), 4.95 - 0.36 * k, MR, solid=False, tint=MUD)
    # --- threshing floor, grain, livestock --------------------------------------------------------
    with K.cls_as(DECOR):
        K.cyl(3.4, 2.9, 2.0, -0.2, 0.12, 16, FS, solid=False, smooth=False)
        K.cyl(3.4, 2.9, 1.8, 0.12, 0.14, 16, L['Straw'], solid=False, smooth=False)
        K.lathe(3.0, 2.6, [(0.9, 0.1), (0.75, 0.5), (0.0, 0.9)], 10, L['Straw'], solid=False)
        K.box(4.3, 0.14, 3.3, 0.9, 0.12, 1.6, WOOD, solid=False, yaw=0.5)
    P.sacks(K, 5.5, 4.8, n=5, yaw=0.2)
    P.jars(K, -5.6, 0.45, n=4)
    P.haystack(K, 0.4, 3.9, r=0.85, h=1.7)
    P.cart(K, -0.1, 1.15, yaw=-PI / 2 - 0.12, load='sacks')
    ay_palm(K, -4.0, 0.4, h=9.5, lean=(0.1, 0.3), crown=0.7)
    P.bush(K, 6.0, 4.6, r=0.7)
    P.bush(K, 5.2, 4.9, r=0.5)


# ---------------------------------------------------------------------------------------------
# Yard props of the military buildings
# ---------------------------------------------------------------------------------------------
def disc(K, x, y, z, r, t, layer, n=10, yaw=0.0, cls=None, tint=None):
    """Vertical disc (target boss, shield, wheel) facing +z in its frame."""
    with K.at(x, 0, z, yaw):
        K.prism([(r * math.cos(2 * PI * k / n), y + r * math.sin(2 * PI * k / n)) for k in range(n)], -t / 2, t / 2, layer, solid=False, cls=cls, tint=tint)


def target(K, x, z, yaw=0.0, r=0.62):
    """Archery butt: a straw boss on a timber A-frame, with painted rings and a few arrows in it."""
    with K.cls_as(DECOR), K.at(x, 0, z, yaw):
        for sg in (-1, 1):
            K.beam((sg * 0.55, 0.0, 0.25), (sg * 0.3, 1.75, 0.0), 0.08, 0.08, TIM, solid=False)
        K.beam((0.0, 0.0, -0.7), (0.0, 1.6, -0.05), 0.08, 0.08, TIM, solid=False)
        disc(K, 0, 1.15, 0.05, r, 0.3, L['Thatch'], n=12, tint=(0.95, 0.85, 0.6))
        disc(K, 0, 1.15, 0.21, r * 0.62, 0.02, CAN, n=12, tint=(0.95, 0.92, 0.85))
        disc(K, 0, 1.15, 0.225, r * 0.3, 0.02, CAN, n=10, tint=(0.25, 0.2, 0.18))
        for k, (ax, ay) in enumerate(((0.15, 0.1), (-0.25, -0.05), (0.05, -0.28), (0.3, 0.25))):
            K.beam((ax, 1.15 + ay, 0.2), (ax + 0.05, 1.2 + ay, 0.85), 0.02, 0.02, TIM, solid=False)


def bow_rack(K, x, z, yaw=0.0, n=6, staves=False):
    """Rack of strung composite bows (recurved) or of straight bow staves drying."""
    with K.cls_as(DECOR), K.at(x, 0, z, yaw):
        K.beam((-1.2, 1.7, 0.0), (1.2, 1.7, 0.0), 0.08, 0.08, TIM, solid=False)
        K.beam((-1.2, 0.3, 0.12), (1.2, 0.3, 0.12), 0.08, 0.08, TIM, solid=False)
        for sx in (-1.2, 1.2):
            K.beam((sx, 0.0, 0.0), (sx, 1.85, 0.0), 0.09, 0.09, TIM, solid=False)
        for i in range(n):
            xx = -1.0 + 2.0 * i / max(1, n - 1)
            if staves:
                K.beam((xx, 0.3, 0.14), (xx + 0.05, 1.95, -0.02), 0.05, 0.04, WOOD, solid=False, tint=(0.85, 0.7, 0.5))
            else:
                pts = [(0.0, 0.32), (0.09, 0.55), (0.12, 1.0), (0.09, 1.45), (0.0, 1.68)]
                pts = [(xx + px, py) for px, py in pts]
                for k in range(len(pts) - 1):
                    K.beam((pts[k][0], pts[k][1], 0.06), (pts[k + 1][0], pts[k + 1][1], 0.06), 0.04, 0.035, WOOD, solid=False, tint=(0.6, 0.42, 0.3))
                K.beam((xx - 0.04, 0.34, 0.07), (xx - 0.04, 1.66, 0.07), 0.008, 0.008, CAN, solid=False)


def arrow_sheaf(K, x, z, n=3):
    """Baskets of arrows (shafts with pale fletching)."""
    with K.cls_as(DECOR):
        for i in range(n):
            cx, cz = x + (i % 2) * 0.5, z + (i // 2) * 0.5
            K.cyl(cx, cz, 0.18, 0.0, 0.45, 8, L['Thatch'], solid=False, tint=(0.8, 0.7, 0.5))
            K.cyl(cx, cz, 0.13, 0.45, 0.95, 6, WOOD, solid=False, tint=(0.8, 0.66, 0.5))
            K.cyl(cx, cz, 0.15, 0.95, 1.12, 6, CAN, solid=False, tint=(1.05, 1.0, 0.95))


def pell(K, x, z):
    """Sword-practice post with a straw-wrapped top."""
    with K.cls_as(DECOR):
        K.cyl(x, z, 0.14, -0.2, 1.9, 6, TIM, solid=False, smooth=False)
        K.cyl(x, z, 0.2, 0.9, 1.6, 8, L['Thatch'], solid=False, tint=(0.9, 0.8, 0.55))


def quintain(K, x, z, yaw=0.0):
    """Lance target on a pivoting arm (for horsemen)."""
    with K.cls_as(DECOR), K.at(x, 0, z, yaw):
        K.cyl(0, 0, 0.12, -0.2, 2.6, 6, TIM, solid=False, smooth=False)
        K.beam((-1.2, 2.45, 0), (0.6, 2.45, 0), 0.1, 0.1, TIM, solid=False)
        disc(K, -1.15, 2.1, 0.0, 0.32, 0.06, WOOD, n=8, cls=CLOTH, tint=(1, 1, 1))
        K.blob(0.75, 2.2, 0.0, 0.2, 0.3, 0.2, CAN, n=6, tint=(0.8, 0.72, 0.55))


def shield_rack(K, x, z, yaw=0.0, n=4):
    """Round shields in the team colour hung on a rack, with spears."""
    with K.at(x, 0, z, yaw):
        with K.cls_as(DECOR):
            K.beam((-1.1, 1.25, 0.0), (1.1, 1.25, 0.0), 0.08, 0.08, TIM, solid=False)
            for sx in (-1.1, 1.1):
                K.beam((sx, 0.0, 0.0), (sx, 1.4, 0.0), 0.08, 0.08, TIM, solid=False)
        for i in range(n):
            xx = -0.82 + 1.64 * i / max(1, n - 1)
            disc(K, xx, 0.92, 0.08, 0.34, 0.05, CAN, n=10, cls=CLOTH, tint=(1, 1, 1))
            with K.cls_as(DECOR):
                disc(K, xx, 0.92, 0.12, 0.08, 0.04, BRASS, n=8)


def hitch_rail(K, x0, z0, x1, z1, h=1.0):
    with K.cls_as(DECOR):
        n = max(2, int(math.hypot(x1 - x0, z1 - z0) / 2.0) + 1)
        for i in range(n):
            t = i / (n - 1)
            K.beam((x0 + (x1 - x0) * t, -0.2, z0 + (z1 - z0) * t), (x0 + (x1 - x0) * t, h + 0.1, z0 + (z1 - z0) * t), 0.12, 0.12, TIM, solid=False)
        K.beam((x0, h, z0), (x1, h, z1), 0.1, 0.1, TIM, solid=False)


def saddles(K, x, z, n=3, yaw=0.0):
    """Saddles with team-colour cloths on a rail."""
    with K.at(x, 0, z, yaw):
        with K.cls_as(DECOR):
            K.beam((-1.0, 1.0, 0.0), (1.0, 1.0, 0.0), 0.1, 0.1, TIM, solid=False)
            for sx in (-1.0, 1.0):
                K.beam((sx, 0.0, 0.0), (sx, 1.0, 0.0), 0.08, 0.08, TIM, solid=False)
        for i in range(n):
            xx = -0.65 + 1.3 * i / max(1, n - 1)
            with K.cls_as(DECOR):
                K.blob(xx, 1.12, 0.0, 0.22, 0.14, 0.32, L['Boards'], n=6, rough=0.05, tint=(0.55, 0.36, 0.24))
            with K.cls_as(CLOTH):
                K.quad([(xx - 0.25, 1.05, 0.34), (xx + 0.25, 1.05, 0.34), (xx + 0.25, 0.55, 0.36), (xx - 0.25, 0.55, 0.36)], CAN, two_sided=True, sway=0.2)
                K.quad([(xx - 0.25, 0.55, -0.36), (xx + 0.25, 0.55, -0.36), (xx + 0.25, 1.05, -0.34), (xx - 0.25, 1.05, -0.34)], CAN, two_sided=True, sway=0.2)


def hay_bales(K, x, z, n=4, yaw=0.0):
    with K.cls_as(DECOR), K.at(x, 0, z, yaw):
        for i in range(n):
            K.box((i % 3) * 0.95 - 0.95, (i // 3) * 0.5, 0.0, 0.9, 0.5, 0.55, L['Thatch'], solid=False, tint=(0.95, 0.85, 0.6))


def timber_stack(K, x, z, length=4.0, yaw=0.0, rows=3, sq=0.32):
    """Stack of squared timbers (arsenal and siege yard)."""
    with K.cls_as(DECOR), K.at(x, 0, z, yaw):
        for r in range(rows):
            for i in range(rows + 1 - r):
                zz = (i - (rows - r) / 2) * (sq + 0.04)
                K.box(0, 0.12 + r * (sq + 0.02), zz, length, sq, sq, TIM, solid=False, tint=(0.72, 0.58, 0.44))
        for xx in (-length * 0.4, length * 0.4):
            K.box(xx, 0.0, 0, 0.2, 0.12, rows * 0.5 + 0.4, TIM, solid=False)


def stone_shot(K, x, z, n=7, r=0.3):
    """Pyramid of dressed stone balls for the mangonels."""
    with K.cls_as(DECOR):
        k = 0
        for row, cnt in enumerate((4, 2, 1)):
            for i in range(cnt):
                if k >= n:
                    return
                cx = x + (i - (cnt - 1) / 2) * r * 2.05
                K.lathe(cx, z, [(0.0, row * r * 1.6), (r * 0.72, row * r * 1.6 + r * 0.3), (r, row * r * 1.6 + r), (r * 0.72, row * r * 1.6 + r * 1.7), (0.0, row * r * 1.6 + 2 * r)],
                        8, FA, solid=False)
                k += 1


# =============================================================================================
# Citadel Barracks: bossage ranges round a beaten-earth training court - arcaded riwaqs, an upper
# dormitory storey, a gatehouse with a box machicolation and a square corner tower.
# =============================================================================================
def citadel_barracks(K):
    with K.cls_as(DECOR):
        K.block(-7.3, 7.3, -0.25, 0.04, -3.9, 4.3, EARTH, solid=False, tint=(0.95, 0.88, 0.78))
    # --- back range: arcade below, dormitory above -------------------------------------------
    bk = (-10.0, 10.0, -7.5, -5.4)
    range_block(K, bk, 8.2, W, None, 0, par=(), mass=False, roof=FL)
    K.mass_rect(0, -5.7, 20.0, 3.6, 0, 10.4)
    up = (-10.0, 10.0, -7.5, -3.9)
    K.block(up[0], up[1], 4.1, 8.2, up[2], up[3], FA, top_layer=FL)
    for sg in (-1, 1):
        K.block(min(sg * 7.3, sg * 10.0), max(sg * 7.3, sg * 10.0), 0.0, 4.1, -5.4, -3.9, W)
    for w in ('front', 'right', 'back', 'left'):
        with face(K, up, w) as wd:
            if w == 'front':
                parapet(K, wd, 8.2, 0.9, 0.35, FA, FA)
            else:
                merlons(K, wd, 8.2, t=0.45, parapet=0.8, mh=1.1, mw=0.8, gap=0.5, slits=False, layer=FA)
            course(K, -wd / 2, wd / 2, 4.1, FA, h=0.24, proj=0.1)
            ablaq(K, -wd / 2, wd / 2, 7.3, 2, h=0.22)
    for w in ('right', 'left'):
        with face(K, up, w) as wd:
            for xx in (-0.9, 0.9):
                niche(K, xx, 5.2, 0.6, 1.7, back=VOID, shade=(1, 1, 1))
                lattice(K, xx, 5.2, 0.6, 1.7, z=0.06, kind='pointed')
            niche(K, 0.0, 1.6, 0.45, 1.6, slit_h=1.0)
    with face(K, up, 'front') as wd:
        arcade(K, -wd / 2 + 2.7, wd / 2 - 2.7, 5, 4.1, 2.0, span_frac=0.64, depth=1.5, par=False, ring_w=0.3, doors=(1, 3), ring_a=FA)
        for i in range(6):
            xx = -wd / 2 + 1.6 + (wd - 3.2) * i / 5
            niche(K, xx, 5.4, 0.7, 1.6, back=VOID, shade=(1, 1, 1))
            lattice(K, xx, 5.4, 0.7, 1.6, z=0.06, kind='pointed')
    with face(K, up, 'back') as wd:
        for i in range(5):
            niche(K, -wd / 2 + 2 + (wd - 4) * i / 4, 5.0, 0.5, 2.0, slit_h=1.2)
    K.frame('flat', c=(0, 7.9, -5.7), sx=20.0, sz=3.6)
    # --- left range (single storey, arcaded) ------------------------------------------------------
    lf = (-10.0, -8.6, -3.9, 4.6)
    lfo = (-10.0, -7.3, -3.9, 4.6)
    range_block(K, lf, 4.8, W, None, 0, par=(), mass=False, roof=FL)
    K.mass_rect(-8.65, 0.35, 2.7, 8.5, 0, 6.0)
    with face(K, lfo, 'right'):
        arcade(K, -4.25, 4.25, 3, 4.8, 2.1, span_frac=0.66, depth=1.3, par=False, ring_w=0.28, doors=(0, 2))
    with face(K, lfo, 'left') as wd:
        merlons(K, wd, 4.8, t=0.45, parapet=0.8, mh=1.1, mw=0.8, gap=0.5, slits=False)
        for i in range(3):
            niche(K, -wd / 2 + 1.5 + (wd - 3) * i / 2, 1.8, 0.45, 1.6, slit_h=1.0)
    with face(K, lfo, 'right') as wd:
        parapet(K, wd, 4.8, 0.8, 0.3, W, FA)
    # --- right range (stores) ---------------------------------------------------------------------
    rt = (7.3, 10.0, -3.9, 2.2)
    range_block(K, rt, 4.8, W, None, 0, par=(), roof=FL)
    with face(K, rt, 'right') as wd:
        merlons(K, wd, 4.8, t=0.45, parapet=0.8, mh=1.1, mw=0.8, gap=0.5, slits=False)
    with face(K, rt, 'left') as wd:
        parapet(K, wd, 4.8, 0.8, 0.3, W, FA)
    with face(K, rt, 'left'):
        house_door(K, -1.4, 1.3, 2.4, tymp=False)
        house_door(K, 1.6, 1.3, 2.4, tymp=False)
    with face(K, rt, 'right') as wd:
        niche(K, 0.0, 1.8, 0.45, 1.6, slit_h=1.0)
    # --- corner tower (front right) ---------------------------------------------------------------
    ay_tower(K, 7.2, 4.7, 4.3, 9.3, talus_h=2.4, batter=0.35, niche_rows=((3.6, 1, 2.6),), courses=(5.6,),
             machic=('front', 'right'), hut=False)
    with K.at(7.2, 0, 4.7):
        P.flag(K, -1.3, 9.3, -1.3, h=4.5, w=1.8)
    # --- front wall and gatehouse -----------------------------------------------------------------
    for x0, x1 in ((-10.0, -2.6), (2.6, 4.7)):
        fb = (x0, x1, 4.6, 6.6)
        range_block(K, fb, 5.6, W, None, 0, par=(), roof=FL)
        with face(K, fb, 'front') as wd:
            merlons(K, wd, 5.6, t=0.45, parapet=0.8, mh=1.2, mw=0.85, gap=0.5, slits=True)
        with face(K, fb, 'back') as wd:
            parapet(K, wd, 5.6, 0.8, 0.3, W, FA)
        with face(K, fb, 'front') as wd:
            course(K, -wd / 2, wd / 2, 1.0, FA, h=0.3, proj=0.12)
            n = max(1, int(wd / 2.8))
            for i in range(n):
                niche(K, -wd / 2 + wd * (i + 0.5) / n, 2.0, 0.55, 2.2, slit_h=1.2)
    gb = (-2.6, 2.6, 3.9, 7.2)
    K.block(-2.7, 2.7, -1.0, 0.06, 3.8, 7.3, FA)
    K.mass_rect(0, 5.55, 5.2, 3.3, 0, 10.4)
    with K.at(0, 0, 5.55):
        arch_wall(K, -2.6, 2.6, 8.4, 0.0, 2.8, 2.9, -1.65, 1.65, W, ring_layer=FA, ring_b=BS, n=10, ring=0.45, jamb_layer=FA)
        K.block(-1.4, 1.4, 0.0, 0.05, -1.65, 1.65, FL, solid=False)
        K.quad([(-1.4, 0.0, -0.6), (1.4, 0.0, -0.6), (1.4, 3.8, -0.6), (-1.4, 3.8, -0.6)], WOOD, tint=(0.5, 0.38, 0.28))
        for w, wd in sides(K, 5.2, 3.3):
            merlons(K, wd, 8.4, t=0.5, parapet=0.9, mh=1.3, mw=0.85, gap=0.5)
            course(K, -wd / 2, wd / 2, 6.8, FA, h=0.22, proj=0.1)
        with side(K, 'front', 5.2, 3.3):
            box_machicolation(K, 0.0, 8.25, ST, w=2.2, d=0.68, h=2.0)
            ablaq(K, -2.6, 2.6, 5.0, 3, h=0.36)
            banner(K, -2.0, 4.6, 0.2, w=0.8, h=2.6)
            banner(K, 2.0, 4.6, 0.2, w=0.8, h=2.6)
        K.frame('flat', c=(0, 8.1, 0), sx=5.2, sz=3.3)
    # --- training court -----------------------------------------------------------------------------
    for i, (px, pz) in enumerate(((-4.6, 1.6), (-3.2, 1.6), (-1.8, 1.6))):
        pell(K, px, pz)
    quintain(K, 1.6, 0.2, yaw=0.4)
    P.spear_rack(K, -2.6, -3.0, n=7)
    P.spear_rack(K, 3.6, -3.0, n=6)
    shield_rack(K, 0.6, -3.1, n=4)
    shield_rack(K, -6.6, 3.6, yaw=PI / 2, n=3)
    P.trough(K, 5.9, 1.0, length=1.8, yaw=PI / 2)
    P.barrels(K, 5.6, -2.6, n=3)
    P.sacks(K, -6.4, -2.9, n=4, yaw=PI / 2)
    with K.cls_as(DECOR):
        K.cyl(-2.4, -1.0, 0.75, -0.2, 0.75, 10, FA, solid=False)
        K.cyl(-2.4, -1.0, 0.58, 0.74, 0.76, 10, WATER, solid=False)


# =============================================================================================
# Bowyers' Yard: a two-storey workshop of mud plaster on stone with a striped awning, a drying
# loft of bow staves on the roof, a store tower, a timber shed of racks, and a shooting lane with
# straw butts.
# =============================================================================================
def bowyers_yard(K):
    with K.cls_as(DECOR):
        K.block(-8.5, 8.5, -0.25, 0.04, -2.8, 6.5, EARTH, solid=False, tint=(1.0, 0.92, 0.8))
    wk = (-8.5, 3.4, -6.5, -2.8)
    range_block(K, wk, 6.6, LR, FA, 1.0, par_h=0.7, par=('front', 'back', 'left'), beams=('front',))
    with face(K, wk, 'front') as wd:
        for i, xx in enumerate((-4.3, -1.1, 2.1)):
            K.quad([(xx - 1.15, 0.0, 0.02), (xx + 1.15, 0.0, 0.02), (xx + 1.15, 2.6, 0.02), (xx - 1.15, 2.6, 0.02)], VOID)
            open_box(K, xx - 1.4, xx + 1.4, 2.6, 2.9, -0.02, 0.16, TIM, 'ftb', tint=(0.5, 0.4, 0.32))
            for sg in (-1, 1):
                open_box(K, xx + sg * 1.15 - 0.1, xx + sg * 1.15 + 0.1, 0.0, 2.6, -0.02, 0.1, FA, 'flr')
        for xx in (-4.3, -1.1, 2.1):
            lattice_window(K, xx, 4.1, 0.9, 1.3, box=True)
        with K.cls_as(DECOR):
            for xx0, xx1 in ((-5.6, -2.7), (-2.4, 0.4), (0.8, 3.4)):
                awn = [(xx0, 3.35, 0.05), (xx1, 3.35, 0.05), (xx1, 2.75, 1.9), (xx0, 2.75, 1.9)]
                K.quad(awn, CAN, two_sided=True, sway=0.15, tint=(0.92, 0.86, 0.74))
                for k in range(1, 6, 2):
                    a0 = xx0 + (xx1 - xx0) * k / 6
                    a1 = xx0 + (xx1 - xx0) * (k + 1) / 6
                    K.quad([(a0, 3.36, 0.06), (a1, 3.36, 0.06), (a1, 2.76, 1.91), (a0, 2.76, 1.91)], CAN, two_sided=True, sway=0.15, tint=(0.55, 0.3, 0.2))
                for xx in (xx0 + 0.1, xx1 - 0.1):
                    K.beam((xx, 0.0, 1.9), (xx, 2.75, 1.9), 0.08, 0.08, TIM, solid=False)
    with face(K, wk, 'left'):
        grille_window(K, 0.0, 4.3, 0.6, 0.8)
    # roof drying loft: a timber frame hung with bow staves under a canvas awning
    with K.cls_as(DECOR):
        for xx in (-7.6, -4.6, -1.6, 1.4):
            for zz in (-6.0, -3.4):
                K.beam((xx, 6.6, zz), (xx, 8.9, zz), 0.12, 0.12, TIM, solid=False)
            K.beam((xx, 8.9, -6.1), (xx, 8.9, -3.3), 0.1, 0.12, TIM, solid=False)
        for zz in (-6.0, -3.4):
            K.beam((-7.7, 8.9, zz), (1.5, 8.9, zz), 0.1, 0.12, TIM, solid=False)
        K.beam((-7.7, 7.9, -4.7), (1.5, 7.9, -4.7), 0.08, 0.08, TIM, solid=False)
        for i in range(22):
            xx = -7.4 + 8.6 * i / 21
            K.beam((xx, 7.9, -4.7), (xx + 0.04, 6.85, -4.68), 0.05, 0.04, WOOD, solid=False, tint=(0.9, 0.74, 0.52))
        K.quad([(-7.9, 9.05, -3.1), (1.7, 9.05, -3.1), (1.7, 9.05, -6.3), (-7.9, 9.05, -6.3)], CAN, two_sided=True, sway=0.1, tint=(0.88, 0.8, 0.66))
    # --- store tower --------------------------------------------------------------------------
    tw = (3.4, 8.5, -6.5, -2.8)
    range_block(K, tw, 8.6, FA, None, 0, par_h=0.6, stepped=True, roof=FL)
    with face(K, tw, 'front') as wd:
        house_door(K, -0.8, 1.2, 2.4)
        ablaq(K, -wd / 2, wd / 2, 3.4, 2, h=0.34)
        niche(K, 0.9, 4.6, 0.7, 1.6, back=VOID, shade=(1, 1, 1))
        lattice(K, 0.9, 4.6, 0.7, 1.6, z=0.06, kind='pointed')
        with K.cls_as(DECOR):
            K.beam((1.6, 7.6, -0.1), (1.6, 7.6, 1.3), 0.16, 0.16, TIM, solid=False)
            K.beam((1.6, 7.5, 1.2), (1.6, 3.2, 1.2), 0.015, 0.015, CAN, solid=False)
            K.cyl(1.6, 1.2, 0.18, 7.3, 7.5, 8, WOOD, solid=False)
    with face(K, tw, 'right') as wd:
        niche(K, 0.0, 4.6, 0.7, 1.6, back=VOID, shade=(1, 1, 1))
        lattice(K, 0.0, 4.6, 0.7, 1.6, z=0.06, kind='pointed')
        grille_window(K, 0.0, 1.6, 0.5, 0.6)
    with face(K, tw, 'back'):
        niche(K, 0.0, 4.6, 0.5, 1.8, slit_h=1.0)
    # --- timber shed of racks (left) -----------------------------------------------------------
    with K.cls_as(DECOR):
        for zz in (-2.2, 0.6, 3.4):
            K.beam((-5.0, 0.0, zz), (-5.0, 3.0, zz), 0.16, 0.16, TIM, solid=False)
            K.beam((-5.2, 2.9, zz), (-8.5, 3.4, zz), 0.12, 0.14, TIM, solid=False)
        K.beam((-5.0, 3.0, -2.4), (-5.0, 3.0, 3.6), 0.14, 0.14, TIM, solid=False)
        K.hexa([(-8.5, 3.4, -2.6), (-4.7, 2.85, -2.6), (-4.7, 2.85, 3.8), (-8.5, 3.4, 3.8)],
               [(-8.5, 3.52, -2.6), (-4.7, 2.97, -2.6), (-4.7, 2.97, 3.8), (-8.5, 3.52, 3.8)], WOOD, solid=False, tint=(0.72, 0.6, 0.48))
        K.block(-8.5, -8.2, 0.0, 3.4, -2.6, 3.8, MR, solid=False, tint=MUD)
    for zz in (-1.2, 1.9):
        bow_rack(K, -7.9, zz, yaw=PI / 2, n=7, staves=(zz > 0))
    with K.cls_as(DECOR):
        K.box(-6.0, 0.0, 2.2, 0.8, 0.85, 2.2, WOOD, solid=False, tint=(0.6, 0.48, 0.36))
        K.box(-6.0, 0.0, -1.0, 0.8, 0.85, 1.8, WOOD, solid=False, tint=(0.6, 0.48, 0.36))
    arrow_sheaf(K, -6.4, 0.3, n=3)
    # --- shooting lane and butts ----------------------------------------------------------------
    for zz in (0.6, 2.8, 5.0):
        target(K, 7.2, zz, yaw=-PI / 2)
    with K.cls_as(DECOR):
        K.block(-3.2, -3.0, -0.2, 0.08, -0.2, 6.0, FA, solid=False)
        K.block(7.75, 8.5, -0.2, 1.1, -0.6, 6.2, EARTH, solid=False, tint=(0.9, 0.8, 0.66))
    bow_rack(K, -2.2, -1.9, n=6)
    arrow_sheaf(K, -2.6, 5.2, n=4)
    # the glue pot and a fire, a hide stretched to dry, sacks of feathers
    with K.cls_as(DECOR):
        K.cyl(0.9, -1.8, 0.45, 0.0, 0.25, 8, FS, solid=False)
        K.lathe(0.9, -1.8, [(0.2, 0.25), (0.36, 0.45), (0.32, 0.8)], 8, IRON, solid=False)
        for sg in (-1, 1):
            K.beam((0.9 + sg * 0.5, 0.0, -1.8), (0.9, 1.3, -1.8), 0.05, 0.05, TIM, solid=False)
        K.beam((2.6, 0.0, -2.0), (2.6, 2.0, -2.0), 0.08, 0.08, TIM, solid=False)
        K.beam((4.2, 0.0, -2.0), (4.2, 2.0, -2.0), 0.08, 0.08, TIM, solid=False)
        K.quad([(2.7, 0.7, -2.0), (4.1, 0.7, -2.0), (4.1, 1.9, -2.0), (2.7, 1.9, -2.0)], CAN, two_sided=True, tint=(0.75, 0.6, 0.45))
    P.sacks(K, 2.0, 5.6, n=3)
    P.jars(K, -1.0, 5.4, n=3)
    ay_palm(K, -4.0, 3.4, h=8.0, lean=(-0.2, 0.2), crown=0.75)


# =============================================================================================
# Faris Stables: stables of the mamluk cavalry and the camels - long ranges of pointed-arch
# stalls with hay lofts over them, troughs, a court with a well, and an ablaq gatehouse.
# =============================================================================================
def faris_stables(K):
    with K.cls_as(DECOR):
        K.block(-7.3, 7.3, -0.25, 0.04, -3.7, 5.1, EARTH, solid=False, tint=(0.92, 0.84, 0.72))
    # --- back range: horse stalls below, hay loft above ------------------------------------------
    bk = (-11.0, 11.0, -8.0, -3.7)
    range_block(K, bk, 7.6, FA, None, 0, par_h=0.7, stepped=True, par=('front', 'right', 'back', 'left'), roof=LR)
    with face(K, bk, 'front') as wd:
        n = 7
        for i in range(n):
            xx = -wd / 2 + wd * (i + 0.5) / n
            ap = _apex('pointed', 2.0)
            sp = 3.4 - ap
            K.quad([(px + xx, py, 0.02) for px, py in opening_poly('pointed', 2.0, 3.4, n=6)], VOID)
            arch_frame(K, xx, sp, 2.0, 0.3, -0.02, 0.14, FA, BS, n=6)
            open_box(K, xx - 1.3, xx - 1.0, 0.0, sp, -0.02, 0.14, FA, 'flr')
            open_box(K, xx + 1.0, xx + 1.3, 0.0, sp, -0.02, 0.14, FA, 'flr')
            K.quad([(xx - 1.0, 0.0, 0.03), (xx + 1.0, 0.0, 0.03), (xx + 1.0, 1.3, 0.03), (xx - 1.0, 1.3, 0.03)], WOOD, tint=(0.55, 0.43, 0.33))
            # loft hatch
            if i % 2 == 0:
                K.quad([(xx - 0.5, 4.7, 0.02), (xx + 0.5, 4.7, 0.02), (xx + 0.5, 5.8, 0.02), (xx - 0.5, 5.8, 0.02)], VOID)
                open_box(K, xx - 0.6, xx + 0.6, 5.8, 5.98, -0.02, 0.1, TIM, 'ftb', tint=(0.5, 0.4, 0.32))
                with K.cls_as(DECOR):
                    K.blob(xx, 4.85, 0.1, 0.45, 0.2, 0.2, L['Thatch'], n=6, tint=(0.95, 0.85, 0.6))
            else:
                grille_window(K, xx, 4.9, 0.5, 0.7)
        course(K, -wd / 2, wd / 2, 4.2, FA, h=0.24, proj=0.1)
        ablaq(K, -wd / 2, wd / 2, 6.6, 2, h=0.32)
        with K.cls_as(DECOR):
            hx = -wd / 2 + wd * 4.5 / 7
            K.beam((hx, 7.1, -0.1), (hx, 7.1, 1.4), 0.18, 0.18, TIM, solid=False)
            K.beam((hx, 7.0, 1.3), (hx, 4.4, 1.3), 0.015, 0.015, CAN, solid=False)
            K.cyl(hx, 1.3, 0.16, 6.8, 7.0, 8, WOOD, solid=False)
    with face(K, bk, 'back') as wd:
        for i in range(6):
            grille_window(K, -wd / 2 + 2 + (wd - 4) * i / 5, 2.4, 0.5, 0.6)
    for w in ('left', 'right'):
        with face(K, bk, w):
            grille_window(K, 0.0, 2.4, 0.5, 0.6)
    # stone troughs along the stalls
    for i in range(3):
        P.trough(K, -6.3 + i * 6.3, -3.1, length=3.4, layer=FA)
    # --- camel range (left): tall stalls, single storey ---------------------------------------------
    cl = (-11.0, -7.4, -3.7, 5.2)
    range_block(K, cl, 5.4, FA, None, 0, par_h=0.6, stepped=True, par=('right', 'left', 'front'), roof=LR)
    with face(K, cl, 'right') as wd:
        for i in range(3):
            xx = -wd / 2 + wd * (i + 0.5) / 3
            K.quad([(px + xx, py, 0.02) for px, py in opening_poly('pointed', 2.3, 4.0, n=6)], VOID)
            arch_frame(K, xx, 4.0 - _apex('pointed', 2.3), 2.3, 0.3, -0.02, 0.14, FA, BS, n=6)
            open_box(K, xx - 1.45, xx - 1.15, 0.0, 4.0 - _apex('pointed', 2.3), -0.02, 0.14, FA, 'flr')
            open_box(K, xx + 1.15, xx + 1.45, 0.0, 4.0 - _apex('pointed', 2.3), -0.02, 0.14, FA, 'flr')
    with face(K, cl, 'left') as wd:
        for i in range(3):
            grille_window(K, -wd / 2 + wd * (i + 0.5) / 3, 3.0, 0.5, 0.6)
    hay_bales(K, -6.4, -1.2, n=5, yaw=PI / 2)
    # --- grooms' quarters and tack room (right), arcaded ------------------------------------------
    gq = (8.6, 11.0, -3.7, 5.2)
    gqo = (7.4, 11.0, -3.7, 5.2)
    range_block(K, gq, 7.0, LR, FA, 1.0, par_h=0.7, par=('right', 'front', 'left'), mass=False)
    K.mass_rect(9.2, 0.75, 3.6, 8.9, 0, 7.7)
    with face(K, gqo, 'left') as wd:
        arcade(K, -wd / 2, wd / 2, 3, 3.6, 1.6, span_frac=0.7, depth=1.2, par=False, ring_w=0.26, doors=(0, 1, 2))
        K.block(-wd / 2, wd / 2, 3.6, 7.0, -1.2, -0.0, LR, tint=_wt(K, WARM))
        parapet(K, wd, 7.0, 0.7, 0.3, LR, FA, tint=WARM)
        for xx in (-2.9, 0.0, 2.9):
            lattice_window(K, xx, 4.4, 0.8, 1.3, box=True)
    with face(K, gq, 'right') as wd:
        grille_window(K, -1.5, 4.6, 0.5, 0.6)
        grille_window(K, 1.5, 4.6, 0.5, 0.6)
    saddles(K, 6.4, 3.0, n=3, yaw=PI / 2)
    # --- front wall and the gatehouse ------------------------------------------------------------
    for x0, x1 in ((-11.0, -2.8), (2.8, 11.0)):
        fb = (x0, x1, 5.2, 7.0)
        range_block(K, fb, 4.6, FA, None, 0, par=(), roof=LR)
        with face(K, fb, 'front') as wd:
            merlons(K, wd, 4.6, t=0.4, parapet=0.7, mh=1.1, mw=0.8, gap=0.5, slits=False)
            ablaq(K, -wd / 2, wd / 2, 0.2, 2, h=0.34)
        with face(K, fb, 'back') as wd:
            parapet(K, wd, 4.6, 0.7, 0.3, FA, FA)
    K.block(-2.9, 2.9, -1.0, 0.06, 4.0, 7.7, FA)
    K.mass_rect(0, 5.85, 5.6, 3.5, 0, 11.4)
    with K.at(0, 0, 5.85):
        arch_wall(K, -2.8, 2.8, 9.0, 0.0, 3.2, 3.0, -1.75, 1.75, FA, ring_layer=MARB, ring_b=BS, n=12, ring=0.5, jamb_layer=FA)
        K.block(-1.6, 1.6, 0.0, 0.05, -1.75, 1.75, FL, solid=False)
        # the gate leaves, swung open against the passage walls
        with K.cls_as(DECOR):
            for sg in (-1, 1):
                K.block(sg * 1.6 - (0.1 if sg > 0 else 0.0), sg * 1.6 + (0.0 if sg > 0 else 0.1), 0.05, 3.4, -1.6, -0.05, WOOD,
                        solid=False, tint=(0.42, 0.32, 0.24))
                for yy in (0.5, 1.7, 2.9):
                    K.block(sg * 1.6 - (0.12 if sg > 0 else -0.1), sg * 1.6 - (0.1 if sg > 0 else -0.12), yy, yy + 0.09, -1.55, -0.1, IRON, solid=False)
        for w, wd in sides(K, 5.6, 3.5):
            merlons(K, wd, 9.0, t=0.5, parapet=0.9, mh=1.3, mw=0.85, gap=0.5)
            course(K, -wd / 2, wd / 2, 6.9, FA, h=0.22, proj=0.1)
        with side(K, 'front', 5.6, 3.5) as wd:
            ablaq(K, -wd / 2, wd / 2, 0.0, 3, h=0.4)
            ablaq(K, -wd / 2, wd / 2, 7.2, 3, h=0.34)
            star_panel(K, -1.95, 6.1, 0.6)
            star_panel(K, 1.95, 6.1, 0.6)
            box_machicolation(K, 0.0, 8.85, ST, w=2.2, d=0.8, h=2.0)
            banner(K, -2.25, 3.4, 0.2, w=0.75, h=2.6)
            banner(K, 2.25, 3.4, 0.2, w=0.75, h=2.6)
        K.frame('flat', c=(0, 8.7, 0), sx=5.6, sz=3.7)
    # --- court life ----------------------------------------------------------------------------------
    P.well(K, 2.6, 0.4, FA, roofed=True)
    hitch_rail(K, -4.8, 2.6, -1.2, 2.6)
    hitch_rail(K, 1.6, 3.8, 5.6, 3.8)
    P.haystack(K, -5.6, 3.4, r=0.95, h=1.9)
    ay_palm(K, 5.6, -1.6, h=8.0, lean=(-0.3, 0.3))
    P.sacks(K, -2.4, -2.4, n=4)
    P.barrels(K, 6.3, 0.6, n=3, yaw=0.3)



# =============================================================================================
# Signal Tower: tall square tower of the pigeon-post and beacon chain (Nur al-Din / Saladin) -
# bossage on a dressed talus, slit niches, box machicolations, a raised door reached by an outside
# stair and a timber bridge, an iron beacon brazier and a pigeon loft on the roof, a walled forecourt.
# =============================================================================================
def signal_tower(K):
    TH, TB = 4.0, 0.7
    ts, th = 7.4, 21.0
    tz = -1.6
    fz = tz + ts / 2
    paving(K, -5.4, 5.4, fz + TB + 0.05, 5.4, FL, tint=(0.95, 0.93, 0.9))
    win = [(-1.45, 16.0, 0.85, 2.0), (1.45, 16.0, 0.85, 2.0)]
    ay_tower(K, 0.0, tz, ts, th, talus_h=TH, batter=TB, niche_rows=((5.6, 2, 3.0), (10.6, 2, 3.0)), courses=(9.9, 15.3),
             windows={'front': win, 'right': win, 'back': win, 'left': win}, hut=False)
    tb = (-ts / 2, ts / 2, tz - ts / 2, fz)
    # the raised door with its timber bridge, landing and outside stair
    with face(K, tb, 'front') as wd:
        with K.at(0, TH + 0.25, 0):
            house_door(K, 0.0, 1.1, 2.2, step=False, tymp=True)
        banner(K, -2.5, 9.2, 0.2, w=1.1, h=3.4)
        banner(K, 2.5, 9.2, 0.2, w=1.1, h=3.4)
    ly = TH + 0.25
    K.block(-1.2, 1.2, 0.0, ly, fz + TB + 0.1, fz + TB + 1.5, FA, top_layer=FL)
    with K.cls_as(DECOR):
        K.block(-0.75, 0.75, ly - 0.16, ly, fz - 0.05, fz + TB + 0.15, WOOD, solid=False, tint=(0.55, 0.42, 0.3))
        for sg in (-1, 1):
            K.beam((sg * 0.75, ly, fz + TB + 0.1), (sg * 0.75, ly + 1.0, fz + TB + 0.1), 0.08, 0.08, TIM, solid=False)
            K.beam((sg * 0.75, ly + 1.0, fz + TB + 0.1), (sg * 0.7, ly + 2.4, fz + 0.05), 0.03, 0.03, IRON, solid=False)
    nst = 11
    rise = ly / nst
    for i in range(nst):
        xa = 1.2 + i * 0.36
        K.block(xa, xa + 0.36, 0.0, ly - i * rise, fz + TB + 0.1, fz + TB + 1.3, FA, top_layer=FL)
    with K.cls_as(DECOR):
        K.block(-1.2, 1.2, ly, ly + 0.9, fz + TB + 1.3, fz + TB + 1.5, FA, solid=False)
    # --- forecourt: low wall with a gate, a guard room, firewood for the beacon ---------------------
    for x0, x1 in ((-6.0, -1.65), (1.65, 6.0)):
        fb = (x0, x1, 5.4, 6.0)
        K.block(x0, x1, 0.0, 2.4, 5.4, 6.0, FA, top_layer=FL)
        with face(K, fb, 'front') as wd:
            merlons(K, wd, 2.4, t=0.3, parapet=0.5, mh=0.8, mw=0.6, gap=0.4, slits=False, layer=FA)
            ablaq(K, -wd / 2, wd / 2, 0.0, 2, h=0.3)
    for sg in (-1, 1):
        K.block(min(sg * 5.4, sg * 6.0), max(sg * 5.4, sg * 6.0), 0.0, 2.4, fz + 0.5, 5.4, FA, top_layer=FL)
        with K.at(sg * 6.0, 0, (fz + 0.5 + 5.4) / 2, PI / 2 * sg):
            merlons(K, 5.4 - fz - 0.5, 2.4, t=0.3, parapet=0.5, mh=0.8, mw=0.6, gap=0.4, slits=False, layer=FA)
        K.block(sg * 1.3 - 0.35, sg * 1.3 + 0.35, 0.0, 3.4, 5.35, 6.05, FA)
        finial(K, sg * 1.3, 5.7, 3.4, 0.5)
    gh = (-5.4, -2.3, fz + TB + 0.1, 5.4)
    range_block(K, gh, 3.3, FA, None, 0, par_h=0.5, par=('right', 'front'), roof=FL)
    with face(K, gh, 'right'):
        house_door(K, 0.2, 0.9, 2.0, step=False, tymp=False, plain=True)
    with face(K, gh, 'front') as wd:
        grille_window(K, 0.0, 1.5, 0.5, 0.5)
    P.woodpile(K, 3.6, 4.8, length=2.6)
    P.barrels(K, -1.9, 4.9, n=2)
    P.jars(K, -1.75, 3.4, n=2)
    with K.cls_as(DECOR):
        K.cyl(5.2, -4.8, 0.6, -0.2, 0.7, 10, FA, solid=False)
        K.cyl(5.2, -4.8, 0.46, 0.68, 0.7, 10, WATER, solid=False)
    # --- roof: the beacon brazier and the pigeon loft -----------------------------------------------
    with K.at(0, th, tz):
        K.cyl(0.0, 0.0, 0.95, 0.0, 1.0, 8, FA)
        K.cyl(0.0, 0.0, 0.7, 1.0, 1.5, 8, FA)
        with K.cls_as(DECOR):
            K.cyl(0.0, 0.0, 1.05, 0.95, 1.08, 8, FA, solid=False)
            for i in range(10):
                a = 2 * PI * i / 10
                K.beam((math.cos(a) * 0.5, 1.45, math.sin(a) * 0.5), (math.cos(a) * 1.3, 3.0, math.sin(a) * 1.3), 0.08, 0.08, IRON, solid=False)
            for yy, rr in ((1.9, 0.75), (2.45, 1.02), (2.95, 1.28)):
                for i in range(10):
                    a0, a1 = 2 * PI * i / 10, 2 * PI * (i + 1) / 10
                    K.beam((math.cos(a0) * rr, yy, math.sin(a0) * rr), (math.cos(a1) * rr, yy, math.sin(a1) * rr), 0.06, 0.06, IRON, solid=False)
            for i in range(8):
                a = PI * i / 8
                K.beam((math.cos(a) * 0.85, 1.7 + 0.1 * i, math.sin(a) * 0.85), (-math.cos(a) * 0.85, 1.95 + 0.1 * i, -math.sin(a) * 0.85),
                       0.16, 0.16, TIM, solid=False, tint=(0.4, 0.3, 0.24))
            K.blob(0.0, 2.35, 0.0, 0.85, 0.45, 0.85, L['Straw'], n=8, rough=0.35, tint=(1.0, 0.55, 0.2))
            # the pigeon loft: a timber cote on posts with a perch board
            px, pz = -2.0, -2.0
            for dx in (-0.7, 0.7):
                for dz in (-0.6, 0.6):
                    K.beam((px + dx, 0.0, pz + dz), (px + dx, 2.3, pz + dz), 0.1, 0.1, TIM, solid=False)
            K.block(px - 0.75, px + 0.75, 1.0, 2.2, pz - 0.65, pz + 0.65, WOOD, solid=False, tint=(0.6, 0.48, 0.36))
            for k in range(3):
                K.quad([(px - 0.5 + k * 0.5 - 0.1, 1.5, pz + 0.66), (px - 0.5 + k * 0.5 + 0.1, 1.5, pz + 0.66),
                        (px - 0.5 + k * 0.5 + 0.1, 1.75, pz + 0.66), (px - 0.5 + k * 0.5 - 0.1, 1.75, pz + 0.66)], VOID)
            K.block(px - 0.85, px + 0.85, 1.42, 1.48, pz + 0.65, pz + 0.95, WOOD, solid=False)
            K.hexa([(px - 0.9, 2.2, pz - 0.8), (px + 0.9, 2.2, pz - 0.8), (px + 0.9, 2.2, pz + 0.8), (px - 0.9, 2.2, pz + 0.8)],
                   [(px - 0.9, 2.55, pz - 0.05), (px + 0.9, 2.55, pz - 0.05), (px + 0.9, 2.55, pz + 0.05), (px - 0.9, 2.55, pz + 0.05)], WOOD,
                   solid=False, tint=(0.55, 0.43, 0.33))
            P.woodpile(K, 2.0, -2.2, length=1.6)
        P.flag(K, 2.5, 0.0, 2.5, h=4.5, w=1.8)


# =============================================================================================
# Mosque Court: an Ayyubid congregational mosque on the Syrian plan (Damascus, Aleppo) - a marble
# sahn with basalt bands, riwaq arcades on three sides, the prayer hall across the qibla side with a
# central iwan-like bay under a stone dome, a square staged minaret, an ablution fountain kiosk and
# a treasury kiosk on columns, and a muqarnas entrance portal. Geometric ornament only.
# =============================================================================================
def kiosk(K, x, z, r=1.85, h=3.1, dome_r=1.75, chamber=0.0):
    """Octagonal kiosk on eight marble columns carrying a slab and a stone dome (ablution fountain or,
    with a chamber, the raised treasury of the Damascus mosque)."""
    with K.at(x, 0, z):
        with K.cls_as(DECOR):
            K.cyl(0, 0, r + 0.35, -0.2, 0.22, 8, FA, solid=False, smooth=False, phase=PI / 8)
            for i in range(8):
                a = 2 * PI * i / 8 + PI / 8
                cx, cz = math.cos(a) * r, math.sin(a) * r
                K.cyl(cx, cz, 0.12, 0.22, h, 8, MARB, solid=False)
                K.box(cx, 0.22, cz, 0.34, 0.2, 0.34, FA, solid=False)
                K.box(cx, h - 0.2, cz, 0.34, 0.24, 0.34, FA, solid=False, batter=-0.05)
        y = h + 0.04
        K.cyl(0, 0, r + 0.32, y, y + 0.5, 8, FA, smooth=False, phase=PI / 8)
        y += 0.5
        if chamber > 0:
            K.cyl(0, 0, r + 0.12, y, y + chamber, 8, FA, smooth=False, phase=PI / 8)
            with K.cls_as(DECOR):
                for yy in (y + 0.3, y + chamber - 0.6):
                    K.cyl(0, 0, r + 0.15, yy, yy + 0.25, 8, BS, solid=False, smooth=False, phase=PI / 8)
                for i in range(8):
                    a = 2 * PI * i / 8
                    with K.at(math.cos(a) * (r + 0.12) * math.cos(PI / 8), 0, math.sin(a) * (r + 0.12) * math.cos(PI / 8), PI / 2 - a):
                        niche(K, 0.0, y + 0.65, 0.42, chamber - 1.4, back=MOS if i % 2 == 0 else MARB, shade=(0.8, 0.8, 0.8), fw=0.08, sill=False)
            y += chamber
            K.cyl(0, 0, r + 0.22, y, y + 0.18, 8, FA, solid=False, smooth=False, phase=PI / 8)
        ay_dome(K, 0, 0, dome_r, y, FA, n=16, fin=0.6)


def mosque_court(K):
    HZ0, HZ1, AZ = -11.6, -6.7, -4.5
    hh, ah = 9.4, 6.6
    dep = AZ - HZ1
    # --- the sahn: marble paving with basalt bands -----------------------------------------------
    paving(K, -9.0, 9.0, AZ, 8.5, MARB, tint=(0.95, 0.94, 0.9))
    with K.cls_as(DECOR):
        for xx in (-6.0, -3.0, 3.0, 6.0):
            K.block(xx - 0.14, xx + 0.14, -0.2, 0.075, AZ, 8.5, BS, solid=False)
        for zz in (-1.6, 6.6):
            K.block(-9.0, 9.0, -0.2, 0.08, zz - 0.14, zz + 0.14, BS, solid=False)
        K.block(-0.9, 0.9, -0.2, 0.075, AZ, 8.5, FA, solid=False, tint=(0.9, 0.86, 0.8))
    # --- prayer hall -------------------------------------------------------------------------------
    for sg in (-1, 1):
        box = (-12.0, -3.8, HZ0, HZ1) if sg < 0 else (3.8, 12.0, HZ0, HZ1)
        out = 'left' if sg < 0 else 'right'
        range_block(K, box, hh, FA, None, 0, par_h=0.7, stepped=True, par=('front', 'back', out), roof=LR)
        with face(K, box, 'front') as wd:
            for lx in (-3.7, -0.5, 2.6):
                xx = lx * sg
                niche(K, xx, 7.05, 0.75, 1.7, back=VOID, shade=(1, 1, 1))
                lattice(K, xx, 7.05, 0.75, 1.7, z=0.06, kind='pointed')
            ablaq(K, -wd / 2, wd / 2, 8.85, 1, h=0.22)
        with face(K, box, out) as wd:
            for xx in (-1.2, 1.2):
                niche(K, xx, 5.0, 0.8, 2.2, back=VOID, shade=(1, 1, 1))
                lattice(K, xx, 5.0, 0.8, 2.2, z=0.06, kind='pointed')
                grille_window(K, xx, 1.8, 0.7, 1.0)
            ablaq(K, -wd / 2, wd / 2, 0.0, 2, h=0.35)
            course(K, -wd / 2, wd / 2, 4.2, FA, h=0.22, proj=0.1)
        with face(K, box, 'back') as wd:
            for k in range(3):
                niche(K, -wd / 2 + 1.6 + (wd - 3.2) * k / 2, 4.6, 0.7, 2.4, back=VOID, shade=(1, 1, 1))
            ablaq(K, -wd / 2, wd / 2, 0.0, 2, h=0.35)
        cb = (-12.0, -9.0, HZ1, AZ) if sg < 0 else (9.0, 12.0, HZ1, AZ)
        range_block(K, cb, ah, FA, None, 0, par_h=0.6, stepped=True, par=(out,), roof=LR)
        with face(K, cb, out) as wd:
            ablaq(K, -wd / 2, wd / 2, 0.0, 2, h=0.35)
            grille_window(K, 0.0, 1.8, 0.7, 1.0)
    with K.at(0, 0, AZ):
        for x0, x1 in ((-9.0, -3.8), (3.8, 9.0)):
            arcade(K, x0, x1, 2, ah, 3.3, span_frac=0.72, depth=dep, ring_a=FA, ring_b=BS, par=True, stepped=True, ring_w=0.3, doors=(0, 1))
    # --- the central bay: an iwan-like arch under the dome ----------------------------------------
    K.block(-3.8, 3.8, 0.0, 12.0, HZ0, HZ1, FA, top_layer=LR)
    K.mass_rect(0, (HZ0 + AZ) / 2, 7.6, AZ - HZ0, 0, 12.0)
    with K.at(0, 0, AZ):
        iwan(K, 7.6, dep, 12.0, 4.0, 5.4, ring_w=0.5, back='door', pishtaq=True, floor=0.2)
        ablaq(K, -3.8, 3.8, 10.5, 2, h=0.3)
        for sg in (-1, 1):
            star_panel(K, sg * 2.85, 8.9, 0.6, z=0.03)
        parapet(K, 7.6, 12.0, 0.6, 0.3, FA, FA, stepped=True)
    with K.at(0, 0, (HZ0 + AZ) / 2):
        for w, wd in sides(K, 7.6, AZ - HZ0, ('right', 'back', 'left')):
            parapet(K, wd, 12.0, 0.6, 0.3, FA, FA, stepped=True)
            course(K, -wd / 2, wd / 2, 10.5, FA, h=0.2, proj=0.08)
            if w != 'back':
                for xx in (-1.6, 1.6):
                    lattice_window(K, xx, 9.75, 0.7, 0.75, box=False)
        K.frame('flat', c=(0, 11.7, 0), sx=7.6, sz=AZ - HZ0)
    palace_dome(K, 0.0, (HZ0 + AZ) / 2, 3.15, 12.0, layer=FA, drum=1.5, windows=12, ribs=True)
    # mihrab projection on the qibla wall; pilaster buttresses along the long side walls
    K.block(-1.5, 1.5, 0.0, 8.0, HZ0 - 0.4, HZ0, FA, top_layer=LR)
    for sg in (-1, 1):
        for zz, hb in ((-9.15, hh), (-6.7, ah), (-4.5, ah), (-1.25, ah), (2.0, ah), (5.25, ah)):
            K.block(min(sg * 12.0, sg * 12.3), max(sg * 12.0, sg * 12.3), 0.0, hb - 0.3, zz - 0.35, zz + 0.35, FA, top_layer=FA)
            with K.cls_as(DECOR):
                K.block(min(sg * 11.98, sg * 12.38), max(sg * 11.98, sg * 12.38), hb - 0.3, hb - 0.1, zz - 0.43, zz + 0.43, FA, solid=False)
    # --- side riwaqs -----------------------------------------------------------------------------------
    for sg in (-1, 1):
        rb = (-12.0, -11.2, AZ, 8.5) if sg < 0 else (11.2, 12.0, AZ, 8.5)
        ro = (-12.0, -9.0, AZ, 8.5) if sg < 0 else (9.0, 12.0, AZ, 8.5)
        out = 'left' if sg < 0 else 'right'
        range_block(K, rb, ah, FA, None, 0, par_h=0.6, stepped=True, par=(out,), mass=False, roof=LR)
        K.mass_rect(sg * 10.5, (AZ + 8.5) / 2, 3.0, 8.5 - AZ, 0, ah)
        with face(K, ro, 'right' if sg < 0 else 'left'):
            arcade(K, -6.5, 6.5, 4, ah, 3.3, span_frac=0.7, depth=2.2, ring_a=FA, ring_b=BS, par=True, stepped=True, ring_w=0.3, doors=(1,))
        with face(K, rb, out) as wd:
            ablaq(K, -wd / 2, wd / 2, 0.0, 2, h=0.35)
            course(K, -wd / 2, wd / 2, 4.2, FA, h=0.22, proj=0.1)
            for k in range(4):
                xx = -wd / 2 + wd * (k + 0.5) / 4
                if k == 1:
                    house_door(K, xx, 1.3, 2.6, step=True)
                else:
                    grille_window(K, xx, 1.8, 0.7, 1.0)
                niche(K, xx, 4.6, 0.6, 1.5, back=VOID, shade=(1, 1, 1))
                lattice(K, xx, 4.6, 0.6, 1.5, z=0.06, kind='pointed')
    # --- front range, the corner block and the minaret ------------------------------------------------
    K.block(-12.0, -9.0, 0.0, ah, 8.5, 9.0, FA, top_layer=LR)
    cr = (9.0, 12.0, 8.5, 12.0)
    range_block(K, cr, ah, FA, None, 0, par_h=0.6, stepped=True, par=('front', 'right'), roof=LR)
    with face(K, cr, 'front') as wd:
        ablaq(K, -wd / 2, wd / 2, 0.0, 3, h=0.35)
        grille_window(K, 0.0, 1.8, 0.7, 1.0)
    for sg in (-1, 1):
        fbk = (-9.0, -3.2, 10.7, 12.0) if sg < 0 else (3.2, 9.0, 10.7, 12.0)
        fo = (-9.0, -3.2, 8.5, 12.0) if sg < 0 else (3.2, 9.0, 8.5, 12.0)
        range_block(K, fbk, ah, FA, None, 0, par_h=0.6, stepped=True, par=('front',), mass=False, roof=LR)
        K.mass_rect(sg * 6.1, 10.25, 5.8, 3.5, 0, ah)
        with face(K, fo, 'back'):
            arcade(K, -2.9, 2.9, 2, ah, 3.3, span_frac=0.7, depth=2.2, ring_a=FA, ring_b=BS, par=True, stepped=True, ring_w=0.3)
        with face(K, fbk, 'front') as wd:
            ablaq(K, -wd / 2, wd / 2, 0.0, 3, h=0.35)
            course(K, -wd / 2, wd / 2, 4.3, FA, h=0.22, proj=0.1)
            for xx in (-1.45, 1.45):
                grille_window(K, xx, 1.7, 0.8, 1.1)
                niche(K, xx, 4.7, 0.7, 1.4, back=VOID, shade=(1, 1, 1))
                lattice(K, xx, 4.7, 0.7, 1.4, z=0.06, kind='pointed')
    minaret(K, -10.55, 10.55, s=2.8, shaft=22.0, stages=(0.0, 6.6, 12.0, 17.2))
    # --- entrance portal ---------------------------------------------------------------------------------
    D, ph = 1.4, 11.5
    wall_with_door(K, -3.2, 3.2, 0.0, ph, 8.5, 12.0 - D, 0.0, 2.2, 3.4, FA, top_layer=LR)
    K.mass_rect(0, 10.25, 6.4, 3.5, 0, ph)
    with K.at(0, 0, 12.0):
        portal(K, 0.0, D, 3.6, 5.5, 9.4, -3.2, 3.2, door_w=2.2, door_h=3.4, tiers=5, passage=12.0 - D - 8.5, wall=FA, ring_w=0.45)
        K.block(-3.2, 3.2, 9.4, ph, -D, 0.0, FA)
        ablaq(K, -3.2, 3.2, 9.6, 3, h=0.34)
        parapet(K, 6.4, ph, 0.6, 0.3, FA, FA, stepped=True)
        for sg in (-1, 1):
            star_panel(K, sg * 2.6, 7.5, 0.55, z=0.03)
        K.block(-2.7, 2.7, -0.25, 0.15, 0.0, 0.45, FA, solid=False)
    with K.at(0, 0, 10.25):
        for w, wd in sides(K, 6.4, 3.5, ('right', 'back', 'left')):
            parapet(K, wd, ph, 0.6, 0.3, FA, FA, stepped=True)
            course(K, -wd / 2, wd / 2, 9.6, FA, h=0.2, proj=0.08)
        with side(K, 'back', 6.4, 3.5):
            for sg in (-1, 1):
                open_box(K, sg * 1.1 - 0.15, sg * 1.1 + 0.15, 0.0, 3.4, -0.02, 0.1, FA, 'flr')
            arch_frame(K, 0.0, 3.4, 2.2, 0.3, -0.02, 0.1, FA, BS, n=6, kind='round')
            K.quad([(px, py + 3.4, 0.015) for px, py in opening_poly('round', 2.2, 1.1, n=8)], FA, tint=(0.8, 0.78, 0.74))
            niche(K, 0.0, 6.4, 0.9, 2.0, back=VOID, shade=(1, 1, 1))
            lattice(K, 0.0, 6.4, 0.9, 2.0, z=0.06, kind='pointed')
    # --- court: ablution fountain and treasury kiosk ---------------------------------------------------
    kiosk(K, 0.0, 2.4)
    with K.at(0.0, 0, 2.4), K.cls_as(DECOR):
        K.cyl(0, 0, 1.2, 0.22, 0.8, 8, MARB, solid=False, smooth=False, phase=PI / 8)
        K.cyl(0, 0, 1.04, 0.79, 0.81, 8, WATER, solid=False, smooth=False, phase=PI / 8)
        K.cyl(0, 0, 0.12, 0.8, 1.45, 8, MARB, solid=False)
        K.lathe(0, 0, [(0.1, 1.42), (0.42, 1.55), (0.46, 1.64)], 8, MARB, solid=False)
    kiosk(K, -5.8, 0.6, r=1.15, h=3.6, dome_r=1.2, chamber=2.2)


# =============================================================================================
# Manuscript Library: a madrasa with its library (Damascus, al-Adiliyya / al-Zahiriyya) - a street
# front of ashlar with a muqarnas portal, a court with a pool, two storeys of scholars' cells, a
# great iwan for teaching, the domed reading hall and the founder's domed tomb chamber.
# =============================================================================================
def lectern(K, x, z, yaw=0.0):
    """Folding wooden book stand (kursi) with an open book."""
    with K.cls_as(DECOR), K.at(x, 0, z, yaw):
        for s in (-1, 1):
            K.beam((-0.22, 0.0, s * 0.2), (0.22, 0.75, -s * 0.12), 0.05, 0.04, WOOD, solid=False, tint=(0.5, 0.36, 0.26))
            K.beam((0.22, 0.0, s * 0.2), (-0.22, 0.75, -s * 0.12), 0.05, 0.04, WOOD, solid=False, tint=(0.5, 0.36, 0.26))
        K.quad([(-0.26, 0.72, -0.18), (0.0, 0.76, -0.2), (0.0, 0.86, 0.12), (-0.26, 0.82, 0.14)], CAN, two_sided=True, tint=(0.95, 0.9, 0.78))
        K.quad([(0.0, 0.76, -0.2), (0.26, 0.72, -0.18), (0.26, 0.82, 0.14), (0.0, 0.86, 0.12)], CAN, two_sided=True, tint=(0.95, 0.9, 0.78))


def book_chest(K, x, z, yaw=0.0):
    with K.cls_as(DECOR), K.at(x, 0, z, yaw):
        K.box(0, 0, 0, 1.1, 0.6, 0.6, WOOD, solid=False, tint=(0.45, 0.32, 0.24))
        K.box(0, 0.6, 0, 1.12, 0.08, 0.62, WOOD, solid=False, tint=(0.4, 0.28, 0.2))
        for s in (-1, 1):
            K.box(s * 0.4, 0.05, 0.0, 0.06, 0.62, 0.64, BRASS, solid=False, tint=(0.7, 0.6, 0.45))


def manuscript_library(K):
    CZ0, CZ1 = -2.6, 4.0
    paving(K, -5.4, 5.4, CZ0, CZ1, FL, tint=(1.0, 0.98, 0.95))
    with K.cls_as(DECOR):
        for x0, x1, z0, z1 in ((-5.4, 5.4, CZ0, CZ0 + 0.3), (-5.4, 5.4, CZ1 - 0.3, CZ1), (-5.4, -5.1, CZ0, CZ1), (5.1, 5.4, CZ0, CZ1)):
            K.block(x0, x1, -0.2, 0.09, z0, z1, BS, solid=False)
    pool(K, 0.0, 0.9, 2.2, 3.0, h=0.42)
    with K.cls_as(DECOR):
        K.cyl(0.0, 0.9, 0.09, 0.3, 0.85, 8, MARB, solid=False)
        K.lathe(0.0, 0.9, [(0.08, 0.82), (0.32, 0.92), (0.35, 0.98)], 8, MARB, solid=False)
    # --- street front with the portal ------------------------------------------------------------
    for sgn in (-1, 1):
        box = (-8.5, -2.6, CZ1, 7.0) if sgn < 0 else (2.6, 8.5, CZ1, 7.0)
        out = 'left' if sgn < 0 else 'right'
        range_block(K, box, 8.0, FA, None, 0, par_h=0.6, stepped=True, par=('front', 'back', out))
        with face(K, box, 'front') as wd:
            ablaq(K, -wd / 2, wd / 2, 0.0, 3, h=0.38)
            ablaq(K, -wd / 2, wd / 2, 7.1, 2, h=0.3)
            course(K, -wd / 2, wd / 2, 3.8, FA, h=0.2, proj=0.1)
            for xx in (-1.5, 1.5):
                grille_window(K, xx, 1.7, 0.8, 1.1)
                niche(K, xx, 4.5, 0.8, 2.0, back=VOID, shade=(1, 1, 1))
                lattice(K, xx, 4.5, 0.8, 2.0, z=0.06, kind='pointed')
        with face(K, box, 'back') as wd:
            house_door(K, 1.5 * sgn, 0.95, 2.1, step=False, tymp=False)
            lattice_window(K, 1.5 * sgn, 4.6, 0.8, 1.2, box=True)
        with face(K, box, out):
            grille_window(K, 0.0, 4.8, 0.6, 0.8)
    D, ph = 1.4, 11.0
    wall_with_door(K, -2.6, 2.6, 0.0, ph, CZ1, 7.0 - D, 0.0, 1.6, 2.8, FA, top_layer=FL)
    K.mass_rect(0, (CZ1 + 7.0) / 2, 5.2, 7.0 - CZ1, 0, ph)
    with K.at(0, 0, 7.0):
        portal(K, 0.0, D, 3.0, 4.7, 8.6, -2.6, 2.6, door_w=1.6, door_h=2.8, tiers=5, passage=7.0 - D - CZ1, wall=FA, ring_w=0.4)
        K.block(-2.6, 2.6, 8.6, ph, -D, 0.0, FA)
        ablaq(K, -2.6, 2.6, 8.8, 3, h=0.34)
        parapet(K, 5.2, ph, 0.55, 0.3, FA, FA, stepped=True)
        for sg in (-1, 1):
            star_panel(K, sg * 2.08, 6.9, 0.5, z=0.03)
        K.block(-2.3, 2.3, -0.25, 0.14, 0.0, 0.45, FA, solid=False)
    with K.at(0, 0, (CZ1 + 7.0) / 2):
        for w, wd in sides(K, 5.2, 7.0 - CZ1, ('right', 'back', 'left')):
            parapet(K, wd, ph, 0.55, 0.3, FA, FA, stepped=True)
        with side(K, 'back', 5.2, 7.0 - CZ1):
            for sg in (-1, 1):
                open_box(K, sg * 0.8 - 0.14, sg * 0.8 + 0.14, 0.0, 2.8, -0.02, 0.1, FA, 'flr')
            arch_frame(K, 0.0, 2.8, 1.6, 0.26, -0.02, 0.1, FA, BS, n=6, kind='round')
            K.quad([(px, py + 2.8, 0.015) for px, py in opening_poly('round', 1.6, 0.8, n=8)], FA, tint=(0.8, 0.78, 0.74))
            lattice_window(K, 0.0, 5.6, 1.0, 1.4, box=True)
    # --- scholars' cells (two storeys) on the sides of the court ----------------------------------
    for sgn in (-1, 1):
        box = (-8.5, -5.4, CZ0, CZ1) if sgn < 0 else (5.4, 8.5, CZ0, CZ1)
        inn, out = ('right', 'left') if sgn < 0 else ('left', 'right')
        range_block(K, box, 7.4, FA, None, 0, par_h=0.6, stepped=True, par=(inn, out))
        with face(K, box, inn) as wd:
            course(K, -wd / 2, wd / 2, 3.5, FA, h=0.22, proj=0.1)
            ablaq(K, -wd / 2, wd / 2, 6.5, 2, h=0.26)
            for k in range(3):
                xx = -wd / 2 + wd * (k + 0.5) / 3
                house_door(K, xx, 0.9, 2.1, step=False, tymp=(k == 1))
                niche(K, xx, 4.1, 0.7, 1.7, back=VOID, shade=(1, 1, 1))
                lattice(K, xx, 4.1, 0.7, 1.7, z=0.06, kind='pointed')
        with face(K, box, out) as wd:
            for k in range(2):
                grille_window(K, -1.6 + 3.2 * k, 4.6, 0.5, 0.7)
    # --- the teaching iwan ------------------------------------------------------------------------
    K.block(-3.0, 3.0, -1.0, 0.06, -7.0, CZ0, FA)
    K.mass_rect(0, (CZ0 - 7.0) / 2, 6.0, CZ0 + 7.0, 0, 11.0)
    with K.at(0, 0, CZ0):
        iwan(K, 6.0, CZ0 + 7.0, 11.0, 3.8, 4.4, ring_w=0.48, back='window', pishtaq=True, floor=0.35)
        ablaq(K, -3.0, 3.0, 9.6, 3, h=0.3)
        parapet(K, 6.0, 11.0, 0.55, 0.3, FA, FA, stepped=True)
        for sg in (-1, 1):
            star_panel(K, sg * 2.35, 8.0, 0.5, z=0.03)
        with K.at(0, 0.35, -2.4):
            for sg in (-1, 1):
                lectern(K, sg * 0.9, 0.0, yaw=0.0)
            book_chest(K, 0.0, -1.2)
            with K.cls_as(DECOR):
                K.quad([(-1.6, 0.01, -1.5), (1.6, 0.01, -1.5), (1.6, 0.01, 1.4), (-1.6, 0.01, 1.4)][::-1], CAN, tint=(0.62, 0.3, 0.22))
    with K.at(0, 0, (CZ0 - 7.0) / 2):
        for w, wd in sides(K, 6.0, CZ0 + 7.0, ('right', 'back', 'left')):
            parapet(K, wd, 11.0, 0.55, 0.3, FA, FA, stepped=True)
        K.frame('flat', c=(0, 10.7, 0), sx=6.0, sz=CZ0 + 7.0)
    # --- domed reading hall (left) and the tomb chamber (right) -------------------------------------
    for sgn in (-1, 1):
        qb = (-8.5, -3.0, -7.0, CZ0) if sgn < 0 else (3.0, 8.5, -7.0, CZ0)
        out = 'left' if sgn < 0 else 'right'
        hh = 8.6 if sgn < 0 else 8.0
        range_block(K, qb, hh, FA, None, 0, par_h=0.55, stepped=True, par=('front', 'back', out))
        with face(K, qb, 'front') as wd:
            house_door(K, -0.9 * sgn, 1.1, 2.4, step=True)
            ablaq(K, -wd / 2, wd / 2, 3.5, 2, h=0.3)
            niche(K, 0.9 * sgn, 1.1, 0.9, 2.0, back=VOID, shade=(1, 1, 1))
            lattice(K, 0.9 * sgn, 1.1, 0.9, 2.0, z=0.06, kind='pointed')
            for xx in (-1.3, 1.3):
                niche(K, xx, 4.6, 0.7, 2.0, back=VOID, shade=(1, 1, 1))
                lattice(K, xx, 4.6, 0.7, 2.0, z=0.06, kind='pointed')
        with face(K, qb, out) as wd:
            for xx in (-1.2, 1.2):
                niche(K, xx, 4.4, 0.7, 2.0, back=VOID, shade=(1, 1, 1))
                lattice(K, xx, 4.4, 0.7, 2.0, z=0.06, kind='pointed')
            course(K, -wd / 2, wd / 2, 3.6, FA, h=0.2, proj=0.08)
        with face(K, qb, 'back') as wd:
            grille_window(K, 0.0, 4.8, 0.6, 0.9)
        cx, cz = (qb[0] + qb[1]) / 2, (qb[2] + qb[3]) / 2
        if sgn < 0:
            palace_dome(K, cx, cz, 1.95, hh, layer=FA, drum=1.4, windows=8)
        else:
            palace_dome(K, cx, cz, 1.75, hh, layer=FA, drum=0.7, windows=0, ribs=True)
    # --- court life ---------------------------------------------------------------------------------
    for cx, cz in ((-4.1, -1.6), (4.1, -1.6)):
        P.citrus(K, cx, cz, h=3.0, r=0.95)
    book_chest(K, -4.4, 3.0, yaw=0.2)
    book_chest(K, 2.9, 3.2, yaw=-0.15)
    ay_palm(K, 4.4, 3.0, h=9.5, lean=(-0.3, -0.5))
    # a timber belvedere on the roof of the east cells, for reading in the evening breeze
    with K.cls_as(DECOR):
        for xx in (5.8, 8.1):
            for zz in (-2.2, 0.7, 3.6):
                K.beam((xx, 7.4, zz), (xx, 9.4, zz), 0.13, 0.13, TIM, solid=False)
            K.beam((xx, 9.4, -2.4), (xx, 9.4, 3.8), 0.12, 0.14, TIM, solid=False)
        K.quad([(5.6, 9.5, 3.9), (8.3, 9.5, 3.9), (8.3, 9.5, -2.5), (5.6, 9.5, -2.5)], CAN, two_sided=True, tint=(0.86, 0.78, 0.64))
        K.quad([(5.6, 7.42, 3.6), (8.3, 7.42, 3.6), (8.3, 7.42, -2.2), (5.6, 7.42, -2.2)], CAN, tint=(0.55, 0.28, 0.2))
    with K.at(0, 7.4, 0):
        book_chest(K, 7.6, -1.4, yaw=PI / 2)
        lectern(K, 6.6, 1.4, yaw=-0.4)
    lectern(K, -2.6, 2.6, yaw=0.6)
    with K.cls_as(DECOR):
        for sg in (-1, 1):
            K.block(sg * 2.2 - 0.9, sg * 2.2 + 0.9, 0.0, 0.42, -2.25, -1.85, FA, solid=False)
    P.jars(K, 4.6, 0.6, n=2)


# =============================================================================================
# Palace Arsenal (dar al-sina'a / zardkhana): three long vaulted halls of ashlar with lime-plastered
# pointed vaults and great arched ends, a forge with a tall chimney, the arsenal clerk's house, and a
# walled yard where a mangonel is half built among timber stacks and piles of dressed stone shot.
# =============================================================================================
def vault_hall(K, x0, x1, z0, z1, h=6.0, rise=2.6, span=3.8, spring=3.0, front_open=True):
    """Hall roofed by a pointed barrel vault running along z: ashlar walls, the vault as a convex
    plastered prism, a great pointed arch in the front gable (z1) with leaves standing open."""
    xc = (x0 + x1) / 2
    hw = (x1 - x0) / 2
    t = 0.6
    K.block(x0, x0 + t, 0.0, h, z0, z1 - 0.9, FA)
    K.block(x1 - t, x1, 0.0, h, z0, z1 - 0.9, FA)
    K.block(x0 + t, x1 - t, 0.0, h, z0, z0 + t, FA)
    arch_wall(K, x0, x1, h, xc, span, spring, z1 - 0.9, z1, FA, ring_layer=FA, n=10, ring=0.42, jamb_layer=FA)
    with K.at(xc, 0, z1):
        arch_frame(K, 0.0, spring, span + 0.84, 0.14, -0.02, 0.06, FA, n=8)
    cur, _ = arch_curve('pointed', x1 - x0, n=12)
    ap = max(py for px, py in cur)
    poly = [(xc + px, h + py * rise / ap) for px, py in cur][::-1]
    K.prism(poly, z0 - 0.05, z1 + 0.05, LR, cls=ROOF, tint=_wt(K, WARM))
    K.mass_rect(xc, (z0 + z1) / 2, x1 - x0, z1 - z0, 0, h + rise)
    K.frame('gable', a=(xc, h + rise - 0.2, z0), b=(xc, h + rise - 0.2, z1), half=hw - 0.2, eave=h)
    with K.cls_as(DECOR):
        K.block(x0 + t, x1 - t, -0.2, 0.05, z0 + t, z1 - 0.9, EARTH, solid=False, tint=(0.8, 0.74, 0.66))
        K.quad([(x0 + t, 0.0, z0 + t + 0.01), (x1 - t, 0.0, z0 + t + 0.01), (x1 - t, h, z0 + t + 0.01), (x0 + t, h, z0 + t + 0.01)], VOID,
               tint=(1, 1, 1))
        # timber leaves of the great door, standing open against the jambs
        for sg in (-1, 1):
            K.block(xc + sg * span / 2 - (0.0 if sg < 0 else 0.0) - 0.05, xc + sg * span / 2 + 0.05, 0.0, spring + 0.6, z1 - 0.9 - span / 2, z1 - 0.9,
                    WOOD, solid=False, tint=(0.45, 0.34, 0.26))
    with K.at(xc, 0, z1):
        open_box(K, -hw, hw, h - 0.05, h + 0.18, -0.02, 0.12, FA, 'ftb')
        ablaq(K, -hw, hw, 0.0, 2, h=0.32)
    # small oculus lattice in the gable end
    with K.at(xc, 0, z1 + 0.05):
        lattice(K, 0.0, h + 0.55, 0.8, 0.9, z=0.04, kind='pointed')


def mangonel_frame(K, x, z, yaw=0.0):
    """Counterweight mangonel half built: the sole frame and the two A-trestles are up, the axle is
    set, the long throwing arm lies on trestles waiting to be hoisted, the box frame beside it."""
    TW = (0.68, 0.56, 0.44)
    with K.cls_as(DECOR), K.at(x, 0, z, yaw):
        for s in (-1, 1):
            K.beam((s * 1.0, 0.18, -2.8), (s * 1.0, 0.18, 2.8), 0.32, 0.32, TIM, solid=False, tint=TW)
        for zz in (-2.4, 0.0, 2.4):
            K.beam((-1.3, 0.45, zz), (1.3, 0.45, zz), 0.28, 0.28, TIM, solid=False, tint=TW)
        for s in (-1, 1):
            K.beam((s * 1.0, 0.3, -2.2), (s * 1.0, 4.6, 0.0), 0.26, 0.26, TIM, solid=False, tint=TW)
            K.beam((s * 1.0, 0.3, 2.2), (s * 1.0, 4.6, 0.0), 0.26, 0.26, TIM, solid=False, tint=TW)
            K.beam((s * 1.0, 0.3, 0.0), (s * 1.0, 4.6, 0.0), 0.24, 0.24, TIM, solid=False, tint=TW)
            K.beam((s * 1.0, 2.2, -1.2), (s * 1.0, 2.2, 1.2), 0.18, 0.18, TIM, solid=False, tint=TW)
        K.beam((-1.4, 4.55, 0.0), (1.4, 4.55, 0.0), 0.22, 0.22, IRON, solid=False)
        # the arm on two trestles alongside
        for zz in (-3.0, 2.0):
            for s in (-1, 1):
                K.beam((2.3 + s * 0.35, 0.0, zz), (2.3, 0.9, zz), 0.08, 0.08, TIM, solid=False)
        K.beam((2.3, 1.05, -3.6), (2.3, 1.05, 3.2), 0.3, 0.34, TIM, solid=False, tint=(0.72, 0.6, 0.46))
        K.box(2.3, 1.2, 2.7, 0.5, 0.25, 0.9, IRON, solid=False)
        # the counterweight box frame and a sling
        K.block(-3.4, -2.2, 0.0, 1.2, -0.8, 0.8, WOOD, solid=False, tint=(0.6, 0.48, 0.36))
        for xx in (-3.3, -2.3):
            K.beam((xx, 1.2, -0.8), (xx, 1.2, 0.8), 0.1, 0.12, TIM, solid=False)
        K.quad([(-0.5, 0.02, 2.4), (0.5, 0.02, 2.4), (0.5, 0.02, 3.1), (-0.5, 0.02, 3.1)][::-1], CAN, tint=(0.6, 0.48, 0.32))


def palace_arsenal(K):
    with K.cls_as(DECOR):
        K.block(-10.5, 10.5, -0.25, 0.04, 1.0, 8.0, EARTH, solid=False, tint=(0.95, 0.88, 0.78))
    # --- the three vaulted halls -------------------------------------------------------------------
    for i, (x0, x1) in enumerate(((-10.5, -4.9), (-4.9, 0.7), (0.7, 6.3))):
        vault_hall(K, x0 + (0.0 if i == 0 else 0.01), x1, -8.5, 1.0, h=6.0, rise=2.7, span=3.6, spring=3.0)
    for x0, x1 in ((-10.5, -4.9),):
        with face(K, (x0, x1, -8.5, 1.0), 'left') as wd:
            for k in range(3):
                niche(K, -wd / 2 + 1.8 + (wd - 3.6) * k / 2, 3.2, 0.5, 1.6, slit_h=0.9)
            ablaq(K, -wd / 2, wd / 2, 0.0, 2, h=0.32)
    # inside: timbers, a mangonel arm, crates of bolts, wheels
    timber_stack(K, -7.7, -3.6, length=6.0, yaw=PI / 2, rows=3)
    P.crates(K, -2.2, -5.6)
    with K.cls_as(DECOR):
        for k in range(3):
            disc(K, 1.5 + k * 0.3, 0.75, -5.8 + k * 0.1, 0.75, 0.14, WOOD, n=12, yaw=PI / 2, tint=(0.55, 0.42, 0.3))
        K.beam((3.2, 0.3, -6.5), (3.2, 0.3, -0.5), 0.3, 0.34, TIM, solid=False, tint=(0.72, 0.6, 0.46))
    stone_shot(K, 4.6, -4.2, n=10, r=0.28)
    # --- the forge, its chimney, and the clerk's house ------------------------------------------------
    fb = (6.3, 10.5, -8.5, -2.6)
    range_block(K, fb, 5.4, FA, None, 0, par_h=0.6, par=('front', 'right', 'back'), roof=FL)
    with face(K, fb, 'front') as wd:
        K.quad([(-1.4, 0.0, 0.02), (1.4, 0.0, 0.02), (1.4, 2.9, 0.02), (-1.4, 2.9, 0.02)], VOID)
        open_box(K, -1.65, 1.65, 2.9, 3.25, -0.02, 0.2, TIM, 'ftb', tint=(0.42, 0.33, 0.26))
        ablaq(K, -wd / 2, wd / 2, 3.6, 2, h=0.3)
    with face(K, fb, 'right') as wd:
        grille_window(K, 0.0, 2.6, 0.6, 0.7)
    K.block(8.6, 10.1, 5.4, 12.4, -8.3, -6.9, FA, top_layer=FL)
    K.mass_rect(9.35, -7.6, 1.5, 1.4, 5.4, 12.6)
    with K.cls_as(DECOR):
        K.block(8.45, 10.25, 12.4, 12.62, -8.45, -6.75, FA, solid=False)
        for dx, dz in ((-0.55, -0.45), (0.55, -0.45), (-0.55, 0.45), (0.55, 0.45)):
            K.block(9.35 + dx - 0.15, 9.35 + dx + 0.15, 12.62, 13.0, -7.6 + dz - 0.15, -7.6 + dz + 0.15, FA, solid=False)
        K.block(8.45, 10.25, 13.0, 13.15, -8.45, -6.75, FA, solid=False)
        K.quad([(8.85, 12.63, -7.25), (9.85, 12.63, -7.25), (9.85, 12.63, -7.95), (8.85, 12.63, -7.95)], VOID)
    with K.at(8.4, 0, -1.2):
        shelter(K, -1.9, 1.9, -1.4, 1.1, h=2.8, layer=CAN)
        P.forge(K, -0.6, -0.4, FA)
        P.anvil(K, 0.9, 0.2)
    ck = (6.3, 10.5, 1.2, 4.8)
    range_block(K, ck, 7.4, LR, FA, 1.0, par_h=0.6, par=('front', 'right', 'back', 'left'))
    with face(K, ck, 'left') as wd:
        house_door(K, 0.6, 1.0, 2.2, step=True, tymp=False)
        lattice_window(K, -0.6, 4.4, 0.8, 1.2, box=True)
    with face(K, ck, 'front') as wd:
        grille_window(K, -1.0, 1.6, 0.6, 0.8)
        mashrabiya(K, 0.6, 3.9, 1.8, 1.6, d=0.45)
    with face(K, ck, 'right'):
        grille_window(K, 0.0, 4.6, 0.5, 0.6)
    # --- yard wall and gate -----------------------------------------------------------------------------
    for x0, x1 in ((-10.5, -2.6), (2.6, 10.5)):
        yb = (x0, x1, 7.9, 8.5)
        K.block(x0, x1, 0.0, 2.4, 7.9, 8.5, FA, top_layer=FL)
        with face(K, yb, 'front') as wd:
            merlons(K, wd, 2.4, t=0.3, parapet=0.45, mh=0.75, mw=0.6, gap=0.4, slits=False, layer=FA)
            ablaq(K, -wd / 2, wd / 2, 0.0, 2, h=0.3)
    K.block(-10.5, -9.9, 0.0, 2.4, 1.0, 7.9, FA, top_layer=FL)
    K.block(9.9, 10.5, 0.0, 2.4, 4.8, 7.9, FA, top_layer=FL)
    for sg in (-1, 1):
        K.block(sg * 2.2 - 0.4, sg * 2.2 + 0.4, 0.0, 4.0, 7.8, 8.6, FA)
        K.box(sg * 2.2, 4.0, 8.2, 1.0, 0.25, 1.0, FA, solid=False)
        finial(K, sg * 2.2, 8.2, 4.25, 0.5)
        banner(K, sg * 2.2, 1.2, 8.62, w=0.7, h=2.4)
    # --- the yard ---------------------------------------------------------------------------------------
    mangonel_frame(K, -5.2, 4.5, yaw=0.0)
    timber_stack(K, 0.6, 3.0, length=4.2, yaw=0.1, rows=3)
    timber_stack(K, -9.4, 6.2, length=2.6, yaw=PI / 2, rows=2)
    stone_shot(K, 2.9, 6.6, n=10, r=0.3)
    stone_shot(K, 4.6, 6.8, n=6, r=0.3)
    P.cart(K, 4.6, 3.2, yaw=-0.4, load='stone')
    P.crates(K, -1.6, 6.9, yaw=0.2)
    P.barrels(K, 8.6, 6.5, n=3)
    with K.cls_as(DECOR):
        disc(K, -1.2, 0.55, 3.9, 0.5, 0.18, FS, n=12, yaw=0.0, tint=(0.8, 0.78, 0.74))
        K.beam((-1.2, 0.0, 3.6), (-1.2, 0.55, 3.9), 0.08, 0.08, TIM, solid=False)
        K.beam((-1.2, 0.0, 4.2), (-1.2, 0.55, 3.9), 0.08, 0.08, TIM, solid=False)
        K.beam((-1.45, 0.55, 3.9), (-0.95, 0.55, 3.9), 0.06, 0.06, IRON, solid=False)


# =============================================================================================
# Emerald Palace (wonder): the sultan's palace of the citadel (Aleppo's Ayyubid palace, Qasr al-Ablaq)
# - an ablaq pishtaq with a great muqarnas portal between bossage corner towers, a court of four
# iwans with a quartered garden and a water channel fed by a salsabil, loggias on two storeys, and
# behind the main iwan the throne hall under a great stone dome flanked by two smaller domes.
# =============================================================================================
def salsabil(K, w=1.0, h=1.6):
    """Inclined marble slab rippled with chevrons down which water runs (frame: wall at z = 0)."""
    with K.cls_as(DECOR):
        n = 6
        for i in range(n):
            y0 = 0.4 + h * i / n
            y1 = 0.4 + h * (i + 1) / n
            z0 = 0.5 * (1 - i / n)
            z1 = 0.5 * (1 - (i + 1) / n)
            K.quad([(-w / 2, y0, z0 + 0.02), (w / 2, y0, z0 + 0.02), (w / 2, y1, z1 + 0.02), (-w / 2, y1, z1 + 0.02)],
                   MARB if i % 2 == 0 else WATER, tint=(0.95, 0.95, 0.95))
        K.block(-w / 2 - 0.12, w / 2 + 0.12, 0.0, 0.45, 0.0, 0.7, MARB, solid=False)
        K.block(-w / 2 + 0.05, w / 2 - 0.05, 0.4, 0.46, 0.05, 0.62, WATER, solid=False)
        niche(K, 0.0, h + 0.4, w, 1.1, back=MOS, shade=(0.85, 0.85, 0.85), fw=0.14, sill=False)


def emerald_palace(K):
    CZ0, CZ1 = -2.6, 9.0
    paving(K, -10.0, 10.0, CZ0, CZ1, MARB, tint=(0.96, 0.95, 0.92))
    # --- corner towers ----------------------------------------------------------------------------
    for sx_ in (-1, 1):
        for sz_ in (-1, 1):
            tx, tz = sx_ * 12.5, sz_ * 10.5
            outx = 'right' if sx_ > 0 else 'left'
            outz = 'front' if sz_ > 0 else 'back'
            ay_tower(K, tx, tz, 4.4, 14.5, talus_h=2.6, batter=0.3, niche_rows=((4.0, 1, 2.8),), courses=(7.6, 11.6),
                     machic=(), hut=False)
            with K.at(tx, 0, tz):
                for w in (outz, outx):
                    with side(K, w, 4.4, 4.4):
                        niche(K, 0.0, 8.4, 0.9, 2.2, back=VOID, shade=(1, 1, 1))
                        lattice(K, 0.0, 8.4, 0.9, 2.2, z=0.06, kind='pointed')
                if sz_ > 0:
                    with side(K, 'front', 4.4, 4.4):
                        banner(K, 0.0, 9.8, 0.2, w=1.2, h=3.4)
    # --- the front range and the great portal -------------------------------------------------------
    for sg in (-1, 1):
        fbk = (-10.0, -4.4, 10.6, 13.0) if sg < 0 else (4.4, 10.0, 10.6, 13.0)
        fo = (-10.0, -4.4, CZ1, 13.0) if sg < 0 else (4.4, 10.0, CZ1, 13.0)
        range_block(K, fbk, 11.0, FA, None, 0, par=(), mass=False, roof=FL)
        K.mass_rect(sg * 7.2, 11.0, 5.6, 4.0, 0, 12.6)
        with face(K, fbk, 'front') as wd:
            merlons(K, wd, 11.0, t=0.4, parapet=0.7, mh=1.0, mw=0.7, gap=0.45, slits=False, layer=FA)
            for y in (0.0, 3.4, 7.0):
                ablaq(K, -wd / 2, wd / 2, y, 2, h=0.36)
            for y in (9.6, 10.2):
                ablaq(K, -wd / 2, wd / 2, y, 1, h=0.3, start=1 if y > 10 else 0)
            for xx in (-1.4, 1.4):
                grille_window(K, xx, 1.6, 0.8, 1.1)
            mashrabiya(K, 0.0, 4.6, 2.4, 1.9, d=0.22)
            for xx in (-1.9, 1.9):
                niche(K, xx, 4.3, 0.6, 2.0, back=VOID, shade=(1, 1, 1))
                lattice(K, xx, 4.3, 0.6, 2.0, z=0.06, kind='pointed')
        with face(K, fo, 'back') as wd:
            arcade(K, -wd / 2, wd / 2, 2, 4.8, 2.4, span_frac=0.7, depth=1.6, ring_a=MARB, ring_b=BS, par=False, ring_w=0.3, doors=(0, 1))
        with face(K, fbk, 'back') as wd:
            course(K, -wd / 2, wd / 2, 4.8, FA, h=0.22, proj=0.1)
            for xx in (-1.4, 1.4):
                lattice_window(K, xx, 6.2, 0.9, 1.5, box=True)
            parapet(K, wd, 11.0, 0.6, 0.3, FA, FA, stepped=True)
    D, ph = 2.0, 17.0
    wall_with_door(K, -4.4, 4.4, 0.0, ph, CZ1, 13.0 - D, 0.0, 2.6, 4.2, FA, top_layer=FL)
    K.mass_rect(0, (CZ1 + 13.0) / 2, 8.8, 13.0 - CZ1, 0, ph + 0.6)
    with K.at(0, 0, 13.0):
        portal(K, 0.0, D, 5.0, 8.2, 14.0, -4.4, 4.4, door_w=2.6, door_h=4.2, tiers=7, passage=13.0 - D - CZ1, wall=FA, ring_w=0.6)
        K.block(-4.4, 4.4, 14.0, ph, -D, 0.0, FA)
        open_box(K, -3.3, 3.3, 12.5, 13.25, -0.02, 0.04, MOS, 'f')
        open_box(K, -3.45, 3.45, 12.38, 12.5, -0.02, 0.07, FA, 'ft')
        open_box(K, -3.45, 3.45, 13.25, 13.37, -0.02, 0.07, FA, 'fb')
        for k in range(4):
            ablaq(K, -4.4, 4.4, 14.25 + k * 0.62, 1, h=0.31, start=k)
        for y in (0.9, 2.2):
            ablaq(K, -4.4, -3.7, y, 2, h=0.3)
            ablaq(K, 3.7, 4.4, y, 2, h=0.3)
        parapet(K, 8.8, ph, 0.6, 0.3, FA, FA, stepped=True)
        for sg in (-1, 1):
            star_panel(K, sg * 3.55, 12.0, 0.75, z=0.03)
            star_panel(K, sg * 3.75, 6.2, 0.55, z=0.03)
            banner(K, sg * 3.95, 7.6, 0.22, w=0.8, h=3.0)
        K.block(-3.6, 3.6, -0.25, 0.16, 0.0, 0.45, FA, solid=False)
        K.block(-3.0, 3.0, -0.25, 0.32, 0.0, 0.25, FA, solid=False)
    with K.at(0, 0, (CZ1 + 13.0) / 2):
        for w, wd in sides(K, 8.8, 13.0 - CZ1, ('right', 'back', 'left')):
            parapet(K, wd, ph, 0.6, 0.3, FA, FA, stepped=True)
            course(K, -wd / 2, wd / 2, 13.6, FA, h=0.22, proj=0.1)
        with side(K, 'back', 8.8, 13.0 - CZ1):
            for sg in (-1, 1):
                open_box(K, sg * 1.3 - 0.2, sg * 1.3 + 0.2, 0.0, 4.2, -0.02, 0.12, FA, 'flr')
            arch_frame(K, 0.0, 4.2, 2.6, 0.34, -0.02, 0.12, MARB, BS, n=8, kind='round')
            K.quad([(px, py + 4.2, 0.015) for px, py in opening_poly('round', 2.6, 1.3, n=8)], FA, tint=(0.8, 0.78, 0.74))
            mashrabiya(K, 0.0, 7.4, 2.6, 2.2, d=0.55)
            ablaq(K, -4.4, 4.4, 12.0, 2, h=0.34)
    # --- side ranges with the side iwans -------------------------------------------------------------
    for sg in (-1, 1):
        inn, out = ('right', 'left') if sg < 0 else ('left', 'right')
        for z0, z1 in ((-8.0, -2.6), (3.4, 8.0)):
            sb = (-15.0, -11.6, z0, z1) if sg < 0 else (11.6, 15.0, z0, z1)
            so = (-15.0, -10.0, z0, z1) if sg < 0 else (10.0, 15.0, z0, z1)
            range_block(K, sb, 10.0, FA, None, 0, par=(), mass=False, roof=FL)
            K.mass_rect(sg * 12.5, (z0 + z1) / 2, 5.0, z1 - z0, 0, 11.6)
            with face(K, so, inn) as wd:
                arcade(K, -wd / 2, wd / 2, 2, 4.6, 2.3, span_frac=0.7, depth=1.6, ring_a=MARB, ring_b=BS, par=False, ring_w=0.28, doors=(0,))
            with face(K, sb, inn) as wd:
                for xx in (-1.2, 1.2):
                    lattice_window(K, xx, 6.0, 0.8, 1.4, box=True)
                course(K, -wd / 2, wd / 2, 4.6, FA, h=0.2, proj=0.1)
                parapet(K, wd, 10.0, 0.6, 0.3, FA, FA, stepped=True)
            with face(K, sb, out) as wd:
                merlons(K, wd, 10.0, t=0.4, parapet=0.7, mh=1.0, mw=0.7, gap=0.45, slits=False)
                for y in (0.0, 5.0):
                    ablaq(K, -wd / 2, wd / 2, y, 2, h=0.36)
                niche(K, 0.0, 2.0, 0.5, 2.2, slit_h=1.2)
                lattice_window(K, 0.0, 6.4, 0.8, 1.3, box=True)
        # the side iwan
        ib = (-15.0, -10.0, -2.6, 3.4) if sg < 0 else (10.0, 15.0, -2.6, 3.4)
        K.block(ib[0], ib[1], -1.0, 0.06, ib[2], ib[3], FA)
        K.mass_rect(sg * 12.5, 0.4, 5.0, 6.0, 0, 12.6)
        with face(K, ib, inn):
            iwan(K, 6.0, 5.0, 12.0, 3.8, 5.0, ring_w=0.5, back='window', pishtaq=True, floor=0.35)
            ablaq(K, -3.0, 3.0, 10.6, 2, h=0.3)
            parapet(K, 6.0, 12.0, 0.6, 0.3, FA, FA, stepped=True)
            for s2 in (-1, 1):
                star_panel(K, s2 * 2.35, 9.0, 0.5, z=0.03)
        with face(K, ib, out) as wd:
            merlons(K, wd, 12.0, t=0.4, parapet=0.7, mh=1.0, mw=0.7, gap=0.45, slits=False)
            for y in (0.0, 5.0, 9.4):
                ablaq(K, -wd / 2, wd / 2, y, 2, h=0.36)
            box_machicolation(K, 0.0, 11.9, ST, w=2.0, d=0.45, h=2.0)
            for xx in (-1.6, 1.6):
                niche(K, xx, 2.2, 0.5, 2.4, slit_h=1.3)
        for w in ('front', 'back'):
            with face(K, ib, w) as wd:
                parapet(K, wd, 12.0, 0.6, 0.3, FA, FA, stepped=True)
    # --- the throne iwan and the great dome -----------------------------------------------------------
    K.block(-5.2, 5.2, 0.0, 15.0, -13.0, -5.6, FA, top_layer=LR)
    K.mass_rect(0, -7.8, 10.4, 10.4, 0, 15.0)
    with K.at(0, 0, CZ0):
        iwan(K, 10.4, 3.0, 15.0, 6.0, 6.6, ring_w=0.7, back='door', pishtaq=True, floor=0.45)
        for k in range(3):
            ablaq(K, -5.2, 5.2, 12.9 + k * 0.5, 1, h=0.25, start=k)
        open_box(K, -4.0, 4.0, 12.25, 12.8, -0.02, 0.04, MOS, 'f')
        parapet(K, 10.4, 15.0, 0.6, 0.3, FA, FA, stepped=True)
        for sg in (-1, 1):
            star_panel(K, sg * 4.7, 11.3, 0.6, z=0.03)
            star_panel(K, sg * 4.7, 3.4, 0.6, z=0.03)
        with K.at(-1.9, 0.45, -3.0 + 0.45):
            salsabil(K, 0.9, 1.4)
    with K.at(0, 0, -7.8):
        for w, wd in sides(K, 10.4, 10.4, ('right', 'back', 'left')):
            parapet(K, wd, 15.0, 0.6, 0.3, FA, FA, stepped=True)
            course(K, -wd / 2, wd / 2, 13.0, FA, h=0.24, proj=0.1)
            ablaq(K, -wd / 2, wd / 2, 13.4, 2, h=0.3)
            for xx in (-2.6, 0.0, 2.6):
                niche(K, xx, 11.0 if w != 'back' else 6.0, 0.7, 1.6, back=VOID, shade=(1, 1, 1))
                lattice(K, xx, 11.0 if w != 'back' else 6.0, 0.7, 1.6, z=0.06, kind='pointed')
        K.frame('flat', c=(0, 14.7, 0), sx=10.4, sz=10.4)
    palace_dome(K, 0.0, -7.8, 4.5, 15.0, layer=FA, drum=1.8, windows=16, ribs=True, n=24)
    # --- back wings with loggias and the two lesser domes -----------------------------------------------
    for sg in (-1, 1):
        wb = (-10.0, -5.2, -13.0, -4.2) if sg < 0 else (5.2, 10.0, -13.0, -4.2)
        wo = (-10.0, -5.2, -13.0, CZ0) if sg < 0 else (5.2, 10.0, -13.0, CZ0)
        out = 'left' if sg < 0 else 'right'
        range_block(K, wb, 11.0, FA, None, 0, par=('back',), stepped=True, mass=False, roof=FL)
        K.mass_rect(sg * 7.6, -7.8, 4.8, 10.4, 0, 11.6)
        with face(K, wo, 'front') as wd:
            arcade(K, -wd / 2, wd / 2, 2, 5.0, 2.5, span_frac=0.7, depth=1.6, ring_a=MARB, ring_b=BS, par=False, ring_w=0.3, doors=(0, 1))
        with face(K, wb, 'front') as wd:
            course(K, -wd / 2, wd / 2, 5.0, FA, h=0.22, proj=0.1)
            mashrabiya(K, 0.0, 6.3, 2.6, 2.0, d=0.5)
            ablaq(K, -wd / 2, wd / 2, 9.4, 2, h=0.3)
            parapet(K, wd, 11.0, 0.6, 0.3, FA, FA, stepped=True)
        with face(K, wb, 'back') as wd:
            for y in (0.0, 5.0):
                ablaq(K, -wd / 2, wd / 2, y, 2, h=0.36)
            for xx in (-1.2, 1.2):
                lattice_window(K, xx, 6.4, 0.8, 1.3, box=True)
        palace_dome(K, sg * 7.6, -8.6, 1.9, 11.0, layer=FA, drum=0.9, windows=8, ribs=False)
    # --- the court: quartered garden, water channel, trees ---------------------------------------------
    gz = 3.4
    paving(K, -7.5, 7.5, gz - 0.9, gz + 0.9, FL)
    paving(K, -0.9, 0.9, CZ0, CZ1, FL)
    for cx in (-1, 1):
        for cz in (-1, 1):
            bx, bz = cx * 4.2, gz + cz * 2.85
            with K.cls_as(DECOR):
                K.box(bx, 0.0, bz, 6.2, 0.3, 3.5, EARTH, solid=False, tint=(0.62, 0.5, 0.4))
                for e in (-1, 1):
                    K.block(bx - 3.2, bx + 3.2, 0.0, 0.4, bz + e * 1.75 - 0.1, bz + e * 1.75 + 0.1, FA, solid=False)
                    K.block(bx + e * 3.1 - 0.1, bx + e * 3.1 + 0.1, 0.0, 0.4, bz - 1.75, bz + 1.75, FA, solid=False)
            for k, (dx, dz) in enumerate(((-2.2, -1.0), (2.2, 1.0), (-2.2, 1.0), (2.2, -1.0))):
                P.bush(K, bx + dx, bz + dz, r=0.55 + 0.1 * (k % 2))
            P.citrus(K, bx, bz, h=3.2, r=1.05)
    pool(K, 0.0, 0.05, 0.9, 5.2, h=0.22)
    pool(K, 0.0, 6.4, 0.9, 4.6, h=0.22)
    with K.cls_as(DECOR):
        K.cyl(0.0, 3.4, 1.6, -0.2, 0.5, 12, MARB, solid=False, smooth=False)
        K.cyl(0.0, 3.4, 1.4, 0.48, 0.5, 12, WATER, solid=False, smooth=False)
        K.cyl(0.0, 3.4, 0.12, 0.5, 1.25, 8, MARB, solid=False)
        K.lathe(0.0, 3.4, [(0.1, 1.22), (0.5, 1.36), (0.55, 1.45)], 10, MARB, solid=False)
    for cx in (-8.6, 8.6):
        P.cypress(K, cx, 7.9, h=6.5, r=0.6)
        ay_palm(K, cx * 0.88, -1.4, h=8.5, lean=(-0.4 * (1 if cx > 0 else -1), 0.3))


def placeholder(height):
    def f(K):
        K.box(0, 0, 0, 8, height, 8, TR)
        K.mass_rect(0, 0, 8, 8, 0, height)
    return f


# name -> (builder, footprint (x, z)). Footprints are the Defs sizes (nav, collision, placement).
TABLE = {
    'EmirsFort': (emirs_fort, (26.0, 24.0)),
    'FountainHouse': (fountain_house, (13.0, 12.0)),
    'GovernorsDiwan': (governors_diwan, (17.0, 15.0)),
    'WaterwheelFarm': (waterwheel_farm, (13.0, 10.5)),
    'CitadelBarracks': (citadel_barracks, (20.0, 15.0)),
    'BowyersYard': (bowyers_yard, (17.0, 13.0)),
    'FarisStables': (faris_stables, (22.0, 16.0)),
    'PalaceArsenal': (palace_arsenal, (21.0, 17.0)),
    'MosqueCourt': (mosque_court, (24.0, 24.0)),
    'ManuscriptLibrary': (manuscript_library, (17.0, 14.0)),
    'SignalTower': (signal_tower, (12.0, 12.0)),
    'EmeraldPalace': (emerald_palace, (30.0, 26.0)),
}
