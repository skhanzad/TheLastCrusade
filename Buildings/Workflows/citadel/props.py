"""Yard and street props built from kit primitives (details; class DECOR unless noted)."""
import math
from kit import L, DECOR, CLOTH, FOLIAGE, STRUCT, TIMBERWORK

PI = math.pi


def barrel(K, x, z, y=0.0, r=0.36, h=0.95, lying=False):
    with K.cls_as(DECOR):
        if lying:
            with K.at(x, y + r, z):
                K.beam((-h / 2, 0, 0), (h / 2, 0, 0), r * 1.6, r * 1.6, L['Boards'], solid=False)
            return
        K.lathe(x, z, [(r * 0.86, y), (r, y + h * 0.5), (r * 0.86, y + h)], 10, L['Boards'], solid=False)
        for yy in (0.12, h - 0.18):
            K.cyl(x, z, r * 0.9 + 0.012, y + yy, y + yy + 0.06, 10, L['Iron'], solid=False, smooth=False)


def barrels(K, x, z, n=4, yaw=0.0):
    with K.at(x, 0, z, yaw):
        for i in range(n):
            barrel(K, (i % 3) * 0.78 - 0.78, (i // 3) * 0.8)
        if n >= 3:
            barrel(K, -0.4, 0.0, y=0.95, r=0.34)


def crate(K, x, z, y=0.0, s=0.9, yaw=0.0):
    with K.cls_as(DECOR):
        K.box(x, y, z, s, s * 0.8, s, L['Boards'], yaw=yaw, solid=False)
        with K.at(x, 0, z, yaw):
            for sx in (-1, 1):
                K.box(sx * (s / 2 - 0.04), y, 0, 0.1, s * 0.8 + 0.01, s + 0.02, L['Timber'], solid=False)


def crates(K, x, z, yaw=0.0):
    with K.at(x, 0, z, yaw):
        crate(K, 0, 0)
        crate(K, 1.0, 0.1, s=0.8, yaw=0.2)
        crate(K, 0.4, 0.0, y=0.72, s=0.75, yaw=-0.15)


def sack(K, x, z, y=0.0, yaw=0.0):
    with K.cls_as(DECOR):
        K.blob(x, y + 0.27, z, 0.33, 0.28, 0.26, L['Canvas'], n=8, rough=0.1, tint=(0.95, 0.88, 0.75))


def sacks(K, x, z, n=5, yaw=0.0):
    with K.at(x, 0, z, yaw):
        for i in range(n):
            sack(K, (i % 3) * 0.62 - 0.6, (i // 3) * 0.55, y=0.0 if i < 3 else 0.42)


def jar(K, x, z, h=1.0, layer=None):
    lay = L['Clay'] if layer is None else layer
    with K.cls_as(DECOR):
        K.lathe(x, z, [(0.12, 0.0), (0.3 * h, 0.35 * h), (0.24 * h, 0.75 * h), (0.11 * h, 0.9 * h), (0.14 * h, h)], 10, lay, solid=False)


def jars(K, x, z, n=4):
    for i in range(n):
        jar(K, x + (i % 2) * 0.6 + (i // 2) * 0.3, z + (i // 2) * 0.55, h=0.8 + 0.25 * ((i * 7) % 3) / 2)


def haystack(K, x, z, r=1.4, h=2.4):
    with K.cls_as(DECOR):
        K.lathe(x, z, [(r * 0.9, 0.0), (r, h * 0.35), (r * 0.75, h * 0.75), (0.0, h)], 12, L['Thatch'], solid=False)


def woodpile(K, x, z, length=2.4, yaw=0.0):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            for row in range(3):
                for i in range(5 - row):
                    zz = -0.6 + i * 0.3 + row * 0.15
                    K.beam((-length / 2, 0.15 + row * 0.26, zz), (length / 2, 0.15 + row * 0.26, zz), 0.26, 0.26, L['Timber'], solid=False)


def stone_pile(K, x, z, layer, yaw=0.0):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            for a in range(3):
                for b in range(3 - a):
                    K.box(-0.9 + b * 1.05 + a * 0.5, a * 0.5, 0, 0.95, 0.48, 0.7, layer, solid=False)


def cart(K, x, z, yaw=0.0, load=None):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            K.box(0, 0.75, 0, 1.4, 0.12, 2.6, L['Boards'], solid=False)
            for s in (-1, 1):
                K.box(s * 0.68, 0.85, 0, 0.06, 0.4, 2.6, L['Boards'], solid=False)
                K.beam((s * 0.5, 0.8, 1.2), (s * 0.4, 0.55, 3.6), 0.1, 0.1, L['Timber'], solid=False)
                # wheel
                with K.at(s * 0.82, 0.62, -0.2):
                    K.beam((-0.05, 0, 0), (0.05, 0, 0), 1.24, 1.24, L['Timber'], solid=False)
                    for i in range(6):
                        a = PI * i / 6
                        K.beam((s * 0.06, -math.sin(a) * 0.58, -math.cos(a) * 0.58), (s * 0.06, math.sin(a) * 0.58, math.cos(a) * 0.58), 0.05, 0.05, L['Timber'], solid=False)
            if load == 'sacks':
                for i in range(4):
                    sack(K, -0.3 + (i % 2) * 0.6, -0.7 + (i // 2) * 0.9, y=0.8)
            elif load == 'stone':
                for i in range(3):
                    K.box(0, 0.82, -0.8 + i * 0.8, 0.9, 0.45, 0.65, L['FineAshlar'], solid=False)
            elif load == 'wood':
                for i in range(4):
                    K.beam((-0.45 + i * 0.3, 0.98, -1.2), (-0.45 + i * 0.3, 0.98, 1.2), 0.24, 0.24, L['Timber'], solid=False)


def well(K, x, z, st_layer, roofed=True):
    with K.cls_as(DECOR):
        K.cyl(x, z, 1.0, -0.2, 0.85, 14, st_layer, solid=False)
        K.cyl(x, z, 0.78, 0.84, 0.86, 14, L['Water'], solid=False, smooth=False)
        if roofed:
            for s in (-1, 1):
                K.beam((x + s * 0.9, 0.8, z), (x + s * 0.9, 2.6, z), 0.16, 0.16, L['Timber'], solid=False)
            K.beam((x - 1.1, 2.4, z), (x + 1.1, 2.4, z), 0.16, 0.16, L['Timber'], solid=False)
            K.beam((x, 2.4, z), (x, 1.2, z), 0.02, 0.02, L['Straw'], solid=False)
            K.cyl(x, z + 0.0, 0.16, 1.0, 1.32, 8, L['Boards'], solid=False)


def trough(K, x, z, length=2.4, yaw=0.0, layer=None):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            K.box(0, 0, 0, length, 0.6, 0.7, layer if layer is not None else L['FineAshlar'], solid=False)
            K.box(0, 0.5, 0, length - 0.2, 0.06, 0.5, L['Water'], solid=False)


def cypress(K, x, z, h=8.0, r=0.9):
    with K.cls_as(FOLIAGE):
        K.cyl(x, z, 0.14, 0, h * 0.2, 6, L['Timber'], solid=False, smooth=False)
        K.lathe(x, z, [(r * 0.5, h * 0.1), (r, h * 0.3), (r * 0.82, h * 0.62), (r * 0.3, h * 0.92), (0.0, h)], 9, L['Leaf'],
                solid=False, sway=0.25, tint=(0.62, 0.78, 0.6))


def olive(K, x, z, h=4.5, r=2.2, seed=0):
    rng = K.rng
    with K.cls_as(FOLIAGE):
        K.beam((x, -0.2, z), (x + 0.3, h * 0.45, z + 0.2), 0.42, 0.42, L['Timber'], solid=False)
        K.beam((x + 0.3, h * 0.45, z + 0.2), (x - 0.6, h * 0.7, z - 0.3), 0.26, 0.26, L['Timber'], solid=False)
        K.beam((x + 0.3, h * 0.45, z + 0.2), (x + 0.9, h * 0.72, z + 0.5), 0.24, 0.24, L['Timber'], solid=False)
        for i in range(5):
            a = 2 * PI * i / 5 + rng.uniform(-0.3, 0.3)
            d = r * rng.uniform(0.25, 0.55)
            K.blob(x + math.cos(a) * d, h * rng.uniform(0.62, 0.85), z + math.sin(a) * d, r * 0.55, r * 0.38, r * 0.55, L['Leaf'],
                   n=8, rough=0.25, sway=0.35, tint=(0.55, 0.66, 0.48))
        K.blob(x, h * 0.92, z, r * 0.6, r * 0.35, r * 0.6, L['Leaf'], n=8, rough=0.25, sway=0.4, tint=(0.55, 0.66, 0.48))


def citrus(K, x, z, h=3.0, r=1.3):
    with K.cls_as(FOLIAGE):
        K.cyl(x, z, 0.1, 0, h * 0.4, 6, L['Timber'], solid=False, smooth=False)
        K.blob(x, h * 0.65, z, r, r * 0.85, r, L['Leaf'], n=10, rough=0.15, sway=0.3, tint=(0.5, 0.75, 0.45))


def palm(K, x, z, h=9.0, lean=(0.4, 0.2)):
    with K.cls_as(FOLIAGE):
        top = (x + lean[0], h, z + lean[1])
        n = 6
        prev = (x, -0.2, z)
        for i in range(1, n + 1):
            t = i / n
            p = (x + lean[0] * t * t, h * t, z + lean[1] * t * t)
            K.beam(prev, p, 0.42 - 0.12 * t, 0.42 - 0.12 * t, L['Timber'], solid=False)
            prev = p
        for i in range(11):
            a = 2 * PI * i / 11
            dx, dz = math.cos(a), math.sin(a)
            p0 = top
            p1 = (top[0] + dx * 2.2, top[1] + 0.6, top[2] + dz * 2.2)
            p2 = (top[0] + dx * 3.9, top[1] - 1.1, top[2] + dz * 3.9)
            for a_, b_ in ((p0, p1), (p1, p2)):
                sx, sz = -dz * 0.38, dx * 0.38
                K.quad([(a_[0] - sx, a_[1], a_[2] - sz), (a_[0] + sx, a_[1], a_[2] + sz), (b_[0] + sx * 0.6, b_[1], b_[2] + sz * 0.6), (b_[0] - sx * 0.6, b_[1], b_[2] - sz * 0.6)],
                       L['Leaf'], two_sided=True, sway=0.7, tint=(0.62, 0.7, 0.42))


def bush(K, x, z, r=0.8):
    with K.cls_as(FOLIAGE):
        K.blob(x, r * 0.55, z, r, r * 0.7, r, L['Leaf'], n=8, rough=0.25, sway=0.3, tint=(0.5, 0.62, 0.42))


def garden_bed(K, x, z, sx, sz, kind='herb', yaw=0.0):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            K.box(0, 0, 0, sx, 0.25, sz, L['Earth'], solid=False, tint=(0.75, 0.62, 0.5))
            K.block(-sx / 2 - 0.15, sx / 2 + 0.15, 0, 0.35, -sz / 2 - 0.15, -sz / 2, L['Fieldstone'], solid=False)
            K.block(-sx / 2 - 0.15, sx / 2 + 0.15, 0, 0.35, sz / 2, sz / 2 + 0.15, L['Fieldstone'], solid=False)
            rows = max(2, int(sz / 0.7))
            for r in range(rows):
                zz = -sz / 2 + sz * (r + 0.5) / rows
                n = max(2, int(sx / 0.6))
                for i in range(n):
                    xx = -sx / 2 + sx * (i + 0.5) / n
                    with K.cls_as(FOLIAGE):
                        K.blob(xx, 0.35, zz, 0.26, 0.22, 0.26, L['Leaf'], n=6, rough=0.3, sway=0.3, tint=(0.55, 0.78, 0.42) if kind == 'herb' else (0.66, 0.72, 0.36))


def fence(K, x0, z0, x1, z1, h=1.2, wattle=True):
    with K.cls_as(DECOR):
        Lf = math.hypot(x1 - x0, z1 - z0)
        n = max(1, int(Lf / 1.6))
        for i in range(n + 1):
            t = i / n
            px, pz = x0 + (x1 - x0) * t, z0 + (z1 - z0) * t
            K.beam((px, -0.1, pz), (px, h + 0.1, pz), 0.1, 0.1, L['Timber'], solid=False)
        if wattle:
            K.beam((x0, h * 0.55, z0), (x1, h * 0.55, z1), 0.08, h * 0.8, L['Thatch'], solid=False)
        else:
            for yy in (0.4, h - 0.1):
                K.beam((x0, yy, z0), (x1, yy, z1), 0.07, 0.07, L['Timber'], solid=False)


def banner(K, x, y, z, w=1.0, h=2.2, cross=None, yaw=0.0, pole=True, tails=False):
    """Hanging banner on a cross-bar (team colour), optional cross device. Faces +Z in its frame."""
    with K.at(x, y, z, yaw):
        with K.cls_as(DECOR):
            K.beam((-w / 2 - 0.1, h, 0.05), (w / 2 + 0.1, h, 0.05), 0.06, 0.06, L['Timber'], solid=False)
        with K.cls_as(CLOTH):
            pts = [(-w / 2, 0.0, 0.08), (w / 2, 0.0, 0.08), (w / 2, h, 0.08), (-w / 2, h, 0.08)]
            if tails:
                K.quad([(-w / 2, 0.35, 0.08), (0, 0.0, 0.08), (0, h, 0.08), (-w / 2, h, 0.08)], L['Canvas'], two_sided=True, sway=0.6)
                K.quad([(0, 0.0, 0.08), (w / 2, 0.35, 0.08), (w / 2, h, 0.08), (0, h, 0.08)], L['Canvas'], two_sided=True, sway=0.6)
            else:
                K.quad(pts, L['Canvas'], two_sided=True, sway=0.6)
        if cross:
            with K.cls_as(DECOR):
                c = (1.5, 1.45, 1.35) if cross == 'white' else (1.4, 1.05, 0.45)
                K.quad([(-0.07 * w * 2, h * 0.18, 0.1), (0.07 * w * 2, h * 0.18, 0.1), (0.07 * w * 2, h * 0.85, 0.1), (-0.07 * w * 2, h * 0.85, 0.1)], L['Canvas'], sway=0.6, tint=c)
                K.quad([(-w * 0.36, h * 0.58, 0.1), (w * 0.36, h * 0.58, 0.1), (w * 0.36, h * 0.7, 0.1), (-w * 0.36, h * 0.7, 0.1)], L['Canvas'], sway=0.6, tint=c)


def flag(K, x, y, z, h=4.5, w=1.8, yaw=0.0):
    """Pole and swallow-tailed pennon (team colour)."""
    with K.cls_as(DECOR):
        K.cyl(x, z, 0.06, y, y + h, 6, L['Timber'], smooth=False, solid=False)
        K.lathe(x, z, [(0.0, y + h), (0.1, y + h + 0.1), (0.0, y + h + 0.25)], 6, L['Brass'], solid=False)
    with K.at(x, y + h - 1.0, z, yaw):
        with K.cls_as(CLOTH):
            K.quad([(0.05, 0.0, 0), (w, 0.15, 0), (w * 0.8, 0.45, 0), (0.05, 0.9, 0)], L['Canvas'], two_sided=True, sway=1.0)


def awning(K, x0, x1, y, depth, layer=None, stripes=False):
    with K.cls_as(DECOR):
        lay = L['Canvas'] if layer is None else layer
        K.quad([(x0, y, 0.05), (x1, y, 0.05), (x1, y - 0.5, depth), (x0, y - 0.5, depth)], lay, two_sided=True, sway=0.15, tint=(0.95, 0.85, 0.7))
        for xx in (x0 + 0.1, x1 - 0.1):
            K.beam((xx, 0, depth), (xx, y - 0.45, depth), 0.08, 0.08, L['Timber'], solid=False)


def oven(K, x, z, r=1.3):
    with K.cls_as(DECOR):
        K.cyl(x, z, r + 0.15, 0, 0.7, 12, L['Fieldstone'], solid=False)
        K.lathe(x, z, [(r, 0.7), (r * 0.92, 1.3), (r * 0.55, 1.85), (0.0, 2.05)], 12, L['MudRender'], solid=False)
        with K.at(x, 0, z + r * 0.85):
            K.quad([(-0.35, 0.75, 0.05), (0.35, 0.75, 0.05), (0.35, 1.3, 0.05), (-0.35, 1.3, 0.05)], L['Void'])


def anvil(K, x, z):
    with K.cls_as(DECOR):
        K.cyl(x, z, 0.3, 0, 0.55, 8, L['Timber'], solid=False)
        K.box(x, 0.55, z, 0.6, 0.22, 0.25, L['Iron'], solid=False)


def forge(K, x, z, layer, yaw=0.0):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            K.box(0, 0, 0, 1.6, 0.9, 1.2, layer, solid=False)
            K.box(0, 0.9, 0, 1.0, 0.05, 0.8, L['Brass'], solid=False, tint=(1.6, 0.5, 0.15))
            K.box(0, 2.0, -0.2, 1.4, 0.9, 1.0, layer, solid=False, batter=0.4)
            K.box(0, 2.9, -0.2, 0.5, 2.2, 0.5, layer, solid=False)
            anvil(K, 1.4, 0.6)


def spear_rack(K, x, z, yaw=0.0, n=6):
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            K.beam((-1.2, 1.2, 0), (1.2, 1.2, 0), 0.1, 0.1, L['Timber'], solid=False)
            for s in (-1.2, 1.2):
                K.beam((s, 0, 0), (s, 1.3, 0), 0.1, 0.1, L['Timber'], solid=False)
            for i in range(n):
                xx = -1.0 + 2.0 * i / max(1, n - 1)
                K.beam((xx, 0.05, 0.3), (xx, 3.0, -0.05), 0.04, 0.04, L['Timber'], solid=False)
                K.beam((xx, 3.0, -0.05), (xx, 3.3, -0.09), 0.05, 0.02, L['Iron'], solid=False)


def butt(K, x, z, yaw=0.0):
    """Archery butt: straw target on a stand."""
    with K.cls_as(DECOR):
        with K.at(x, 0, z, yaw):
            K.beam((-0.6, 0, -0.5), (0, 1.6, 0), 0.08, 0.08, L['Timber'], solid=False)
            K.beam((0.6, 0, -0.5), (0, 1.6, 0), 0.08, 0.08, L['Timber'], solid=False)
            K.cyl(0, 0.1, 0.7, 0.6, 0.85, 12, L['Straw'], solid=False)


def noria(K, x, z, r=4.5, yaw=0.0, node=None):
    """Syrian noria (water wheel) with an aqueduct trough on top."""
    with K.at(x, 0, z, yaw):
        if node:
            K.mark_node(node, (0, r + 0.2, 0))
        with K.node_as(node or K.node), K.cls_as(DECOR):
            for sx in (-0.4, 0.4):
                n = 24
                for i in range(n):
                    a0, a1 = 2 * PI * i / n, 2 * PI * (i + 1) / n
                    K.beam((sx, r + 0.2 + math.sin(a0) * r, math.cos(a0) * r), (sx, r + 0.2 + math.sin(a1) * r, math.cos(a1) * r), 0.16, 0.22, L['Timber'], solid=False)
                for i in range(8):
                    a0 = 2 * PI * i / 8
                    K.beam((sx, r + 0.2, 0), (sx, r + 0.2 + math.sin(a0) * r, math.cos(a0) * r), 0.14, 0.14, L['Timber'], solid=False)
            for i in range(24):
                a0 = 2 * PI * i / 24
                K.beam((-0.45, r + 0.2 + math.sin(a0) * r, math.cos(a0) * r), (0.45, r + 0.2 + math.sin(a0) * r, math.cos(a0) * r), 0.12, 0.3, L['Boards'], solid=False)
            K.beam((-0.9, r + 0.2, 0), (0.9, r + 0.2, 0), 0.3, 0.3, L['Timber'], solid=False)
