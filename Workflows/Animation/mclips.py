"""Mocap-driven clips (CMU takes retargeted through retarget.py), with per-weapon-family arm handling."""
import numpy as np
from mocap import take, FPS_SRC
from retarget import Seg, Retarget, loopify, fix_contacts, widen, smooth_track, nrm, smoothstep
from skel import rot, align, slerp_m, frame, mat_log, mat_exp
from clips import Clip, V, DEG, FPS, E, hips_limit

EYE = np.eye(3)


# ---------------------------------------------------------------------- cycle search
def _pose_vec(tk, f, Rh):
    I = tk.idx
    P = tk.P[f]
    h = P[I['Hips']]
    js = ['LeftFoot', 'RightFoot', 'LeftToeBase', 'RightToeBase', 'LeftHand', 'RightHand', 'LeftLeg', 'RightLeg',
          'Head', 'LeftForeArm', 'RightForeArm']
    return np.concatenate([(P[I[j]] - h) @ Rh.T for j in js])


def find_cycle(name, a, b, pmin, pmax, step=2):
    """best (t0, t1) loop window within [a, b] with period in [pmin, pmax] (pose + velocity match)"""
    tk = take(name)
    best = None
    fa, fb = int(a * FPS_SRC), min(int(b * FPS_SRC), take(name).n - 6)
    pm, pM = int(pmin * FPS_SRC), int(pmax * FPS_SRC)
    I = tk.idx
    for f0 in range(fa, fb - pm, step):
        for f1 in range(f0 + pm, min(f0 + pM, fb) + 1, step):
            d = tk.P[f1, I['Hips']] - tk.P[f0, I['Hips']]; d[1] = 0
            from retarget import yaw_to_z
            Rh = yaw_to_z(nrm(d)) if np.linalg.norm(d) > 0.1 else np.eye(3)
            p0 = _pose_vec(tk, f0, Rh); p1 = _pose_vec(tk, f1, Rh)
            v0 = _pose_vec(tk, f0 + 4, Rh) - p0; v1 = _pose_vec(tk, f1 + 4, Rh) - p1
            c = np.sum((p0 - p1) ** 2) + 4 * np.sum((v0 - v1) ** 2)
            if best is None or c < best[0]:
                best = (c, f0 / FPS_SRC, f1 / FPS_SRC)
    return best


# ---------------------------------------------------------------------- spec assembly
def assemble_spec(ctx, fr, hands, look=0.0, hips_lim_sides='LR'):
    v = dict(ctx.base)
    v['_M'] = fr['M']
    v['hips'] = fr['hips']
    v['look'] = V(look)
    v.update(hands)
    feet = {s: fr['foot.' + s] for s in 'LR'}
    spec = ctx.spec(v, feet)
    for sd in 'LR':
        spec['toe.' + sd] = fr['toe.' + sd]
        spec['knee.' + sd] = fr['knee.' + sd]
    return spec


def reach_limit(ctx, fr, sides='LR'):
    """largest hips y offset keeping the legs reachable (pelvis rotation from the mocap)"""
    r = ctx.r
    lim = 1e9
    Rh = fr['M']['pelvis']
    hx = fr['hips']
    for side in sides:
        L = sum(r.leg[side]) * 0.992
        hj = r.p['Hips'] + np.array([hx[0], 0, hx[2]]) + Rh @ (r.p['UpperLeg.' + side] - r.p['Hips'])
        a = fr['foot.' + side]['pos']
        dxz = np.hypot(hj[0] - a[0], hj[2] - a[2])
        if dxz >= L:
            lim = min(lim, -1.0)
            continue
        ymax = a[1] + np.sqrt(L * L - dxz * dxz)
        lim = min(lim, ymax - hj[1])
    return lim


def clamp_hips(ctx, frames, loop):
    """hips height: mocap value, limited by leg reach, then smoothed under the limit"""
    y = np.array([f['hips'][1] for f in frames])
    lim = np.array([reach_limit(ctx, f) for f in frames])
    y = np.minimum(y, lim)
    for _ in range(3):
        if loop:
            b = y[:-1]; b = (np.roll(b, 1) + 2 * b + np.roll(b, -1)) / 4; y = np.append(b, b[0])
        else:
            y[1:-1] = (y[:-2] + 2 * y[1:-1] + y[2:]) / 4
        y = np.minimum(y, lim)
    for f, yy in zip(frames, y):
        f['hips'] = np.array([f['hips'][0], yy, f['hips'][2]])
    return frames


# ---------------------------------------------------------------------- arm policies
def dev_hands(ctx, frames, gains, aim_gain=None, sides='LR', base=None, poles=None):
    """hand channels = the character's rest hand, moved toward the mocap's mean hand placement by base[side]
    (0 = keep the rest placement, 1 = the mocap's), + gain * (mocap hand - its mean over the clip);
    the weapon aim follows the mocap hand rotation relative to its mean (scaled by aim_gain).
    poles[side] > 0 blends in the mocap elbow pole."""
    out = [dict() for _ in frames]
    for sd in sides:
        g = gains.get(sd, 1.0)
        ga = (aim_gain or {}).get(sd, g)
        b = (base or {}).get(sd, 0.0)
        rel = np.array([f['hand.' + sd]['rel'] for f in frames])
        mean = rel.mean(0)
        h0 = ctx.hand0[sd] + b * (ctx.sh[sd] + mean - ctx.hand0[sd])
        Ws = [f['hand.' + sd]['W'] for f in frames]
        logs = np.array([mat_log(Ws[0].T @ w) for w in Ws])
        Wm = Ws[0] @ mat_exp(logs.mean(0))
        pw = (poles or {}).get(sd, 0.0)
        for i, f in enumerate(frames):
            o = out[i]
            o['h' + sd] = h0 + (rel[i] - mean) * g
            Wd = slerp_m(EYE, Ws[i] @ Wm.T, float(ga))
            if b > 0:
                Wd = Wd @ slerp_m(EYE, Wm, b * float(ga))
            o['a' + sd] = Wd @ ctx.aim0[sd]
            o['e' + sd] = Wd @ ctx.edge0[sd]
            pl = f['hand.' + sd]['pole']
            if pw > 0 and pl is not None:
                o['p' + sd] = nrm((1 - pw) * ctx.pole0[sd] + pw * pl)
    return out


def abs_hands(ctx, frames, sides='LR', poles=True):
    """hand channels from the absolute mocap hand placement relative to the shoulder (arm-length scaled)"""
    out = [dict() for _ in frames]
    for sd in sides:
        for i, f in enumerate(frames):
            h = f['hand.' + sd]
            o = out[i]
            o['h' + sd] = ctx.sh[sd] + h['rel']
            o['a' + sd] = h['W'] @ ctx.aim0[sd]
            o['e' + sd] = h['W'] @ ctx.edge0[sd]
            if poles and h['pole'] is not None:
                o['p' + sd] = h['pole']
    return out


# ---------------------------------------------------------------------- generic builder
def mocap_frames(ctx, name, t0, t1, n_out, mode='fixed', loop=False, speed=None, width=None, heading_t=None,
                 yaw_deg=0.0, contact_thr=0.015, smooth=('hips',)):
    seg = Seg(name, t0, t1, mode=mode, heading_t=heading_t, yaw_deg=yaw_deg)
    rt = Retarget(ctx)
    times = t0 + (t1 - t0) * np.arange(n_out + 1) / n_out
    frames = rt.frames(seg, times)
    if loop:
        # centre the in-place hips over the cycle
        mh = np.mean([f['hips'] for f in frames[:-1]], 0)
        for f in frames:
            f['hips'] = f['hips'] - np.array([mh[0], 0, mh[2]])
            for sd in 'LR':
                f['foot.' + sd]['pos'] = f['foot.' + sd]['pos'] - np.array([mh[0], 0, mh[2]])
        frames = loopify(frames)
    if width:
        frames = widen(frames, width)
    frames = fix_contacts(rt, frames, FPS, speed or 0.0, loop, thr=contact_thr)
    for k in smooth:
        frames = smooth_track(frames, k, 1, loop)
    frames = clamp_hips(ctx, frames, loop)
    return frames, seg, rt


def head_pitch(f):
    W = np.eye(3)
    for k in ('pelvis', 'spine', 'chest', 'upper', 'neck', 'head'):
        W = W @ f['M'][k]
    fwd = W @ np.array([0, 0, 1.0])
    return np.degrees(np.arcsin(np.clip(-fwd[1], -1, 1)))


def level_head(frames, target=3.0):
    """rotate neck + head so the mean gaze is `target` degrees below the horizon (keeps the mocap bob)"""
    d = target - float(np.mean([head_pitch(f) for f in frames]))
    Rn = E(d * 0.4, 0, 0)
    Rhd = E(d * 0.6, 0, 0)
    for f in frames:
        f['M']['neck'] = Rn @ f['M']['neck']
        f['M']['head'] = Rhd @ f['M']['head']
    return frames


class MClip(Clip):
    """a Clip whose specs are precomputed"""

    def __init__(self, name, specs, loop, meta=None):
        self._specs = specs
        super().__init__(name, len(specs) - 1, loop, None, meta)

    def specs(self, ctx):
        return [dict(s) for s in self._specs]


# ---------------------------------------------------------------------- locomotion
WALK_SRC = ('07_01', 0.800, 1.883)
RUN_SRC = None


# walk arm swing per class: position gain (R, L) and weapon-aim gain (R, L) relative to the mocap swing
WALK_ARMS = {
    'sword_shield': ((0.75, 0.30), (0.20, 0.15)), 'lord': ((0.85, 1.0), (0.35, 1.0)), 'cane': ((0.7, 1.0), (0.3, 1.0)),
    'greatsword': ((0.25, 0.0), (0.15, 0.0)), 'dane_axe': ((0.25, 0.0), (0.15, 0.0)), 'carry': ((0.2, 0.0), (0.1, 0.0)),
    'spear': ((0.35, 1.0), (0.12, 1.0)), 'banner': ((0.25, 1.0), (0.08, 1.0)), 'poleaxe': ((0.35, 1.0), (0.12, 1.0)),
    'tool': ((0.4, 1.0), (0.15, 1.0)), 'staff': ((0.45, 1.0), (0.2, 1.0)), 'bow': ((1.0, 0.5), (1.0, 0.25)),
}


def class_arms(table):
    def f(ctx, frames):
        row = table['crossbow'] if ctx.r.prop['R'].get('crossbow') and 'crossbow' in table else table[ctx.cls]
        (gR, gL), (aR, aL) = row[:2]
        bR, bL = row[2] if len(row) > 2 else (0.0, 0.0)
        sides = 'R' if ctx.two else 'RL'
        return dev_hands(ctx, frames, {'R': gR, 'L': gL}, {'R': aR, 'L': aL}, sides=sides, base={'R': bR, 'L': bL},
                         poles={'R': bR, 'L': bL})
    return f


def walk_clip(ctx, src=WALK_SRC, speed=1.4, name='Walk', arms=None, width=0.11):
    nm, t0, t1 = src
    seg = Seg(nm, t0, t1, mode='loco')
    s = ctx.r.leg_len / seg.tk.leg
    stride = seg.speed * (t1 - t0) * s
    n = max(12, int(round(stride / speed * FPS)))
    frames, seg, rt = mocap_frames(ctx, nm, t0, t1, n, mode='loco', loop=True, speed=speed, width=width * ctx.kl)
    frames = level_head(frames, 3.0)
    hands = (arms or class_arms(WALK_ARMS))(ctx, frames)
    specs = [assemble_spec(ctx, f, h) for f, h in zip(frames, hands)]
    return MClip(name, specs, True, dict(speed=speed)), frames


# run: (gain R, L), (aim gain R, L), (base blend R, L) -- free hands take the mocap's bent-elbow pumping
RUN_ARMS = {
    'sword_shield': ((0.6, 0.3), (0.2, 0.15), (0.45, 0.25)), 'lord': ((0.7, 1.0), (0.3, 1.0), (0.5, 1.0)),
    'cane': ((0.6, 1.0), (0.25, 1.0), (0.4, 1.0)),
    'greatsword': ((0.3, 0.0), (0.15, 0.0), (0.3, 0.0)), 'dane_axe': ((0.3, 0.0), (0.15, 0.0), (0.3, 0.0)),
    'carry': ((0.25, 0.0), (0.1, 0.0), (0.25, 0.0)),
    'spear': ((0.35, 1.0), (0.12, 1.0), (0.3, 1.0)), 'banner': ((0.25, 1.0), (0.08, 1.0), (0.25, 1.0)),
    'poleaxe': ((0.35, 1.0), (0.12, 1.0), (0.3, 1.0)), 'tool': ((0.4, 1.0), (0.15, 1.0), (0.3, 1.0)),
    'staff': ((0.4, 1.0), (0.2, 1.0), (0.3, 1.0)), 'bow': ((1.0, 0.5), (1.0, 0.25), (1.0, 0.3)),
}
RUN_SRC = ('09_01', 0.050, 0.783)


def run_clip(ctx, src=RUN_SRC, speed=3.5, name='Run', width=0.085):
    nm, t0, t1 = src
    seg = Seg(nm, t0, t1, mode='loco')
    s = ctx.r.leg_len / seg.tk.leg
    stride = seg.speed * (t1 - t0) * s
    n = max(12, int(round(stride / speed * FPS)))
    frames, seg, rt = mocap_frames(ctx, nm, t0, t1, n, mode='loco', loop=True, speed=speed, width=width * ctx.kl,
                                   contact_thr=0.02)
    frames = level_head(frames, 4.0)
    hands = class_arms(RUN_ARMS)(ctx, frames)
    specs = [assemble_spec(ctx, f, h) for f, h in zip(frames, hands)]
    return MClip(name, specs, True, dict(speed=speed)), frames


# ---------------------------------------------------------------------- idle (standing, weight shifts, breathing)
IDLE_ARMS = {c: ((0.6 if c not in ('greatsword', 'dane_axe', 'carry') else 0.4, 0.8), (0.3, 0.6)) for c in WALK_ARMS}
IDLE_ARMS = {c: ((0.35, 0.6), (0.08, 0.3)) for c in WALK_ARMS}
IDLE_ARMS['sword_shield'] = ((0.35, 0.3), (0.08, 0.1))
IDLE_ARMS['bow'] = ((0.6, 0.3), (0.3, 0.1))
IDLE_SRC = ('137_41', 4.15, 7.95)


def neutralize(frames, amount=1.0, keys=('pelvis', 'spine', 'chest', 'upper', 'neck', 'head'), loop=True):
    """remove `amount` of the mean torso posture (keeps the mocap's dynamics around the character's rest)"""
    fr = frames[:-1] if loop else frames
    for k in keys:
        Ms = [f['M'][k] for f in fr]
        logs = np.array([mat_log(m) for m in Ms])
        Minv = mat_exp(-logs.mean(0) * amount)
        for f in frames:
            f['M'][k] = Minv @ f['M'][k]
    return frames


def stand_loop(ctx, name, src, arms_table, width=None, out_frames=None, neutral=0.0):
    nm, t0, t1 = src
    n = out_frames or int(round((t1 - t0) * FPS))
    frames, seg, rt = mocap_frames(ctx, nm, t0, t1, n, mode='fixed', loop=True, speed=0.0,
                                   width=(width * ctx.kl) if width else None)
    if neutral:
        frames = neutralize(frames, neutral)
    frames = level_head(frames, 1.5)
    hands = class_arms(arms_table)(ctx, frames)
    specs = [assemble_spec(ctx, f, h) for f, h in zip(frames, hands)]
    return MClip(name, specs, True), frames


def idle_clip(ctx, src=IDLE_SRC, neutral=0.85):
    return stand_loop(ctx, 'Idle', src, IDLE_ARMS, width=0.13, neutral=neutral)[0]


# second idle (another stretch of the take: slower weight shift, a different breath) so a standing regiment does not
# breathe in lockstep; the crowd renderer gives it to every other soldier (render/crowd.gd _start_clip).  The
# performer's left hand gestures in this window: arm gains are kept low (the weapon hands stay near their rest grip).
IDLE2_SRC = ('137_41', 38.033, 42.267)    # find_cycle(137_41, 35.2..42.8 s, 3.6..5.2 s)
IDLE2_ARMS = {c: ((0.25, 0.15), (0.05, 0.08)) for c in IDLE_ARMS}
IDLE2_ARMS['bow'] = ((0.4, 0.15), (0.2, 0.05))
# crossbow carried at the hip (crossbow.py CARRY): the heavy weapon hand barely swings, the free hand swings fully
WALK_ARMS['crossbow'] = ((0.25, 1.0), (0.10, 1.0))
RUN_ARMS['crossbow'] = ((0.3, 1.0), (0.12, 1.0), (0.1, 1.0))
IDLE_ARMS['crossbow'] = ((0.2, 0.6), (0.05, 0.3))
IDLE2_ARMS['crossbow'] = ((0.15, 0.15), (0.03, 0.08))


def idle2_clip(ctx, src=IDLE2_SRC, neutral=0.85):
    return stand_loop(ctx, 'Idle2', src, IDLE2_ARMS, width=0.15, neutral=neutral)[0]


# ---------------------------------------------------------------------- work (two-handed chopping, CMU 80_71)
WORK_SRC = ('80_71', 5.317, 6.200)      # best loop window (period 0.883 s)
WORK_HIT = 6.09                           # hand-speed peak = the blow lands


def work_clip(ctx, impact=0.55):
    nm, a, b = WORK_SRC
    P = b - a
    t0 = WORK_HIT - impact * P
    n = int(round(P * FPS))
    frames, seg, rt = mocap_frames(ctx, nm, t0, t0 + P, n, mode='fixed', loop=True, speed=0.0, width=0.14 * ctx.kl)
    frames = neutralize(frames, 0.3)
    cls = ctx.cls
    out = [dict() for _ in frames]
    R = abs_hands(ctx, frames, sides='R')
    piv = (ctx.sh['L'] + ctx.sh['R']) / 2 - np.array([0, 0.10 * ctx.kl, 0])
    for o, r, f in zip(out, R, frames):
        o.update(r)
        # tool haft from the swing: elevation of the hands about the shoulders, plus a wrist cock that is
        # large at the top of the back-swing (head behind the back) and released at the blow
        D = ctx.ucD({'_M': f['M']})
        u = D @ (r['hR'] - piv)
        th = np.degrees(np.arctan2(u[1], max(u[2], -0.2) + 1e-6))
        ph = np.radians(th + np.interp(th, [-40, -10, 30, 70, 100], [-15, 0, 50, 95, 100]))
        o['waR'] = V(0.06, np.sin(ph), np.cos(ph))
        o['weR'] = V(0, np.sin(ph - np.pi / 2), np.cos(ph - np.pi / 2))
    if not ctx.two:
        if cls in ('sword_shield', 'bow'):
            L = dev_hands(ctx, frames, {'L': 0.3}, {'L': 0.15}, sides='L', base={'L': 0.15})
        elif cls in ('lord', 'cane'):
            L = abs_hands(ctx, frames, sides='L')
        else:
            L = [dict() for _ in frames]     # shaft grip follows the R hand
        for o, l in zip(out, L):
            o.update(l)
    specs = [assemble_spec(ctx, f, h) for f, h in zip(frames, out)]
    return MClip('Work', specs, True, dict(impact=impact)), frames
