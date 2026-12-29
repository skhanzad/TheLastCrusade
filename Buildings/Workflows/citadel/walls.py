"""Wall kit for sieges and towns (assets/props): curtain segments, wall towers, gate towers and ruins,
for both cultures, at true scale.

Conventions shared with the game (rts/battle_start.gd, rts/visuals.gd):
  * Wall segments: 6.2 m along local x (the game scales x to the dragged length), local +Z faces the
    inside of the town, the battlemented outer face is -Z. Wall walk at WALK = 6.0 m; parapet top
    7.1 m, merlons 8.6 m. The merlon rhythm is symmetric so neighbouring segments line up.
  * Towers: local +Z faces out of the town (corner direction), walls meet them at about +-112 deg from
    +Z; the ground door is on -Z.
  * Gates: a gate tower 8 m wide, 7.4 m deep, centred on the wall line; passage 3.6 m wide x ~5.3 m to
    the apex through the full depth; leaves LeftDoor (+x hinge) / RightDoor (-x hinge) at z = 0.4,
    which matches the collision door the game puts at z = 0..0.5.
"""
import math
from kit import L, STRUCT, ROOF, DECOR, TIMBERWORK, CLOTH, FOLIAGE
from arch import (CRUSADER, AYYUBID, PI, side, sides, arch_wall, slit, string_course, merlon, battlement, battlement_round,
                  corbels, box_machicolation, hoarding, window, door, cone_roof, pyramid_roof)
import props as P
from crusader import cross_banner, gate_leaves, battlement_arc

WALK = 6.0
SEG = 6.2
THICK = 2.8
TALUS_H = 2.6
TALUS_OUT = 0.9


# --------------------------------------------------------------------------------------------
# small helpers
# --------------------------------------------------------------------------------------------
def putlogs(K, x0, x1, rows, step=1.55, z=0.012, s=0.18, phase=0.0, skip=()):
    """Putlog holes left by the builders' scaffolding (facade frame, outside at +z). skip: x intervals
    kept clear (around loops, so a hole never sits beside a slit and reads as a cross arm)."""
    for k, y in enumerate(rows):
        n = int((x1 - x0) / step)
        for i in range(n):
            x = x0 + step * (i + 0.5 + (0.5 if (k % 2) else 0.0) * phase)
            if x - s / 2 < x0 or x + s / 2 > x1:
                continue
            if any(a - s < x < b + s for a, b in skip):
                continue
            K.quad([(x - s / 2, y, z), (x + s / 2, y, z), (x + s / 2, y + s, z), (x - s / 2, y + s, z)], L['Void'])


SPLAY = (0.6, 0.58, 0.55)       # tint of the shadowed embrasure cheeks


def ay_loop(K, x, y, h, w=0.12, frame=None, sp=0.2, d=0.1):
    """Ayyubid arrow loop: one tall plain slit with a pointed head, in a splayed embrasure whose cheeks
    narrow from the wall face to the slit, on a plain sill. No cross-arms, oillets or dark voussoirs
    near it: a cross-shaped loop is a Frankish feature and must never appear on the Sultanate pieces."""
    fr = frame if frame is not None else AYYUBID['trim']
    hw = w / 2
    K.quad([(x - hw, y, 0.004), (x + hw, y, 0.004), (x + hw, y + h, 0.004), (x, y + h + 0.1, 0.004), (x - hw, y + h, 0.004)], L['Void'])
    for s_ in (-1, 1):
        a, b = x + s_ * hw, x + s_ * (hw + sp)
        cheek = [(b, y, d), (a, y, 0.0), (a, y + h, 0.0), (b, y + h, d)]
        apex = (x, y + h + sp * 1.7, d)
        head0 = [(b, y + h, d), (a, y + h, 0.0), apex]            # planar triangles: the pointed head soffit
        head1 = [(a, y + h, 0.0), (x, y + h + 0.1, 0.0), apex]
        for q in (cheek, head0, head1):
            K.quad(q if s_ < 0 else q[::-1], fr, tint=SPLAY)
    # plain sill under the embrasure (sloping slightly outward)
    K.hexa([(x - hw - sp - 0.06, y - 0.14, -0.02), (x + hw + sp + 0.06, y - 0.14, -0.02), (x + hw + sp + 0.06, y - 0.14, d + 0.05), (x - hw - sp - 0.06, y - 0.14, d + 0.05)],
           [(x - hw - sp - 0.06, y, -0.02), (x + hw + sp + 0.06, y, -0.02), (x + hw + sp + 0.06, y - 0.03, d + 0.05), (x - hw - sp - 0.06, y - 0.03, d + 0.05)],
           fr, solid=False)


def loop_niche(K, x, y, w, sh, top, st, loop_h, ring=0.18, n=6):
    """Tall pointed archer's niche (plain dressed ring, no ablaq) with an ay_loop at its back."""
    with K.at(x, y, 0):
        arch_wall(K, -top[0], top[0], top[1], 0.0, w, sh, -0.01, 0.12, st['trim'], ring_layer=st['trim'], kind='pointed', ring=ring, n=n)
        K.quad([(-w / 2, 0.0, -0.005), (w / 2, 0.0, -0.005), (w / 2, sh, -0.005), (-w / 2, sh, -0.005)], st['wall'], tint=SPLAY)
        ay_loop(K, 0, 0.32, loop_h, w=0.12, frame=st['trim'], sp=min(0.2, w / 2 - 0.12))


def spout(K, x, y, layer, proj=0.7):
    """Stone rain spout under the wall walk (facade frame, outside at +z)."""
    K.block(x - 0.16, x + 0.16, y, y + 0.22, -0.1, proj, layer, solid=False)
    K.quad([(x - 0.07, y + 0.22, proj - 0.2), (x + 0.07, y + 0.22, proj - 0.2), (x + 0.07, y + 0.221, proj), (x - 0.07, y + 0.221, proj)], L['Void'])
    # wet streak below
    with K.cls_as(DECOR):
        K.quad([(x - 0.18, y - 2.6, 0.015), (x + 0.18, y - 2.6, 0.015), (x + 0.1, y, 0.015), (x - 0.1, y, 0.015)], L['Basalt'], tint=(0.55, 0.55, 0.55))


RECESS = 0.55


def wall_body(K, st, talus_layer, body_layer, length=SEG):
    """Core, outer talus and footing of a curtain piece centred on x = 0 (outer face -Z). The inner
    skin (z > THICK/2 - RECESS) is built by inner_recesses()."""
    h = length / 2
    K.block(-h, h, -1.2, WALK, -THICK / 2, THICK / 2 - RECESS, body_layer, top_layer=st['walk'])
    K.block(-h, h, -1.2, 0.0, THICK / 2 - RECESS, THICK / 2, body_layer)
    # battered talus on the outer face, continuing below ground
    zo = -THICK / 2
    K.hexa([(-h, -1.2, zo - TALUS_OUT - 0.45), (h, -1.2, zo - TALUS_OUT - 0.45), (h, -1.2, zo + 0.3), (-h, -1.2, zo + 0.3)],
           [(-h, TALUS_H, zo - 0.02), (h, TALUS_H, zo - 0.02), (h, TALUS_H, zo + 0.3), (-h, TALUS_H, zo + 0.3)], talus_layer)
    # inner footing
    K.block(-h, h, -1.0, 0.3, THICK / 2 - 0.2, THICK / 2 + 0.25, st['base'], solid=False)
    K.mass_rect(0, -TALUS_OUT / 2, length, THICK + TALUS_OUT, 0, WALK + 2.6)


def inner_recesses(K, st, ring_b=None, kind='pointed', depth=RECESS):
    """Two arched archers' recesses (casemates) on the inner face, each with a loop at its back."""
    zi = THICK / 2
    for xc in (-SEG / 4, SEG / 4):
        arch_wall(K, xc - SEG / 4, xc + SEG / 4, WALK - 0.02, xc, 1.8, 2.1, zi - depth, zi, st['wall'],
                  ring_layer=st['trim'], ring_b=ring_b, kind=kind, ring=0.33, n=8)
        with K.at(xc, 0, zi - depth):
            if st is AYYUBID:
                ay_loop(K, 0, 1.0, 1.5, frame=st['trim'], sp=0.25, d=0.12)
            else:
                slit(K, 0, 1.1, 1.2, frame=st['trim'])


# --------------------------------------------------------------------------------------------
# Curtain walls
# --------------------------------------------------------------------------------------------
def kingdom_wall(K):
    st = CRUSADER
    h = SEG / 2
    wall_body(K, st, st['base'], st['wall'])
    inner_recesses(K, st)
    # outer face
    with K.at(0, 0, -THICK / 2, PI):
        # cordon (roll moulding) at the top of the talus
        K.block(-h, h, TALUS_H, TALUS_H + 0.26, -0.05, 0.16, st['trim'], solid=False, tint=K.tint(0.03))
        slit(K, 0, 3.4, 1.6, frame=st['trim'])
        putlogs(K, -h, h, (4.1, 5.3), step=1.55, phase=1.0)
        for x in (-1.55, 1.55):
            spout(K, x, WALK - 0.55, st['trim'])
        string_course(K, -h, h, WALK - 0.25, st['trim'])
        battlement(K, SEG, WALK, st, t=0.6, parapet=1.1, mh=1.5, mw=1.25, gap=0.82, slits=True)
    # inner low parapet with a coping
    K.block(-h, h, WALK, WALK + 0.85, THICK / 2 - 0.45, THICK / 2, st['wall'])
    K.block(-h - 0.02, h + 0.02, WALK + 0.85, WALK + 0.97, THICK / 2 - 0.5, THICK / 2 + 0.05, st['trim'], solid=False)


def sultanate_wall(K):
    st = AYYUBID
    h = SEG / 2
    wall_body(K, st, st['base'], st['wall'])
    inner_recesses(K, st)
    with K.at(0, 0, -THICK / 2, PI):
        # ablaq band: basalt over pale ashlar at the top of the talus
        K.block(-h, h, TALUS_H, TALUS_H + 0.32, -0.04, 0.06, st['dark'], solid=False)
        K.block(-h, h, TALUS_H + 0.32, TALUS_H + 0.64, -0.04, 0.05, st['trim'], solid=False)
        # tall arrow-slit niche (Damascus, Bosra): pointed recess, slit at its back
        loop_niche(K, 0, TALUS_H + 0.64, 1.1, 1.45, (1.05, 2.4), st, 1.55, ring=0.22, n=8)
        putlogs(K, -h, h, (5.3,), step=1.55, skip=((-1.4, 1.4),))
        for x in (-2.3, 2.3):
            spout(K, x, WALK - 0.5, st['trim'])
        K.block(-h, h, WALK - 0.3, WALK, -0.03, 0.08, st['dark'], solid=False)
        battlement(K, SEG, WALK, st, t=0.6, parapet=1.1, mh=1.55, mw=1.0, gap=0.55, slits=True)
    K.block(-h, h, WALK, WALK + 0.85, THICK / 2 - 0.45, THICK / 2, st['wall'])
    K.block(-h - 0.02, h + 0.02, WALK + 0.85, WALK + 0.97, THICK / 2 - 0.5, THICK / 2 + 0.05, st['trim'], solid=False)


# --------------------------------------------------------------------------------------------
# Towers
# --------------------------------------------------------------------------------------------
def _porch(K, st, z_face, w=3.4, h=4.6, depth=2.4, kind='pointed', ablaq=None):
    """Projecting door block on -Z covering the talus (ground entrance from inside the town)."""
    K.block(-w / 2, w / 2, -1.0, h, z_face - depth, z_face + 1.0, st['wall'], top_layer=st['walk'])
    with K.at(0, 0, z_face - depth, PI):
        door(K, 0, 1.7, 2.9, kind, frame=st['trim'], ablaq=ablaq, ring=0.32)
        string_course(K, -w / 2, w / 2, h - 0.3, st['trim'])
    # little battlement on the porch
    with K.at(0, 0, z_face - depth, PI):
        battlement(K, w, h, st, t=0.4, parapet=0.7, mh=0.9, mw=0.7, gap=0.45, slits=False)


def kingdom_tower(K):
    st = CRUSADER
    r, top, tal, bat = 3.9, 13.0, 3.6, 0.9
    n = 26
    K.cyl(0, 0, r + bat * (1 + 1.2 / tal), -1.2, 0, n, st['base'], r_top=r + bat)
    K.cyl(0, 0, r + bat, 0, tal, n, st['base'], r_top=r)
    K.cyl(0, 0, r, tal, top, n, st['wall'], top_layer=st['walk'])
    K.mass_round(0, 0, r + bat, 0, top + 2.6)
    # cordon and floor course
    K.cyl(0, 0, r + 0.14, tal, tal + 0.26, n, st['trim'], solid=False)
    K.cyl(0, 0, r + 0.1, 8.6, 8.82, n, st['trim'], solid=False)
    # loops on the outward arc (centred on +Z), two tiers, staggered
    for yy, nn, off in ((4.5, 5, 0.0), (9.4, 4, 0.5)):
        for i in range(nn):
            a = PI / 2 + (i - (nn - 1) / 2) * 0.62
            with K.at(math.cos(a) * r, 0, math.sin(a) * r, PI / 2 - a):
                slit(K, 0, yy, 1.6, frame=st['trim'], cross=(yy > 9))
    # putlog holes spiralling up
    for k in range(14):
        a = PI / 2 + (k * 0.9) % (2 * PI) - PI * 0.9
        y = 5.2 + (k % 5) * 1.35
        with K.at(math.cos(a) * r, 0, math.sin(a) * r, PI / 2 - a):
            K.quad([(-0.09, y, 0.012), (0.09, y, 0.012), (0.09, y + 0.18, 0.012), (-0.09, y + 0.18, 0.012)], L['Void'])
    # machicolated parapet on the field side, plain battlement behind
    K.cyl(0, 0, r + 0.12, top - 0.3, top, n, st['trim'], solid=False)
    with K.cls_as(STRUCT):
        for i in range(13):
            a = PI / 2 + (i - 6) * 0.29
            with K.at(math.cos(a) * r, 0, math.sin(a) * r, PI / 2 - a):
                for j in range(3):
                    K.block(-0.2, 0.2, top - 0.42 * (3 - j), top - 0.42 * (2 - j), -0.1, 0.62 * (j + 1) / 3, st['trim'])
    battlement_arc(K, 0, 0, r + 0.62, top, PI / 2 - 1.85, PI / 2 + 1.85, t=0.6, parapet=1.05, mh=1.5, mw=1.2, gap=0.8)
    # floor of the machicolation gallery (holes between the corbels)
    K.cyl(0, 0, r + 0.65, top - 0.12, top, n, st['walk'], solid=False)
    battlement_arc(K, 0, 0, r, top, PI / 2 + 1.85, PI / 2 + 2 * PI - 1.85, t=0.6, parapet=1.0, mh=1.4, mw=1.2, gap=0.8)
    # stair turret on the town side, rising above the battlements with a stone cap
    tz = -(r - 0.7)
    K.cyl(0, tz, 1.45, tal - 0.4, top + 3.0, 14, st['wall'])
    K.cyl(0, tz, 1.58, top + 2.6, top + 3.0, 14, st['trim'], solid=False)
    cone_roof(K, 0, tz, 1.55, top + 3.0, 2.2, st['wall'], over=0.12, n=14)
    with K.at(0, 0, tz - 1.45, PI):
        slit(K, 0, top - 1.4, 1.1, frame=st['trim'])
        slit(K, 0, 8.0, 1.1, frame=st['trim'])
    _porch(K, st, -(r + 0.2), w=3.6, h=4.4, depth=1.9)
    # wall-walk doors on the flanks where the curtains meet the tower
    for s in (-1, 1):
        a = PI / 2 + s * 1.96
        with K.at(math.cos(a) * r, 0, math.sin(a) * r, PI / 2 - a):
            K.quad([(-0.6, WALK + 0.05, 0.012), (0.6, WALK + 0.05, 0.012), (0.6, WALK + 2.1, 0.012), (-0.6, WALK + 2.1, 0.012)], L['Void'])
    P.flag(K, 0.0, top + 4.4, tz, h=3.2, w=2.0, yaw=0.3)
    with K.cls_as(DECOR):
        cross_banner(K, 0.0, top - 4.6, r + 0.66, w=1.3, h=3.2)


def sultanate_tower(K):
    st = AYYUBID
    s, top, tal, bat = 8.2, 14.0, 3.2, 0.8
    K.box(0, -1.2, 0, s + 2 * bat * (1 + 1.2 / tal), 1.2, s + 2 * bat * (1 + 1.2 / tal), st['base'], batter=bat * 1.2 / tal)
    K.box(0, 0, 0, s + 2 * bat, tal, s + 2 * bat, st['base'], batter=bat)
    K.box(0, tal, 0, s, top - tal, s, st['wall'], top_layer=st['walk'])
    K.mass_rect(0, 0, s + 2 * bat, s + 2 * bat, 0, top + 2.8)
    for w, width in sides(K, s, s):
        hw = width / 2
        # ablaq bands
        K.block(-hw - 0.04, hw + 0.04, tal, tal + 0.3, -0.03, 0.06, st['dark'], solid=False)
        K.block(-hw - 0.04, hw + 0.04, tal + 0.3, tal + 0.6, -0.03, 0.05, st['trim'], solid=False)
        K.block(-hw - 0.04, hw + 0.04, 9.0, 9.28, -0.03, 0.06, st['dark'], solid=False)
        K.block(-hw - 0.04, hw + 0.04, 9.28, 9.56, -0.03, 0.05, st['trim'], solid=False)
        # dressed quoins
        for x in (-hw + 0.3, hw - 0.3):
            for k in range(int((top - tal) / 0.9)):
                y0 = tal + 0.6 + k * 0.9
                if y0 + 0.45 > top - 0.4:
                    break
                ww = 0.62 if k % 2 == 0 else 0.42
                xa, xb = (x - 0.3, x - 0.3 + ww) if x < 0 else (x + 0.3 - ww, x + 0.3)
                K.block(xa, xb, y0, y0 + 0.45, -0.02, 0.04, st['trim'], solid=False)
        if w != 'back':
            # two tall slit niches per tier
            for yy in (tal + 1.0, 9.9):
                for xx in (-1.6, 1.6):
                    loop_niche(K, xx, yy, 0.8, 1.7, (0.75, 2.5), st, 1.7)
            box_machicolation(K, 0, top - 1.4, st, w=2.6, d=1.0, h=2.2)
        putlogs(K, -hw + 0.8, hw - 0.8, (7.6,), step=1.6, phase=1.0, skip=((-2.5, -0.7), (0.7, 2.5)) if w != 'back' else ())
        battlement(K, width, top, st, t=0.6, parapet=1.0, mh=1.5, mw=1.0, gap=0.55, slits=True)
    _porch(K, st, -(s / 2 + 0.1), w=3.6, h=4.6, depth=1.7, ablaq=st['dark'])
    # roof kiosk for the stair head
    K.block(-3.4, -1.4, top, top + 2.6, -3.4, -1.4, st['wall'])
    K.block(-3.5, -1.3, top + 2.6, top + 2.8, -3.5, -1.3, st['trim'], solid=False)
    with K.at(-2.4, 0, -1.4):
        K.quad([(-0.5, top, 0.012), (0.5, top, 0.012), (0.5, top + 1.9, 0.012), (-0.5, top + 1.9, 0.012)], L['Void'])
    P.flag(K, 2.6, top + 1.0, 2.6, h=4.6, w=2.0, yaw=-0.5)
    with K.cls_as(CLOTH):
        K.quad([(-0.7, top - 4.8, s / 2 + 0.05), (0.7, top - 4.8, s / 2 + 0.05), (0.7, top - 1.6, s / 2 + 0.05), (-0.7, top - 1.6, s / 2 + 0.05)],
               L['Canvas'], two_sided=True, sway=0.3)


# --------------------------------------------------------------------------------------------
# Gates
# --------------------------------------------------------------------------------------------
GW, GD, GSPAN, GSPRING, GTOP = 8.0, 7.4, 3.6, 3.7, 11.0


def _gate_core(K, st, ring_layer, ring_b=None, kind='pointed'):
    """Gate tower block with the vaulted passage through its full depth (outer face -Z)."""
    # vaulted passage: piers, voussoirs and spandrels run the whole depth
    apex = arch_wall(K, -GW / 2, GW / 2, GTOP, 0.0, GSPAN, GSPRING, -GD / 2, GD / 2, st['wall'],
                     ring_layer=st['wall'], kind=kind, ring=0.6, n=10)
    K.block(-GW / 2, GW / 2, GTOP - 0.25, GTOP, -GD / 2, GD / 2, st['wall'], top_layer=st['walk'], solid=False)
    # footing / talus on the field side
    # (two pieces, the passage mouth stays open)
    for xa, xb in ((-GW / 2 - 0.4, -GSPAN / 2 - 0.02), (GSPAN / 2 + 0.02, GW / 2 + 0.4)):
        xa2 = max(xa, -GW / 2 - 0.02)
        xb2 = min(xb, GW / 2 + 0.02)
        K.hexa([(xa, -1.2, -GD / 2 - 1.2), (xb, -1.2, -GD / 2 - 1.2), (xb, -1.2, -GD / 2 + 0.6), (xa, -1.2, -GD / 2 + 0.6)],
               [(xa2, 2.2, -GD / 2 - 0.02), (xb2, 2.2, -GD / 2 - 0.02), (xb2, 2.2, -GD / 2 + 0.6), (xa2, 2.2, -GD / 2 + 0.6)],
               st['base'])
    # cut the talus away from the passage mouth: the road runs in on a paved threshold
    K.block(-GSPAN / 2 + 0.05, GSPAN / 2 - 0.05, -0.05, 0.06, -GD / 2 - 1.4, GD / 2 + 0.6, L['Flagstones'], solid=False)
    K.mass_rect(0, 0, GW, GD + 1.2, 0, GTOP + 2.6)
    # passage lining: dark soffit plane hides nothing, but give the vault a dressed ring at both mouths
    for zf, yaw in ((-GD / 2, PI), (GD / 2, 0.0)):
        with K.at(0, 0, zf, yaw):
            arch_wall(K, -GSPAN / 2 - 0.7, GSPAN / 2 + 0.7, GSPRING + 2.9, 0.0, GSPAN, GSPRING, -0.01, 0.14, st['trim'],
                      ring_layer=ring_layer, ring_b=ring_b, kind=kind, ring=0.45, n=10)
    # portcullis groove and a half-raised portcullis near the outer mouth
    zp = -GD / 2 + 1.1
    for s in (-1, 1):
        x0, x1 = sorted((s * (GSPAN / 2 - 0.02), s * GSPAN / 2))
        K.block(x0, x1, 0, GSPRING, zp - 0.13, zp + 0.13, L['Void'], solid=False)
    with K.cls_as(DECOR):
        bot = GSPRING + 0.35
        for i in range(7):
            x = -GSPAN / 2 + 0.3 + i * (GSPAN - 0.6) / 6
            K.block(x - 0.06, x + 0.06, bot - 0.35, apex + 0.2, zp - 0.07, zp + 0.07, L['Timber'], solid=False)
            K.prism([(x - 0.06, bot - 0.35), (x + 0.06, bot - 0.35), (x, bot - 0.6)], zp - 0.07, zp + 0.07, L['Iron'], solid=False)
        for k in range(3):
            y = bot + k * 0.45
            K.block(-GSPAN / 2 + 0.1, GSPAN / 2 - 0.1, y, y + 0.1, zp - 0.1, zp + 0.1, L['Iron'], solid=False)
    # leaves at z = 0.4 (collision door z = 0 .. 0.5)
    gate_leaves(K, 0.42, GSPAN, GSPRING, kind=kind)
    return apex


def kingdom_gate(K):
    st = CRUSADER
    apex = _gate_core(K, st, st['trim'])
    # outer face (-Z): loops, cordon, hoarding, bretèche over the gate, banner
    with K.at(0, 0, -GD / 2, PI):
        K.block(-GW / 2, GW / 2, 2.2, 2.46, -0.05, 0.16, st['trim'], solid=False, tint=K.tint(0.03))
        for x in (-2.75, 2.75):
            slit(K, x, 3.0, 1.6, frame=st['trim'])
            slit(K, x, 7.2, 1.5, frame=st['trim'], cross=True)
        putlogs(K, -GW / 2 + 0.4, GW / 2 - 0.4, (5.9, 9.4), step=1.5, phase=1.0)
        # bretèche (box machicolation) right over the arch
        for k in (-1, 1):
            for j in range(3):
                K.block(k * 0.9 - 0.2, k * 0.9 + 0.2, 8.1 - 0.42 * (3 - j), 8.1 - 0.42 * (2 - j), 0, 0.9 * (j + 1) / 3, st['trim'])
        K.block(-1.4, 1.4, 8.1, 9.9, 0, 0.95, st['wall'])
        K.prism([(-1.5, 9.9), (1.5, 9.9), (0, 10.5)], -0.1, 1.05, st['roof'], cls=ROOF)
        slit(K, 0, 8.4, 1.0, frame=st['trim'])
        with K.cls_as(DECOR):
            cross_banner(K, 0.0, apex + 0.4, 0.04, w=1.5, h=2.9, sway=0.25)
        string_course(K, -GW / 2, GW / 2, GTOP - 0.3, st['trim'])
        battlement(K, GW, GTOP, st, t=0.6, parapet=1.05, mh=1.5, mw=1.2, gap=0.8)
        hoarding(K, GW - 1.6, GTOP + 1.05, depth=1.15, h=2.2, roof=st['shingle'])
    # sides and inner face
    for w, width in sides(K, GW, GD, which=('right', 'left', 'front')):
        string_course(K, -width / 2, width / 2, GTOP - 0.3, st['trim'])
        battlement(K, width, GTOP, st, t=0.6, parapet=1.05, mh=1.5, mw=1.2, gap=0.8)
        if w == 'front':
            # gate chamber windows over the inner arch
            for x in (-2.4, 2.4):
                window(K, x, 7.0, 0.7, 1.6, 'round', frame=st['trim'])
            putlogs(K, -width / 2 + 0.4, width / 2 - 0.4, (6.0,), step=1.5)
        else:
            slit(K, 0, 7.4, 1.4, frame=st['trim'])
    # corner bartizans on the field side
    for s in (-1, 1):
        x, z = s * (GW / 2 - 0.2), -GD / 2 + 0.2
        for j in range(4):
            K.cyl(x, z, 0.3 + j * 0.22, GTOP - 2.0 + j * 0.42, GTOP - 1.58 + j * 0.42, 10, st['trim'], solid=False)
        K.cyl(x, z, 1.05, GTOP - 0.3, GTOP + 1.9, 12, st['wall'])
        cone_roof(K, x, z, 1.1, GTOP + 1.9, 2.1, st['roof'], over=0.15, n=12)
    P.flag(K, 2.6, GTOP + 1.0, 2.4, h=4.4, w=2.0, yaw=0.4)


def sultanate_gate(K):
    st = AYYUBID
    apex = _gate_core(K, st, st['trim'], ring_b=st['dark'])
    with K.at(0, 0, -GD / 2, PI):
        # ablaq courses over the talus and at the chamber floor
        for y0, lay in ((2.2, st['dark']), (2.5, st['trim']), (2.8, st['dark']), (6.9, st['dark']), (7.2, st['trim'])):
            K.block(-GW / 2 - 0.03, GW / 2 + 0.03, y0, y0 + 0.3, -0.03, 0.06, lay, solid=False)
        # recessed portal frame with a lintel and relieving arch (joggled lintel look)
        K.block(-2.75, -2.45, 0.0, 6.7, -0.02, 0.22, st['trim'], solid=False)
        K.block(2.45, 2.75, 0.0, 6.7, -0.02, 0.22, st['trim'], solid=False)
        K.block(-2.75, 2.75, 6.5, 6.8, -0.02, 0.24, st['trim'], solid=False)
        for xx in (-3.25, 3.25):
            loop_niche(K, xx, 3.4, 0.6, 1.6, (0.55, 2.3), st, 1.45, ring=0.16)
        # great box machicolation over the gate, two small ones at the corners
        box_machicolation(K, 0, GTOP - 2.6, st, w=3.0, d=1.15, h=2.5)
        battlement(K, GW, GTOP, st, t=0.6, parapet=1.05, mh=1.55, mw=1.0, gap=0.55)
        putlogs(K, -GW / 2 + 0.4, GW / 2 - 0.4, (8.6,), step=1.5, skip=((-1.8, 1.8),))
    for w, width in sides(K, GW, GD, which=('right', 'left', 'front')):
        for y0, lay in ((6.9, st['dark']), (7.2, st['trim'])):
            K.block(-width / 2 - 0.03, width / 2 + 0.03, y0, y0 + 0.3, -0.03, 0.06, lay, solid=False)
        battlement(K, width, GTOP, st, t=0.6, parapet=1.05, mh=1.55, mw=1.0, gap=0.55)
        if w == 'front':
            for x in (-2.4, 2.4):
                window(K, x, 7.9, 0.7, 1.5, 'pointed', frame=st['trim'], grille=True)
        else:
            box_machicolation(K, 0, GTOP - 2.2, st, w=2.2, d=0.9, h=2.1)
    # corner turret kiosk with a small stone dome for the stair head
    K.block(GW / 2 - 2.4, GW / 2 - 0.6, GTOP, GTOP + 2.4, GD / 2 - 2.4, GD / 2 - 0.6, st['wall'])
    K.block(GW / 2 - 2.5, GW / 2 - 0.5, GTOP + 2.4, GTOP + 2.6, GD / 2 - 2.5, GD / 2 - 0.5, st['trim'], solid=False)
    K.lathe(GW / 2 - 1.5, GD / 2 - 1.5, [(0.95, GTOP + 2.6), (0.85, GTOP + 3.2), (0.55, GTOP + 3.75), (0.0, GTOP + 4.0)], 12, st['trim'])
    P.flag(K, -2.6, GTOP + 1.0, 2.4, h=4.4, w=2.0, yaw=0.4)


# --------------------------------------------------------------------------------------------
# Ruins (stump left where a wall piece is razed without a fracture file)
# --------------------------------------------------------------------------------------------
def _ruin(K, st, seed):
    r = K.rng
    h = SEG / 2
    # broken stump: a staircase of courses, highest at one end
    xs = [-h + i * SEG / 7 for i in range(8)]
    for i in range(7):
        top = 0.6 + 1.7 * abs(math.sin(i * 1.7 + seed)) + r.uniform(0, 0.4)
        K.block(xs[i], xs[i + 1], -1.0, top, -THICK / 2 + r.uniform(0, 0.3), THICK / 2 - r.uniform(0, 0.4), st['wall'],
                top_layer=L['RubbleCore'], side_layers=None)
    K.hexa([(-h, -1.0, -THICK / 2 - 1.1), (h, -1.0, -THICK / 2 - 1.1), (h, -1.0, -THICK / 2 + 0.3), (-h, -1.0, -THICK / 2 + 0.3)],
           [(-h, 1.2, -THICK / 2), (h, 1.2, -THICK / 2), (h, 1.2, -THICK / 2 + 0.3), (-h, 1.2, -THICK / 2 + 0.3)], st['base'])
    # spilled blocks and rubble on both faces
    for k in range(16):
        x = r.uniform(-h, h)
        z = r.choice((-1, 1)) * r.uniform(THICK / 2 + 0.2, THICK / 2 + 2.2)
        s = r.uniform(0.35, 0.8)
        K.box(x, 0.0, z, s * 1.3, s * 0.8, s, st['wall'] if k % 3 else L['RubbleCore'], yaw=r.uniform(-1, 1))
    for k in range(6):
        x = r.uniform(-h, h)
        z = r.choice((-1, 1)) * r.uniform(THICK / 2, THICK / 2 + 1.6)
        K.blob(x, 0.0, z, r.uniform(0.9, 1.6), r.uniform(0.35, 0.6), r.uniform(0.8, 1.3), L['RubbleCore'], rough=0.3)


def kingdom_ruin(K):
    _ruin(K, CRUSADER, 0.3)


def sultanate_ruin(K):
    _ruin(K, AYYUBID, 1.1)


TABLE = {
    'KingdomWall': (kingdom_wall, (SEG, 4.0), 'crusader', 'prop'),
    'SultanateWall': (sultanate_wall, (SEG, 4.0), 'sultanate', 'prop'),
    'KingdomTower': (kingdom_tower, (9.6, 9.6), 'crusader', 'prop'),
    'SultanateTower': (sultanate_tower, (9.8, 9.8), 'sultanate', 'prop'),
    'KingdomGate': (kingdom_gate, (GW, GD), 'crusader', 'prop'),
    'SultanateGate': (sultanate_gate, (GW, GD), 'sultanate', 'prop'),
    'KingdomRuin': (kingdom_ruin, (SEG, 4.0), 'crusader', 'prop'),
    'SultanateRuin': (sultanate_ruin, (SEG, 4.0), 'sultanate', 'prop'),
}
# fracture chunk counts for the kit (the default volume rule gives walls too few)
CHUNKS = {'KingdomWall': 40, 'SultanateWall': 40, 'KingdomTower': 90, 'SultanateTower': 90, 'KingdomGate': 90,
          'SultanateGate': 90}
# ruins are inert props: no fracture or construction files
PLAIN = {'KingdomRuin', 'SultanateRuin'}
