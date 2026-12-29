"""Pose solver: a high-level pose spec -> local joint rotations (+ Hips translation) for one character.

Spec (all in character space: +Y up, +Z forward, +X = character's left; angles in radians):
  hips      : vec3 offset of the Hips joint from rest
  hips_rot  : 3x3 world-space delta for the pelvis (applied about the Hips joint)
  spine, chest, upper, neck, head : 3x3 world-space deltas, accumulated down the chain
  look      : 0..1, counter-rotate the head toward the original gaze (keeps eyes level)
  foot.L/R  : dict(pos=ankle target, rot=3x3 global foot rotation)  (None -> keep rest relative to Root)
  toe.L/R   : toe bend angle (positive = toes bend up relative to foot)
  knee.L/R  : pole hint vector (direction the knee should point)
  hand.L/R  : dict(pos=wrist target, rot=3x3 global hand rotation)
  elbow.L/R : pole hint vector
  clav.L/R  : 3x3 world delta for the Shoulder (clavicle) joint; 'auto' default
"""
import numpy as np
from skel import rot, align, frame, mat_log, rot_angle
from rig import M
from skel import slerp_m

CHAIN = ['Spine', 'Chest', 'UpperChest', 'Neck', 'Head']
KEYS = {'Spine': 'spine', 'Chest': 'chest', 'UpperChest': 'upper', 'Neck': 'neck', 'Head': 'head'}
EYE = np.eye(3)


def _perp(v, axis):
    v = v - axis * (v @ axis)
    n = np.linalg.norm(v)
    return v / n if n > 1e-9 else None


SLIDE_MIN = 0.14     # m: closest the off hand slides toward the main hand on a shaft

class Solver:
    def __init__(self, rig):
        self.rig = rig
        sk = rig.sk
        self.sk = sk
        self.I = sk.idx
        self.n = len(sk.names)
        # rest bend planes / pole directions
        self.rest_pole = {}
        for s in 'LR':
            for (a, b, c), default in [(('UpperArm.', 'LowerArm.', 'Hand.'), np.array([0.3 * (1 if s == 'L' else -1), -0.3, -1.0])),
                                       (('UpperLeg.', 'LowerLeg.', 'Foot.'), np.array([0.0, 0.0, 1.0]))]:
                pa, pb, pc = rig.p[a + s], rig.p[b + s], rig.p[c + s]
                line = (pc - pa) / np.linalg.norm(pc - pa)
                off = _perp(pb - pa, line)
                bend = np.degrees(np.arccos(np.clip(((pb - pa) / np.linalg.norm(pb - pa)) @ ((pc - pb) / np.linalg.norm(pc - pb)), -1, 1)))
                if off is None or bend < 2:
                    off = _perp(default, line)
                self.rest_pole[a + s] = off
        self.errors = []
        self.aim_weight = 0.85
        self.inward_thr = {}
        for sd in 'LR':
            a, b, c = rig.p['UpperArm.' + sd], rig.p['LowerArm.' + sd], rig.p['Hand.' + sd]
            line = (c - a) / np.linalg.norm(c - a)
            pd = _perp(b - a, line)
            side = 1 if sd == 'L' else -1
            rin = -(pd @ np.array([side, 0, 0])) if pd is not None else 0.0
            self.inward_thr[sd] = max(0.35, rin + 0.15)
        self.max_bend = 55.0

    # ------------------------------------------------------------------
    def two_bone(self, upper, lower, tip, root_pos, target, pole, G):
        """Solve upper/lower global rotations. G: dict of current globals for parents (rest-based)."""
        rig = self.rig
        I = self.I
        la, lb = np.linalg.norm(rig.p[lower] - rig.p[upper]), np.linalg.norm(rig.p[tip] - rig.p[lower])
        d = target - root_pos
        dist = np.linalg.norm(d)
        err = 0.0
        maxd = (la + lb) * 0.9995
        mind = abs(la - lb) + 1e-3
        if dist > maxd:
            err = dist - maxd
            d = d / dist * maxd; dist = maxd
        if dist < mind:
            err = mind - dist
            d = d / max(dist, 1e-9) * mind; dist = mind
        line = d / dist
        pn = _perp(pole, line)
        if pn is None:
            pn = _perp(np.array([0, 0, 1.0]), line)
        # angle at root between line and upper bone
        cosA = np.clip((la * la + dist * dist - lb * lb) / (2 * la * dist), -1, 1)
        A = np.arccos(cosA)
        u_dir = line * np.cos(A) + pn * np.sin(A)
        elbow = root_pos + u_dir * la
        l_dir = (root_pos + d - elbow); l_dir /= np.linalg.norm(l_dir)
        # rest frames
        ru = rig.p[lower] - rig.p[upper]; ru /= np.linalg.norm(ru)
        rl = rig.p[tip] - rig.p[lower]; rl /= np.linalg.norm(rl)
        rline = rig.p[tip] - rig.p[upper]; rline /= np.linalg.norm(rline)
        rn = np.cross(rline, self.rest_pole[upper]); rn /= np.linalg.norm(rn)
        nn = np.cross(line, pn); nn /= np.linalg.norm(nn)

        def F(v, n):
            v = v / np.linalg.norm(v)
            n = n - v * (v @ n); n /= np.linalg.norm(n)
            return np.column_stack([v, n, np.cross(v, n)])
        Gu = F(u_dir, nn) @ F(ru, rn).T @ rig.R[upper]
        Gl = F(l_dir, nn) @ F(rl, rn).T @ rig.R[lower]
        return Gu, Gl, elbow, err

    # ------------------------------------------------------------------
    def solve(self, spec):
        rig = self.rig
        I = self.I
        sk = self.sk
        G = {}   # global rotations
        Pp = {}  # global positions
        hips_off = np.asarray(spec.get('hips', np.zeros(3)), float)
        D = spec.get('hips_rot', EYE)
        G['Root'] = rig.R['Root']; Pp['Root'] = rig.p['Root']
        G['Hips'] = D @ rig.R['Hips']; Pp['Hips'] = rig.p['Hips'] + hips_off
        hipsD = D
        acc = D
        accs = {}
        for j in CHAIN:
            d = spec.get(KEYS[j], EYE)
            if j == 'Head' and spec.get('look', 0) > 0:
                # counter-rotate toward the original gaze
                inv = acc.T
                d = d @ _slerp_to(EYE, inv, spec['look'])
            acc = acc @ d
            accs[j] = acc
            par = sk.names[sk.parent[I[j]]]
            G[j] = acc @ rig.R[j]
            Pp[j] = Pp[par] + G[par] @ rig.R[par].T @ (rig.p[j] - rig.p[par])
        ucD = accs['UpperChest']
        self.ucD = ucD
        # legs
        errs = {}
        for s in 'LR':
            up, lo, ft, to = 'UpperLeg.' + s, 'LowerLeg.' + s, 'Foot.' + s, 'Toes.' + s
            root = Pp['Hips'] + G['Hips'] @ rig.R['Hips'].T @ (rig.p[up] - rig.p['Hips'])
            f = spec.get('foot.' + s)
            if f is None:
                tgt, frot = rig.p[ft].copy(), rig.R[ft]
            else:
                tgt, frot = np.asarray(f['pos'], float), f.get('rot', rig.R[ft])
            pole = spec.get('knee.' + s)
            if pole is None:
                pole = frot @ rig.R[ft].T @ self.rest_pole[up]
            Gu, Gl, knee, err = self.two_bone(up, lo, ft, root, tgt, pole, G)
            G[up] = Gu; G[lo] = Gl; G[ft] = frot
            Pp[up] = root; Pp[lo] = knee
            Pp[ft] = knee + Gl @ rig.R[lo].T @ (rig.p[ft] - rig.p[lo])
            tb = spec.get('toe.' + s, 0.0)
            # toe bend about the foot's lateral axis (character-space X carried by the foot)
            lat = frot @ rig.R[ft].T @ np.array([1.0, 0, 0])
            G[to] = rot(lat, -tb) @ frot @ rig.R[ft].T @ rig.R[to]
            Pp[to] = Pp[ft] + frot @ rig.R[ft].T @ (rig.p[to] - rig.p[ft])
            errs['leg' + s] = err
        # arms (R first: the L hand may be bound to the R-hand prop)
        self.Pc = Pp['UpperChest']
        hand_t = {}
        hR = spec.get('hand.R')
        if spec.get('hand.L') == 'carry' and isinstance(hR, dict) and hR.get('rot') is not None and spec.get('roll_search', True):
            # two hands on one prop: search the roll about the prop axis that suits both wrists
            base = hR['rot'] if hR.get('space', 'chest') != 'chest' else ucD @ hR['rot']
            axis_w = base @ rig.prop['R']['axis']
            saved = dict(getattr(self, 'prev_phi', {}))
            prev_roll = getattr(self, 'prev_roll', None)
            best = None
            for roll in range(-90, 91, 15):
                self.prev_phi = dict(saved)
                G2, P2, e2, h2 = dict(G), dict(Pp), dict(errs), {}
                ro = rot(axis_w, np.radians(roll)) @ base
                wr, er = self._arm('R', spec, G2, P2, h2, ucD, e2, ro)
                wl, el = self._arm('L', spec, G2, P2, h2, ucD, e2)
                c = wr + wl + 1.5 * max(0, wl - 50) + 1.5 * max(0, wr - 50) + 300 * (er + el) + 0.08 * abs(roll)
                if prev_roll is not None:
                    c += 0.2 * abs(roll - prev_roll)
                if best is None or c < best[0]:
                    best = (c, roll, G2, P2, e2, dict(self.prev_phi))
            _, roll, G2, P2, e2, pp = best
            G.update(G2); Pp.update(P2); errs.update(e2)
            self.prev_phi = pp
            self.prev_roll = roll
        else:
            for s in 'RL':
                self._arm(s, spec, G, Pp, hand_t, ucD, errs)
        self.last_err = errs
        self.G, self.P = G, Pp
        return self.locals(G, Pp)

    def _arm(self, s, spec, G, Pp, hand_t, ucD, errs, rot_override=None):
        rig = self.rig
        sh, up, lo, hd = 'Shoulder.' + s, 'UpperArm.' + s, 'LowerArm.' + s, 'Hand.' + s
        h = spec.get('hand.' + s)
        cl = spec.get('clav.' + s, None)
        sh_pos = Pp['UpperChest'] + G['UpperChest'] @ rig.R['UpperChest'].T @ (rig.p[sh] - rig.p['UpperChest'])
        if h is None:
            tgt = ucD @ (rig.p[hd] - rig.p['UpperChest']) + Pp['UpperChest']
            hrot = ucD @ rig.R[hd]
        elif h == 'carry' or (isinstance(h, dict) and 'shaft' in h):
            tR, rR = hand_t['R']
            if h == 'carry':
                off, rr = rig.carry_L
                tgt = tR + rR @ off; hrot = rR @ rr
            else:
                pr = rig.prop['R']
                aim = rR @ pr['axis']
                edge = h.get('edge', ucD @ np.array([0, 0, 1.0]))
                if h.get('flip'):
                    aim = -aim
                hrot0 = rig.offhand_rot_for(aim, edge)
                off = hrot0 @ (M @ pr['grip'])
                t0 = float(h['shaft'])
                tgt = tR + rR @ (pr['grip'] + pr['axis'] * t0) - off
                # the off hand slides along the shaft when its keyed grip point is out of reach (short arms,
                # wide swings): nearest reachable point, never closer than SLIDE_MIN to the other hand
                sh_r = Pp['UpperChest'] + ucD @ (rig.p[up] - rig.p['UpperChest'])
                reach = sum(rig.arm[s]) * 0.985
                if h.get('slide', True) and abs(t0) > 1e-3 and np.linalg.norm(tgt - sh_r) > reach:
                    sg = 1.0 if t0 > 0 else -1.0
                    lim = (pr['hi'] if sg > 0 else -pr['lo']) - 0.06
                    ts = np.concatenate([np.linspace(t0, sg * SLIDE_MIN, 25),
                                         np.linspace(t0, sg * max(abs(t0), min(lim, abs(t0) + 0.3)), 13)])
                    pts = tR + (rR @ (pr['grip'][:, None] + pr['axis'][:, None] * ts[None, :])).T - off
                    dist = np.linalg.norm(pts - sh_r, axis=1)
                    ok = dist <= reach
                    k = int(np.argmin(np.where(ok, np.abs(ts - t0), np.inf))) if ok.any() else int(np.argmin(dist))
                    tgt = pts[k]
                hrot = ('free', aim, M @ pr['axis'])
                w = h.get('w', 1.0)
                if w < 0.9999 and h.get('free') is not None:
                    f = h['free']
                    ft = Pp['UpperChest'] + ucD @ (np.asarray(f['pos'], float) - rig.p['UpperChest'])
                    if f.get('rot') is not None:
                        fr = ucD @ f['rot']
                    else:
                        fr = align(ucD @ rig.R[hd] @ rig.prop['L']['axis'], ucD @ f['aim']) @ ucD @ rig.R[hd]
                    tgt = ft * (1 - w) + tgt * w
                    hrot = slerp_m(fr, hrot0, w) if w < 0.6 else hrot
        else:
            tgt = np.asarray(h['pos'], float); hrot = h.get('rot')
            aim = h.get('aim')
            if h.get('space', 'chest') == 'chest':
                tgt = Pp['UpperChest'] + ucD @ (tgt - rig.p['UpperChest'])
                if hrot is not None:
                    hrot = ucD @ hrot
                if aim is not None:
                    aim = ucD @ aim
            if hrot is None:
                hrot = ('free', aim / np.linalg.norm(aim), rig.prop[s]['axis'])
        if rot_override is not None and s == 'R':
            hrot = rot_override
        hand_t[s] = (tgt, hrot)
        if cl is None:
            # automatic clavicle: elevate when the hand is high, protract when far forward
            rest_up = ucD @ (rig.p[up] - rig.p['UpperChest']) + Pp['UpperChest']
            rel = ucD.T @ (tgt - rest_up)
            L = sum(rig.arm[s])
            r0 = rig.p[hd] - rig.p[up]
            elev = (np.clip((rel[1] + 0.1 * L) / L, 0, 1.2) - np.clip((r0[1] + 0.1 * L) / L, 0, 1.2)) * np.radians(22)
            prot = (np.clip(rel[2] / L, 0, 1) - np.clip(r0[2] / L, 0, 1)) * np.radians(12)
            side = 1 if s == 'L' else -1
            cl = ucD @ rot([0, 0, 1], side * elev) @ rot([0, 1, 0], -side * prot) @ ucD.T
        G[sh] = cl @ G['UpperChest'] @ rig.R['UpperChest'].T @ rig.R[sh]
        Pp[sh] = sh_pos
        root = sh_pos + G[sh] @ rig.R[sh].T @ (rig.p[up] - rig.p[sh])
        pole = spec.get('elbow.' + s)
        if pole is None:
            pole = ucD @ self.rest_pole[up]
        share = spec.get('twist_share', 0.65)
        Gu, Gl, elbow, err, phi, hrot = self.arm_swivel(s, up, lo, hd, root, tgt, hrot, pole, share, G,
                                                         spec.get('swivel_free', True))
        hand_t[s] = (tgt, hrot)
        G[up] = Gu; G[lo] = Gl; G[hd] = hrot
        Pp[up] = root; Pp[lo] = elbow
        Pp[hd] = elbow + Gl @ rig.R[lo].T @ (rig.p[hd] - rig.p[lo])
        errs['arm' + s] = err
        # wrist bend check
        rel = (Gl @ rig.R[lo].T @ rig.R[hd]).T @ hrot
        errs['wrist' + s] = np.degrees(rot_angle(rel))
        return errs['wrist' + s], err

    def reset(self):
        self.prev_phi = {}
        self.prev_roll = None

    def arm_eval(self, up, lo, hd, root, tgt, hrot, pole, share, G):
        rig = self.rig
        Gu, Gl, elbow, err = self.two_bone(up, lo, hd, root, tgt, pole, G)
        fa = Gl @ rig.R[lo].T @ (rig.p[hd] - rig.p[lo]); fa /= np.linalg.norm(fa)
        lim = np.radians(100)
        if isinstance(hrot, tuple):
            # free roll: only the prop axis is constrained; pronate the forearm to bring it closest
            _, aim, a_loc = hrot
            Rn = Gl @ rig.R[lo].T @ rig.R[hd]
            b0 = Rn @ a_loc
            bp = b0 - fa * (b0 @ fa); ap = aim - fa * (aim @ fa)
            if np.linalg.norm(bp) > 1e-6 and np.linalg.norm(ap) > 1e-6:
                tau = np.arctan2(np.cross(bp, ap) @ fa, bp @ ap)
            else:
                tau = 0.0
            tau = float(np.clip(tau, -lim, lim))
            Rt = rot(fa, tau)
            Gl = Rt @ Gl
            Rn = Rt @ Rn
            b = Rn @ a_loc
            res = np.degrees(np.arccos(np.clip(b @ aim, -1, 1)))
            # bend the wrist toward the requested aim, but only as far as a wrist can go
            ang = min(res * self.aim_weight, self.max_bend)
            A = align(b, aim)
            Hr = (slerp_m(np.eye(3), A, ang / res) if res > 1e-6 else np.eye(3)) @ Rn
            return Gu, Gl, elbow, err, res, np.degrees(abs(tau)), Hr
        Wr = hrot @ (Gl @ rig.R[lo].T @ rig.R[hd]).T
        tw = _twist_angle(Wr, fa)
        twc = np.clip(tw * share, -lim, lim)
        Gl = rot(fa, twc) @ Gl
        res = np.degrees(rot_angle((Gl @ rig.R[lo].T @ rig.R[hd]).T @ hrot))
        return Gu, Gl, elbow, err, res, np.degrees(abs(twc)), hrot

    def arm_swivel(self, s, up, lo, hd, root, tgt, hrot, pole, share, G, free=True):
        """Pick the elbow swivel (rotation of the pole about the shoulder-wrist line) that keeps the wrist natural."""
        if not hasattr(self, 'prev_phi'):
            self.prev_phi = {}
        line = tgt - root
        line = line / max(np.linalg.norm(line), 1e-9)
        p0 = _perp(np.asarray(pole, float), line)
        if p0 is None:
            p0 = _perp(np.array([0, 0, 1.0]), line)
        if not free:
            Gu, Gl, elbow, err, res, tw, Hr = self.arm_eval(up, lo, hd, root, tgt, hrot, p0, share, G)
            return Gu, Gl, elbow, err, 0.0, Hr
        prev = self.prev_phi.get(s)
        # never let the elbow point up/inward into the torso: penalise poles toward the body centre-line
        side = 1 if s == 'L' else -1
        out_dir = self.ucD @ np.array([side, 0.0, 0.0])

        def cost(phi):
            p = rot(line, np.radians(phi)) @ p0
            r = self.arm_eval(up, lo, hd, root, tgt, hrot, p, share, G)
            res, tw = r[4], r[5]
            c = res + 2.5 * max(0.0, res - 45) + 0.18 * abs(phi) + 0.05 * tw
            if prev is not None:
                d = abs((phi - prev + 180) % 360 - 180)
                c += 0.25 * d
            # elbow must not point in toward the body centre-line
            pd = _perp(r[2] - root, line)
            if pd is not None:
                inward = -(pd @ out_dir)
                thr = self.inward_thr[s]
                if inward > thr:
                    c += 120 * (inward - thr)
            return c, r
        best = None
        for phi in range(-150, 151, 15):
            c, r = cost(phi)
            if best is None or c < best[0]:
                best = (c, phi, r)
        for step in (5, 2):
            c0, phi0, _ = best
            for phi in (phi0 - step, phi0 + step):
                c, r = cost(phi)
                if c < best[0]:
                    best = (c, phi, r)
        c, phi, (Gu, Gl, elbow, err, res, tw, Hr) = best
        self.prev_phi[s] = phi
        self.last_res = getattr(self, 'last_res', {})
        self.last_res[s] = (res, tw, phi)
        return Gu, Gl, elbow, err, phi, Hr

    def locals(self, G, Pp):
        sk = self.sk
        rig = self.rig
        lr = np.zeros((self.n, 3, 3)); lt = sk.lt.copy()
        for name, i in self.I.items():
            p = sk.parent[i]
            if p < 0:
                lr[i] = G[name]
            else:
                lr[i] = G[sk.names[p]].T @ G[name]
        lt[self.I['Hips']] = Pp['Hips'] - rig.p['Root']
        return lr, lt


def _slerp_to(a, b, t):
    from skel import slerp_m
    return slerp_m(a, b, t)


def _twist_angle(R, axis):
    """Twist angle of rotation R about axis (swing-twist decomposition)."""
    from skel import m2q
    q = m2q(R)
    v = q[:3]
    p = axis * (v @ axis)
    tw = np.array([p[0], p[1], p[2], q[3]])
    n = np.linalg.norm(tw)
    if n < 1e-9:
        return 0.0
    tw /= n
    ang = 2 * np.arctan2(np.linalg.norm(tw[:3]), tw[3])
    if tw[:3] @ axis < 0:
        ang = -ang
    if ang > np.pi:
        ang -= 2 * np.pi
    if ang < -np.pi:
        ang += 2 * np.pi
    return ang
