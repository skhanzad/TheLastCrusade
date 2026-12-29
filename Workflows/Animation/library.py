"""Clip templates per weapon class. Hand targets are shoulder-relative (H) in rest character space, scaled by
arm length, and carried by the torso; aims are prop-axis directions (toward the business end)."""
import numpy as np
from clips import (Clip, Ctx, keyed, E, V, nrm, DEG, FPS, gait_feet, hips_limit, foot_pose, locomotion, idle,
                   smooth_hips)
from keys import Keys, smooth

# template family per class
FAMILY = {
    'sword_shield': 'sword', 'lord': 'sword', 'cane': 'sword',
    'greatsword': 'heavy', 'dane_axe': 'heavy', 'poleaxe': 'heavy', 'tool': 'heavy', 'staff': 'heavy',
    'spear': 'thrust', 'banner': 'thrust', 'bow': 'bow', 'carry': 'carry',
}
# off-hand grip distance along the shaft from the R grip (negative = toward the butt)
SHAFT_L = {'poleaxe': -0.42, 'tool': -0.40, 'staff': -0.38, 'spear': 0.42, 'banner': 0.40}


def K(t, **kw):
    kw['t'] = t
    return kw


def lgrip(ctx, d=None):
    """off-hand on the shaft for shaft classes (two-handed classes are rigid already)"""
    if ctx.two or ctx.cls not in SHAFT_L:
        return {}
    return {'gL': SHAFT_L[ctx.cls] if d is None else d, 'gw': 1.0}


def free_L(ctx):
    return not ctx.two and ctx.cls not in ('bow',)


# ---------------------------------------------------------------------------- attacks
def sword_attacks(ctx):
    W = ctx.W
    H = ctx.H
    shield = ctx.cls == 'sword_shield'
    Lguard = {'hL': ctx.rel('L', -0.06, 0.12, 0.14)} if shield else {}
    a1 = [
        K(0.0, **W('R', ctx.aim0['R'], ctx.edge0['R'])),
        K(0.30, pelvis=V(0, -10, 0), spine=V(-3, -8, 0), chest=V(-5, -8, 2), upper=V(0, -6, 0), hips=V(0, -0.02, 0),
          hR=H('R', 0.08, 0.30, -0.12), pR=V(-1, 0.3, 0.1), look=V(0.6), fL=V(0, 0.05, 0.06), **W('R', (0.1, 0.45, -0.88), (0, 1, 0)),
          **Lguard),
        K(0.40, hR=H('R', 0.12, 0.33, 0.18), **W('R', (0.05, 0.98, 0.2), (0, 0.2, 1)), pelvis=V(0, -2, 0), spine=V(0, 0, 0),
          chest=V(2, 0, 0), fL=V(0, 0.02, 0.14)),
        K(0.47, pelvis=V(6, 8, 0), spine=V(6, 6, 0), chest=V(10, 6, -2), upper=V(4, 4, 0), hips=V(0, -0.06, 0.04),
          hR=H('R', 0.16, -0.08, 0.56), pR=V(-0.6, -0.4, -0.5), fL=V(0, 0, 0.16), **W('R', (0.05, -0.35, 1), (0, -1, -0.3))),
        K(0.62, pelvis=V(6, 14, 0), chest=V(10, 10, -2), hR=H('R', 0.42, -0.42, 0.34), **W('R', (0.5, -0.75, 0.45), (0.3, -0.5, -0.8))),
        K(1.0, pelvis=V(0, 0, 0), spine=V(0, 0, 0), chest=V(0, 0, 0), upper=V(0, 0, 0), hips=V(0, 0, 0), hR=ctx.hand0['R'],
          pR=ctx.pole0['R'], fL=V(0, 0, 0), look=V(0), hL=ctx.hand0['L'], **W('R', ctx.aim0['R'], ctx.edge0['R'])),
    ]
    a2 = [
        K(0.0, **W('R', ctx.aim0['R'], ctx.edge0['R'])),
        K(0.28, pelvis=V(0, -14, 0), spine=V(0, -10, 0), chest=V(-3, -10, 3), upper=V(0, -6, 0), hips=V(0, -0.03, 0),
          hR=H('R', -0.20, 0.22, -0.02), pR=V(-1, 0, -0.4), look=V(0.6), fR=V(0, 0.03, -0.04),
          **W('R', (-0.5, 0.75, -0.35), (-0.6, -0.2, 0.7)), **Lguard),
        K(0.43, pelvis=V(4, 8, 0), spine=V(4, 8, 0), chest=V(8, 8, -3), upper=V(2, 6, 0), hips=V(0, -0.06, 0.03),
          hR=H('R', 0.24, -0.10, 0.52), pR=V(-0.5, -0.5, -0.6), fR=V(0, 0, 0), fL=V(0, 0, 0.1),
          **W('R', (0.6, -0.3, 0.75), (0.75, -0.2, -0.6))),
        K(0.6, pelvis=V(4, 16, 0), chest=V(8, 14, -3), hR=H('R', 0.5, -0.42, 0.22), **W('R', (0.8, -0.5, -0.25), (0.3, -0.4, -0.85))),
        K(0.9, pelvis=V(0, 0, 0), spine=V(0, 0, 0), chest=V(0, 0, 0), upper=V(0, 0, 0), hips=V(0, 0, 0), hR=ctx.hand0['R'],
          pR=ctx.pole0['R'], fL=V(0, 0, 0), look=V(0), hL=ctx.hand0['L'], **W('R', ctx.aim0['R'], ctx.edge0['R'])),
    ]
    return (a1, 1.0, 0.47), (a2, 0.9, 0.43)


def heavy_attacks(ctx):
    W = ctx.W
    H = ctx.H
    g = lgrip(ctx)
    g0 = lgrip(ctx, None) if g else {}
    rest = dict(pelvis=V(0, 0, 0), spine=V(0, 0, 0), chest=V(0, 0, 0), upper=V(0, 0, 0), hips=V(0, 0, 0),
                hR=ctx.hand0['R'], pR=ctx.pole0['R'], pL=ctx.pole0['L'], fL=V(0, 0, 0), fR=V(0, 0, 0), look=V(0), **W('R', ctx.aim0['R'], ctx.edge0['R']))
    if g:
        rest['gw'] = 0.0
    up = dict(hR=H('R', 0.20, 0.36, -0.02), pR=V(-1, 0.4, 0.2), **W('R', (0.1, 0.6, -0.8), (0.0, 0.8, 0.6)))
    a1 = [
        K(0.0, **W('R', ctx.aim0['R'], ctx.edge0['R'])),
        K(0.18, hR=H('R', 0.18, 0.0, 0.25), **W('R', (0.05, 0.85, 0.3), (0, 0.3, -1)), **g),
        K(0.42, pelvis=V(-2, -10, 0), spine=V(-4, -6, 0), chest=V(-6, -6, 2), upper=V(0, -4, 0), hips=V(0, -0.02, 0),
          look=V(0.6), fL=V(0, 0.05, 0.08), **up, **g),
        K(0.52, hR=H('R', 0.22, 0.25, 0.32), **W('R', (0.05, 0.6, 0.8), (0, 0.8, -0.6)), chest=V(4, 0, 0), pelvis=V(2, 0, 0),
          fL=V(0, 0.01, 0.16)),
        K(0.58, pelvis=V(10, 6, 0), spine=V(10, 4, 0), chest=V(12, 4, 0), upper=V(4, 2, 0), hips=V(0, -0.10, 0.05),
          hR=H('R', 0.22, -0.32, 0.54), pR=V(-0.6, -0.6, -0.5), fL=V(0, 0, 0.18), **W('R', (0.02, -0.55, 0.83), (0, -0.83, -0.55))),
        K(0.80, hR=H('R', 0.22, -0.44, 0.44), **W('R', (0.02, -0.85, 0.5), (0, -0.5, -0.85))),
        K(1.25, **rest),
    ]
    a2 = [
        K(0.0, **W('R', ctx.aim0['R'], ctx.edge0['R'])),
        K(0.36, pelvis=V(0, -18, 0), spine=V(0, -12, 0), chest=V(-2, -12, 0), upper=V(0, -6, 0), hips=V(0, -0.05, 0),
          hR=H('R', -0.12, -0.02, -0.12), pR=V(-1, -0.3, -0.5), look=V(0.6), fR=V(0, 0.03, -0.05),
          **W('R', (-0.65, 0.2, -0.72), (0.3, 0, -0.95)), **g),
        K(0.55, pelvis=V(4, 8, 0), spine=V(3, 8, 0), chest=V(4, 8, 0), upper=V(2, 4, 0), hips=V(0, -0.08, 0.02),
          hR=H('R', 0.26, -0.08, 0.46), pR=V(-0.6, -0.5, -0.6), fR=V(0, 0, 0), fL=V(0, 0, 0.1),
          **W('R', (0.2, 0.05, 1), (1, 0, -0.2))),
        K(0.75, pelvis=V(4, 20, 0), chest=V(4, 16, 0), hR=H('R', 0.56, -0.08, 0.20), **W('R', (0.95, 0.0, -0.1), (0.1, 0, -1))),
        K(1.1, **rest),
    ]
    return (a1, 1.25, 0.58), (a2, 1.1, 0.55)


def thrust_attacks(ctx):
    W = ctx.W
    H = ctx.H
    g = lgrip(ctx)
    rest = dict(pelvis=V(0, 0, 0), spine=V(0, 0, 0), chest=V(0, 0, 0), upper=V(0, 0, 0), hips=V(0, 0, 0),
                hR=ctx.hand0['R'], hL=ctx.hand0['L'], pR=ctx.pole0['R'], pL=ctx.pole0['L'], fL=V(0, 0, 0), fR=V(0, 0, 0), look=V(0),
                gw=0.0, **W('R', ctx.aim0['R'], ctx.edge0['R']))
    lvl = 0.12 if ctx.cls == 'spear' else 0.35   # banners keep the pole a little higher
    a1 = [
        K(0.0, **W('R', ctx.aim0['R'], ctx.edge0['R'])),
        K(0.18, hR=H('R', 0.10, -0.30, 0.10), **W('R', (0, 0.7, 0.7)), **g),
        K(0.34, pelvis=V(0, -16, 0), spine=V(0, -6, 0), chest=V(2, -4, 0), hips=V(0, -0.07, -0.02), look=V(0.7),
          hR=H('R', 0.06, -0.48, -0.22), pR=V(-0.6, -0.3, -1), fL=V(0, 0.04, 0.08), **W('R', (0, lvl, 1)), **g),
        K(0.46, pelvis=V(6, 10, 0), spine=V(6, 6, 0), chest=V(8, 4, 0), hips=V(0, -0.10, 0.07),
          hR=H('R', 0.14, -0.36, 0.40), fL=V(0, 0, 0.22), **W('R', (0.02, lvl * 0.4, 1))),
        K(0.6, hR=H('R', 0.13, -0.38, 0.36), **W('R', (0.02, lvl * 0.5, 1))),
        K(0.95, **rest),
    ]
    a2 = [
        K(0.0, **W('R', ctx.aim0['R'], ctx.edge0['R'])),
        K(0.22, hR=H('R', -0.02, 0.10, 0.0), pR=V(-1, 0.5, 0), **W('R', (0, 0.6, 0.8))),
        K(0.38, pelvis=V(0, -12, 0), spine=V(-2, -6, 0), chest=V(-4, -6, 0), hips=V(0, -0.03, -0.02), look=V(0.7),
          hR=H('R', -0.02, 0.24, -0.16), pR=V(-1, 0.6, -0.2), fL=V(0, 0.04, 0.08), hL=ctx.H('L', -0.08, -0.05, 0.30),
          **W('R', (0.0, -0.28 + lvl, 1))),
        K(0.52, pelvis=V(6, 10, 0), spine=V(6, 8, 0), chest=V(10, 6, 0), hips=V(0, -0.08, 0.06),
          hR=H('R', 0.06, 0.10, 0.46), fL=V(0, 0, 0.2), hL=ctx.H('L', -0.05, -0.25, 0.15), **W('R', (0.0, -0.38 + lvl, 1))),
        K(0.68, hR=H('R', 0.06, 0.08, 0.42)),
        K(1.0, **rest),
    ]
    return (a1, 0.95, 0.46), (a2, 1.0, 0.52)


def bow_attacks(ctx):
    W = ctx.W
    H = ctx.H
    rest = dict(pelvis=V(0, 0, 0), spine=V(0, 0, 0), chest=V(0, 0, 0), upper=V(0, 0, 0), hips=V(0, 0, 0),
                hR=ctx.hand0['R'], hL=ctx.hand0['L'], pR=ctx.pole0['R'], pL=ctx.pole0['L'], fL=V(0, 0, 0), fR=V(0, 0, 0), look=V(0),
                **W('R', ctx.aim0['R'], ctx.edge0['R']), **W('L', ctx.aim0['L'], ctx.edge0['L']))
    a1 = [  # backhand bow bash, left to right
        K(0.0, **W('L', ctx.aim0['L'], ctx.edge0['L'])),
        K(0.32, pelvis=V(0, 16, 0), spine=V(0, 10, 0), chest=V(-2, 10, 0), hips=V(0, -0.04, 0), look=V(0.6),
          hL=H('L', 0.16, 0.10, -0.08), pL=V(1, 0.2, -0.3), **W('L', (0.5, 0.75, -0.4), (0.4, 0, 0.9))),
        K(0.50, pelvis=V(4, -12, 0), spine=V(4, -10, 0), chest=V(6, -8, 0), hips=V(0, -0.07, 0.03), fL=V(0, 0, 0.12),
          hL=H('L', -0.30, 0.02, 0.48), pL=V(0.6, -0.4, -0.6), **W('L', (-0.3, 0.6, 0.75), (-0.9, 0, 0.3))),
        K(0.68, hL=H('L', -0.42, -0.08, 0.32), **W('L', (-0.7, 0.4, 0.55), (-0.6, 0, -0.75))),
        K(1.0, **rest),
    ]
    a2 = [  # right-hand strike (knife / fist)
        K(0.0, **W('R', ctx.aim0['R'], ctx.edge0['R'])),
        K(0.30, pelvis=V(0, -12, 0), spine=V(0, -8, 0), chest=V(0, -6, 0), hips=V(0, -0.05, 0), look=V(0.6),
          hR=H('R', 0.0, -0.40, -0.14), pR=V(-0.5, -0.4, -1), fL=V(0, 0.04, 0.06), **W('R', (0, -0.3, 1), (0, 1, 0))),
        K(0.45, pelvis=V(6, 12, 0), spine=V(6, 10, 0), chest=V(8, 8, 0), hips=V(0, -0.08, 0.06), fL=V(0, 0, 0.18),
          hR=H('R', 0.16, -0.12, 0.62), **W('R', (0.1, 0.05, 1), (0, 1, 0))),
        K(0.6, hR=H('R', 0.15, -0.14, 0.56)),
        K(0.9, **rest),
    ]
    return (a1, 1.0, 0.50), (a2, 0.9, 0.45)


def carry_attacks(ctx):
    W = ctx.W
    H = ctx.H
    a0 = ctx.aim0['R']; e0 = ctx.edge0['R']
    rest = dict(pelvis=V(0, 0, 0), spine=V(0, 0, 0), chest=V(0, 0, 0), upper=V(0, 0, 0), hips=V(0, 0, 0),
                hR=ctx.hand0['R'], pR=ctx.pole0['R'], fL=V(0, 0, 0), fR=V(0, 0, 0), look=V(0), **W('R', a0, e0))
    d = ctx.hand0['R'] - ctx.sh['R']
    a1 = [  # shove with the carried object
        K(0.0, **W('R', a0, e0)),
        K(0.30, pelvis=V(0, -8, 0), chest=V(-4, -6, 0), hips=V(0, -0.05, -0.03), hR=ctx.rel('R', 0, 0.06, -0.08), look=V(0.6),
          fL=V(0, 0.04, 0.06)),
        K(0.46, pelvis=V(6, 6, 0), spine=V(6, 4, 0), chest=V(10, 4, 0), hips=V(0, -0.08, 0.07), fL=V(0, 0, 0.2),
          hR=ctx.rel('R', 0.02, 0.10, 0.30)),
        K(0.62, hR=ctx.rel('R', 0.02, 0.06, 0.26)),
        K(0.95, **rest),
    ]
    a2 = [  # overhead smash
        K(0.0, **W('R', a0, e0)),
        K(0.42, pelvis=V(-2, 0, 0), chest=V(-8, 0, 0), upper=V(-4, 0, 0), hips=V(0, -0.02, 0), look=V(0.5),
          hR=ctx.rel('R', 0, 0.55, -0.10), pR=V(-1, 0.6, 0), fL=V(0, 0.04, 0.06)),
        K(0.58, pelvis=V(8, 0, 0), spine=V(10, 0, 0), chest=V(12, 0, 0), hips=V(0, -0.10, 0.06), fL=V(0, 0, 0.18),
          hR=ctx.rel('R', 0.02, 0.0, 0.30), pR=ctx.pole0['R']),
        K(0.72, hR=ctx.rel('R', 0.02, -0.06, 0.28)),
        K(1.1, **rest),
    ]
    return (a1, 0.95, 0.46), (a2, 1.1, 0.58)


ATTACKS = {'sword': sword_attacks, 'heavy': heavy_attacks, 'thrust': thrust_attacks, 'bow': bow_attacks,
           'carry': carry_attacks}


# ---------------------------------------------------------------------------- block / hit / cheer / brace
def block_keys(ctx):
    W = ctx.W
    H = ctx.H
    fam = FAMILY[ctx.cls]
    crouch = dict(hips=V(0, -0.07, -0.01), pelvis=V(4, -6, 0), spine=V(3, 0, 0), chest=V(5, 4, 0), head=V(-6, 0, 0),
                  look=V(0.5), fL=V(0, 0, 0.08), fR=V(0, 0, -0.04))
    if ctx.cls == 'sword_shield':
        guard = dict(hL=H('L', -0.16, -0.10, 0.36), pL=V(1, -0.2, -0.3), **W('L', (0.05, 1, 0.15), (0, 0, 1)),
                     hR=H('R', -0.02, 0.12, 0.02), pR=V(-1, 0.2, -0.3), **W('R', (0.25, 0.6, 0.75)))
    elif fam == 'sword':
        guard = dict(hR=H('R', 0.20, 0.20, 0.30), pR=V(-1, 0.3, 0), **W('R', (1, 0.25, 0.15), (0, 1, 0)),
                     hL=H('L', -0.15, -0.02, 0.32), pL=V(1, -0.3, -0.3))
    elif fam == 'heavy':
        guard = dict(hR=H('R', 0.08, 0.04, 0.36), pR=V(-1, -0.2, -0.3), **W('R', (-0.35, 0.9, 0.2), (0, 0, 1)), **lgrip(ctx))
    elif fam == 'thrust':
        guard = dict(hR=H('R', 0.10, -0.08, 0.36), pR=V(-1, -0.3, -0.2), **W('R', (0.92, 0.35, 0.15), (0, 0, 1)), **lgrip(ctx, 0.45))
    elif fam == 'bow':
        guard = dict(hL=H('L', -0.24, 0.02, 0.36), pL=V(1, -0.3, -0.2), **W('L', (-0.95, 0.25, 0.1), (0, 0, 1)),
                     hR=H('R', 0.22, 0.02, 0.36), pR=V(-1, -0.3, -0.2))
    else:  # carry: object raised in front of the face
        guard = dict(hR=ctx.rel('R', 0.0, 0.30, 0.08), pR=V(-1, 0.2, 0))
    keys = [K(0.0), K(0.22, **crouch, **guard), K(0.4, **crouch, **guard)]
    return keys, 0.4


def hit_keys(ctx):
    rest = dict(pelvis=V(0, 0, 0), spine=V(0, 0, 0), chest=V(0, 0, 0), upper=V(0, 0, 0), head=V(0, 0, 0), hips=V(0, 0, 0),
                hR=ctx.hand0['R'], hL=ctx.hand0['L'], fR=V(0, 0, 0), neck=V(0, 0, 0))
    keys = [
        K(0.0),
        K(0.07, pelvis=V(-4, 4, 0), spine=V(-6, 6, 3), chest=V(-8, 6, 3), neck=V(-6, 4, 2), head=V(-12, 10, 6),
          hips=V(0, -0.03, -0.05), hR=ctx.rel('R', -0.03, 0.06, -0.06), hL=ctx.rel('L', 0.03, 0.08, -0.05)),
        K(0.16, fR=V(0, 0.05, -0.06)),
        K(0.24, pelvis=V(-1, 3, 0), spine=V(-2, 3, 2), chest=V(2, 3, 2), head=V(4, 4, 2), hips=V(0, -0.05, -0.06),
          fR=V(0, 0, -0.10)),
        K(0.55, **rest),
    ]
    return keys, 0.55


def cheer_keys(ctx):
    W = ctx.W
    H = ctx.H
    fam = FAMILY[ctx.cls]
    T = 1.6
    lo = dict(hips=V(0, -0.02, 0), chest=V(-4, 0, 0), upper=V(-3, 0, 0), head=V(-8, 0, 0))
    hi = dict(hips=V(0, 0.0, 0), chest=V(-7, 0, 0), upper=V(-5, 0, 0), head=V(-14, 0, 0))
    if fam == 'bow':
        armlo = dict(hL=H('L', -0.05, 0.32, 0.12), pL=V(1, 0.3, 0), **W('L', (0.1, 1, 0.1), (0, 0, 1)),
                     hR=H('R', 0.02, 0.18, 0.18), pR=V(-1, 0, 0))
        armhi = dict(hL=H('L', -0.06, 0.55, 0.14), hR=H('R', 0.0, 0.42, 0.16))
    elif ctx.two:
        # both hands lift the weapon overhead, business end up
        armlo = dict(hR=H('R', 0.10, 0.30, 0.22), pR=V(-1, 0.2, 0), **W('R', (0.15, 1, 0.25)))
        armhi = dict(hR=H('R', 0.12, 0.50, 0.20), **W('R', (0.1, 1, 0.12)))
    else:
        aim = (0.05, 1, 0.2) if ctx.cls not in ('sword_shield', 'lord', 'cane') else (0.05, 0.9, 0.4)
        armlo = dict(hR=H('R', 0.04, 0.36, 0.12), pR=V(-1, 0.3, 0.1), **W('R', aim))
        armhi = dict(hR=H('R', 0.06, 0.56, 0.16))
        if ctx.cls != 'sword_shield' and free_L(ctx):
            armlo.update(hL=H('L', -0.04, 0.22, 0.18), pL=V(1, 0, 0))
            armhi.update(hL=H('L', -0.05, 0.42, 0.2))
        elif ctx.cls == 'sword_shield':
            armlo.update(hL=ctx.rel('L', 0, 0.1, 0.1))
            armhi.update(hL=ctx.rel('L', 0, 0.14, 0.1))
    keys = [K(0.0, **lo, **armlo), K(0.4, **hi, **armhi), K(0.8, **lo, **armlo), K(1.2, **hi, **armhi)]
    return keys, T


def brace_keys(ctx):
    W = ctx.W
    H = ctx.H
    fam = FAMILY[ctx.cls]
    T = 2.0
    base = dict(hips=V(0, -0.16, -0.02), pelvis=V(8, -12, 0), spine=V(4, 0, 0), chest=V(6, 4, 0), upper=V(2, 4, 0),
                head=V(-10, 0, 0), look=V(0.7), fL=V(0.02, 0, 0.24), fR=V(-0.02, 0, -0.14), rR=V(0, -20, 0))
    if fam == 'thrust':
        arms = dict(hR=H('R', 0.04, -0.56, -0.08), pR=V(-0.5, -0.4, -1), **W('R', (0.0, 0.45, 1)), **lgrip(ctx, 0.5))
    elif ctx.cls == 'sword_shield':
        arms = dict(hL=H('L', -0.16, -0.14, 0.36), pL=V(1, -0.2, -0.3), **W('L', (0.05, 1, 0.15), (0, 0, 1)),
                    hR=H('R', 0.02, 0.08, 0.10), pR=V(-1, 0.3, -0.4), **W('R', (0.15, 0.1, 1)))
    elif fam == 'heavy':
        arms = dict(hR=H('R', 0.14, -0.30, 0.34), pR=V(-1, -0.4, -0.4), **W('R', (0.0, 0.65, 0.76), (0, 0.76, -0.65)), **lgrip(ctx))
    elif fam == 'sword':
        arms = dict(hR=H('R', 0.10, -0.22, 0.36), pR=V(-1, -0.4, -0.4), **W('R', (0.1, 0.35, 1)),
                    hL=ctx.rel('L', 0.0, 0.10, 0.12))
    elif fam == 'bow':
        arms = dict(hL=H('L', -0.10, -0.25, 0.34), pL=V(1, -0.4, -0.3), **W('L', (0.1, 1, 0.25), (0, 0, 1)),
                    hR=H('R', 0.18, -0.22, 0.22), pR=V(-1, -0.4, -0.4))
    else:
        arms = dict(hR=ctx.rel('R', 0, 0.06, 0.05))
    b2 = dict(base)
    b2['hips'] = V(0, -0.17, -0.02)
    b2['chest'] = V(7, 4, 0)
    keys = [K(0.0, **base, **arms), K(1.0, **b2), K(2.0, **base)]
    return keys, T


# ---------------------------------------------------------------------------- shoot
def rest_v(ctx, override=None):
    v = dict(ctx.base)
    if override:
        v.update({k: (np.asarray(x, float) if x is not None else None) for k, x in override.items()})
    return v


def world_hands(ctx, v):
    """Express the (chest-space) hand channels of v as world-space channels (relative to the moved shoulder)."""
    D = ctx.ucD(v)
    out = {}
    for sd in 'RL':
        out['wH' + sd] = D @ (np.asarray(v['h' + sd]) - ctx.sh[sd]) / ctx.k
        out['wa' + sd] = D @ np.asarray(v['a' + sd])
        out['we' + sd] = D @ np.asarray(v['e' + sd])
    return out


def bow_shot_keys(ctx, riding=False, base_override=None):
    """Bow shot toward +Z with a 12 degree arc elevation. Uses world-space hand channels."""
    d = nrm(V(0, 0.21, 1))
    up = V(0, 1, 0)
    yaw = -50
    tw = dict(pelvis=V(0, yaw * (0.55 if not riding else 0.2), 0), spine=V(0, yaw * 0.2, 0),
              chest=V(-3, yaw * 0.2 if not riding else yaw * 0.4, 0), upper=V(-2, yaw * 0.08 if not riding else yaw * 0.25, 0),
              look=V(1.0), fL=V(0.06, 0, 0.10) if not riding else V(0, 0, 0), rL=V(0, -25, 0) if not riding else V(0, 0, 0))
    # bow hand: L arm toward the target
    D = E(*tw['pelvis']) @ E(*tw['spine']) @ E(*tw['chest']) @ E(*tw['upper'])
    shL = D @ (ctx.sh['L'] - ctx.sh['R'])  # world vector between shoulders (rest-scale)
    L_ext = d * 0.86
    anchor = shL / ctx.k + d * (0.86 - 0.66) + V(0, 0.07, 0) + D @ V(0.03, 0, 0)  # full-draw hand near the jaw
    # nocking with the bow arm still half-extended: the string stands one brace height behind the bow hand
    nock = shL / ctx.k + d * (0.62 - min(ctx.r.prop['L'].get('brace', 0.15), 0.2) / ctx.k) + V(0, 0.03, 0)
    rel = anchor - d * 0.10 + D @ V(-0.08, 0.04, 0)
    bowaim = nrm(V(0.08, 1, -0.2))
    Lw = dict(wHL=L_ext, waL=bowaim, weL=d, pL=V(0.5, -0.6, -0.3))
    rest = dict(pelvis=V(0, 0, 0), spine=V(0, 0, 0), chest=V(0, 0, 0), upper=V(0, 0, 0), look=V(0),
                fL=V(0, 0, 0), rL=V(0, 0, 0))
    if base_override:
        rest.update(base_override)
    w0 = world_hands(ctx, rest_v(ctx, base_override))
    keys = [
        K(0.0, **w0),
        K(0.18, wHR=w0['wHR'] * 0.5 + V(-0.08, 0.10, -0.12), pR=V(-1, 0, -0.5)),   # reach toward the quiver / string
        K(0.40, **tw, **dict(Lw, wHL=d * 0.62), wHR=nock, waR=d, weR=up, pR=V(-1, 0.1, -0.6)),
        K(0.80, wHR=anchor, wHL=L_ext),
        K(0.95, wHR=anchor + d * -0.01),
        K(1.02, wHR=rel, stop=True),
        K(1.25, wHR=rel + V(0, -0.02, 0)),
    ]
    last = dict(rest)
    last.update(w0)
    last.update(pL=ctx.pole0['L'], pR=ctx.pole0['R'])
    keys.append(K(1.6, **last))
    return keys, 1.6, 0.95 / 1.6


def throw_keys(ctx):
    W = ctx.W
    H = ctx.H
    a0 = ctx.aim0['R']; e0 = ctx.edge0['R']
    rest = dict(pelvis=V(0, 0, 0), spine=V(0, 0, 0), chest=V(0, 0, 0), upper=V(0, 0, 0), hips=V(0, 0, 0),
                hR=ctx.hand0['R'], hL=ctx.hand0['L'], pR=ctx.pole0['R'], pL=ctx.pole0['L'], fL=V(0, 0, 0), look=V(0), **W('R', a0, e0))
    if ctx.two:
        keys = [K(0.0), K(0.45, hR=ctx.rel('R', 0, 0.55, -0.15), pR=V(-1, 0.6, 0), chest=V(-10, 0, 0), look=V(0.5),
                         fL=V(0, 0.04, 0.08)),
                K(0.62, hR=ctx.rel('R', 0, 0.35, 0.40), chest=V(10, 0, 0), pelvis=V(6, 0, 0), fL=V(0, 0, 0.18)),
                K(0.8, hR=ctx.rel('R', 0, 0.05, 0.30)), K(1.3, **rest)]
        return keys, 1.3, 0.62 / 1.3
    aim_back = (0.05, 0.5, 0.85) if FAMILY[ctx.cls] in ('thrust', 'heavy') else (0.0, 0.8, -0.6)

    def lhand(x, y, z):
        # free off hand; one holding spare javelins turns them with the forearm (held still they bent the wrist 114 deg)
        h = H('L', x, y, z)
        out = {'hL': h}
        if ctx.r.prop['L']['kind'] == 'shaft':
            from skel import align
            out.update(W('L', align(nrm(ctx.hand0['L'] - ctx.sh['L']), nrm(h - ctx.sh['L'])) @ ctx.aim0['L']))
        return out
    keys = [
        K(0.0),
        K(0.40, pelvis=V(0, -20, 0), spine=V(-2, -10, 0), chest=V(-6, -8, 0), hips=V(0, -0.03, -0.03), look=V(0.7),
          hR=H('R', -0.10, 0.22, -0.30), pR=V(-1, 0.3, -0.3), fL=V(0, 0.05, 0.08), **W('R', aim_back),
          **({**lhand(-0.10, 0.10, 0.35), 'pL': V(1, 0, 0)} if free_L(ctx) else {})),
        K(0.56, pelvis=V(6, 14, 0), spine=V(6, 10, 0), chest=V(10, 8, 0), hips=V(0, -0.07, 0.06), fL=V(0, 0, 0.2),
          hR=H('R', 0.10, 0.26, 0.40), **(lhand(0.05, -0.30, 0.1) if free_L(ctx) else {})),
        K(0.75, hR=H('R', 0.30, -0.25, 0.40), chest=V(14, 14, 0)),
        K(1.2, **rest),
    ]
    return keys, 1.2, 0.56 / 1.2


# ---------------------------------------------------------------------------- work / push
def work_keys(ctx):
    W = ctx.W
    H = ctx.H
    fam = FAMILY[ctx.cls]
    T = 1.6
    if fam == 'carry':
        # gather: bend, scoop near the ground, lift
        up = dict(hips=V(0, -0.02, 0), pelvis=V(4, 0, 0), spine=V(4, 0, 0), chest=V(4, 0, 0), hR=ctx.rel('R', 0, 0.02, 0.05),
                  look=V(0.3), fL=V(0, 0, 0.12))
        down = dict(hips=V(0, -0.30, -0.10), pelvis=V(30, 0, 0), spine=V(18, 0, 0), chest=V(14, 0, 0), upper=V(4, 0, 0),
                    hR=ctx.rel('R', 0, -0.22, 0.18), look=V(0.3), head=V(-10, 0, 0))
        keys = [K(0.0, **up), K(0.7, **down), K(1.0, **down, hips_=None) if False else K(1.0, hR=ctx.rel('R', 0.02, -0.18, 0.20)),
                K(1.6, **up)]
        return keys, 2.0
    # chop / dig / hoe: weapon or tool head strikes the ground in front
    g = lgrip(ctx)
    top = dict(hips=V(0, -0.04, 0), pelvis=V(-2, -6, 0), spine=V(-2, -4, 0), chest=V(-6, -2, 0), look=V(0.5),
               hR=H('R', 0.20, 0.34, -0.04), pR=V(-1, 0.5, 0.2), fL=V(0, 0, 0.18), fR=V(0, 0, -0.06), **g,
               **W('R', (0.05, 0.6, -0.8), (0, 0.8, 0.6)))
    if ctx.cls == 'bow':
        top.update(hL=H('L', -0.20, 0.30, 0.0), pL=V(1, 0.5, 0.2), **W('L', (-0.3, 0.6, -0.75), (0, 0.8, 0.6)))
    hit_ = dict(hips=V(0, -0.20, 0.0), pelvis=V(16, 0, 0), spine=V(14, 2, 0), chest=V(14, 2, 0), upper=V(4, 0, 0),
                hR=H('R', 0.24, -0.60, 0.36), pR=V(-1, -0.4, -0.4), **W('R', (0.02, -0.80, 0.6), (0, -0.6, -0.8)))
    if ctx.cls == 'bow':
        hit_.update(hL=H('L', -0.24, -0.60, 0.36), pL=V(1, -0.4, -0.4), **W('L', (-0.05, -0.8, 0.6), (0, -0.6, -0.8)))
    mid = dict(hR=H('R', 0.22, 0.10, 0.36), **W('R', (0.05, 0.35, 0.94), (0, 0.94, -0.35)), pelvis=V(6, -2, 0), chest=V(2, 0, 0),
               hips=V(0, -0.10, 0))
    keys = [K(0.0, **top), K(0.55, **mid), K(0.72, **hit_, stop=True), K(0.95, hips=V(0, -0.18, 0)), K(1.6, **top)]
    return keys, T


def push_fn(ctx):
    """Leaning push against a siege engine with slow in-place steps (0.7 m/s)."""
    W = ctx.W
    frames = 36
    T = frames / FPS
    speed = 0.7
    v0 = dict(ctx.base)
    v0.update(pelvis=V(18, 0, 0), spine=V(10, 0, 0), chest=V(8, 0, 0), upper=V(2, 0, 0), neck=V(-10, 0, 0), head=V(-14, 0, 0))
    hand_y = 1.20 * ctx.r.height / 1.84
    for sd in 'RL':
        if sd == 'L' and (ctx.two or ctx.cls == 'bow' and False):
            continue
    fam = FAMILY[ctx.cls]

    def fn(c, t):
        ph = (t / T) % 1.0
        P = dict(stride=speed * T, duty=0.7, lift=0.07 * c.kl, width=0.12 * c.kl, zc=-0.26 * c.kl, run=False,
                 heel_strike=6, toe_off=30, splay=8)
        feet, toes, stance = gait_feet(c, ph, P)
        w = 2 * np.pi * ph
        v = dict(v0)
        v['pelvis'] = V(18, 3 * np.sin(w), -2 * np.sin(w))
        v['hips'] = V(0.01 * np.sin(w), 0, 0.0)
        D = c.ucD(v)
        # hands pressed on the engine: world targets in front at fixed height
        push = {}
        for sd, sx in (('R', -0.16), ('L', 0.16)):
            tgt = V(sx * c.k, hand_y, 0.58 * c.kl + 0.05)
            push[sd] = tgt
        uc = c.r.p['UpperChest']
        # approximate UpperChest world position after the lean (for chest-space conversion)
        Rh = E(*v['pelvis'])
        hipsw = c.r.p['Hips'] + v['hips']
        spinew = hipsw + Rh @ (c.r.p['Spine'] - c.r.p['Hips'])
        chestw = spinew + Rh @ E(*v['spine']) @ (c.r.p['Chest'] - c.r.p['Spine'])
        ucw = chestw + Rh @ E(*v['spine']) @ E(*v['chest']) @ (uc - c.r.p['Chest'])
        for sd in 'RL':
            if sd == 'L' and c.two:
                continue
            if sd == 'L' and c.cls == 'bow':
                pass
            v['h' + sd] = uc + D.T @ (push[sd] - ucw)
            if sd == 'R':
                a = (0.05, 0.75, -0.65) if fam in ('thrust', 'heavy') else (0.1, 0.2, -1) if fam == 'sword' else None
                if a is not None and not c.two:
                    v.update(W('R', D.T @ nrm(V(*a))))
            if sd == 'L' and c.cls == 'bow':
                v.update(W('L', D.T @ nrm(V(0.05, 0.8, -0.6))))
            v['p' + sd] = V(-0.8 if sd == 'R' else 0.8, -0.6, -0.3)
        if c.two:
            v['hR'] = uc + D.T @ (V(0.0, hand_y, 0.55 * c.kl) - ucw) + (c.hand0['R'] - (c.hand0['R'] + c.hand0['L']) / 2)
        spec = c.spec(v, feet)
        lim = hips_limit(c, feet, -0.10, v['pelvis'], (0, 0), [sd for sd in 'LR' if stance[sd]])
        spec['hips'] = V(v['hips'][0], min(-0.10 + 0.01 * np.cos(2 * w), lim), 0.0)
        spec['_hips_lim'] = lim
        for sd in 'LR':
            spec['toe.' + sd] = toes[sd] * DEG
            spec['knee.' + sd] = V(0.15 if sd == 'L' else -0.15, 0, 1)
        return spec
    return Clip('Push', frames, True, fn, dict(speed=speed))


# ---------------------------------------------------------------------------- riding
def ride_legs(ctx, t=0.0, bounce=0.0):
    r = ctx.r
    feet = {}
    hz = r.p['Hips'][2]
    for sd in 'LR':
        sg = 1 if sd == 'L' else -1
        f = r.foot[sd]
        x = sg * 0.33
        y = r.hips_h - 0.66 * ctx.kl + bounce
        z = hz + 0.14
        yaw = sg * 12 * DEG
        Ry = ry_(yaw - f['yaw'])
        lat = Ry @ V(1, 0, 0)
        from skel import rot
        Rp = rot(lat, -(12 * DEG))   # heels down in the stirrups
        feet[sd] = dict(pos=V(x, y, z), rot=Rp @ Ry @ r.R['Foot.' + sd])
    return feet


def ry_(a):
    from skel import ry
    return ry(a)


def ride_upper(ctx):
    W = ctx.W
    H = ctx.H
    fam = FAMILY[ctx.cls]
    reinsL = H('L', -0.16, -0.40, 0.34)
    reinsR = H('R', 0.16, -0.40, 0.34)
    if fam == 'bow':
        return dict(hL=H('L', -0.10, -0.30, 0.32), pL=V(1, -0.3, -0.3), **W('L', (0.05, 1, 0.2), (0, 0, 1)), hR=reinsR,
                    pR=V(-1, -0.4, -0.4), **W('R', (0.3, -0.3, 1), (0, 1, 0)))
    if ctx.two:
        return dict(hR=ctx.rel('R', 0.0, -0.02, 0.10), pR=V(-1, -0.3, -0.3))
    out = {}
    if ctx.cls == 'sword_shield':
        # shield on the rein arm: tilted forward along the forearm, face out to the left (upright it bent the wrist 75 deg)
        out.update(hL=reinsL + V(0, 0.04, -0.02), pL=V(1, -0.3, -0.2), **W('L', (0.0, 0.6, 0.8), (1, 0, 0)))
        out.update(hR=H('R', -0.02, -0.34, 0.24), pR=V(-1, -0.3, -0.4), **W('R', (0.05, 0.85, 0.5)))
    elif fam == 'sword':
        out.update(hR=reinsR if ctx.cls == 'lord' else H('R', -0.02, -0.34, 0.24), pR=V(-1, -0.3, -0.4))
        if ctx.cls == 'cane':
            out.update(**W('R', (0.05, 0.7, 0.7)))
        out.update(hL=ctx.rel('L', 0.0, 0.0, 0.08) if ctx.cls == 'lord' else reinsL, pL=V(1, -0.3, -0.3))
    else:  # shafts upright at the right side, reins in the left hand
        out.update(hR=H('R', -0.06, -0.34, 0.16), pR=V(-1, -0.3, -0.3), **W('R', (0.0, 1, 0.12)), hL=reinsL,
                   pL=V(1, -0.3, -0.3))
    return out


def ride_base(ctx):
    return dict(pelvis=V(-6, 0, 0), spine=V(3, 0, 0), chest=V(3, 0, 0), look=V(0.6))


def ride_fn(ctx):
    frames = 30
    up = ride_upper(ctx)
    base = ride_base(ctx)
    tr = Keys([K(0.0, **base, **up), K(0.5, chest=V(5, 0, 0), hips=V(0, -0.012, 0)), K(1.0, chest=V(3, 0, 0), hips=V(0, 0, 0))],
              1.0, True, ctx.base)

    def fn(c, t):
        v = tr.sample(t)
        s = c.spec(v, ride_legs(c, t))
        for sd in 'LR':
            s['knee.' + sd] = V(0.45 if sd == 'L' else -0.45, 0.0, 1)
        return s
    return Clip('Ride', frames, True, fn)


def ride_attack_fn(ctx):
    W = ctx.W
    H = ctx.H
    fam = FAMILY[ctx.cls]
    up = ride_upper(ctx)
    base = ride_base(ctx)
    restk = dict(base); restk.update(up); restk.update(hips=V(0, 0, 0), upper=V(0, 0, 0))
    g = lgrip(ctx) if fam in ('heavy',) else {}
    if fam == 'thrust':
        k1 = dict(pelvis=V(-6, -12, 0), chest=V(-2, -10, 0), hR=H('R', -0.06, 0.20, -0.18), pR=V(-1, 0.6, -0.2),
                  **W('R', (-0.25, -0.30, 1)))
        k2 = dict(pelvis=V(-2, 6, 8), chest=V(10, 8, 6), hR=H('R', -0.14, 0.02, 0.50), **W('R', (-0.30, -0.55, 1)))
        k3 = dict(hR=H('R', -0.12, 0.0, 0.42))
        imp = 0.45
    elif fam == 'bow':
        k1 = dict(pelvis=V(-6, 12, 0), chest=V(-2, 10, 0), hL=H('L', 0.12, 0.18, -0.05), pL=V(1, 0.4, -0.2),
                  **W('L', (0.5, 0.75, -0.4), (0.4, 0, 0.9)))
        k2 = dict(pelvis=V(-2, -10, -6), chest=V(8, -10, -8), hL=H('L', -0.20, -0.20, 0.50), **W('L', (-0.3, 0.2, 0.9), (-0.9, 0, 0.3)))
        k3 = dict(hL=H('L', -0.30, -0.30, 0.38))
        imp = 0.45
    elif ctx.two or fam == 'heavy':
        if ctx.two:
            k1 = dict(pelvis=V(-8, -8, 0), chest=V(-6, -8, 0), hR=ctx.rel('R', -0.05, 0.45, -0.10), pR=V(-1, 0.6, 0))
            # both hands on one hilt: a shorter, more upright cut than one-handed (the back hand must stay on)
            k2 = dict(pelvis=V(-2, -4, 6), chest=V(10, -6, 6), hR=ctx.rel('R', -0.12, -0.05, 0.18))
            k3 = dict(hR=ctx.rel('R', -0.14, -0.12, 0.15))
        else:
            k1 = dict(pelvis=V(-8, -8, 0), chest=V(-6, -8, 0), hR=H('R', 0.10, 0.36, -0.04), pR=V(-1, 0.4, 0.2), **g,
                      **W('R', (0.1, 0.6, -0.8), (0, 0.8, 0.6)))
            k2 = dict(pelvis=V(-2, -6, 10), chest=V(12, -8, 10), hR=H('R', -0.10, -0.34, 0.46), pR=V(-1, -0.5, -0.4),
                      **W('R', (-0.35, -0.65, 0.68), (0, -0.7, -0.7)))
            k3 = dict(hR=H('R', -0.12, -0.44, 0.38))
        imp = 0.5
    else:  # one-handed cut down to the right
        k1 = dict(pelvis=V(-8, -10, 0), chest=V(-4, -8, 0), hR=H('R', -0.04, 0.32, -0.08), pR=V(-1, 0.4, 0),
                  **W('R', (0.0, 0.5, -0.85), (0, 1, 0)))
        k2 = dict(pelvis=V(-2, -8, 10), chest=V(10, -10, 10), hR=H('R', -0.22, -0.40, 0.40), pR=V(-1, -0.5, -0.3),
                  **W('R', (-0.45, -0.65, 0.6), (-0.3, -0.6, -0.7)))
        k3 = dict(hR=H('R', -0.18, -0.50, 0.24), **W('R', (-0.3, -0.9, 0.1), (0, -0.1, -1)))
        imp = 0.45
    keys = [K(0.0, **restk), K(0.30, **k1), K(imp, **k2), K(0.62, **k3), K(1.0, **restk)]
    if fam not in ('thrust', 'bow') and not ctx.two and fam != 'heavy':
        # one-handed windup: raise the sword out to the side, not past the shoulder (the straight path was out of reach)
        keys.insert(1, K(0.15, hR=H('R', -0.20, 0.02, 0.26)))
        keys.insert(3, K(0.38, hR=H('R', -0.24, 0.08, 0.36)))     # the cut arcs out in front of the shoulder
    tr = Keys(keys, 1.0, False, ctx.base)

    def fn(c, t):
        s = c.spec(tr.sample(t), ride_legs(c, t))
        for sd in 'LR':
            s['knee.' + sd] = V(0.45 if sd == 'L' else -0.45, 0.0, 1)
        return s
    return Clip('RideAttack', 30, False, fn, dict(impact=imp))


def ride_shoot_fn(ctx):
    base = ride_base(ctx)
    up = ride_upper(ctx)
    if ctx.cls == 'bow':
        ov = dict(base); ov.update(up)
        keys, T, rel = bow_shot_keys(ctx, riding=True, base_override=ov)
        for k in keys:
            for f in ('fL', 'rL'):
                k.pop(f, None)
        for kk in (keys[0], keys[-1]):
            kk.update({a: b for a, b in base.items()})
    else:
        keys, T, rel = throw_keys(ctx)
        for k in keys:
            for f in ('fL', 'fR', 'rL', 'hips'):
                k.pop(f, None)
        keys[0].update(base)
        keys[0].update(up)
        keys[-1].update(base)
        keys[-1].update(up)
    tr = Keys(keys, T, False, ctx.base)

    def fn(c, t):
        s = c.spec(tr.sample(t), ride_legs(c, t))
        for sd in 'LR':
            s['knee.' + sd] = V(0.45 if sd == 'L' else -0.45, 0.0, 1)
        return s
    return Clip('RideShoot', int(round(T * FPS)), False, fn, dict(release=rel))


# ---------------------------------------------------------------------------- library
def build(ctx):
    fam = FAMILY[ctx.cls]
    lib = {}
    for c in (idle(), locomotion('Walk', False), locomotion('Run', True)):
        lib[c.name] = c
    import mclips
    lib['Walk'] = mclips.walk_clip(ctx)[0]
    lib['Run'] = mclips.run_clip(ctx)[0]
    lib['Idle'] = mclips.idle_clip(ctx)
    lib['Idle2'] = mclips.idle2_clip(ctx)
    (a1, t1, i1), (a2, t2, i2) = ATTACKS[fam](ctx)
    lib['Attack1'] = Clip('Attack1', int(round(t1 * FPS)), False, keyed(ctx, a1, t1, False), dict(impact=i1 / t1))
    lib['Attack2'] = Clip('Attack2', int(round(t2 * FPS)), False, keyed(ctx, a2, t2, False), dict(impact=i2 / t2))
    k, T = block_keys(ctx)
    lib['Block'] = Clip('Block', int(round(T * FPS)), False, keyed(ctx, k, T, False))
    k, T = hit_keys(ctx)
    lib['Hit'] = Clip('Hit', int(round(T * FPS)), False, keyed(ctx, k, T, False))
    k, T = cheer_keys(ctx)
    lib['Cheer'] = Clip('Cheer', int(round(T * FPS)), True, keyed(ctx, k, T, True))
    k, T = brace_keys(ctx)
    lib['Brace'] = Clip('Brace', int(round(T * FPS)), True, keyed(ctx, k, T, True))
    if ctx.cls == 'bow':
        k, T, rel = bow_shot_keys(ctx)
    else:
        k, T, rel = throw_keys(ctx)
    lib['Shoot'] = Clip('Shoot', int(round(T * FPS)), False, keyed(ctx, k, T, False), dict(release=rel))
    k, T = work_keys(ctx)
    lib['Work'] = Clip('Work', int(round(T * FPS)), True, keyed(ctx, k, T, True), dict(impact=0.72 / T if fam != 'carry' else 0.5))
    if fam != 'carry':
        lib['Work'] = mclips.work_clip(ctx)[0]
    lib['Push'] = push_fn(ctx)
    lib['Ride'] = ride_fn(ctx)
    lib['RideAttack'] = ride_attack_fn(ctx)
    lib['RideShoot'] = ride_shoot_fn(ctx)
    import combat
    lib.update(combat.melee_clips(ctx))
    try:
        from deaths import death_clips
        for c in death_clips(ctx):
            lib[c.name] = c
    except ImportError:
        pass
    if ctx.r.prop['R'].get('crossbow'):
        import crossbow
        lib.update(crossbow.clips(ctx))     # the reload cycle + its own Shoot
    return lib
