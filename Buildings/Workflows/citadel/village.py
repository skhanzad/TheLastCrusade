"""Rural village buildings of the Latin East, c. 1187 (assets/buildings/village): the same peasant population
lives under both banners, so the Levantine houses serve every village; Frankish casale houses and a
chapel are mixed into some villages by world/life/life.gd. Front (door) = +Z, origin at ground level in
the centre of the footprint, scale for 1.8 m villagers.

Levantine: rubble-stone and mud-brick houses with flat earth roofs on timber beams (beam ends poke out),
low parapets, ladders to the roof terraces, courtyard walls, tabun ovens, a domed qubba house, a two-storey
house with an upper room ('illiyya), an olive press and an animal pen. Frankish: long vaulted stone houses
with tile roofs (al-Bira, Qubeiba), a hall house with an outside stair, a small chapel."""
import math
from kit import L, STRUCT, ROOF, DECOR, TIMBERWORK, CLOTH, FOLIAGE
from arch import CRUSADER, side, sides, gable_roof, dome, arch_wall, opening_poly
import props as P
from crusader import (rubble, small_window, portal, joist_ends, chimney, stair, ladder, bread_oven, pergola, cloth_awning,
                      yard_wall, wall_gate, pent_roof, chapel, patch, bench, trestle, facade)
from ayyubid import range_block, house_door, open_box, face, MUD, WARM

PI = math.pi
FS, LR, MR = L['Fieldstone'], L['LimeRender'], L['MudRender']
FA, FR = L['FineAshlar'], L['FrankAshlar']
TIM, BRD, VOID, EARTH, TILE = L['Timber'], L['Boards'], L['Void'], L['Earth'], L['OldTile']
STRAW, THATCH, CLAY = L['Straw'], L['Thatch'], L['Clay']
ROOF_EARTH = (0.78, 0.7, 0.6)


# --------------------------------------------------------------------------------------------
# helpers
# --------------------------------------------------------------------------------------------
def earth_roof(K, x0, x1, z0, z1, h, par=0.45, layer=FS, tint=None, beams=('front',), spouts=1):
    """Flat earth roof on timber beams: packed-earth top, a low rough parapet, beam ends and a spout."""
    K.block(x0 + 0.05, x1 - 0.05, h - 0.02, h + 0.06, z0 + 0.05, z1 - 0.05, EARTH, solid=False, tint=ROOF_EARTH)
    t = 0.28
    for a, b, c, d in ((x0, x1, z1 - t, z1), (x0, x1, z0, z0 + t), (x0, x0 + t, z0 + t, z1 - t), (x1 - t, x1, z0 + t, z1 - t)):
        K.block(a, b, h, h + par, c, d, layer, tint=tint)
    for w in beams:
        with facade(K, x0, x1, z0, z1, w) as width:
            joist_ends(K, -width / 2 + 0.3, width / 2 - 0.3, h - 0.42, max(2, int(width / 0.9)), proj=0.3, s=0.17)
            for i in range(spouts):
                with K.cls_as(DECOR):
                    xx = width * (0.3 if i == 0 else -0.3)
                    K.beam((xx, h + 0.06, -0.1), (xx, h + 0.0, 0.55), 0.14, 0.1, TIM, solid=False)
    K.frame('flat', c=((x0 + x1) / 2, h - 0.2, (z0 + z1) / 2), sx=x1 - x0, sz=z1 - z0)


def mud_block(K, x0, x1, z0, z1, h, tint=MUD):
    """Mud-brick walls on a fieldstone footing, rendered in mud plaster."""
    K.block(x0 - 0.1, x1 + 0.1, -1.0, 0.35, z0 - 0.1, z1 + 0.1, FS)
    K.block(x0, x1, 0.0, h, z0, z1, MR, tint=tint)
    K.mass_rect((x0 + x1) / 2, (z0 + z1) / 2, x1 - x0, z1 - z0, 0, h)


def plain_door(K, x, w=1.05, h=2.0, frame=FS, kind='flat', tint=(0.52, 0.4, 0.3)):
    """Low peasant doorway: timber lintel or a small round arch, board leaf, threshold stone."""
    if kind == 'flat':
        house_door(K, x, w, h, frame=frame, plain=True, leaf_tint=tint)
    else:
        portal(K, x, w=w, h=h, kind='round', frame=frame, depth=0.2, ring=0.24, studs=False)


def roof_clutter(K, x, z, y, seed=0):
    """Things that live on a roof terrace: drying mats of figs / grain, jars, a basket."""
    with K.cls_as(DECOR):
        K.block(x - 0.9, x + 0.9, y, y + 0.03, z - 0.6, z + 0.6, STRAW, solid=False, tint=(0.9, 0.82, 0.62))
        K.blob(x + 0.2, y + 0.06, z, 0.5, 0.08, 0.35, CLAY, n=6, rough=0.2, tint=(0.62, 0.45, 0.3))
    P.jar(K, x + 1.3, z - 0.3, h=0.7)


def tabun(K, x, z, r=0.62):
    """Small clay tabun oven under a lean shelter of stones."""
    with K.cls_as(DECOR):
        K.cyl(x, z, r + 0.12, -0.2, 0.35, 10, FS, solid=False)
        K.lathe(x, z, [(r, 0.35), (r * 0.9, 0.75), (r * 0.45, 1.0), (0.2, 1.05)], 10, CLAY, solid=False, tint=(0.72, 0.56, 0.42))
        K.cyl(x, z, 0.2, 1.0, 1.08, 8, VOID, solid=False)


def lean_shed(K, x0, x1, z0, z1, h=2.3, drop=0.5, layer=THATCH):
    """Open shelter on posts with a sloping roof (high side at z0)."""
    with K.cls_as(DECOR):
        for x in (x0 + 0.1, x1 - 0.1):
            for z, hh in ((z0 + 0.1, h), (z1 - 0.1, h - drop)):
                K.beam((x, 0, z), (x, hh, z), 0.14, 0.14, TIM, solid=False)
    with K.cls_as(ROOF):
        K.hexa([(x0 - 0.2, h, z0 - 0.1), (x1 + 0.2, h, z0 - 0.1), (x1 + 0.2, h - drop, z1 + 0.3), (x0 - 0.2, h - drop, z1 + 0.3)],
               [(x0 - 0.2, h + 0.18, z0 - 0.1), (x1 + 0.2, h + 0.18, z0 - 0.1), (x1 + 0.2, h - drop + 0.18, z1 + 0.3), (x0 - 0.2, h - drop + 0.18, z1 + 0.3)],
               layer, solid=False)


def dry_wall(K, x0, z0, x1, z1, h=1.3, t=0.5):
    """Dry-stone field / pen wall (no coping)."""
    yard_wall(K, x0, z0, x1, z1, h=h, t=t, layer=FS, coping=FS, ext=0.2, plinth=False)


def ground(K, x0, x1, z0, z1, layer=EARTH, tint=(0.82, 0.72, 0.6)):
    with K.cls_as(DECOR):
        K.block(x0, x1, -0.3, 0.05, z0, z1, layer, solid=False, tint=tint)


# --------------------------------------------------------------------------------------------
# Levantine houses
# --------------------------------------------------------------------------------------------
def house_a(K):
    """Rubble-stone one-room house, flat earth roof, ladder to the terrace, bench and jars by the door."""
    x0, x1, z0, z1, h = -2.9, 2.9, -2.8, 1.5, 3.3
    # lime-washed rubble: the render has flaked off in places, showing the stones
    rubble(K, x0, x1, z0, z1, h, layer=LR, plinth=FS, render=3, render_layer=FS, quoin=False)
    earth_roof(K, x0, x1, z0, z1, h, layer=LR, beams=('front', 'left'))
    with facade(K, x0, x1, z0, z1, 'front') as wd:
        plain_door(K, -0.8, kind='flat')
        small_window(K, 1.4, 1.5, 0.55, 0.7, shutter=True)
    with facade(K, x0, x1, z0, z1, 'right') as wd:
        small_window(K, 0.4, 1.7, 0.45, 0.55, shutter=False, grille=True)
    ladder(K, (2.0, 0.0, 2.3), (2.0, h + 0.9, 1.62), w=0.48)
    bench(K, -2.0, 2.0, 0.0, 1.4, FS)
    P.jars(K, 0.6, 2.0, 3)
    roof_clutter(K, -0.6, -0.8, h + 0.06)


def house_b(K):
    """Mud-brick L-house with a walled forecourt, tabun oven, woodpile and a cloth awning."""
    mud_block(K, -3.6, 2.2, -3.2, 0.2, 3.1)
    mud_block(K, 2.2, 3.7, -3.2, -0.6, 2.6)
    earth_roof(K, -3.6, 2.2, -3.2, 0.2, 3.1, layer=MR, tint=MUD, beams=('front',))
    earth_roof(K, 2.2, 3.7, -3.2, -0.6, 2.6, layer=MR, tint=MUD, beams=(), spouts=0)
    with facade(K, -3.6, 2.2, -3.2, 0.2, 'front'):
        plain_door(K, -0.9, w=1.0, h=1.95, frame=MR)
        small_window(K, 1.4, 1.4, 0.5, 0.55, shutter=False, grille=True, frame=MR)
        cloth_awning(K, -2.2, 0.4, 2.45, 1.6, drop=0.5)
    # forecourt wall (mud, 1.5 m) with an opening on the lane
    with K.at(0, 0, 0):
        for (a, b, c, d) in ((-3.75, -3.35, 0.2, 3.3), (3.35, 3.75, -0.6, 3.3), (-3.75, -0.7, 2.9, 3.3), (0.7, 3.75, 2.9, 3.3)):
            K.block(a, b, -0.4, 1.5, c, d, MR, tint=MUD)
            K.block(a - 0.03, b + 0.03, 1.5, 1.6, c - 0.03, d + 0.03, MR, solid=False, tint=(0.8, 0.74, 0.66))
    ground(K, -3.35, 3.35, 0.2, 2.9)
    tabun(K, 2.5, 1.4)
    P.woodpile(K, -2.4, 1.6, length=1.8, yaw=0.0)
    P.jars(K, 0.8, 0.9, 2)
    ladder(K, (3.0, 0.0, 0.3), (3.0, 2.6 + 0.8, -0.45), w=0.45)


def house_c(K):
    """Courtyard farmhouse: stone range at the back, walled yard with a round-arched gate, pen, trough, hay."""
    x0, x1, z0, z1, h = -4.2, 4.2, -3.7, -0.2, 3.4
    rubble(K, x0, x1, z0, z1, h, render=2, quoin=True)
    earth_roof(K, x0, x1, z0, z1, h, beams=('front',))
    with facade(K, x0, x1, z0, z1, 'front'):
        plain_door(K, -1.6, kind='round')
        plain_door(K, 2.0, w=1.4, h=2.2, kind='flat')     # byre door
        small_window(K, 0.2, 1.5, 0.55, 0.65)
    # yard walls with the gate on the lane
    yard_wall(K, -4.2, -0.2, -4.2, 3.7, h=2.0, t=0.5, ext=0.0)
    yard_wall(K, 4.2, 3.7, 4.2, -0.2, h=2.0, t=0.5, ext=0.0)
    wall_gate(K, -4.2, 3.7, 4.2, 3.7, 0.0, 1.9, 2.5, h=2.0, t=0.5, ext=0.0, ring=0.26, top=2.9, leaves=1.1)
    ground(K, -3.95, 3.95, -0.2, 3.45)
    P.fence(K, 1.4, 0.4, 3.8, 0.4, h=1.1)
    P.fence(K, 1.4, 0.4, 1.4, 2.6, h=1.1)
    P.trough(K, 2.7, 1.2, length=1.8)
    P.haystack(K, -2.8, 1.5, r=1.0, h=1.9)
    P.sacks(K, -1.2, 0.6, n=3)
    roof_clutter(K, 1.5, -2.0, h + 0.06)
    ladder(K, (-3.4, 0.0, 0.55), (-3.4, h + 0.8, -0.1), w=0.45)


def qubba(K):
    """Domed qubba house (north Syrian 'beehive' type): two rendered cubes under plastered domes, a yard."""
    for (cx, cz, s, h, r) in ((-1.3, -1.2, 4.2, 2.9, 2.0), (2.15, -1.6, 2.9, 2.4, 1.38)):
        K.block(cx - s / 2 - 0.1, cx + s / 2 + 0.1, -1.0, 0.3, cz - s / 2 - 0.1, cz + s / 2 + 0.1, FS)
        K.block(cx - s / 2, cx + s / 2, 0.0, h, cz - s / 2, cz + s / 2, LR, tint=WARM)
        K.mass_rect(cx, cz, s, s, 0, h)
        dome(K, cx, cz, r, h, LR, kind='pointed', n=14, finial=False, frame=True, cls=STRUCT)
    with facade(K, -3.4, 0.8, -3.3, 0.9, 'front'):
        plain_door(K, 0.0, w=1.0, h=1.9, kind='round', frame=FA)
    with facade(K, 0.7, 3.6, -3.05, -0.15, 'front'):
        small_window(K, 0.0, 1.2, 0.45, 0.5, shutter=False, grille=True)
    # low yard wall in front
    for (a, b, c, d) in ((-3.5, -3.1, 0.9, 3.4), (3.1, 3.5, -0.15, 3.4), (-3.5, -0.8, 3.0, 3.4), (0.8, 3.5, 3.0, 3.4)):
        K.block(a, b, -0.4, 1.3, c, d, LR, tint=WARM)
    ground(K, -3.1, 3.1, 0.9, 3.0)
    tabun(K, 2.3, 1.2)
    P.jars(K, -2.6, 1.4, 3)
    P.olive(K, 1.6, 2.2, h=3.6, r=1.4, seed=3)


def two_storey(K):
    """Two-storey stone house: vaulted ground floor, an upper room ('illiyya) on the terrace reached by an
    outside stair, a reed pergola on the open terrace."""
    x0, x1, z0, z1, h = -3.8, 3.8, -3.2, 1.2, 3.6
    rubble(K, x0, x1, z0, z1, h, render=3, quoin=True)
    earth_roof(K, x0, x1, z0, z1, h, beams=('front', 'right'))
    # upper room
    ux0, ux1, uz0, uz1, uh = -3.8, -0.4, -3.2, -0.3, h + 2.9
    K.block(ux0, ux1, h, uh, uz0, uz1, LR, tint=WARM)
    K.mass_rect((ux0 + ux1) / 2, (uz0 + uz1) / 2, ux1 - ux0, uz1 - uz0, h, uh)
    earth_roof(K, ux0, ux1, uz0, uz1, uh, layer=LR, tint=WARM, beams=('front',), spouts=0)
    with facade(K, ux0, ux1, uz0, uz1, 'front'):
        with K.at(0, h, 0):
            plain_door(K, -0.6, w=0.95, h=1.9, frame=FA)
            small_window(K, 0.9, 1.0, 0.5, 0.75, frame=FA)
    with facade(K, ux0, ux1, uz0, uz1, 'right'):
        with K.at(0, h, 0):
            small_window(K, 0.0, 1.1, 0.5, 0.7, frame=FA)
    with facade(K, x0, x1, z0, z1, 'front'):
        plain_door(K, -1.4, kind='round')
        small_window(K, 1.0, 1.5, 0.55, 0.7, grille=True, shutter=False)
        small_window(K, 2.6, 1.5, 0.55, 0.7)
    with facade(K, x0, x1, z0, z1, 'right'):
        # outside stair along the side wall, from the lane end up to the open terrace
        stair(K, -2.1, 1.6, h, d=0.95, layer=FS, z0=0.0)
    pergola(K, 0.3, 3.3, -2.6, 0.4, h, h=2.0)
    roof_clutter(K, 1.6, -1.2, h + 0.06)
    P.jars(K, -3.3, 1.75, 2)


def olive_press(K):
    """Olive press: vaulted press house with a wide arch, a crushing basin with an upright millstone, jars."""
    x0, x1, z0, z1, h = -4.3, 1.6, -3.4, 0.6, 3.7
    rubble(K, x0, x1, z0, z1, h, render=1, quoin=True)
    earth_roof(K, x0, x1, z0, z1, h, beams=('front',))
    with facade(K, x0, x1, z0, z1, 'front'):
        arch_wall(K, -1.8, 1.8, 2.9, 0.0, 2.6, 1.2, -0.02, 0.2, FS, ring_layer=FA, kind='round', ring=0.3, n=8)
        K.quad([(px, py, 0.03) for px, py in opening_poly('round', 2.6, 2.5)], VOID)
    # crushing basin in the yard: stone drum, an upright stone wheel on a timber axle, the sweep for the animal
    bx, bz = 2.6, 1.6
    with K.cls_as(DECOR):
        K.cyl(bx, bz, 1.45, -0.2, 0.75, 16, FS, solid=False)
        K.cyl(bx, bz, 1.2, 0.74, 0.77, 16, FA, solid=False, tint=(0.55, 0.5, 0.36))
        K.cyl(bx, bz, 0.16, 0.7, 2.0, 8, TIM, solid=False)
        rr = 0.72
        wheel = [(math.cos(2 * PI * i / 14) * rr, 0.77 + rr + math.sin(2 * PI * i / 14) * rr) for i in range(14)]
        with K.at(bx + 0.62, 0, bz, PI / 2):
            K.prism(wheel, -0.17, 0.17, FA, solid=False)
        K.beam((bx, 1.5, bz), (bx + 2.2, 1.25, bz), 0.14, 0.14, TIM, solid=False)
    P.jars(K, -3.4, 1.3, 4)
    P.jars(K, -1.6, 1.6, 3)
    P.olive(K, 3.0, -2.2, h=4.0, r=1.7, seed=5)
    P.sacks(K, 0.6, 1.5, n=3)


def pen(K):
    """Animal pen: dry-stone enclosure with a gap, a thatched lean-to shelter, trough and hay."""
    dry_wall(K, -3.8, -2.8, 3.8, -2.8, h=1.4)
    dry_wall(K, -3.8, 2.8, -3.8, -2.8, h=1.3)
    dry_wall(K, 3.8, -2.8, 3.8, 2.8, h=1.3)
    dry_wall(K, -3.8, 2.8, -1.0, 2.8, h=1.2)
    dry_wall(K, 1.2, 2.8, 3.8, 2.8, h=1.2)
    lean_shed(K, -3.4, 0.6, -2.55, -0.6, h=2.3, drop=0.55)
    ground(K, -3.6, 3.6, -2.6, 2.6, tint=(0.7, 0.6, 0.48))
    P.trough(K, 1.9, -1.9, length=2.0)
    P.haystack(K, 2.4, 0.6, r=0.9, h=1.6)
    with K.cls_as(DECOR):
        K.block(-1.1, 1.3, 0.0, 0.08, 2.6, 3.0, FS, solid=False)            # worn threshold


def hut(K):
    """Small mud house with a roof terrace, a vine pergola over the door, a ladder."""
    mud_block(K, -2.4, 2.4, -2.3, 0.6, 2.9)
    earth_roof(K, -2.4, 2.4, -2.3, 0.6, 2.9, layer=MR, tint=MUD, beams=('front', 'right'))
    with facade(K, -2.4, 2.4, -2.3, 0.6, 'front'):
        plain_door(K, 0.6, w=0.95, h=1.9, frame=MR)
        small_window(K, -1.3, 1.3, 0.45, 0.5, shutter=True, frame=MR)
    pergola(K, -1.6, 2.2, 0.75, 2.2, 0.0, h=2.1)
    ladder(K, (-2.0, 0.0, 1.3), (-2.0, 2.9 + 0.8, 0.68), w=0.45)
    P.jars(K, 1.4, 1.6, 2)
    roof_clutter(K, 0.2, -0.9, 2.96)


# --------------------------------------------------------------------------------------------
# Frankish rural houses and chapel
# --------------------------------------------------------------------------------------------
def frank_house(K):
    """Frankish casale house: a long barrel-vaulted stone range under a tile roof, round-arched door on
    the long side, chimney, small walled garden plot."""
    x0, x1, z0, z1, h = -4.2, 4.2, -2.6, 1.4, 3.5
    rubble(K, x0, x1, z0, z1, h, layer=FS, render=2, quoin=True, ql=FR)
    gable_roof(K, 0, (z0 + z1) / 2, x1 - x0, z1 - z0, h, 1.7, TILE, gable_layer=FS, over=0.35, along='x')
    with facade(K, x0, x1, z0, z1, 'front'):
        plain_door(K, -1.2, w=1.1, h=2.1, kind='round', frame=FR)
        small_window(K, 1.2, 1.4, 0.5, 0.65, frame=FR)
        small_window(K, 2.9, 1.4, 0.5, 0.65, frame=FR)
    with facade(K, x0, x1, z0, z1, 'left'):
        small_window(K, 0.0, 2.4, 0.4, 0.5, shutter=False, frame=FR)
    chimney(K, 3.2, -1.6, h + 0.6, h + 2.4, w=0.7, d=0.6)
    # garden plot in front with a wattle fence
    P.garden_bed(K, 2.4, 2.4, 2.6, 1.0)
    P.fence(K, 0.9, 3.0, 4.0, 3.0, h=1.0)
    P.woodpile(K, -3.0, 2.2, length=1.8)
    bench(K, -0.2, 1.9, 0.0, 1.3, FR)


def frank_hall(K):
    """Two-storey Frankish hall house: vaulted ground floor (stores), the hall above reached by an outside
    stair to a first-floor door, tile roof, a yard wall with a gate."""
    x0, x1, z0, z1, h = -3.9, 3.9, -3.6, 0.6, 6.4
    rubble(K, x0, x1, z0, z1, h, layer=FS, render=3, quoin=True, ql=FR)
    gable_roof(K, 0, (z0 + z1) / 2, x1 - x0, z1 - z0, h, 1.8, TILE, gable_layer=FS, over=0.35, along='x')
    with facade(K, x0, x1, z0, z1, 'front'):
        plain_door(K, -2.4, w=1.3, h=2.2, kind='round', frame=FR)
        small_window(K, -0.6, 1.5, 0.45, 0.5, shutter=False, grille=True, frame=FR)
        # first floor door at 3.2 m and windows
        with K.at(0, 3.2, 0):
            plain_door(K, 1.2, w=1.0, h=2.0, kind='round', frame=FR)
            small_window(K, -1.4, 0.8, 0.6, 0.95, frame=FR)
        stair(K, 3.8, 1.75, 3.2, d=1.0, layer=FS, z0=0.0)
        K.block(0.6, 1.8, -0.6, 3.2, 0.0, 1.0, FS, top_layer=L['Flagstones'])        # landing
    with facade(K, x0, x1, z0, z1, 'right'):
        small_window(K, 0.0, 4.0, 0.5, 0.8, frame=FR)
    chimney(K, -3.0, -2.8, h + 0.4, h + 2.6, w=0.75, d=0.6)
    # small yard in front
    for (a, b, c, d) in ((-3.9, -3.5, 0.6, 3.2), (-3.9, -1.8, 2.8, 3.2), (-0.2, 3.9, 2.8, 3.2)):
        K.block(a, b, -0.4, 1.6, c, d, FS)
        K.block(a - 0.03, b + 0.03, 1.6, 1.7, c - 0.03, d + 0.03, FR, solid=False)
    ground(K, -3.5, 3.9, 0.6, 2.8, tint=(0.78, 0.7, 0.6))
    P.barrels(K, -2.8, 1.6, n=2)
    P.sacks(K, -1.0, 1.4, n=3)


def village_chapel(K):
    """Small village chapel: nave with apse, tile roof, bell-cote, a walled graveyard plot."""
    chapel(K, -0.6, -0.6, 8.6, 5.4, 5.6, yaw=0.0, apse=True, belfry=True)
    with K.cls_as(DECOR):
        for i, (x, z) in enumerate(((-3.4, 3.0), (-2.2, 3.2), (2.6, 3.1), (3.6, 2.9))):
            K.block(x - 0.25, x + 0.25, 0.0, 0.75 + 0.1 * (i % 2), z - 0.08, z + 0.08, FA, solid=False, tint=(0.8, 0.78, 0.74))
            K.block(x - 0.35, x + 0.35, -0.2, 0.15, z - 1.4, z - 0.1, EARTH, solid=False, tint=(0.62, 0.52, 0.42))
    P.cypress(K, 5.2, 2.6, h=6.5, r=0.7)
    P.cypress(K, -5.3, 2.4, h=6.0, r=0.65)


# village masonry is the local limestone (Fieldstone layer: pale buff rubble); a touch of sun-bleach
# on the rubble and on the Frankish dressed stone so the houses sit a little lighter than fortresses
LIME = {FS: (1.06, 1.04, 1.0), FR: (1.06, 1.03, 0.98)}


def _warm(fn):
    def build(K):
        fn(K)
        for pc in K.pieces:
            for f in pc.faces:
                k = LIME.get(f.layer)
                if k is not None and f.cls != FOLIAGE:
                    f.tint = (f.tint[0] * k[0], f.tint[1] * k[1], f.tint[2] * k[2])
    build.__doc__ = fn.__doc__
    return build


# footprints (x, z incl. yards, symmetric about the origin) = world/life/life.gd HOUSE_MODELS[...].fp
TABLE = {
    'VillageHouseA': (_warm(house_a), (6.9, 5.9), 'any', 'village'),
    'VillageHouseB': (_warm(house_b), (7.6, 6.7), 'any', 'village'),
    'VillageHouseC': (_warm(house_c), (9.1, 8.4), 'any', 'village'),
    'VillageQubba': (_warm(qubba), (7.4, 7.6), 'any', 'village'),
    'VillageTwoStorey': (_warm(two_storey), (9.5, 6.7), 'any', 'village'),
    'VillageOlivePress': (_warm(olive_press), (9.6, 7.7), 'any', 'village'),
    'VillagePen': (_warm(pen), (8.2, 6.2), 'any', 'village'),
    'VillageHut': (_warm(hut), (5.9, 4.9), 'any', 'village'),
    'FrankHouse': (_warm(frank_house), (9.1, 6.1), 'crusader', 'village'),
    'FrankHall': (_warm(frank_hall), (8.5, 7.9), 'crusader', 'village'),
    'VillageChapel': (_warm(village_chapel), (12.6, 7.6), 'crusader', 'village'),
}
# village houses are scenery (not destructible): no fracture or construction kits
PLAIN = set(TABLE)
