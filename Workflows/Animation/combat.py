"""Melee clips: Guard (loop) + Attack1/2/3, Thrust, Block, Hit (one-shots that start and end on the Guard pose).

Body mechanics (stance, hip-led rotation, lead-foot step, follow-through, recovery) are shared by all weapon families;
the weapon arcs are per family.  Timings follow the CMU swordplay / wood-chopping takes (02_08, 02_09, 79_01):
~0.3 s loading, ~0.15 s strike, contact at ~45 % of the clip, ~0.5 s follow-through and recovery.

Conventions: character space +X = character's left, +Y up, +Z forward.  A(ctx, side, x, y, z) = hand (wrist) target
relative to that shoulder in fractions of the arm length (1.0 = straight arm), carried by the torso.  Aims are the
weapon axis (toward the business end) in chest space.  Torso channels are euler degrees (pitch fwd, yaw left, roll
right)."""
import numpy as np
from clips import Clip, V, DEG, FPS, E, nrm, foot_pose
from keys import Keys

FAM = {
    'sword_shield': 'sword', 'lord': 'sword', 'cane': 'sword',
    'greatsword': 'heavy2', 'dane_axe': 'heavy2',
    'poleaxe': 'pole', 'tool': 'pole', 'staff': 'pole',
    'spear': 'spear', 'banner': 'spear', 'bow': 'bow', 'carry': 'carry',
}
SHAFT_L = {'poleaxe': -0.42, 'tool': -0.40, 'staff': -0.38, 'spear': 0.42, 'banner': 0.40}
# clip length (s) per family: heavy weapons are slower and bigger
TLEN = {'sword': 1.10, 'heavy2': 1.35, 'pole': 1.30, 'spear': 1.05, 'bow': 1.0, 'carry': 1.1}
IMPACT = 0.45
TIMPACT = 0.46


def K(t, **kw):
    kw['t'] = t
    return kw


def A(ctx, sd, x, y, z):
    return ctx.sh[sd] + V(x, y, z) * sum(ctx.r.arm[sd])


def foot(ctx, sd, x, z, yaw, heel=0.0, toe=0.0, lift=0.0):
    """channels for an absolute ankle placement (x, z in m, scaled by the leg length) and absolute foot yaw (deg)"""
    r = ctx.r
    kl = ctx.kl
    if heel > 0:
        fp = foot_pose(ctx, sd, x * kl, z * kl, -heel * DEG, 'ball', yaw * DEG)
    elif toe > 0:
        fp = foot_pose(ctx, sd, x * kl, z * kl, toe * DEG, 'heel', yaw * DEG)
    else:
        fp = foot_pose(ctx, sd, x * kl, z * kl, 0.0, 'heel', yaw * DEG)
    off = fp['pos'] - r.p['Foot.' + sd] + V(0, lift, 0)
    ry_ = yaw - np.degrees(r.foot[sd]['yaw'])
    k = V(np.sin(yaw * DEG) * 0.8 + (0.1 if sd == 'L' else -0.1), 0, np.cos(yaw * DEG))
    return {'f' + sd: off, 'r' + sd: V(heel - toe, ry_, 0), 't' + sd: V(heel), 'k' + sd: k}


def W(ctx, sd, aim, edge=None):
    return ctx.W(sd, V(*aim), None if edge is None else V(*edge))


def _merge(*ds):
    out = {}
    for d in ds:
        out.update(d)
    return out


# ============================================================================ body (shared)
STANCE = dict(L=(0.12, 0.17, -4.0), R=(-0.15, -0.18, -38.0))


def feet(ctx, L=None, R=None, Lkw=None, Rkw=None):
    lx, lz, ly = STANCE['L'] if L is None else L
    rx, rz, ryw = STANCE['R'] if R is None else R
    return _merge(foot(ctx, 'L', lx, lz, ly, **(Lkw or {})), foot(ctx, 'R', rx, rz, ryw, **(Rkw or {})))


def torso(p, s, c, u, hips, head=(-4, 0, 0), neck=(0, 0, 0), look=0.8):
    return dict(pelvis=V(*p), spine=V(*s), chest=V(*c), upper=V(*u), hips=V(*hips), head=V(*head), neck=V(*neck),
                look=V(look))


def body_guard(ctx):
    kl = ctx.kl
    return _merge(torso((5, -20, 0), (3, 5, 0), (4, 4, 0), (1, 2, 0), (0, -0.075 * kl, -0.01)), feet(ctx))


def body_keys(ctx, kind, heavy=1.0):
    """(phase, channels) list for the body of a strike kind: A1 forehand R->L, A2 backhand L->R, A3 overhead,
    T thrust/lunge, B block, H hit."""
    kl = ctx.kl
    g = body_guard(ctx)
    h = heavy

    def Tz(p, s, c, u, hips, **kw):
        sc = lambda v: (v[0] * h, v[1] * h, v[2] * h)
        return torso(sc(p), sc(s), sc(c), sc(u), (hips[0], hips[1] * kl, hips[2] * kl), **kw)
    if kind == 'A1':
        return [
            (0.0, g),
            (0.12, _merge(Tz((4, -26, 0), (2, 0, 0), (2, -4, 1), (0, -3, 0), (0, -0.085, -0.03)), feet(ctx))),
            (0.27, _merge(Tz((3, -33, 0), (0, -7, 0), (-3, -11, 2), (-1, -5, 0), (0, -0.095, -0.055), head=(-6, 0, 0)),
                          feet(ctx))),
            (0.35, _merge(Tz((5, -17, 0), (2, -7, 0), (0, -10, 1), (0, -4, 0), (0, -0.095, 0.0)),
                          feet(ctx, L=(0.12, 0.27, -2), Lkw=dict(lift=0.07)))),
            (0.40, _merge(Tz((6, -3, 0), (4, 0, 0), (3, -3, 0), (1, -2, 0), (0, -0.105, 0.07)),
                          feet(ctx, L=(0.12, 0.35, 0), Lkw=dict(lift=0.03)))),
            (IMPACT, _merge(Tz((8, 12, 0), (6, 7, 0), (7, 10, -3), (3, 5, 0), (0, -0.125, 0.11)),
                            feet(ctx, L=(0.12, 0.37, 2), R=(-0.15, -0.18, -32), Rkw=dict(heel=12)))),
            (0.56, _merge(Tz((10, 20, 0), (7, 10, 0), (9, 14, -4), (3, 6, 0), (0, -0.135, 0.12)),
                          feet(ctx, L=(0.12, 0.37, 2), R=(-0.15, -0.18, -30), Rkw=dict(heel=18)))),
            (0.72, _merge(Tz((7, 4, 0), (4, 6, 0), (5, 6, -1), (2, 3, 0), (0, -0.10, 0.07)),
                          feet(ctx, L=(0.12, 0.33, 0), R=(-0.15, -0.18, -34), Lkw=dict(lift=0.01), Rkw=dict(heel=6)))),
            (0.82, _merge(Tz((6, -8, 0), (3, 5, 0), (4, 5, 0), (1, 2, 0), (0, -0.09, 0.04)),
                          feet(ctx, L=(0.12, 0.24, -3), Lkw=dict(lift=0.05)))),
            (0.91, _merge(Tz((5, -17, 0), (3, 5, 0), (4, 4, 0), (1, 2, 0), (0, -0.08, 0.0)),
                          feet(ctx, L=(0.12, 0.18, -4), Lkw=dict(lift=0.01)))),
            (1.0, g),
        ]
    if kind == 'A2':
        return [
            (0.0, g),
            (0.12, _merge(Tz((4, -14, 0), (2, 6, 0), (2, 8, -1), (0, 3, 0), (0, -0.085, -0.01)), feet(ctx))),
            (0.27, _merge(Tz((3, 2, 0), (1, 10, 0), (0, 16, -2), (0, 7, 0), (0, -0.095, 0.0), head=(-4, -6, 0)),
                          feet(ctx))),
            (0.35, _merge(Tz((5, -8, 0), (2, 8, 0), (1, 14, -1), (0, 5, 0), (0, -0.10, 0.03)),
                          feet(ctx, L=(0.12, 0.25, -4), Lkw=dict(lift=0.06)))),
            (0.40, _merge(Tz((6, -20, 0), (4, 0, 0), (3, 6, 0), (1, 2, 0), (0, -0.11, 0.07)),
                          feet(ctx, L=(0.12, 0.31, -6), Lkw=dict(lift=0.02)))),
            (IMPACT, _merge(Tz((7, -30, 0), (5, -8, 0), (6, -10, 2), (2, -4, 0), (0, -0.12, 0.09)),
                            feet(ctx, L=(0.12, 0.32, -8)))),
            (0.56, _merge(Tz((8, -38, 0), (6, -12, 0), (7, -16, 3), (2, -6, 0), (0, -0.125, 0.09)),
                          feet(ctx, L=(0.12, 0.32, -8), R=(-0.15, -0.18, -42)))),
            (0.72, _merge(Tz((6, -28, 0), (4, -2, 0), (4, 0, 0), (1, 0, 0), (0, -0.10, 0.05)),
                          feet(ctx, L=(0.12, 0.28, -6), Lkw=dict(lift=0.01)))),
            (0.82, _merge(Tz((5, -22, 0), (3, 3, 0), (4, 3, 0), (1, 1, 0), (0, -0.09, 0.03)),
                          feet(ctx, L=(0.12, 0.22, -5), Lkw=dict(lift=0.04)))),
            (0.91, _merge(Tz((5, -20, 0), (3, 5, 0), (4, 4, 0), (1, 2, 0), (0, -0.08, 0.0)),
                          feet(ctx, L=(0.12, 0.18, -4), Lkw=dict(lift=0.01)))),
            (1.0, g),
        ]
    if kind == 'A3':
        return [
            (0.0, g),
            (0.12, _merge(Tz((2, -22, 0), (0, 3, 0), (-2, 2, 0), (-1, 1, 0), (0, -0.07, -0.02)), feet(ctx))),
            (0.27, _merge(Tz((-2, -24, 0), (-4, 2, 0), (-8, 0, 0), (-4, 0, 0), (0, -0.06, -0.05), head=(0, 0, 0)),
                          feet(ctx))),
            (0.35, _merge(Tz((2, -18, 0), (0, 2, 0), (-4, 2, 0), (-2, 0, 0), (0, -0.08, 0.0)),
                          feet(ctx, L=(0.12, 0.26, -4), Lkw=dict(lift=0.06)))),
            (0.40, _merge(Tz((6, -14, 0), (4, 3, 0), (2, 3, 0), (0, 1, 0), (0, -0.11, 0.06)),
                          feet(ctx, L=(0.12, 0.32, -4), Lkw=dict(lift=0.02)))),
            (IMPACT, _merge(Tz((10, -10, 0), (7, 4, 0), (8, 4, 0), (3, 2, 0), (0, -0.15, 0.10), head=(-10, 0, 0)),
                            feet(ctx, L=(0.12, 0.34, -4), Rkw=dict(heel=10)))),
            (0.56, _merge(Tz((13, -10, 0), (9, 4, 0), (11, 4, 0), (4, 2, 0), (0, -0.17, 0.11), head=(-12, 0, 0)),
                          feet(ctx, L=(0.12, 0.34, -4), Rkw=dict(heel=14)))),
            (0.72, _merge(Tz((8, -14, 0), (5, 4, 0), (5, 4, 0), (2, 2, 0), (0, -0.12, 0.06)),
                          feet(ctx, L=(0.12, 0.30, -4), Lkw=dict(lift=0.01), Rkw=dict(heel=4)))),
            (0.82, _merge(Tz((6, -18, 0), (4, 4, 0), (4, 4, 0), (1, 2, 0), (0, -0.10, 0.03)),
                          feet(ctx, L=(0.12, 0.23, -4), Lkw=dict(lift=0.04)))),
            (0.91, _merge(Tz((5, -20, 0), (3, 5, 0), (4, 4, 0), (1, 2, 0), (0, -0.08, 0.0)),
                          feet(ctx, L=(0.12, 0.18, -4), Lkw=dict(lift=0.01)))),
            (1.0, g),
        ]
    if kind == 'T':
        return [
            (0.0, g),
            (0.14, _merge(Tz((3, -28, 0), (2, 0, 0), (2, -4, 0), (0, -2, 0), (0, -0.085, -0.04)), feet(ctx))),
            (0.30, _merge(Tz((2, -34, 0), (1, -4, 0), (0, -8, 0), (0, -3, 0), (0, -0.10, -0.07)), feet(ctx))),
            (0.40, _merge(Tz((5, -18, 0), (3, -2, 0), (2, -4, 0), (0, -1, 0), (0, -0.11, 0.02)),
                          feet(ctx, L=(0.12, 0.32, -4), Lkw=dict(lift=0.07)))),
            (TIMPACT, _merge(Tz((9, 4, 0), (6, 4, 0), (6, 6, 0), (2, 2, 0), (0, -0.16, 0.17), head=(-8, 0, 0)),
                             feet(ctx, L=(0.12, 0.47, -2), R=(-0.15, -0.18, -34), Rkw=dict(heel=18)))),
            (0.56, _merge(Tz((10, 6, 0), (7, 5, 0), (7, 7, 0), (2, 2, 0), (0, -0.165, 0.18), head=(-8, 0, 0)),
                          feet(ctx, L=(0.12, 0.47, -2), R=(-0.15, -0.18, -34), Rkw=dict(heel=20)))),
            (0.74, _merge(Tz((6, -14, 0), (3, 2, 0), (3, 2, 0), (1, 1, 0), (0, -0.11, 0.06)),
                          feet(ctx, L=(0.12, 0.30, -4), Lkw=dict(lift=0.05), Rkw=dict(heel=4)))),
            (0.88, _merge(Tz((5, -19, 0), (3, 5, 0), (4, 4, 0), (1, 2, 0), (0, -0.085, 0.01)),
                          feet(ctx, L=(0.12, 0.19, -4), Lkw=dict(lift=0.01)))),
            (1.0, g),
        ]
    if kind == 'B':
        return [
            (0.0, g),
            (0.18, _merge(Tz((8, -18, 0), (5, 6, 0), (8, 6, 0), (2, 2, 0), (0, -0.13, -0.02), head=(-8, 0, 0)),
                          feet(ctx, R=(-0.15, -0.22, -40)))),
            (0.36, _merge(Tz((5, -21, 0), (3, 7, 0), (2, 6, -2), (0, 2, 0), (0, -0.135, -0.06), head=(-2, 0, 0)),
                          feet(ctx, R=(-0.15, -0.22, -40)))),
            (0.62, _merge(Tz((7, -19, 0), (4, 6, 0), (6, 5, 0), (1, 2, 0), (0, -0.12, -0.03)),
                          feet(ctx, R=(-0.15, -0.21, -40)))),
            (1.0, g),
        ]
    if kind == 'H':
        return [
            (0.0, g),
            (0.08, _merge(Tz((-2, -14, 0), (-6, 8, 3), (-10, 10, 4), (-4, 4, 0), (0, -0.06, -0.05), head=(-14, 10, 6),
                             neck=(-6, 4, 2), look=0.3), feet(ctx))),
            (0.24, _merge(Tz((0, -20, 0), (-3, 6, 2), (-4, 6, 2), (-1, 2, 0), (0, -0.10, -0.11), head=(-6, 6, 3),
                             look=0.5), feet(ctx, L=(0.12, 0.06, -4), Lkw=dict(lift=0.06)))),
            (0.40, _merge(Tz((2, -20, 0), (1, 5, 1), (0, 4, 0), (0, 2, 0), (0, -0.11, -0.12), head=(-4, 2, 0)),
                          feet(ctx, L=(0.12, -0.02, -6)))),
            (0.66, _merge(Tz((4, -20, 0), (3, 5, 0), (3, 4, 0), (1, 2, 0), (0, -0.09, -0.06)),
                          feet(ctx, L=(0.12, 0.10, -5), Lkw=dict(lift=0.05)))),
            (0.84, _merge(Tz((5, -20, 0), (3, 5, 0), (4, 4, 0), (1, 2, 0), (0, -0.08, -0.02)),
                          feet(ctx, L=(0.12, 0.17, -4), Lkw=dict(lift=0.005)))),
            (1.0, g),
        ]
    raise KeyError(kind)


# ============================================================================ weapon arcs (per family)
def _hand(ctx, sd, x, y, z, aim, pole, edge):
    """WORLD-space hand offset from the (moving) shoulder and world weapon aim: the weapon goes exactly where it is
    keyed whatever the torso does (wH is in units of ctx.k, see Ctx.spec)"""
    d = {'wH' + sd: V(x, y, z) * sum(ctx.r.arm[sd]) / ctx.k, 'wa' + sd: nrm(V(*aim))}
    if edge is not None:
        e = V(*edge)
        a = d['wa' + sd]
        d['we' + sd] = nrm(e - a * (e @ a))
    if pole is not None:
        d['p' + sd] = nrm(V(*pole))
    return d


def R(ctx, x, y, z, aim, pole=None, edge=None):
    return _hand(ctx, 'R', x, y, z, aim, pole, edge)


def L(ctx, x, y, z, aim, pole=None, edge=None):
    return _hand(ctx, 'L', x, y, z, aim, pole, edge)


# --- one-handed cut arcs for the right hand (sword / mace / cane / fist), shared by several families
def r_cuts(ctx, kind, cx=0.0, low=0.0, two=False):
    """cx shifts the hands toward the centre line (two-handed grips), low lowers the impact (fists);
    two: two-handed grip -> the loaded blade points back-down rather than level (wrists can't cock that far)"""
    g = R(ctx, 0.12 + cx, 0.10, 0.40, (-0.15, 0.80, -0.58), (-1, -0.5, -0.2))
    lift = 0.35 if two else 0.0
    if kind == 'A1':
        return [(0.0, g),
                (0.12, R(ctx, 0.02 + cx, 0.30, 0.25, (-0.30, 0.55, -0.78), (-1, 0.0, -0.3))),
                (0.27, R(ctx, -0.12 + cx, 0.55, 0.0, (-0.25, 0.15 + lift, -0.96), (-0.8, 0.6, -0.3))),
                (0.35, R(ctx, -0.05 + cx, 0.68, 0.15, (-0.20, 0.60, -0.77), (-0.8, 0.5, -0.2))),
                (0.40, R(ctx, 0.10 + cx, 0.60, 0.45, (-0.05, 0.97, 0.20), (-0.8, 0.0, -0.4))),
                (IMPACT, R(ctx, 0.30 + cx * 0.5, 0.18 - low, 0.85, (0.30, -0.30, 0.90), (-0.6, -0.6, -0.5))),
                (0.56, R(ctx, 0.55, -0.45, 0.55, (0.60, -0.72, 0.35), (-0.4, -0.6, -0.7))),
                (0.72, R(ctx, 0.35 + cx * 0.3, -0.15, 0.45, (0.25, 0.45, 0.85), (-0.8, -0.5, -0.3))),
                (0.86, R(ctx, 0.18 + cx, 0.05, 0.42, (-0.05, 0.85, -0.25), (-1, -0.5, -0.2))),
                (1.0, g)]
    if kind == 'A2':
        return [(0.0, g),
                (0.12, R(ctx, 0.40 + cx * 0.5, 0.28, 0.35, (0.25, 0.85, -0.45), (-0.6, -0.5, 0.4))),
                (0.27, R(ctx, 0.85, 0.35, 0.15, (0.55, 0.45, -0.70), (-0.2, -0.6, 0.8))),
                (0.35, R(ctx, 0.80, 0.42, 0.40, (0.80, 0.55, 0.20), (-0.3, -0.7, 0.6))),
                (0.40, R(ctx, 0.45 + cx * 0.3, 0.30, 0.80, (0.20, 0.30, 0.93), (-0.6, -0.7, 0.0))),
                (IMPACT, R(ctx, -0.05 + cx * 0.6, 0.10 - low, 0.92, (-0.65, -0.15, 0.74), (-0.7, -0.6, -0.3))),
                (0.56, R(ctx, -0.55 + cx * 0.7, -0.20, 0.55, (-0.88, -0.35, -0.30), (-0.6, -0.7, -0.3))),
                (0.72, R(ctx, -0.15 + cx * 0.8, 0.0, 0.40, (-0.30, 0.85, -0.30), (-1, -0.5, -0.2))),
                (0.86, R(ctx, 0.06 + cx, 0.08, 0.40, (-0.18, 0.80, -0.55), (-1, -0.5, -0.2))),
                (1.0, g)]
    if kind == 'A3':
        return [(0.0, g),
                (0.12, R(ctx, 0.06 + cx, 0.40, 0.25, (-0.10, 0.92, -0.35), (-1, -0.2, -0.2))),
                (0.27, R(ctx, 0.15 + cx * 0.6, 0.95, 0.05, (0.0, 0.15 + lift, -0.99), (-0.9, 0.4, 0.3))),
                (0.35, R(ctx, 0.18 + cx * 0.6, 0.92, 0.25, (0.0, 0.70, -0.70), (-0.9, 0.3, 0.2))),
                (0.40, R(ctx, 0.25 + cx * 0.5, 0.70, 0.62, (0.0, 0.98, 0.20), (-0.9, -0.2, -0.2))),
                (IMPACT, R(ctx, 0.30 + cx * 0.3, 0.10 - low, 0.92, (0.05, -0.25, 0.97), (-0.7, -0.5, -0.4))),
                (0.56, R(ctx, 0.28 + cx * 0.3, -0.50, 0.62, (0.05, -0.85, 0.50), (-0.6, -0.6, -0.5))),
                (0.72, R(ctx, 0.22 + cx * 0.5, -0.10, 0.45, (0.0, 0.50, 0.86), (-0.9, -0.5, -0.2))),
                (0.86, R(ctx, 0.15 + cx, 0.08, 0.42, (-0.10, 0.85, -0.30), (-1, -0.5, -0.2))),
                (1.0, g)]
    if kind == 'T':
        if two:     # long haft: short jab, rear (L) hand stays by the left hip, front hand never goes behind it
            wind = [(0.14, R(ctx, 0.05 + cx, -0.38, 0.50, (-0.20, 0.12, 0.97), (-0.8, -0.2, -0.6))),
                    (0.30, R(ctx, 0.0 + cx, -0.45, 0.30, (-0.32, 0.14, 0.94), (-0.8, -0.2, -0.6))),
                    (0.40, R(ctx, 0.10 + cx, -0.40, 0.55, (-0.05, 0.06, 1.0), (-0.8, -0.4, -0.4)))]
        else:
            wind = [(0.14, R(ctx, -0.05 + cx, -0.40, 0.10, (0.15, 0.05, 0.99), (-0.8, -0.2, -0.6))),
                    (0.30, R(ctx, -0.15 + cx, -0.55, -0.15, (0.20, 0.10, 0.97), (-0.8, -0.2, -0.6))),
                    (0.40, R(ctx, 0.05 + cx, -0.45, 0.35, (0.15, 0.02, 0.99), (-0.8, -0.4, -0.4)))]
        return [(0.0, g)] + wind + [
                (TIMPACT, R(ctx, 0.32 + cx * 0.5, -0.28, 0.93, (0.10, -0.03, 1.0), (-0.7, -0.6, -0.4))),
                (0.56, R(ctx, 0.30 + cx * 0.5, -0.30, 0.90, (0.10, -0.05, 1.0), (-0.7, -0.6, -0.4))),
                (0.74, R(ctx, 0.08 + cx, -0.15, 0.45, (0.0, 0.50, 0.86), (-0.9, -0.5, -0.2))),
                (0.88, R(ctx, 0.10 + cx, 0.05, 0.40, (-0.12, 0.80, -0.50), (-1, -0.5, -0.2))),
                (1.0, g)]
    raise KeyError(kind)


def shield(ctx, x, y, z, aim=(0.05, 1, 0.15), edge=(0.10, 0, 1)):
    return L(ctx, x, y, z, aim, (1, -0.4, -0.3), edge)


SHIELD_G = (-0.30, -0.32, 0.62)


def l_shield(ctx, kind):
    g = shield(ctx, *SHIELD_G)
    tight = shield(ctx, -0.42, -0.25, 0.50, edge=(-0.05, 0, 1))
    out = shield(ctx, -0.12, -0.38, 0.58, edge=(0.35, 0, 0.94))
    if kind in ('A1', 'A3', 'T'):
        ti = TIMPACT if kind == 'T' else IMPACT
        return [(0.0, g), (0.27, tight), (ti, out), (0.62, out), (0.86, g), (1.0, g)]
    if kind == 'A2':
        # the sword hand passes above the shield: drop it a little, then cover again
        return [(0.0, g), (0.27, shield(ctx, -0.28, -0.42, 0.55)), (IMPACT, shield(ctx, -0.36, -0.30, 0.60)),
                (0.86, g), (1.0, g)]
    if kind == 'B':
        up = shield(ctx, -0.35, 0.05, 0.70, aim=(0.05, 0.80, 0.60), edge=(0.05, -0.60, 0.80))
        jolt = shield(ctx, -0.35, 0.08, 0.56, aim=(0.05, 0.85, 0.50), edge=(0.05, -0.50, 0.86))
        return [(0.0, g), (0.18, up), (0.36, jolt), (0.62, up), (1.0, g)]
    if kind == 'H':
        return [(0.0, g), (0.08, shield(ctx, -0.10, -0.38, 0.45, edge=(0.5, 0, 0.85))),
                (0.40, shield(ctx, -0.25, -0.32, 0.55)), (1.0, g)]
    raise KeyError(kind)


def l_open(ctx, kind):
    """free off-hand (lords, cane): forward guarding hand, pulled back as counterweight in the strike"""
    g = L(ctx, -0.25, -0.30, 0.62, (-0.15, 0.25, 0.95), (1, -0.5, -0.3))
    back = L(ctx, 0.25, -0.60, 0.20, (0.1, -0.6, 0.6), (1, -0.3, -0.3))
    if kind in ('A1', 'A3', 'T'):
        return [(0.0, g), (0.27, L(ctx, -0.35, -0.25, 0.70, (-0.2, 0.3, 0.93), (1, -0.5, -0.3))),
                (IMPACT, back), (0.62, back), (0.86, g), (1.0, g)]
    if kind == 'A2':
        return [(0.0, g), (0.27, L(ctx, 0.15, -0.60, 0.30, (0.1, -0.5, 0.8), (1, -0.3, -0.3))),
                (IMPACT, L(ctx, 0.05, -0.45, 0.55, (0.0, 0.0, 1.0), (1, -0.5, -0.3))), (0.86, g), (1.0, g)]
    if kind == 'B':
        up = L(ctx, -0.35, 0.0, 0.70, (-0.3, 0.6, 0.7), (1, -0.6, -0.2))
        return [(0.0, g), (0.18, up), (0.62, up), (1.0, g)]
    if kind == 'H':
        return [(0.0, g), (0.08, L(ctx, 0.20, -0.20, 0.35, (0.3, 0.6, 0.6), (1, 0, -0.3))), (0.40, g), (1.0, g)]
    raise KeyError(kind)


def r_block_hit(ctx, kind, cx=0.0):
    g = R(ctx, 0.12 + cx, 0.10, 0.40, (-0.15, 0.80, -0.58), (-1, -0.5, -0.2))
    if kind == 'B':
        if ctx.cls == 'sword_shield':
            k = R(ctx, 0.02, 0.18, 0.28, (-0.20, 0.90, -0.40), (-1, -0.4, -0.2))
            return [(0.0, g), (0.18, k), (0.62, k), (1.0, g)]
        # parry: weapon held across, high, point to the left
        k = R(ctx, 0.40 + cx * 0.3, 0.45, 0.62, (0.92, 0.35, 0.15), (-1, -0.3, -0.4))
        j = R(ctx, 0.38 + cx * 0.3, 0.48, 0.52, (0.92, 0.38, 0.10), (-1, -0.3, -0.4))
        return [(0.0, g), (0.18, k), (0.36, j), (0.62, k), (1.0, g)]
    if kind == 'H':
        return [(0.0, g), (0.08, R(ctx, -0.20 + cx, 0.20, 0.22, (-0.45, 0.80, -0.40), (-1, 0.2, -0.3))),
                (0.40, R(ctx, -0.05 + cx, 0.0, 0.32, (-0.30, 0.85, -0.40), (-1, -0.3, -0.2))), (0.70, g), (1.0, g)]
    raise KeyError(kind)


# --- spear / banner (R hand + off hand on the shaft at SHAFT_L, toward the point)
def spear_keys(ctx, kind):
    banner = ctx.cls == 'banner'
    gl = {'gL': V(SHAFT_L[ctx.cls]), 'gw': V(1.0)}
    if banner:
        g = _merge(R(ctx, 0.08, -0.38, 0.35, (0.05, 0.80, 0.60), (-1, -0.4, -0.2)), gl)
        lvl = 0.45
    else:
        g = _merge(R(ctx, 0.05, -0.62, 0.22, (0.10, 0.15, 0.98), (-1, -0.3, -0.3)), gl)
        lvl = 0.12
    s0 = SHAFT_L[ctx.cls]
    gs = lambda f: {'gL': V(s0 * f)}
    # full extension: the front hand eases its grip toward a reachable point under the shaft
    ease = _merge({'gw': V(0.55)}, L(ctx, -0.20, -0.18, 0.80, (0.1, 0.2, 0.97), (1, -0.5, -0.3)))
    ease_lo = _merge({'gw': V(0.55)}, L(ctx, -0.22, -0.40, 0.76, (0.1, 0.2, 0.97), (1, -0.5, -0.3)))
    if kind == 'A1':      # high two-handed thrust to the face (the front hand lets the shaft slide through)
        return [(0.0, g),
                (0.14, _merge(R(ctx, -0.05, -0.55, 0.0, (0.12, lvl + 0.15, 0.96)), gs(1.0))),
                (0.30, _merge(R(ctx, -0.12, -0.50, -0.18, (0.10, lvl + 0.22, 0.95)), gs(1.05))),
                (0.40, _merge(R(ctx, 0.0, -0.32, 0.30, (0.08, lvl + 0.12, 0.97)), gs(0.75))),
                (TIMPACT, _merge(R(ctx, 0.15, -0.10, 0.82, (0.05, lvl + 0.05, 0.99)), gs(0.35), ease)),
                (0.56, _merge(R(ctx, 0.15, -0.12, 0.80, (0.05, lvl + 0.05, 0.99)), gs(0.35), ease)),
                (0.74, _merge(R(ctx, 0.05, -0.45, 0.40, (0.10, lvl + 0.05, 0.98)), gs(0.8), {'gw': V(1.0)})),
                (1.0, g)]
    if kind == 'A2':      # sweeping shaft swing from the left
        return [(0.0, g),
                (0.12, R(ctx, 0.15, -0.50, 0.25, (0.35, lvl + 0.15, 0.92))),
                (0.27, R(ctx, 0.40, -0.30, 0.30, (0.75, lvl + 0.30, 0.60))),
                (0.40, R(ctx, 0.20, -0.25, 0.60, (0.40, lvl + 0.20, 0.90))),
                (IMPACT, R(ctx, -0.05, -0.25, 0.65, (-0.55, lvl + 0.10, 0.83))),
                (0.56, R(ctx, -0.30, -0.35, 0.45, (-0.90, lvl, 0.40))),
                (0.72, R(ctx, -0.05, -0.50, 0.30, (-0.2, lvl + 0.15, 0.97))),
                (1.0, g)]
    if kind == 'A3':      # overhand downward stab, off hand lets go and guides
        free_g = L(ctx, -0.25, -0.30, 0.62, (-0.15, 0.25, 0.95), (1, -0.5, -0.3))
        return [(0.0, g),
                (0.12, _merge(R(ctx, -0.05, -0.05, 0.20, (0.10, 0.0, 0.99), (-1, 0, -0.3)), {'gw': V(0.6)}, free_g)),
                (0.27, _merge(R(ctx, -0.05, 0.75, -0.05, (0.08, -0.25, 0.96), (-0.9, 0.5, 0.0)), {'gw': V(0.0)})),
                (0.40, R(ctx, 0.05, 0.70, 0.35, (0.06, -0.35, 0.94), (-0.9, 0.4, 0.0))),
                (IMPACT, _merge(R(ctx, 0.20, 0.35, 0.85, (0.05, -0.45, 0.89), (-0.8, 0.2, -0.3)),
                                L(ctx, 0.15, -0.55, 0.30, (0.1, -0.5, 0.8), (1, -0.3, -0.3)))),
                (0.56, R(ctx, 0.20, 0.30, 0.80, (0.05, -0.45, 0.89))),
                (0.72, _merge(R(ctx, 0.05, 0.20, 0.35, (0.08, -0.10, 0.99), (-1, 0, -0.3)), {'gw': V(0.0)}, free_g)),
                (0.88, _merge(R(ctx, 0.03, -0.40, 0.25, (0.10, 0.10, 0.99), (-1, -0.3, -0.3)), {'gw': V(0.7)})),
                (1.0, g)]
    if kind == 'T':       # two-handed lunge
        return [(0.0, g),
                (0.14, _merge(R(ctx, -0.05, -0.58, 0.05, (0.12, lvl + 0.02, 0.98)), gs(1.0))),
                (0.30, _merge(R(ctx, -0.15, -0.60, -0.20, (0.12, lvl, 0.98)), gs(1.05))),
                (0.40, _merge(R(ctx, 0.0, -0.50, 0.30, (0.08, lvl - 0.02, 0.99)), gs(0.75))),
                (TIMPACT, _merge(R(ctx, 0.20, -0.35, 0.86, (0.06, lvl - 0.05, 1.0)), gs(0.3), ease_lo)),
                (0.56, _merge(R(ctx, 0.20, -0.36, 0.84, (0.06, lvl - 0.05, 1.0)), gs(0.3), ease_lo)),
                (0.74, _merge(R(ctx, 0.05, -0.55, 0.40, (0.10, lvl, 0.98)), gs(0.8), {'gw': V(1.0)})),
                (1.0, g)]
    if kind == 'B':       # shaft held across, high
        k = R(ctx, 0.15, -0.10, 0.55, (0.95, 0.28, 0.15), (-1, -0.4, -0.3))
        return [(0.0, g), (0.18, k), (0.36, R(ctx, 0.15, -0.08, 0.45, (0.95, 0.30, 0.10))), (0.62, k), (1.0, g)]
    if kind == 'H':
        return [(0.0, g), (0.08, R(ctx, -0.10, -0.45, 0.05, (0.2, lvl + 0.5, 0.85))),
                (0.40, R(ctx, 0.0, -0.55, 0.15, (0.12, lvl + 0.2, 0.97))), (0.70, g), (1.0, g)]
    raise KeyError(kind)


# --- bow: L hand holds the bow, R hand free
def bow_keys(ctx, kind):
    gL = L(ctx, -0.10, -0.50, 0.70, (0.35, 0.85, 0.40), (1, -0.4, -0.3))
    gR = R(ctx, 0.55, -0.50, 0.50, (0.2, -0.2, 0.95), (-1, -0.4, -0.3))
    g = _merge(gL, gR)
    bow_in = L(ctx, -0.25, -0.45, 0.45, (0.30, 0.90, 0.30), (1, -0.4, -0.3))
    if kind == 'A1':      # backhand bow bash, left to right (body A2)
        return [(0.0, g),
                (0.27, _merge(L(ctx, 0.25, 0.10, 0.15, (0.60, 0.75, -0.30), (1, 0.3, -0.3)),
                              R(ctx, 0.20, -0.35, 0.40, (0.1, 0.0, 1.0)))),
                (0.40, L(ctx, 0.0, 0.05, 0.60, (0.20, 0.80, 0.55), (1, 0.0, -0.5))),
                (IMPACT, L(ctx, -0.40, -0.05, 0.78, (-0.45, 0.70, 0.55), (1, -0.3, -0.4))),
                (0.56, _merge(L(ctx, -0.62, -0.20, 0.48, (-0.75, 0.55, 0.30), (1, -0.4, -0.3)),
                              R(ctx, -0.10, -0.60, 0.10, (0, -0.6, 0.8)))),
                (0.74, L(ctx, -0.30, -0.40, 0.60, (0.10, 0.85, 0.45))),
                (1.0, g)]
    if kind in ('A2', 'A3', 'T'):   # knife / fist with the right hand, bow pulled in (two tracks)
        arc = {'A2': 'A1', 'A3': 'A3', 'T': 'T'}[kind]
        rk = [(t, d) for t, d in r_cuts(ctx, arc, low=0.15) if t not in (0.0, 1.0)]
        return [[(0.0, gL), (0.20, bow_in), (0.75, bow_in), (1.0, gL)], [(0.0, gR)] + rk + [(1.0, gR)]]
    if kind == 'B':
        k = L(ctx, -0.20, 0.10, 0.70, (-0.95, 0.20, 0.10), (1, -0.4, -0.3))
        return [(0.0, g), (0.18, _merge(k, R(ctx, 0.45, 0.05, 0.55, (-0.2, 0.5, 0.8)))), (0.62, k), (1.0, g)]
    if kind == 'H':
        return [(0.0, g), (0.08, _merge(L(ctx, 0.05, -0.35, 0.40, (0.3, 0.9, 0.2)), R(ctx, 0.0, -0.20, 0.25, (0, 0.5, 0.8)))),
                (0.45, g), (1.0, g)]
    raise KeyError(kind)


# --- carried objects (books, baskets, bundles): both hands
def carry_keys(ctx, kind):
    a0 = tuple(ctx.aim0['R'])
    e0 = tuple(ctx.edge0['R'])

    def C(x, y, z):
        return R(ctx, x, y, z, a0, (-1, -0.4, -0.3), e0)
    g = C(0.30, -0.25, 0.55)
    if kind in ('A1', 'T'):     # shove
        ti = TIMPACT
        return [(0.0, g), (0.30, C(0.30, -0.28, 0.25)), (0.40, C(0.31, -0.20, 0.50)), (ti, C(0.32, -0.10, 0.88)),
                (0.56, C(0.32, -0.12, 0.85)), (0.76, C(0.30, -0.22, 0.50)), (1.0, g)]
    if kind in ('A2', 'A3'):    # overhead smash
        top = 0.80 if kind == 'A2' else 0.95
        return [(0.0, g), (0.12, C(0.30, 0.10, 0.40)), (0.27, C(0.30, top, 0.10)), (0.38, C(0.30, top - 0.05, 0.40)),
                (IMPACT, C(0.30, 0.05, 0.85)), (0.56, C(0.30, -0.25, 0.70)), (0.76, C(0.30, -0.20, 0.55)), (1.0, g)]
    if kind == 'B':
        k = C(0.30, 0.25, 0.62)
        return [(0.0, g), (0.18, k), (0.62, k), (1.0, g)]
    if kind == 'H':
        return [(0.0, g), (0.08, C(0.25, -0.10, 0.30)), (0.45, g), (1.0, g)]
    raise KeyError(kind)


def arm_keys(ctx, kind):
    fam = FAM[ctx.cls]
    if fam == 'sword':
        rk = r_cuts(ctx, kind, low=0.15 if ctx.cls == 'lord' else 0.0) if kind not in ('B', 'H') else r_block_hit(ctx, kind)
        lk = l_shield(ctx, kind) if ctx.cls == 'sword_shield' else l_open(ctx, kind)
        return [rk, lk]
    if fam in ('heavy2', 'pole'):
        cx = 0.22 if fam == 'heavy2' else 0.06
        rk = r_cuts(ctx, kind, cx=cx, two=True) if kind not in ('B', 'H') else r_block_hit(ctx, kind, cx=cx)
        if fam == 'pole' and kind == 'T':
            g = rk[0][1]
            rk = [(0.0, g),
                  (0.14, R(ctx, 0.30, -0.40, 0.45, (0.10, 0.10, 0.99), (-1, -0.4, -0.3))),
                  (0.30, R(ctx, 0.28, -0.42, 0.30, (0.12, 0.12, 0.98), (-1, -0.4, -0.3))),
                  (0.40, R(ctx, 0.32, -0.38, 0.60, (0.08, 0.05, 1.0), (-1, -0.5, -0.3))),
                  (TIMPACT, R(ctx, 0.38, -0.28, 0.95, (0.05, 0.0, 1.0), (-0.8, -0.6, -0.3))),
                  (0.56, R(ctx, 0.38, -0.30, 0.93, (0.05, 0.0, 1.0), (-0.8, -0.6, -0.3))),
                  (0.74, R(ctx, 0.30, -0.35, 0.55, (0.08, 0.30, 0.95), (-1, -0.4, -0.3))),
                  (1.0, g)]
        if fam == 'pole':
            g0 = {'gL': V(SHAFT_L[ctx.cls]), 'gw': V(1.0)}
            if kind in ('A1', 'A2', 'A3'):
                # wind-up and follow-through across the body: the lower hand slides up the shaft toward the upper one
                sl = lambda f: {'gL': V(SHAFT_L[ctx.cls] * f), 'gw': V(1.0)}
                gl = [(0.0, g0), (0.16, sl(0.8)), (0.27, sl(0.45)), (0.40, sl(0.5)), (IMPACT, sl(0.65)), (0.62, sl(0.5)),
                      (0.80, sl(0.8)), (1.0, sl(1.0))]
            else:
                gl = [(0.0, g0), (1.0, {})]
            return [rk, gl]
        return [rk]
    if fam == 'spear':
        return [spear_keys(ctx, kind)]
    if fam == 'bow':
        b = bow_keys(ctx, kind)
        return b if isinstance(b[0], list) else [b]
    return [carry_keys(ctx, kind)]


# ============================================================================ clip assembly
class Track:
    """keyframe track that only outputs the channels its keys define (so several tracks can be layered)"""

    def __init__(self, ctx, pairs, T, loop=False):
        self.own = set()
        for _, d in pairs:
            self.own.update(d.keys())
        self.keys = Keys([K(p * T, **d) for p, d in pairs], T, loop, ctx.base)

    def sample(self, t):
        v = self.keys.sample(t)
        return {k: x for k, x in v.items() if k in self.own}


def track(ctx, pairs, T, loop=False):
    return Track(ctx, pairs, T, loop)


def strike_body_kind(ctx, kind):
    fam = FAM[ctx.cls]
    if fam == 'spear':
        return {'A1': 'T', 'A2': 'A2', 'A3': 'A3', 'T': 'T'}.get(kind, kind)
    if fam == 'bow':
        return {'A1': 'A2', 'A2': 'A1', 'A3': 'A3', 'T': 'T'}.get(kind, kind)
    if fam == 'carry':
        return {'A1': 'T', 'A2': 'A3', 'A3': 'A3', 'T': 'T'}.get(kind, kind)
    return kind


def strike_clip(ctx, name, kind, T=None, meta_key='impact'):
    fam = FAM[ctx.cls]
    T = T or TLEN[fam]
    heavy = 1.15 if fam in ('heavy2', 'pole') else 1.0
    bk = strike_body_kind(ctx, kind)
    tracks = [track(ctx, body_keys(ctx, bk, heavy), T)] + [track(ctx, a, T) for a in arm_keys(ctx, kind)]
    imp = TIMPACT if bk == 'T' else IMPACT

    def fn(c, t):
        v = dict(c.base)
        for tr in tracks:
            v.update(tr.sample(t))
        return c.spec(v)
    meta = {meta_key: imp} if meta_key else {}
    return Clip(name, int(round(T * FPS)), False, fn, meta)


def guard_pose(ctx):
    """channels of the Guard pose (= frame 0 of Guard and the first/last frame of every melee one-shot)"""
    v = dict(ctx.base)
    v.update({k: np.atleast_1d(np.asarray(x, float)) for k, x in body_guard(ctx).items()})
    for a in arm_keys(ctx, 'A1'):
        v.update({k: np.atleast_1d(np.asarray(x, float)) for k, x in a[0][1].items()})
    return v


def guard_clip(ctx, T=2.0):
    """combat-ready stance: breathing, small weight shifts, slight bounce, weapon alive; frame 0 = guard_pose"""
    g = guard_pose(ctx)
    kl = ctx.kl
    w = 2 * np.pi / T
    arm_side = [s for s in 'RL' if ('h' + s) in g]

    def fn(c, t):
        v = {k: (None if x is None else np.array(x, float)) for k, x in g.items()}
        s1, s2, s3 = np.sin(w * t), np.sin(2 * w * t), np.sin(3 * w * t + 0.0)
        c1 = np.sin(w * t + 0.9) - np.sin(0.9)
        v['hips'] = v['hips'] + V(0.014 * kl * s1, -0.010 * kl * (1 - np.cos(2 * w * t)) * 0.5, 0.008 * kl * c1)
        v['pelvis'] = v['pelvis'] + V(0.8 * s2, 2.5 * s1, -1.5 * s1)
        v['chest'] = v['chest'] + V(1.4 * s2, -1.5 * s1, 1.0 * s1)
        v['upper'] = v['upper'] + V(0.8 * s2, 0, 0)
        v['head'] = v['head'] + V(-1.0 * s2, 1.5 * np.sin(w * t + 0.5) - 1.5 * np.sin(0.5), 0)
        for sd in 'RL':
            if v.get('wH' + sd) is not None:
                ph = 0.0 if sd == 'R' else 1.7
                v['wH' + sd] = v['wH' + sd] + V(0.010 * (np.sin(w * t + ph) - np.sin(ph)), 0.012 * s2, 0.008 * s3) * 2
        return c.spec(v)
    return Clip('Guard', int(round(T * FPS)), True, fn)


def melee_clips(ctx):
    out = {'Guard': guard_clip(ctx)}
    for name, kind in (('Attack1', 'A1'), ('Attack2', 'A2'), ('Attack3', 'A3'), ('Thrust', 'T')):
        out[name] = strike_clip(ctx, name, kind)
    out['Block'] = strike_clip(ctx, 'Block', 'B', T=0.7, meta_key=None)
    out['Hit'] = strike_clip(ctx, 'Hit', 'H', T=0.8, meta_key=None)
    return out
