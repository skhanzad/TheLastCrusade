"""Retargetable clip library. Every clip is a function (ctx, t) -> solver spec, built from
character-independent keys (shoulder-relative hand targets scaled by arm length, weapon aim vectors,
world-axis torso deltas, foot targets) and the per-character calibration in rig.Rig."""
import numpy as np
from skel import euler, rot, align, frame, ry, rx, rz
from keys import Keys, smooth, ease_in

DEG = np.pi / 180
FPS = 30
V = lambda *a: np.array(a, float)
UP, FWD, LEFT = V(0, 1, 0), V(0, 0, 1), V(1, 0, 0)


def E(x=0, y=0, z=0):
    """euler in degrees: pitch (+ = lean forward), yaw (+ = turn left), roll (+ = lean right)."""
    return euler(x * DEG, y * DEG, z * DEG)


def nrm(v):
    v = np.asarray(v, float)
    return v / np.linalg.norm(v)


GRIP_REF_ARM = 0.53
FREE_ROLL_L = {'Javelineer'}   # off hand holds a loose bundle (spare javelins): its roll follows the forearm


class Ctx:
    """Per-character helpers used by the clip templates."""

    def __init__(self, rig):
        self.r = r = rig
        self.cls = r.cls
        self.k = r.arm_len / 0.98          # arm scale vs the knight
        self.kl = r.leg_len / 0.834        # leg scale
        # off-hand spacing on a shaft (gL, metres) is authored for ~0.53 m arms: shorter arms grip closer together
        self.grip_k = min(1.0, r.arm_len / GRIP_REF_ARM)
        self.sh = {s: r.p['UpperArm.' + s].copy() for s in 'LR'}
        self.hand0 = {s: r.p['Hand.' + s].copy() for s in 'LR'}
        self.two = r.two_handed
        pr = r.prop
        self.aim0 = {s: pr[s]['axis_w'].copy() for s in 'LR'}
        self.edge0 = {s: pr[s]['edge_w'].copy() for s in 'LR'}
        if pr['R'].get('crossbow'):
            import crossbow     # its carry becomes the rest hand of every clip
            crossbow.carry_rest(self)
        self.hip_x = {s: float(r.p['UpperLeg.' + s][0]) for s in 'LR'}
        from solve import Solver
        _s = Solver(r)
        self.pole0 = {s: _s.rest_pole['UpperArm.' + s].copy() for s in 'LR'}
        self.ank_h = {s: float(r.p['Foot.' + s][1]) for s in 'LR'}
        self.base = {
            'hips': V(0, 0, 0), 'pelvis': V(0, 0, 0), 'spine': V(0, 0, 0), 'chest': V(0, 0, 0), 'upper': V(0, 0, 0),
            'neck': V(0, 0, 0), 'head': V(0, 0, 0), 'look': V(0),
            'fL': V(0, 0, 0), 'fR': V(0, 0, 0), 'rL': V(0, 0, 0), 'rR': V(0, 0, 0), 'tL': V(0), 'tR': V(0),
            'hR': self.hand0['R'], 'hL': self.hand0['L'], 'aR': self.aim0['R'], 'aL': self.aim0['L'],
            'eR': self.edge0['R'], 'eL': self.edge0['L'], 'pR': self.pole0['R'], 'pL': self.pole0['L'], 'kL': None, 'kR': None,
            'gL': V(0), 'gw': V(0), 'geL': None, 'wHR': None, 'wHL': None, 'waR': None, 'waL': None, 'weR': None, 'weL': None,
        }

    # shoulder-relative, arm-length scaled hand position (rest character space)
    def H(self, side, x, y, z):
        return self.sh[side] + V(x, y, z) * self.k

    def rel(self, side, x=0, y=0, z=0):
        """offset from the rest hand position"""
        return self.hand0[side] + V(x, y, z) * self.k

    def edge_for(self, side, aim):
        """edge that follows the minimal rotation from the rest aim"""
        return align(self.aim0[side], aim) @ self.edge0[side]

    # ------------------------------------------------------------------
    def ucD(self, v):
        Mt = v.get('_M')
        if Mt is not None:
            return Mt['pelvis'] @ Mt['spine'] @ Mt['chest'] @ Mt['upper']
        return E(*v['pelvis']) @ E(*v['spine']) @ E(*v['chest']) @ E(*v['upper'])

    def spec(self, v, feet=None):
        """Convert sampled channel values into a solver spec.  v['_M'] (optional): torso deltas as matrices
        (mocap), used instead of the euler channels."""
        r = self.r
        Mt = v.get('_M')
        if Mt is not None:
            s = {'hips': v['hips'], 'hips_rot': Mt['pelvis'], 'spine': Mt['spine'], 'chest': Mt['chest'],
                 'upper': Mt['upper'], 'neck': Mt['neck'], 'head': Mt['head'], 'look': float(v['look'][0])}
        else:
            s = {'hips': v['hips'], 'hips_rot': E(*v['pelvis']), 'spine': E(*v['spine']), 'chest': E(*v['chest']),
                 'upper': E(*v['upper']), 'neck': E(*v['neck']), 'head': E(*v['head']), 'look': float(v['look'][0])}
        D = self.ucD(v)
        for sd in 'LR':
            if feet and sd in feet:
                s['foot.' + sd] = feet[sd]
            else:
                s['foot.' + sd] = dict(pos=r.p['Foot.' + sd] + v['f' + sd], rot=E(*v['r' + sd]) @ r.R['Foot.' + sd])
            s['toe.' + sd] = float(v['t' + sd][0]) * DEG
            if v.get('k' + sd) is not None:
                s['knee.' + sd] = v['k' + sd]
        for sd in 'RL':
            if v.get('p' + sd) is not None:
                s['elbow.' + sd] = D @ v['p' + sd]
            if sd == 'L' and self.two:
                s['hand.L'] = 'carry'
                continue
            gw = float(v['gw'][0]) if sd == 'L' and v.get('gw') is not None else 0.0
            # world-space overrides (directions/offsets relative to the moved shoulder)
            hp = v['h' + sd]; aim = v['a' + sd]; edge = v['e' + sd]
            if v.get('wH' + sd) is not None:
                hp = self.sh[sd] + D.T @ v['wH' + sd] * self.k
            if v.get('wa' + sd) is not None:
                aim = D.T @ v['wa' + sd]
                edge = D.T @ v['we' + sd] if v.get('we' + sd) is not None else self.edge_for(sd, nrm(aim))
            aim = nrm(aim)
            if self.free_roll(sd) or (sd == 'L' and ((self.cls == 'bow' and v.get('weL') is None) or self.r.model in FREE_ROLL_L)):
                # (bow hand: only the shooting keys pin the bow's facing (world edge); elsewhere the forearm
                #  roll that suits the wrist decides it, the keyed bow-hand edges twisted it up to 157 deg)
                s['hand.' + sd] = dict(pos=hp, aim=aim, space='chest')
            else:
                edge = edge - aim * (edge @ aim)
                if np.linalg.norm(edge) < 1e-3:
                    edge = self.edge_for(sd, aim)
                s['hand.' + sd] = dict(pos=hp, rot=r.hand_rot_for(sd, aim, nrm(edge)), space='chest')
            if gw > 1e-4:
                s['hand.L'] = dict(shaft=float(v['gL'][0]) * self.grip_k, w=min(gw, 1.0), free=s['hand.L'],
                                   edge=D @ (v['eL'] if v.get('geL') is None else v['geL']))
        return s

    def free_roll(self, sd):
        if self.two:
            return False
        if sd == 'R':
            return not self.r.prop['R'].get('pin')     # a pinned prop (crossbow) keeps its keyed roll
        return self.r.prop['L']['kind'] == 'empty'

    # weapon orientation helper for keys: aim + edge (edge follows minimal rotation from rest if None)
    def W(self, side, aim, edge=None):
        aim = nrm(aim)
        if edge is None:
            edge = self.edge_for(side, aim)
        return {'a' + side: aim, 'e' + side: nrm(np.asarray(edge, float) - aim * (np.asarray(edge, float) @ aim) + 1e-9)}


# ======================================================================
# Clip container
class Clip:
    def __init__(self, name, frames, loop, fn, meta=None):
        self.name, self.frames, self.loop, self.fn = name, frames, loop, fn
        self.meta = meta or {}

    @property
    def length(self):
        return self.frames / FPS

    def specs(self, ctx):
        n = self.frames + 1
        return [self.fn(ctx, i / FPS) for i in range(n)]


def keyed(ctx, keys, length, loop, feet_fn=None, post=None):
    tr = Keys(keys, length, loop, ctx.base)

    def fn(c, t):
        v = tr.sample(t)
        if post:
            post(c, t, v)
        feet = feet_fn(c, t, v) if feet_fn else None
        return c.spec(v, feet)
    return fn


# ======================================================================
# Locomotion
def foot_pose(ctx, side, x, z, pitch, pivot, yaw):
    """Foot target with the sole on the ground: pitch>0 = toes up (pivot heel), pitch<0 = heel up (pivot ball)."""
    r = ctx.r
    f = r.foot[side]
    dyaw = yaw - f['yaw']
    Ry = ry(dyaw)
    lat = Ry @ LEFT
    Rp = rot(lat, -pitch)
    ank_rel = {'heel': f['ankle'] - f['heel'], 'ball': f['ankle'] - f['ball']}[pivot]
    piv_rel = {'heel': f['heel'], 'ball': f['ball']}[pivot] - f['ankle']
    piv_rel = Ry @ piv_rel
    # place the pivot so that the flat foot's ankle would be at (x, ank_h, z)
    ank_flat = V(x, f['ankle'][1], z)
    piv = ank_flat + piv_rel
    piv[1] = 0.0
    ank = piv + Rp @ (Ry @ ank_rel)
    return dict(pos=ank, rot=Rp @ Ry @ r.R['Foot.' + side])


def gait_feet(ctx, phase, P):
    """P: dict(stride, duty, lift, width, zc, kick). Returns feet dict, toe angles, hips limits info."""
    feet = {}
    toes = {}
    stance = {}
    S = P['stride']
    duty = P['duty']
    stance_len = S * duty
    zf, zb = P['zc'] + stance_len / 2, P['zc'] - stance_len / 2
    hs, ho = P.get('heel_strike', 14), P.get('toe_off', 38)
    for side, off in (('L', 0.0), ('R', 0.5)):
        sgn = 1 if side == 'L' else -1
        x = sgn * P['width']
        yaw = sgn * P.get('splay', 6) * DEG
        ph = (phase + off) % 1.0
        stance[side] = ph < duty
        if ph < duty:
            v = ph / duty
            z = zf - stance_len * v
            if v < 0.14:
                pitch = hs * (1 - smooth(v / 0.14)) * DEG; piv = 'heel'
            elif v < 0.62:
                pitch = 0.0; piv = 'heel'
            else:
                pitch = -ho * smooth((v - 0.62) / 0.38) * DEG; piv = 'ball'
            fp = foot_pose(ctx, side, x, z, pitch, piv, yaw)
            toes[side] = -pitch / DEG if pitch < 0 else 0.0
        else:
            u = (ph - duty) / (1 - duty)
            a0 = foot_pose(ctx, side, x, zb, -ho * DEG, 'ball', yaw)
            a1 = foot_pose(ctx, side, x, zf, hs * DEG, 'heel', yaw)
            su = smooth(u) if not P.get('run') else smooth(u) ** 1.15
            pos = a0['pos'] * (1 - su) + a1['pos'] * su
            lift = P['lift'] * np.sin(np.pi * u) ** (0.8 if not P.get('run') else 1.0)
            if P.get('run'):
                # heel kicks up and back early in the swing
                pos[2] -= P.get('kick', 0.15) * np.sin(np.pi * min(u / 0.7, 1.0)) * (1 - u)
                lift += P.get('kick', 0.15) * 0.8 * np.sin(np.pi * min(u / 0.6, 1.0)) * (1 - u)
            pos[1] += lift
            pitch = (-ho + (ho + hs) * smooth(u)) * DEG
            if P.get('run'):
                pitch = (-ho - 15 * np.sin(np.pi * min(u / 0.6, 1)) * (1 - u) + (ho + hs) * smooth(u)) * DEG
            Ry = ry(yaw - ctx.r.foot[side]['yaw'])
            lat = Ry @ LEFT
            feet[side] = dict(pos=pos, rot=rot(lat, -pitch) @ Ry @ ctx.r.R['Foot.' + side])
            toes[side] = ho * (1 - smooth(u * 2)) * 0.5
            continue
        feet[side] = fp
    return feet, toes, stance


def hips_limit(ctx, feet, hips_y_off, pelvis, hips_xz, sides='LR'):
    """Largest hips offset (<= hips_y_off) that keeps the planted legs reachable."""
    r = ctx.r
    lim = hips_y_off
    Rh = E(*pelvis)
    for side in sides:
        L = sum(r.leg[side]) * 0.985
        hj = r.p['Hips'] + V(hips_xz[0], 0, hips_xz[1]) + Rh @ (r.p['UpperLeg.' + side] - r.p['Hips'])
        a = feet[side]['pos']
        dxz = np.hypot(hj[0] - a[0], hj[2] - a[2])
        if dxz >= L:
            continue
        ymax = a[1] + np.sqrt(L * L - dxz * dxz)
        lim = min(lim, ymax - hj[1] + hips_y_off * 0 + 0)
    return lim


ARM_SWING = {  # (R amplitude, L amplitude) in metres for walk, as fraction of free swing
    'sword_shield': (0.45, 0.25), 'greatsword': (0.25, 0.25), 'lord': (1.0, 0.25), 'spear': (0.3, 1.0),
    'banner': (0.25, 1.0), 'dane_axe': (0.3, 0.3), 'poleaxe': (0.3, 1.0), 'bow': (1.0, 0.4), 'tool': (0.3, 1.0),
    'staff': (0.3, 0.6), 'cane': (0.6, 0.9), 'carry': (0.25, 0.25),
}


def locomotion(name, run):
    frames = 21 if run else 28
    speed = 3.5 if run else 1.4

    def fn(ctx, t):
        r = ctx.r
        T = frames / FPS
        ph = (t / T) % 1.0
        P = dict(stride=speed * T, duty=0.33 if run else 0.62, lift=(0.20 if run else 0.085) * ctx.kl,
                 width=0.105 * ctx.kl if not run else 0.085 * ctx.kl, zc=(-0.06 if run else -0.01), run=run,
                 kick=0.22 * ctx.kl, heel_strike=8 if run else 14, toe_off=30 if run else 38, splay=6)
        feet, toes, stance = gait_feet(ctx, ph, P)
        w = 2 * np.pi * ph
        # pelvis: yaw toward the forward leg, roll drops on the swing side, bob twice per cycle
        pel = V(4 if run else 2, (6 if run else 5) * np.sin(w), (3 if run else 3.5) * np.sin(w + (0.1 if run else 0.0)) * -1)
        lean = 11 if run else 3
        bob = (0.025 if run else 0.018) * np.cos(2 * w + (0.4 if run else 0.0)) - (0.045 if run else 0.012)
        sway = (0.012 if run else 0.022) * np.sin(w)
        hips_xz = (sway, 0.0)
        lim = hips_limit(ctx, feet, bob, pel, hips_xz, [sd for sd in 'LR' if stance[sd]])
        v = dict(ctx.base)
        v['hips'] = V(sway, 0, 0)  # y solved below
        v['pelvis'] = pel
        v['spine'] = V(lean * 0.4, -pel[1] * 0.5, -pel[2] * 0.4)
        v['chest'] = V(lean * 0.35, -pel[1] * 0.6, -pel[2] * 0.3)
        v['upper'] = V(lean * 0.25 + (2 if run else 0) * np.cos(2 * w), -pel[1] * 0.4, 0)
        v['neck'] = V(-lean * 0.3, 0, 0)
        v['look'] = V(0.75)
        # arms
        aR, aL = ARM_SWING[ctx.cls]
        amp = (0.17 if not run else 0.24)
        for side, a in (('R', aR), ('L', aL)):
            sgn = 1 if side == 'R' else -1  # R arm forward when L leg forward (phase 0 = L heel strike)
            s = np.sin(w + np.pi / 2 * 0) * sgn
            sw = np.cos(w) * sgn
            k = ctx.k
            if run:
                off = V(0, 0.10 * a + 0.04, 0.05 * a) + V(0, 0.06 * max(sw, 0), amp * sw) * a
            else:
                off = V(0, 0.035 * max(sw, 0) * a, amp * sw * a)
            v['h' + side] = ctx.hand0[side] + off * k
            if a > 0.6:
                v['a' + side] = align(V(0, 0, 1), nrm(V(0, -0.2 if run else 0, 1) + V(0, 0, 0.3 * sw))) @ ctx.aim0[side]
                v['a' + side] = ctx.aim0[side] if not run else v['a' + side]
        spec = ctx.spec(v, feet)
        # hips height: design bob limited by leg reach
        hy = min(bob, lim)
        spec['hips'] = V(sway, hy, 0)
        for sd in 'LR':
            spec['toe.' + sd] = toes[sd] * DEG
            spec['knee.' + sd] = V(0.12 if sd == 'L' else -0.12, 0, 1) if True else None
        spec['_hips_lim'] = lim
        spec['_bob'] = bob
        return spec
    return Clip(name, frames, True, fn, dict(speed=speed))


def smooth_hips(specs, loop=True):
    """Smooth the hips height through the loop while respecting the reach limit."""
    y = np.array([s['hips'][1] for s in specs[:-1]])
    lim = np.array([s.get('_hips_lim', 1) for s in specs[:-1]])
    n = len(y)
    for _ in range(6):
        ys = (np.roll(y, 1) + 2 * y + np.roll(y, -1)) / 4
        y = np.minimum(ys, lim)
    for i in range(n):
        specs[i]['hips'] = V(specs[i]['hips'][0], y[i], specs[i]['hips'][2])
    specs[-1]['hips'] = specs[0]['hips'].copy()
    return specs


# ======================================================================
# Idle
def idle():
    frames = 90

    def fn(ctx, t):
        w = 2 * np.pi * t / (frames / FPS)
        v = dict(ctx.base)
        v['upper'] = V(-1.2 * np.sin(w), 0, 0)
        v['chest'] = V(-0.6 * np.sin(w), 1.0 * np.sin(w * 0.5 + 0.3) * 0, 0)
        v['hips'] = V(0.012 * np.sin(w * 0.5 + 0.2) * 0 + 0.008 * np.sin(w), -0.006 * (1 - np.cos(w)) * 0.5, 0)
        v['pelvis'] = V(0, 0, 1.2 * np.sin(w))
        v['spine'] = V(0, 0, -1.0 * np.sin(w))
        v['head'] = V(2 * np.sin(w + 1.0), 6 * np.sin(w * 0.5) * 0 + 4 * np.sin(w + 0.5), 0)
        v['look'] = V(0.0)
        for s in 'LR':
            v['h' + s] = ctx.hand0[s] + V(0, 0.006 * np.sin(w + 0.4), 0.004 * np.sin(w))
        return ctx.spec(v)
    return Clip('Idle', frames, True, fn)


def build_library(ctx):
    from library import build
    return build(ctx)
