"""Mocap -> solver-spec retargeting for the shared 23-joint rig.

A Seg is a time window of a CMU take with a heading normalisation (the actor's forward -> +Z) and an origin
(fixed for in-place actions, moving at the mean travel velocity for locomotion, so loops come out in place).
body() samples it at arbitrary source times and returns, per output frame, everything the clip builders need:
  M      torso chain deltas (pelvis, spine, chest, upper, neck, head) as 3x3 world deltas from the rest
  hips   Hips offset from the character's rest (leg-length scaled; y from the leg geometry)
  foot.L/R, toe.L/R, knee.L/R  foot targets (sole placed by the mocap foot clearance), toe bend, knee poles
  hand.L/R  dict(rel = chest-space hand offset from the rest shoulder (arm-length scaled),
                 W = chest-space hand rotation delta from an arms-down reference, pole = chest-space elbow pole)
plus raw contact/clearance diagnostics.  fix_contacts() then pins planted feet (in place: moving back at the clip
speed) and loopify() closes a cycle."""
import numpy as np
from mocap import take, FPS_SRC
from skel import rot, align, frame, slerp_m, m2q, q2m, ry, mat_log, mat_exp

UP = np.array([0, 1.0, 0])
CHAIN = [('pelvis', 'Hips'), ('spine', 'LowerBack'), ('chest', 'Spine'), ('upper', 'Spine1'), ('neck', 'Neck1'),
         ('head', 'Head')]
SIDES = {'L': 'Left', 'R': 'Right'}


def yaw_to_z(fw):
    a = np.arctan2(fw[0], fw[2])
    return ry(-a)


def nrm(v):
    v = np.asarray(v, float)
    return v / max(np.linalg.norm(v), 1e-12)


def smoothstep(e0, e1, x):
    u = np.clip((x - e0) / (e1 - e0), 0, 1)
    return u * u * (3 - 2 * u)


class Seg:
    """A window [t0, t1] of a take.  mode 'loco': origin travels at the mean velocity; 'fixed': origin fixed.
    yaw_deg rotates the normalised heading further (e.g. to face a cut toward +Z)."""

    def __init__(self, name, t0, t1, mode='fixed', heading_t=None, yaw_deg=0.0, origin='hips'):
        tk = self.tk = take(name)
        self.name, self.t0, self.t1, self.mode = name, t0, t1, mode
        f0, f1 = int(round(t0 * FPS_SRC)), int(round(t1 * FPS_SRC))
        f1 = min(f1, tk.n - 1)
        I = tk.idx
        h0, h1 = tk.P[f0, I['Hips']].copy(), tk.P[f1, I['Hips']].copy()
        if mode == 'loco':
            d = h1 - h0; d[1] = 0
            self.vel = d / (t1 - t0)
            fw = nrm(d)
        else:
            self.vel = np.zeros(3)
            if heading_t is None:
                fs = [tk.facing(f) for f in range(f0, f1 + 1, 4)]
            else:
                fh = int(round(heading_t * FPS_SRC))
                fs = [tk.facing(f) for f in range(max(0, fh - 6), min(tk.n, fh + 7), 2)]
            fw = nrm(np.mean(fs, 0)); fw[1] = 0; fw = nrm(fw)
        self.Rh = rot(UP, np.radians(yaw_deg)) @ yaw_to_z(fw)
        if origin == 'hips':
            o = h0.copy()
        else:
            # midpoint of the feet at t0
            o = (tk.P[f0, I['LeftFoot']] + tk.P[f0, I['RightFoot']]) / 2
        o[1] = 0
        self.o0 = o
        self.speed = float(np.linalg.norm(self.vel))
        self._flat()

    def X(self, p, t):
        """take-space point -> normalised segment space at source time t"""
        o = self.o0 + self.vel * (t - self.t0)
        return (np.asarray(p) - o) @ self.Rh.T

    def _flat(self):
        """flat-foot references from frames where both the ankle and the ball are low and still"""
        tk = self.tk
        I = tk.idx
        self.flat = {}
        f0 = max(0, int(self.t0 * FPS_SRC) - 120); f1 = min(tk.n - 1, int(self.t1 * FPS_SRC) + 120)
        for s, S in SIDES.items():
            ank = tk.P[f0:f1, I[S + 'Foot']]; ball = tk.P[f0:f1, I[S + 'ToeBase']]
            va = np.linalg.norm(np.gradient(ank, axis=0), axis=1) * FPS_SRC
            vb = np.linalg.norm(np.gradient(ball, axis=0), axis=1) * FPS_SRC
            lo_a = np.percentile(ank[:, 1], 10); lo_b = np.percentile(ball[:, 1], 10)
            sel = np.where((va < 0.25) & (vb < 0.25) & (ank[:, 1] < lo_a + 0.02) & (ball[:, 1] < lo_b + 0.02))[0]
            if len(sel) < 6:
                sel = np.argsort(va + vb)[:max(6, len(va) // 10)]
            d = ball[sel] - ank[sel]
            pitch = np.arctan2(-d[:, 1], np.linalg.norm(d[:, [0, 2]], axis=1))
            tip = tk.tip[S][f0:f1]
            self.flat[s] = dict(pitch=float(np.median(pitch)), ank=float(np.median(ank[sel, 1])),
                                ball=float(np.median(ball[sel, 1])), tip=float(np.median(tip[sel, 1])))
        # still-foot speed per frame (for contacts): min of ankle / ball speed
        self.still = {}
        for s, S in SIDES.items():
            a = tk.P[:, I[S + 'Foot']]; b = tk.P[:, I[S + 'ToeBase']]
            va = np.linalg.norm(np.gradient(a, axis=0), axis=1) * FPS_SRC
            vb = np.linalg.norm(np.gradient(b, axis=0), axis=1) * FPS_SRC
            self.still[s] = np.minimum(va, vb)
        # foot-local up vector (from the T pose: world up)
        self.foot_up = {s: tk.G_T[I[S + 'Foot']].T @ UP for s, S in SIDES.items()}


def _perp(v, axis):
    v = v - axis * (v @ axis)
    n = np.linalg.norm(v)
    return v / n if n > 1e-6 else None


class Retarget:
    def __init__(self, ctx, width=None, arm_scale=None):
        self.ctx = ctx
        r = self.r = ctx.r
        self.width = width            # minimum lateral ankle offset from the centre line (m), None = mocap
        # character references
        self.ank_h = {s: float(r.p['Foot.' + s][1]) for s in 'LR'}
        fy = np.mean([r.p['Foot.L'][1], r.p['Foot.R'][1]])
        self.hip_above_ank = float(r.p['Hips'][1] - fy)
        self.foot_pts = {}
        for s in 'LR':
            f = r.foot[s]
            ank = r.p['Foot.' + s]
            Rf = r.R['Foot.' + s]
            # heel / ball / tip relative to the ankle, in the foot's local frame
            self.foot_pts[s] = np.array([Rf.T @ (f['heel'] - ank), Rf.T @ (f['ball'] - ank), Rf.T @ (f['tip'] - ank)])
        self.sh = {s: r.p['UpperArm.' + s].copy() for s in 'LR'}

    # ------------------------------------------------------------------
    def frame(self, seg, t):
        """one output frame (dict) from source time t"""
        tk = seg.tk
        I = tk.idx
        r = self.r
        s = r.leg_len / tk.leg
        k = r.arm_len / tk.arm
        G, P = tk.sample(t)
        Rh = seg.Rh
        X = lambda p: seg.X(p, t)
        W = {c: Rh @ G[I[c]] @ tk.G_T[I[c]].T for _, c in CHAIN}
        out = {'t': t}
        M = {}
        prev = np.eye(3)
        for key, c in CHAIN:
            M[key] = prev.T @ W[c]
            prev = W[c]
        out['M'] = M
        out['W'] = W
        # hips
        ph = X(P[I['Hips']])
        hip_above_T = tk.P_T[I['Hips']][1] - tk.P_T[I['LeftFoot']][1]
        ank_flat = 0.5 * (seg.flat['L']['ank'] + seg.flat['R']['ank'])
        hy = np.mean(list(self.ank_h.values())) + self.hip_above_ank + s * (ph[1] - ank_flat - hip_above_T)
        out['hips'] = np.array([ph[0] * s, hy - r.p['Hips'][1], ph[2] * s])
        out['hips_raw_xz'] = np.array([ph[0], ph[2]]) * s
        # feet
        for sd, S in SIDES.items():
            ank = X(P[I[S + 'Foot']]); ball = X(P[I[S + 'ToeBase']]); tip = X(tk.tip_at(S, t))
            fl = seg.flat[sd]
            fdir = nrm(ball - ank)
            up = nrm(Rh @ G[I[S + 'Foot']] @ seg.foot_up[sd])
            lat = nrm(np.cross(up, fdir))
            Rc = rot(lat, -fl['pitch'])            # undo the flat-stance pitch of the ankle->ball line
            f2 = Rc @ fdir; u2 = Rc @ up
            Fr = frame(r.foot[sd]['dir'], UP)
            Ft = frame(f2, u2)
            frot = Ft @ Fr.T @ r.R['Foot.' + sd]
            # clearance of the mocap foot above its flat contact
            clr = min(ank[1] - fl['ank'], ball[1] - fl['ball'], tip[1] - fl['tip'])
            clr = max(0.0, clr)
            clr = clr - 0.018 * (1 - smoothstep(0.0, 0.045, clr))   # dead zone: planted feet stay down
            clr = max(0.0, clr) * s
            rel = (frot @ r.R['Foot.' + sd].T @ r.R['Foot.' + sd] @ self.foot_pts[sd].T).T   # world offsets of heel/ball/tip
            lowest = rel[:, 1].min()
            pos = np.array([ank[0] * s, clr - lowest, ank[2] * s])
            # pitch of the char foot (heel up < 0)
            fwd_c = frot @ r.R['Foot.' + sd].T @ r.foot[sd]['dir']
            pitch = np.arctan2(fwd_c[1], np.linalg.norm(fwd_c[[0, 2]]))
            toe = max(0.0, -pitch) * (1 - smoothstep(0.01, 0.05, clr))
            out['foot.' + sd] = dict(pos=pos, rot=frot)
            out['toe.' + sd] = toe
            out['clr.' + sd] = clr
            fi = int(np.clip(round(t * FPS_SRC), 0, tk.n - 1))
            out['still.' + sd] = float(seg.still[sd][fi])
            out['ankle_m.' + sd] = ank
            # knee pole
            hip = X(P[I[S + 'UpLeg']]); knee = X(P[I[S + 'Leg']])
            pole = _perp(knee - hip, nrm(ank - hip))
            out['knee.' + sd] = pole if pole is not None else f2
        # arms (chest space)
        Wuc = W['Spine1']
        sp1 = X(P[I['Spine1']])
        for sd, S in SIDES.items():
            sh_T = tk.P_T[I[S + 'Arm']] - tk.P_T[I['Spine1']]
            hand = X(P[I[S + 'Hand']]); elb = X(P[I[S + 'ForeArm']]); shp = X(P[I[S + 'Arm']])
            rel = Wuc.T @ (hand - sp1) - sh_T
            pole = _perp(elb - shp, nrm(hand - shp))
            pole = Wuc.T @ pole if pole is not None else None
            sg = 1 if sd == 'L' else -1
            Gref = rot([0, 0, 1], -sg * np.pi / 2) @ tk.G_T[I[S + 'Hand']]
            Wh = Wuc.T @ Rh @ G[I[S + 'Hand']] @ Gref.T
            Gref_fa = rot([0, 0, 1], -sg * np.pi / 2) @ tk.G_T[I[S + 'ForeArm']]
            Wf = Wuc.T @ Rh @ G[I[S + 'ForeArm']] @ Gref_fa.T
            out['hand.' + sd] = dict(rel=rel * k, W=Wh, Wf=Wf, pole=pole)
        return out

    # ------------------------------------------------------------------
    def frames(self, seg, times):
        return [self.frame(seg, t) for t in times]


# ---------------------------------------------------------------------- post-processing
def lerp_rot(A, B, u):
    return slerp_m(A, B, u)


def loopify(frames, keys_pos=('hips',), blend=None):
    """Distribute the end-to-start mismatch over the cycle (frames[-1] is made equal to frames[0])."""
    n = len(frames) - 1
    for i, f in enumerate(frames):
        u = i / n
        # rotations
        for key in f['M']:
            D = frames[0]['M'][key] @ frames[-1]['M'][key].T     # end -> start correction
            f['M'][key] = slerp_m(np.eye(3), D, u) @ f['M'][key]
        for kp in keys_pos:
            d = frames[0][kp] - frames[-1][kp]
            f[kp] = f[kp] + d * u
        for sd in 'LR':
            F = f['foot.' + sd]
            d = frames[0]['foot.' + sd]['pos'] - frames[-1]['foot.' + sd]['pos']
            D = frames[0]['foot.' + sd]['rot'] @ frames[-1]['foot.' + sd]['rot'].T
            f['foot.' + sd] = dict(pos=F['pos'] + d * u, rot=slerp_m(np.eye(3), D, u) @ F['rot'])
            f['toe.' + sd] = f['toe.' + sd] + (frames[0]['toe.' + sd] - frames[-1]['toe.' + sd]) * u
            h = f['hand.' + sd]
            h0, h1 = frames[0]['hand.' + sd], frames[-1]['hand.' + sd]
            h['rel'] = h['rel'] + (h0['rel'] - h1['rel']) * u
            h['W'] = slerp_m(np.eye(3), h0['W'] @ h1['W'].T, u) @ h['W']
            h['Wf'] = slerp_m(np.eye(3), h0['Wf'] @ h1['Wf'].T, u) @ h['Wf']
    return frames


def fix_contacts(rt, frames, fps, speed, loop, thr=0.015, side_list='LR'):
    """Pin planted feet: during contact the pivot (heel or ball, whichever is lower) keeps a fixed position in
    the world, which in the in-place clip frame means moving back along -Z at `speed`."""
    n = len(frames)
    m = n - 1 if loop else n
    for sd in side_list:
        pts = rt.foot_pts[sd]
        Rr = rt.r.R['Foot.' + sd]
        heel = np.zeros((m, 3)); ball = np.zeros((m, 3)); wheel = np.zeros(m); con = np.zeros(m, bool)
        for i in range(m):
            F = frames[i]['foot.' + sd]
            rel = (F['rot'] @ Rr.T @ Rr @ pts.T).T
            heel[i] = F['pos'] + rel[0]; ball[i] = F['pos'] + rel[1]
            dz = speed * i / fps
            heel[i][2] += dz; ball[i][2] += dz       # to world
            con[i] = (frames[i]['clr.' + sd] < thr) or (frames[i]['clr.' + sd] < 2.5 * thr and frames[i].get('still.' + sd, 9) < 0.3)
            wheel[i] = smoothstep(-0.02, 0.02, ball[i][1] - heel[i][1])   # 1 = heel is the lower point
        # contact intervals (cyclic for loops)
        idx = np.arange(m)
        if loop and con.all():
            runs = [list(idx)]
        else:
            runs = []
            if loop:
                start = int(np.argmin(con)) if not con.all() else 0   # begin scanning at a non-contact frame
                order = [(start + j) % m for j in range(m)]
            else:
                order = list(idx)
            cur = []
            for i in order:
                if con[i]:
                    cur.append(i)
                elif cur:
                    runs.append(cur); cur = []
            if cur:
                runs.append(cur)
        corr = np.zeros((m, 3)); wsum = np.zeros(m)
        for run in runs:
            if len(run) < 2:
                continue
            # unwrap world z across the loop seam
            off = np.zeros(len(run))
            for j in range(1, len(run)):
                off[j] = off[j - 1] + (speed * m / fps if run[j] < run[j - 1] else 0.0)
            H = np.array([heel[i] for i in run]); B = np.array([ball[i] for i in run])
            H[:, 2] += off; B[:, 2] += off
            wh = np.array([wheel[i] for i in run])
            Ht = (H * wh[:, None]).sum(0) / max(wh.sum(), 1e-6) if wh.sum() > 0.5 else None
            Bt = (B * (1 - wh)[:, None]).sum(0) / max((1 - wh).sum(), 1e-6) if (1 - wh).sum() > 0.5 else None
            for j, i in enumerate(run):
                c = np.zeros(3); w = 0.0
                if Ht is not None:
                    c += wh[j] * (Ht - H[j]); w += wh[j]
                if Bt is not None:
                    c += (1 - wh[j]) * (Bt - B[j]); w += 1 - wh[j]
                c[1] = 0
                corr[i] = c / max(w, 1e-6) if w > 0 else 0
                wsum[i] = 1.0
            # fade the correction out over 4 frames on both sides of the run
            for side_, ref in ((-1, run[0]), (1, run[-1])):
                for q in range(1, 5):
                    i = ref + side_ * q
                    if loop:
                        i %= m
                    elif i < 0 or i >= m:
                        continue
                    if con[i]:
                        continue
                    w = 1 - q / 5.0
                    if wsum[i] < w:
                        corr[i] = corr[ref] * w; wsum[i] = w
        for i in range(m):
            frames[i]['foot.' + sd]['pos'] = frames[i]['foot.' + sd]['pos'] + corr[i]
        if loop:
            frames[-1]['foot.' + sd] = dict(pos=frames[0]['foot.' + sd]['pos'].copy(), rot=frames[0]['foot.' + sd]['rot'])
    return frames


def widen(frames, width, sides='LR'):
    """keep each ankle at least `width` from the centre line (adds a constant offset per side)"""
    for sd in sides:
        sg = 1 if sd == 'L' else -1
        xs = np.array([f['foot.' + sd]['pos'][0] * sg for f in frames])
        add = max(0.0, width - float(np.mean(xs)))
        for f in frames:
            f['foot.' + sd]['pos'] = f['foot.' + sd]['pos'] + np.array([sg * add, 0, 0])
    return frames


def smooth_track(frames, key, passes=2, loop=False):
    """light binomial smoothing of a vector channel"""
    a = np.array([f[key] for f in frames])
    for _ in range(passes):
        if loop:
            b = a[:-1]
            b = (np.roll(b, 1, 0) + 2 * b + np.roll(b, -1, 0)) / 4
            a = np.vstack([b, b[:1]])
        else:
            a[1:-1] = (a[:-2] + 2 * a[1:-1] + a[2:]) / 4
    for f, v in zip(frames, a):
        f[key] = v
    return frames
