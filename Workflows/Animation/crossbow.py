"""Crossbow clips for a modelled crossbow in the right hand (rig prop with `crossbow` set, from the model's
.prop.json sidecar: Workflows/Roster/xbow_prop.py).  The reload cycle of a 13th-century stirrup crossbow:

  CrossbowAim    carry -> shouldered and levelled at the target (butt in the right shoulder, left hand under the
                 fore-stock, body turned side-on, left foot forward); held to the end.  release = loosing moment
  CrossbowLoose  the trigger squeezed: a small kick (nose up, shoulder back), settle, lower to the carry
  CrossbowSpan   nose down, the right foot into the stirrup, bend deep and hook the string with the belt claw, then
                 straighten the legs and back to draw it onto the nut; foot out, crossbow up
  CrossbowLoad   a bolt from the case at the right hip onto the groove, pushed home against the nut
  Shoot          (single-clip fallback) aim, loose, lower

Every clip starts and ends on the carry pose (= the rest hand of Idle/Walk/Run: crossbow in the right hand at the
hip, nose forward and down, prod level) except Aim, which ends where Loose starts.

Crossbow placements are authored as (O, a, u): the grip point (fist centre on the tiller), the tiller axis toward
the prod and the tiller top, in rest character space (+X left, +Y up, +Z forward).  hand() turns a placement into
the right wrist target + hand rotation.  While spanning, the crossbow stands on the ground, so the right hand is
solved in world space there (it must not ride the bending torso)."""
import numpy as np
from clips import Clip, E, V, nrm, FPS
from keys import Keys

# reload cycle (s); the sim's Crossbowmen reload is 7.0 s x (0.95..1.15) + 0.6 between volleys
AIM_T, LOOSE_T, SPAN_T, LOAD_T = 1.0, 0.8, 2.8, 1.6
AIM_RELEASE = 0.93


def K(t, **kw):
    kw['t'] = t
    return kw


def is_crossbow(rig):
    return bool(rig.prop['R'].get('crossbow'))


def _orth(a, u):
    a = nrm(a)
    u = np.asarray(u, float) - a * (np.asarray(u, float) @ a)
    return a, nrm(u)


# carry: right hand at the hip, nose forward and a little down and in, prod level
CARRY = dict(O=V(-0.28, 0.865, 0.17), a=V(0.07, -0.40, 1.0), u=V(-0.06, 1.0, 0.4))


def hand(ctx, O, a, u):
    """wrist target and global hand rotation that put the crossbow grip at O, tiller along a, top toward u"""
    a, u = _orth(a, u)
    r = ctx.r
    R = r.hand_rot_for('R', a, u)
    return O - R @ r.prop['R']['grip'], R


def chans(ctx, O, a, u, D=None):
    """keyed channels (chest space) for a crossbow placement.  D: torso rotation of the key; O/a/u are then world
    (rest-relative about the upper chest) and are carried back into chest space"""
    a, u = _orth(a, u)
    if D is not None:
        uc = ctx.r.p['UpperChest']
        O = uc + D.T @ (np.asarray(O, float) - uc)
        a, u = D.T @ a, D.T @ u
    w, _ = hand(ctx, O, a, u)
    return dict(hR=w, aR=a, eR=u)


def carry_rest(ctx):
    """make the carry the character's rest hand (ctx.hand0/aim0/edge0 feed every clip's base)"""
    a, u = _orth(CARRY['a'], CARRY['u'])
    w, _ = hand(ctx, CARRY['O'], a, u)
    ctx.hand0['R'] = w
    ctx.aim0['R'] = a
    ctx.edge0['R'] = u


def _D(k):
    return E(*k.get('pelvis', V(0, 0, 0))) @ E(*k.get('spine', V(0, 0, 0))) @ E(*k.get('chest', V(0, 0, 0))) @ \
        E(*k.get('upper', V(0, 0, 0)))


REST = dict(pelvis=V(0, 0, 0), spine=V(0, 0, 0), chest=V(0, 0, 0), upper=V(0, 0, 0), neck=V(0, 0, 0), head=V(0, 0, 0),
            hips=V(0, 0, 0), look=V(0), fL=V(0, 0, 0), fR=V(0, 0, 0), rL=V(0, 0, 0), rR=V(0, 0, 0), gw=V(0), gL=V(0))


def _rest(ctx):
    k = dict(REST)
    k.update(hL=ctx.hand0['L'], pL=ctx.pole0['L'], pR=ctx.pole0['R'], hR=ctx.hand0['R'], aR=ctx.aim0['R'],
             eR=ctx.edge0['R'])
    return k


# ---------------------------------------------------------------------------------------------- aim / loose
def aim_pose(ctx, kick=0.0, settle=0.0):
    """shouldered and levelled: torso side-on (turned right), butt in the right shoulder, left hand under the fore-stock.
    kick: 0..1 recoil (nose up, shoulder driven back)."""
    torso = dict(pelvis=V(0, -24, 0), spine=V(1, -8, 0), chest=V(2 - 3 * kick, -8, 3), upper=V(0, -2, 0),
                 neck=V(4 - 2 * kick, 4, 9), head=V(2, 0, 4), look=V(1.0), hips=V(0.0, -0.025, -0.01 - 0.01 * kick),
                 fL=V(0.05, 0, 0.17), rL=V(0, -12, 0), fR=V(-0.03, 0, -0.07), rR=V(0, -38, 0))
    D = _D(torso)
    # right shoulder pocket after the turn, in world: rest shoulder carried by the torso yaw
    uc = ctx.r.p['UpperChest']
    sh = uc + D @ (ctx.sh['R'] - uc)
    fwd = D @ V(0, 0, 1)
    pocket = sh + fwd * 0.085 + V(0, 0.07, 0)
    a = nrm(V(0, 0.03 + 0.07 * kick, 1))
    O = pocket + a * 0.34 + V(0, 0, -0.018 * kick)
    O = O + V(0.004 * np.sin(settle * 7), 0.003 * np.sin(settle * 5 + 1), 0)
    k = dict(torso)
    k.update(chans(ctx, O, a, V(0, 1, 0), D))
    k.update(gL=V(0.20), gw=V(1.0), pL=V(0.3, -1, -0.2), pR=V(-1, -0.6, -0.4), geL=V(0, -1, 0))
    # free left hand target (while the grip blend is partial): under the fore-stock
    k.update(hL=uc + D.T @ (O + a * 0.2 - V(0, 0.06, 0) - uc))
    return k


def aim_keys(ctx):
    rest = _rest(ctx)
    hold = aim_pose(ctx)
    # halfway: crossbow coming up across the chest, nose still low, left hand reaching for the fore-stock
    mid_t = dict(pelvis=V(0, -14, 0), spine=V(1, -5, 0), chest=V(3, -5, 2), upper=V(0, -1, 0), neck=V(2, 2, 4),
                 look=V(0.8), hips=V(0, -0.02, 0), fL=V(0.03, 0.03, 0.10), rL=V(0, -8, 0), fR=V(-0.02, 0, -0.04),
                 rR=V(0, -22, 0))
    Dm = _D(mid_t)
    mid = dict(mid_t)
    mid.update(chans(ctx, V(-0.22, 1.16, 0.25), V(0.02, 0.45, 1.0), V(0, 1, -0.4), Dm))
    mid.update(gL=V(0.24), gw=V(0.55), pL=V(0.4, -1, -0.2), pR=V(-1, -0.7, -0.3), geL=V(0, -1, 0),
               hL=ctx.hand0['L'] + V(-0.06, 0.18, 0.22))
    keys = [K(0.0, **rest), K(0.34, **mid), K(0.62, **hold)]
    for i, tt in enumerate((0.74, 0.86, AIM_T)):
        s = aim_pose(ctx, settle=0.3 + 0.25 * i)
        keys.append(K(tt, **s))
    keys[-1]['stop'] = True
    return keys, AIM_T, AIM_RELEASE


def loose_keys(ctx):
    rest = _rest(ctx)
    hold = aim_pose(ctx, settle=0.8)
    kick = aim_pose(ctx, kick=1.0, settle=0.8)
    back = aim_pose(ctx, kick=0.25, settle=0.9)
    # lowering: nose dips, torso squares up, left hand lets go
    low_t = dict(pelvis=V(0, -10, 0), spine=V(1, -3, 0), chest=V(3, -3, 1), upper=V(0, 0, 0), neck=V(2, 1, 2),
                 look=V(0.5), hips=V(0, -0.015, 0), fL=V(0.03, 0.02, 0.09), rL=V(0, -5, 0), fR=V(-0.02, 0, -0.03),
                 rR=V(0, -14, 0))
    low = dict(low_t)
    low.update(chans(ctx, V(-0.25, 1.06, 0.24), V(0.05, -0.05, 1.0), V(-0.03, 1, 0.1), _D(low_t)))
    low.update(gL=V(0.2), gw=V(0.0), hL=ctx.hand0['L'] + V(-0.02, 0.06, 0.08), pL=ctx.pole0['L'], pR=ctx.pole0['R'])
    keys = [K(0.0, **hold), K(0.05, **kick), K(0.17, **back), K(0.30, **hold), K(0.52, **low), K(LOOSE_T, **rest)]
    keys[0]['stop'] = True
    keys[-1]['stop'] = True
    return keys, LOOSE_T, 0.03


# ---------------------------------------------------------------------------------------------- span
def _stand(ctx, S, lift=0.0, tilt=0.0):
    """crossbow standing nose-down with its stirrup tip at S (world), top toward the shooter; lift raises it,
    tilt (0..1) leans the butt toward him"""
    xb = ctx.r.prop['R']
    a = nrm(V(0, -1, 0) + V(0, 0, 0.18 * tilt))
    u = V(0, 0, -1)
    O = np.asarray(S, float) - a * xb['stirrup'] + V(0, lift, 0)
    return O, a, u


def span_keys(ctx):
    rest = _rest(ctx)
    xb = ctx.r.prop['R']
    foot = ctx.r.p['Foot.R']
    S = V(foot[0] - 0.005, 0.006, foot[2] + 0.38)           # stirrup tip on the ground, in front of the right foot
    fin = V(-0.004, 0.0, (S[2] - 0.06) - foot[2])           # ankle so the stirrup bar is under the instep
    a0, u0 = _orth(CARRY['a'], CARRY['u'])
    O0 = CARRY['O']

    def X(O, a, u):
        a, u = _orth(a, u)
        return dict(xO=np.asarray(O, float), xA=a, xU=u)
    Os, As, Us = _stand(ctx, S)
    O1, A1, U1 = _stand(ctx, S, lift=0.05, tilt=0.6)
    lean = dict(pelvis=V(10, -4, 0), spine=V(9, -3, 0), chest=V(6, 0, 0), upper=V(2, 0, 0), neck=V(6, 0, 0),
                look=V(0.3), hips=V(0, -0.07, -0.02))
    # bent over with the knees bent and the hips back (the claw on its strap reaches the string), then risen as far
    # as the right hand, still on the planted tiller, lets him
    deep = dict(pelvis=V(30, -4, 0), spine=V(14, -3, 0), chest=V(8, 0, 0), upper=V(3, 0, 0), neck=V(-8, 0, 0),
                head=V(8, 0, 0), look=V(0.0), hips=V(0, -0.20, -0.12))
    rise = dict(pelvis=V(18, -3, 0), spine=V(8, -2, 0), chest=V(4, 0, 0), upper=V(0, 0, 0), neck=V(-2, 0, 0),
                head=V(4, 0, 0), look=V(0.2), hips=V(0, -0.09, -0.05))
    keys = [
        K(0.0, **rest, **X(O0, a0, CARRY['u'])),
        # swing the nose down in front of the right foot
        K(0.25, **lean, **X(V(-0.22, 0.80, 0.36), V(0.03, -0.85, 0.55), V(0, 0.55, -0.85)), fL=V(0.01, 0, 0.02),
          hL=ctx.hand0['L'] + V(-0.06, 0.10, 0.10), pR=V(-1, -0.3, -0.6)),
        K(0.48, **X(O1, A1, U1), gL=V(-0.30), gw=V(0.8), geL=V(0, 0, -1)),
        # right foot up and into the stirrup
        K(0.70, fR=fin * 0.75 + V(0, 0.12, 0), rR=V(-10, 0, 0), tR=V(0)),
        K(0.92, **X(Os, As, Us), fR=fin, rR=V(0, 0, 0), stop=True),
        # bend deep over the crossbow: belt claw to the string, left hand down the tiller to it
        K(1.30, **deep, gL=V(0.26), gw=V(1.0)),
        K(1.48, hips=V(0, -0.21, -0.12), stop=True),
        # straighten legs and back: the claw draws the string up onto the nut
        K(2.08, **rise, gL=V(0.14), gw=V(1.0)),
        K(2.22, gw=V(0.3), stop=True),
        # foot out, crossbow up
        K(2.42, fR=fin * 0.6 + V(0, 0.11, 0), rR=V(-8, 0, 0), **X(*_stand(ctx, S, lift=0.10, tilt=0.8)),
          pelvis=V(8, -2, 0), spine=V(4, 0, 0), chest=V(2, 0, 0), hips=V(0, -0.05, -0.02), gw=V(0.0)),
        K(SPAN_T, **rest, **X(O0, a0, CARRY['u'])),
    ]
    keys[-1]['stop'] = True
    return keys, SPAN_T


def span_fn(ctx):
    keys, T = span_keys(ctx)
    tr = Keys(keys, T, False, dict(ctx.base, xO=CARRY['O'], xA=nrm(CARRY['a']), xU=nrm(CARRY['u'])))

    def fn(c, t):
        v = tr.sample(t)
        s = c.spec(v)
        w, R = hand(c, v['xO'], v['xA'], v['xU'])
        s['hand.R'] = dict(pos=w, rot=R, space='world')
        return s
    return fn, T


# ---------------------------------------------------------------------------------------------- load
def load_keys(ctx):
    rest = _rest(ctx)
    lean = dict(pelvis=V(4, -6, 0), spine=V(4, -4, 0), chest=V(6, 0, 0), upper=V(2, 0, 0), neck=V(14, 0, 0),
                head=V(8, 0, 0), look=V(0.0), hips=V(0, -0.02, 0))
    D = _D(lean)
    O, a, u = V(-0.13, 1.00, 0.25), nrm(V(0.30, 0.18, 1.0)), V(-0.05, 1, -0.15)
    held = chans(ctx, O, a, u, D)
    a, u = _orth(a, u)
    uc = ctx.r.p['UpperChest']

    def onbow(x, up=0.075, back=0.0):
        """left wrist above the groove at x along the tiller (world -> chest space)"""
        p = O + a * x + u * up - a * back
        return uc + D.T @ (p - uc)
    case = V(-0.19, 1.07, 0.11)                       # bolt case at the right front hip (fletchings up)
    caseC = uc + D.T @ (case - uc)
    fwd = D.T @ a
    keys = [
        K(0.0, **rest),
        K(0.28, **lean, **held, hL=ctx.hand0['L'] + V(-0.10, 0.14, 0.12), pL=V(0.6, -1, -0.3)),
        # reach across to the bolt case, draw a bolt
        K(0.52, hL=caseC + V(0.0, 0.07, 0.03), aL=V(0.1, -1, 0.1), pL=V(0.4, -0.6, -0.8)),
        K(0.62, hL=caseC + V(0.0, 0.04, 0.03), stop=True),
        K(0.80, hL=caseC + V(0.06, 0.22, 0.09), aL=V(-0.2, 0.2, 1)),
        # lay it in the groove ahead of the nut and push it home
        K(1.02, hL=onbow(0.32), aL=fwd, pL=V(0.8, -0.8, -0.2)),
        K(1.16, hL=onbow(0.21), stop=True),
        K(1.30, hL=onbow(0.24, up=0.12), neck=V(6, 0, 0)),
        K(LOAD_T, **rest),
    ]
    keys[-1]['stop'] = True
    return keys, LOAD_T


# ---------------------------------------------------------------------------------------------- shoot (fallback)
def shoot_keys(ctx):
    """one clip: raise and aim, loose, lower (the sim's fallback where the cycle clips are not used)"""
    rest = _rest(ctx)
    ak, _, _ = aim_keys(ctx)
    lk, _, _ = loose_keys(ctx)
    keys = [K(0.0, **rest)]
    keys.append(dict(ak[1], t=0.26))
    keys.append(dict(aim_pose(ctx), t=0.50))
    keys.append(dict(aim_pose(ctx, settle=0.6), t=0.68, stop=True))
    rel = 0.70
    for k in lk[1:]:
        kk = dict(k); kk['t'] = rel + k['t']
        keys.append(kk)
    T = rel + LOOSE_T
    return keys, T, rel / T


# ---------------------------------------------------------------------------------------------- library hook
NAMES = ('CrossbowAim', 'CrossbowLoose', 'CrossbowSpan', 'CrossbowLoad')


def clips(ctx):
    from clips import keyed
    out = {}
    k, T, rel = aim_keys(ctx)
    out['CrossbowAim'] = Clip('CrossbowAim', int(round(T * FPS)), False, keyed(ctx, k, T, False),
                              dict(release=rel, loop=False))
    k, T, rel = loose_keys(ctx)
    out['CrossbowLoose'] = Clip('CrossbowLoose', int(round(T * FPS)), False, keyed(ctx, k, T, False),
                                dict(release=rel, loop=False))
    fn, T = span_fn(ctx)
    out['CrossbowSpan'] = Clip('CrossbowSpan', int(round(T * FPS)), False, fn, dict(loop=False))
    k, T = load_keys(ctx)
    out['CrossbowLoad'] = Clip('CrossbowLoad', int(round(T * FPS)), False, keyed(ctx, k, T, False), dict(loop=False))
    k, T, rel = shoot_keys(ctx)
    out['Shoot'] = Clip('Shoot', int(round(T * FPS)), False, keyed(ctx, k, T, False), dict(release=rel))
    return out
