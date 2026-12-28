"""Mounts and herd animals: new clips (Gallop/Death/Rear, camel Trot, herd Graze), LODs, Camel RiderSocket, manifest.
python mounts.py lod|build|ship|manifest [Name,..]
Rigs (Frontier/Workflows/animals.py): identity rest rotations, legs = root -> Knee -> Ankle (fetlock) -> Hoof, +Z forward.
Leg swings are solved in the sagittal plane with the closed-form 2-link IK used by the original rig script."""
import sys, os, json, copy, re
import numpy as np
from glb import Glb
from skel import q2m, m2q
from common import *

FPS = 30
STAGE = TMP / 'stage'
LOD = TMP / 'lod'
MOUNTS = {  # seat (m), speeds (m/s) from core/defs.gd
    'Destrier': dict(seat=1.69, walk=1.7, trot=4.0, gallop=10.0),
    'Courser': dict(seat=1.65, walk=1.8, trot=4.5, gallop=12.0),
    'Camel': dict(seat=2.05, walk=1.6, trot=4.2, gallop=10.5),
}
HERDS = ['Ox', 'Sheep', 'Goat']
LEGS = ['Fore_L', 'Fore_R', 'Hind_L', 'Hind_R']
CAMEL_SOCKET = np.array([0.0, 2.05, 0.15])   # saddle seat between the pommel and the cantle


def Rx(a):
    c, s = np.cos(a), np.sin(a)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])


def Ry(a):
    c, s = np.cos(a), np.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def Rz(a):
    c, s = np.cos(a), np.sin(a)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def sstep(x):
    x = np.clip(x, 0, 1)
    return x * x * (3 - 2 * x)


D = np.pi / 180


class Beast:
    def __init__(self, name):
        self.name = name
        self.src = g = Glb(ANIMAL_SRC / f'{name}.glb')
        G = g.g
        sk = G['skins'][0]
        self.jnodes = list(sk['joints'])
        self.names = [G['nodes'][j]['name'] for j in self.jnodes]
        if name == 'Camel' and 'RiderSocket' not in self.names:
            self.names.append('RiderSocket')
        nj = len(self.names)
        self.idx = {n: i for i, n in enumerate(self.names)}
        node2j = {j: i for i, j in enumerate(self.jnodes)}
        self.parent = [-1] * nj
        self.t0 = np.zeros((nj, 3))
        for i, j in enumerate(self.jnodes):
            self.t0[i] = G['nodes'][j].get('translation', [0, 0, 0])
            for ch in G['nodes'][j].get('children', []):
                if ch in node2j:
                    self.parent[node2j[ch]] = i
        if name == 'Camel' and len(self.jnodes) < nj:
            b = self.idx['Back']
            self.parent[nj - 1] = b
        self.order = sorted(range(nj), key=self.depth)
        Rw, Pw = self.fk(np.tile(np.eye(3), (nj, 1, 1)), self.t0.copy())
        if name == 'Camel' and len(self.jnodes) < nj:
            self.t0[nj - 1] = CAMEL_SOCKET - Pw[self.idx['Back']]
            Rw, Pw = self.fk(np.tile(np.eye(3), (nj, 1, 1)), self.t0.copy())
        self.rest = Pw
        self.mesh = None

    def depth(self, i):
        d = 0
        while self.parent[i] >= 0:
            i = self.parent[i]; d += 1
        return d

    def fk(self, lr, lt):
        nj = len(self.names)
        Rw = np.zeros((nj, 3, 3)); Pw = np.zeros((nj, 3))
        for i in self.order:
            p = self.parent[i]
            if p < 0:
                Rw[i] = lr[i]; Pw[i] = lt[i]
            else:
                Rw[i] = Rw[p] @ lr[i]; Pw[i] = Pw[p] + Rw[p] @ lt[i]
        return Rw, Pw

    def load_mesh(self, path=None):
        g = Glb(path or (LOD / f'{self.name}_main.glb'))
        G = g.g
        sk = G['skins'][0]
        dn = [G['nodes'][j]['name'] for j in sk['joints']]
        rm = np.array([self.idx[n] for n in dn])
        P, J, W, T = [], [], [], []
        off = 0
        for p in G['meshes'][0]['primitives']:
            a = p['attributes']
            P.append(g.accessor(a['POSITION'])); J.append(rm[g.accessor(a['JOINTS_0']).astype(int)])
            W.append(g.accessor(a['WEIGHTS_0'])); T.append(g.accessor(p['indices']).reshape(-1, 3) + off)
            off += len(P[-1])
        self.mesh = dict(P=np.concatenate(P).astype(float), J=np.concatenate(J), W=np.concatenate(W).astype(float),
                         T=np.concatenate(T))
        return self.mesh

    def skin(self, lr, lt):
        Rw, Pw = self.fk(lr, lt)
        m = self.mesh
        out = np.zeros_like(m['P'])
        for c in range(4):
            j = m['J'][:, c]
            # rest rotations are identity: M_j(v) = Rw_j (v - rest_j) + Pw_j
            out += m['W'][:, c:c + 1] * (np.einsum('nij,nj->ni', Rw[j], m['P'] - self.rest[j]) + Pw[j])
        return out

    # ------------------------------------------------------------------ leg IK
    def leg_ik(self, lr, lt, leg, hoof_target, flex=0.0):
        """Place the hoof joint at hoof_target (world) by rotating leg root/knee about X; the pastern keeps its
        world orientation (+flex: fetlock curl)."""
        i0, i1, i2, i3 = (self.idx[k] for k in (leg, 'Knee_' + leg, 'Ankle_' + leg, 'Hoof_' + leg))
        a, b, c, h = self.rest[i0], self.rest[i1], self.rest[i2], self.rest[i3]
        lr[i0] = lr[i1] = lr[i2] = np.eye(3)
        Rw, Pw = self.fk(lr, lt)
        par = self.parent[i0]
        Rp = Rw[par]
        # world pitch of the parent (rotation about X)
        fz = Rp @ np.array([0, 0, 1.0])
        ppitch = np.arctan2(-fz[1], fz[2])   # rotation about +X that maps +Z to fz (+ = nose down)
        target_ankle = hoof_target + Rx(flex * 0.0) @ (c - h)
        v = Rp.T @ (target_ankle - Pw[i0])
        dy, dz = v[1], v[2]
        l = np.linalg.norm((a - b)[1:]); m2 = np.linalg.norm((c - b)[1:])
        fore = leg.startswith('Fore')
        cosb = np.clip((dy * dy + dz * dz - l * l - m2 * m2) / (2 * l * m2), -1, 1)
        beta = (1 if fore else -1) * np.arccos(cosb)
        theta = np.arctan2(-dz, -dy) - np.arctan2(m2 * np.sin(beta), l + m2 * np.cos(beta))
        t0 = np.arctan2(a[2] - b[2], a[1] - b[1]); t1 = np.arctan2(b[2] - c[2], b[1] - c[1])
        lr[i0] = Rx(theta - t0)
        lr[i1] = Rx(beta - t1 + t0)
        lr[i2] = Rx(t1 - theta - beta - ppitch + flex)
        return np.sqrt(dy * dy + dz * dz) - (l + m2)


# ====================================================================== clips
class AClip:
    def __init__(self, name, frames, loop, meta=None):
        self.name, self.frames, self.loop = name, frames, loop
        self.meta = meta or {}
        self.lr = None; self.lt = None


def body_pose(B, lr, lt, pel_dy=0.0, pel_dz=0.0, pitch=0.0, roll=0.0, back=0.0, chest=0.0, neck=0.0, head=0.0,
              tail=0.0, neck_yaw=0.0, head_yaw=0.0, pel_dx=0.0, yaw=0.0):
    i = B.idx
    lt[i['Pelvis']] = B.t0[i['Pelvis']] + np.array([pel_dx, pel_dy, pel_dz])
    lr[i['Pelvis']] = Ry(yaw) @ Rz(roll) @ Rx(pitch)
    lr[i['Back']] = Rx(back)
    lr[i['Chest']] = Rx(chest)
    lr[i['Neck']] = Ry(neck_yaw) @ Rx(neck)
    lr[i['Head']] = Ry(head_yaw) @ Rx(head)
    lr[i['Tail']] = Rx(tail)


def gait_clip(B, name, T, speed, phases, duty, lift_f, lift_h, bob, bob_ph, pitch_amp, pitch_ph, neck_amp, neck_ph,
              roll_amp=0.0, flex_f=0.9, flex_h=0.7, neck_base=0.0, reach=None, bob_freq=1, neck_freq=1):
    n = int(round(T * FPS))
    nj = len(B.names)
    LR = np.zeros((n + 1, nj, 3, 3)); LT = np.zeros((n + 1, nj, 3))
    S = speed * duty * T
    errs = []
    for f in range(n + 1):
        ph = (f / n) % 1.0
        w = 2 * np.pi
        lr = np.tile(np.eye(3), (nj, 1, 1)); lt = B.t0.copy()
        body_pose(B, lr, lt, pel_dy=bob * np.cos(w * bob_freq * (ph - bob_ph)) - abs(bob) * 0.6,
                  pitch=pitch_amp * np.cos(w * (ph - pitch_ph)), roll=roll_amp * np.sin(w * ph),
                  back=-0.25 * pitch_amp * np.cos(w * (ph - pitch_ph)), chest=-0.2 * pitch_amp * np.cos(w * (ph - pitch_ph)),
                  neck=neck_base + neck_amp * np.cos(w * neck_freq * (ph - neck_ph)), head=-0.6 * neck_amp * np.cos(w * neck_freq * (ph - neck_ph)),
                  tail=-0.15 + 0.12 * np.cos(w * ph))
        for leg in LEGS:
            p0, = [phases[leg]]
            s = (ph - p0) % 1.0
            h = B.rest[B.idx['Hoof_' + leg]].copy()
            fore = leg.startswith('Fore')
            lift = lift_f if fore else lift_h
            z0 = h[2] + (reach[leg] if reach else 0.0)
            if s < duty:
                u = s / duty
                tgt = np.array([h[0], h[1], z0 + S / 2 - S * u]); flex = 0.0
            else:
                u = (s - duty) / (1 - duty)
                z = z0 - S / 2 + S * (1 - np.cos(np.pi * u)) / 2
                # fore hooves fold up under the body early in the swing, hinds swing low and long
                pk = 0.4 if fore else 0.5
                yl = lift * (np.sin(np.pi * np.clip(u / (2 * pk), 0, 1)) if u < pk else np.sin(np.pi * (0.5 + 0.5 * (u - pk) / (1 - pk))))
                tgt = np.array([h[0], h[1] + yl, z]); flex = (flex_f if fore else flex_h) * np.sin(np.pi * u)
            errs.append(B.leg_ik(lr, lt, leg, tgt, flex))
        LR[f] = lr; LT[f] = lt
    c = AClip(name, n, True, dict(speed=speed))
    c.lr, c.lt = LR, LT
    c.ik_over = float(max(errs))
    return c


def keyed_body(B, name, T, keys, loop=False, legs_fn=None, meta=None):
    """keys: list of (t, dict of body_pose kwargs); Catmull-Rom-free smoothstep blend between keys."""
    n = int(round(T * FPS))
    nj = len(B.names)
    LR = np.zeros((n + 1, nj, 3, 3)); LT = np.zeros((n + 1, nj, 3))
    names = set(k for _, d in keys for k in d)
    for f in range(n + 1):
        t = f / FPS
        v = {}
        for k in names:
            pts = [(tk, d[k]) for tk, d in keys if k in d]
            if t <= pts[0][0]:
                v[k] = pts[0][1]
            elif t >= pts[-1][0]:
                v[k] = pts[-1][1]
            else:
                for (ta, va), (tb, vb) in zip(pts, pts[1:]):
                    if ta <= t <= tb:
                        u = sstep((t - ta) / max(tb - ta, 1e-6))
                        v[k] = va + (vb - va) * u
                        break
        lr = np.tile(np.eye(3), (nj, 1, 1)); lt = B.t0.copy()
        body_pose(B, lr, lt, **{k: v[k] for k in v if not k.startswith('_')})
        if legs_fn:
            legs_fn(B, lr, lt, t, v)
        LR[f] = lr; LT[f] = lt
    c = AClip(name, n, loop, meta or {})
    c.lr, c.lt = LR, LT
    return c


def set_leg(B, lr, leg, hip, knee, ankle):
    lr[B.idx[leg]] = Rx(hip); lr[B.idx['Knee_' + leg]] = Rx(knee); lr[B.idx['Ankle_' + leg]] = Rx(ankle)


# ---------------------------------------------------------------------- per-clip recipes
def walk(B):
    # 4-beat lateral-sequence walk, foot-locked at the sim walk speed (core/defs.gd)
    sp = MOUNTS[B.name]['walk']
    if B.name == 'Camel':
        phases = {'Hind_L': 0.0, 'Fore_L': 0.12, 'Hind_R': 0.5, 'Fore_R': 0.62}
        return gait_clip(B, 'Walk', 1.2, sp, phases, 0.64, 0.13, 0.11, 0.012, 0.1, 0.0, 0.0, 4 * D, 0.1,
                         roll_amp=2.5 * D, bob_freq=2, neck_freq=2)
    T = 1.1 if B.name == 'Destrier' else 1.04
    phases = {'Hind_L': 0.0, 'Fore_L': 0.25, 'Hind_R': 0.5, 'Fore_R': 0.75}
    return gait_clip(B, 'Walk', T, sp, phases, 0.62, 0.14, 0.11, 0.012, 0.1, 1 * D, 0.1, 4 * D, 0.1,
                     bob_freq=2, neck_freq=2)


def trot(B):
    # diagonal trot, foot-locked at the sim trot speed
    sp = MOUNTS[B.name]['trot']
    T, duty = (0.68, 0.38) if B.name == 'Destrier' else (0.64, 0.36)
    phases = {'Hind_L': 0.0, 'Fore_R': 0.0, 'Hind_R': 0.5, 'Fore_L': 0.5}
    return gait_clip(B, 'Trot', T, sp, phases, duty, 0.24, 0.17, 0.03, 0.2, 1.5 * D, 0.2, 3 * D, 0.2,
                     bob_freq=2, neck_freq=2, neck_base=2 * D)


def gallop(B):
    sp = MOUNTS[B.name]['gallop']
    if B.name == 'Camel':
        T, duty = 0.66, 0.24
        phases = {'Hind_L': 0.0, 'Hind_R': 0.12, 'Fore_R': 0.36, 'Fore_L': 0.48}   # rotary gallop
        return gait_clip(B, 'Gallop', T, sp, phases, duty, 0.30, 0.24, 0.05, 0.85, -5 * D, 0.2, 8 * D, 0.5,
                         neck_base=6 * D)
    T = 0.6 if B.name == 'Destrier' else 0.54
    duty = 0.2 if B.name == 'Destrier' else 0.19
    phases = {'Hind_L': 0.0, 'Hind_R': 0.11, 'Fore_L': 0.33, 'Fore_R': 0.45}       # transverse gallop, right lead
    return gait_clip(B, 'Gallop', T, sp, phases, duty, 0.42, 0.30, 0.06, 0.85, -6 * D, 0.25, 10 * D, 0.55,
                     neck_base=8 * D, reach={'Fore_L': 0.06, 'Fore_R': 0.06, 'Hind_L': 0.04, 'Hind_R': 0.04})


def camel_trot(B):
    # camels pace: the two legs of a side move together
    sp = MOUNTS['Camel']['trot']
    phases = {'Hind_L': 0.0, 'Fore_L': 0.02, 'Hind_R': 0.5, 'Fore_R': 0.52}
    return gait_clip(B, 'Trot', 0.76, sp, phases, 0.42, 0.22, 0.18, 0.025, 0.25, 0.0, 0.0, 5 * D, 0.25,
                     roll_amp=4 * D, neck_base=3 * D, bob_freq=2)


def death(B):
    """Stumble onto the knees, roll onto the left flank, legs stretched out; ends lying (holdable)."""
    tall = B.rest[B.idx['Pelvis']][1]
    keys = [
        (0.0, dict(pel_dy=0.0, pitch=0.0, roll=0.0, neck=0.0, head=0.0, pel_dx=0.0, neck_yaw=0.0, head_yaw=0.0, _fold=0.0,
                   _out=0.0, tail=0.0, back=0.0, chest=0.0)),
        (0.35, dict(pel_dy=-0.10 * tall, pitch=12 * D, neck=25 * D, head=10 * D, _fold=1.0, tail=-0.2)),
        (0.75, dict(pel_dy=-0.45 * tall, pitch=8 * D, roll=-35 * D, pel_dx=0.15, neck=20 * D, neck_yaw=10 * D, _fold=0.8)),
        (1.15, dict(pel_dy=-0.70 * tall, pitch=0.0, roll=-82 * D, pel_dx=0.42, neck=12 * D, neck_yaw=34 * D,
                    head_yaw=22 * D, head=-6 * D, _fold=0.2, _out=1.0, tail=0.2)),
        (1.35, dict(pel_dy=-0.68 * tall, roll=-80 * D)),
        (1.55, dict(pel_dy=-0.70 * tall, roll=-82 * D, neck_yaw=38 * D)),
        (2.2, dict(pel_dy=-0.70 * tall)),
    ]

    def legs(B, lr, lt, t, v):
        fo, out = v['_fold'], v['_out']
        for leg in LEGS:
            fore = leg.startswith('Fore')
            low = leg.endswith('_L')       # the legs underneath
            if fore:
                # knees buckle (carpus flexed), then the legs stretch forward/out
                set_leg(B, lr, leg, (-25 * fo + (20 if low else 35) * out) * D, (95 * fo + (25 if low else 10) * out) * D,
                        (-35 * fo + 20 * out) * D)
            else:
                set_leg(B, lr, leg, (25 * fo - (25 if low else 40) * out) * D, (-50 * fo - (20 if low else 10) * out) * D,
                        (30 * fo + 15 * out) * D)
    c = keyed_body(B, 'Death', 2.2, keys, legs_fn=legs, meta=dict(ground=1.15 / 2.2))
    return c


def rear(B):
    """Horse rears on its hind legs, paws the air and comes down (ends standing). Camel: defensive head toss."""
    if B.name == 'Camel':
        keys = [(0.0, dict(neck=0.0, head=0.0, pitch=0.0, pel_dy=0.0, neck_yaw=0.0, head_yaw=0.0)),
                (0.3, dict(neck=-25 * D, head=-20 * D, pitch=-4 * D, neck_yaw=-10 * D)),
                (0.55, dict(neck=-40 * D, head=30 * D, pitch=-7 * D, neck_yaw=18 * D, head_yaw=20 * D, pel_dy=0.03)),
                (0.8, dict(neck=-15 * D, head=-25 * D, neck_yaw=-22 * D, head_yaw=-15 * D)),
                (1.05, dict(neck=-30 * D, head=15 * D, neck_yaw=10 * D, head_yaw=10 * D)),
                (1.6, dict(neck=0.0, head=0.0, pitch=0.0, pel_dy=0.0, neck_yaw=0.0, head_yaw=0.0))]

        def legs(B, lr, lt, t, v):
            for leg in LEGS:
                h = B.rest[B.idx['Hoof_' + leg]].copy()
                if leg == 'Fore_R':   # stamp
                    k = np.clip(np.sin(np.pi * np.clip((t - 0.25) / 0.5, 0, 1)), 0, 1)
                    h = h + np.array([0, 0.25 * k, 0.12 * k])
                B.leg_ik(lr, lt, leg, h, 0.8 * (leg == 'Fore_R') * np.clip(np.sin(np.pi * np.clip((t - 0.25) / 0.5, 0, 1)), 0, 1))
        return keyed_body(B, 'Rear', 1.6, keys, legs_fn=legs)
    keys = [
        (0.0, dict(pitch=0.0, pel_dy=0.0, pel_dz=0.0, neck=0.0, head=0.0, back=0.0, chest=0.0, tail=0.0, _paw=0.0)),
        (0.25, dict(pitch=3 * D, pel_dy=-0.10, neck=10 * D, head=8 * D)),
        (0.7, dict(pitch=-48 * D, pel_dy=-0.12, pel_dz=-0.10, neck=22 * D, head=18 * D, back=-4 * D, chest=-4 * D,
                   tail=0.5, _paw=1.0)),
        (1.4, dict(pitch=-46 * D, pel_dy=-0.12, pel_dz=-0.10, neck=16 * D, head=12 * D, _paw=1.0)),
        (1.85, dict(pitch=2 * D, pel_dy=-0.04, pel_dz=0.0, neck=6 * D, head=4 * D, back=0.0, chest=0.0, tail=0.0, _paw=0.0)),
        (2.2, dict(pitch=0.0, pel_dy=0.0, neck=0.0, head=0.0)),
    ]

    def legs(B, lr, lt, t, v):
        paw = v['_paw']
        for leg in LEGS:
            h = B.rest[B.idx['Hoof_' + leg]].copy()
            if leg.startswith('Hind'):
                B.leg_ik(lr, lt, leg, h + np.array([0, 0, 0.05 * paw]), 0.0)
            else:
                # forelegs tucked, alternately pawing; blended with the planted pose by the rear amount
                B.leg_ik(lr, lt, leg, h, 0.0)
                ph = 2 * np.pi * (t * 2.2 + (0.5 if leg.endswith('R') else 0.0))
                pawa = np.array([(-20 + 25 * np.sin(ph)) * D, (80 + 25 * np.sin(ph + 0.8)) * D, 25 * D])
                ch = [B.idx[k] for k in (leg, 'Knee_' + leg, 'Ankle_' + leg)]
                ga = np.array([np.arctan2(lr[i][2, 1], lr[i][1, 1]) for i in ch])
                for i, a_ in zip(ch, ga * (1 - paw) + pawa * paw):
                    lr[i] = Rx(a_)
    return keyed_body(B, 'Rear', 2.2, keys, legs_fn=legs)


def graze(B):
    """Head down to the grass, slow tearing nods, tail swish; loop."""
    # neck pitch that brings the muzzle to the ground
    m = B.mesh
    hd = B.idx['Head']
    sel = m['W'][np.arange(len(m['P'])), np.argmax(m['W'], 1)] > 0
    headv = m['P'][(m['J'][np.arange(len(m['P'])), np.argmax(m['W'], 1)] == hd)]
    muzzle = headv[np.argmax(headv[:, 2])]
    best = None
    nj = len(B.names)
    for a in np.arange(20, 95, 1.0) * D:
        lr = np.tile(np.eye(3), (nj, 1, 1)); lt = B.t0.copy()
        body_pose(B, lr, lt, neck=a, head=0.35 * a, chest=4 * D)
        Rw, Pw = B.fk(lr, lt)
        p = Rw[hd] @ (muzzle - B.rest[hd]) + Pw[hd]
        if best is None or abs(p[1] - 0.05) < best[0]:
            best = (abs(p[1] - 0.05), a)
    a0 = best[1]
    T = 4.0
    n = int(T * FPS)
    keys = []
    for k in range(9):
        t = T * k / 8
        nod = (0.0 if k % 4 == 0 else (-6 * D if k % 2 else 2 * D))
        keys.append((t, dict(neck=a0 + nod, head=0.35 * a0 + nod * 0.5, chest=4 * D, pel_dy=-0.01,
                             tail=0.15 * np.sin(2 * np.pi * k / 8), head_yaw=(6 * D) * np.sin(2 * np.pi * k / 8))))

    def legs(B, lr, lt, t, v):
        for leg in LEGS:
            h = B.rest[B.idx['Hoof_' + leg]].copy()
            B.leg_ik(lr, lt, leg, h + np.array([0, 0, 0.04 if leg.startswith('Fore') else 0.0]), 0.0)
    c = keyed_body(B, 'Graze', T, keys, loop=True, legs_fn=legs)
    c.meta['neck_pitch_deg'] = round(float(a0 / D), 1)
    return c


# ====================================================================== baking helpers
def ground_settle(B, c, from_frame):
    """Lower/raise the pelvis so the lowest vertex touches the ground from from_frame on (smooth blend in)."""
    pel = B.idx['Pelvis']
    mins = []
    for f in range(c.frames + 1):
        mins.append(B.skin(c.lr[f], c.lt[f])[:, 1].min())
    mins = np.array(mins)
    for f in range(c.frames + 1):
        if f >= from_frame:
            c.lt[f, pel, 1] -= mins[f]
        elif f >= from_frame - 8:
            w = (f - (from_frame - 8)) / 8.0
            c.lt[f, pel, 1] -= mins[f] * w if mins[f] < 0 else mins[f] * w
        elif mins[f] < 0:
            c.lt[f, pel, 1] -= mins[f]
    return mins


def lift_out_of_ground(B, c, step=1):
    pel = B.idx['Pelvis']
    worst = 0.0
    for f in range(c.frames + 1):
        y = B.skin(c.lr[f], c.lt[f])[:, 1].min()
        if y < -0.01:
            c.lt[f, pel, 1] -= y + 0.01
        worst = min(worst, y)
    return worst


def seat_curve(B, c, n=16):
    if 'RiderSocket' not in B.idx:
        return None
    s = B.idx['RiderSocket']
    Rr, Pr = B.rest[s], None
    out = []
    for k in range(n):
        f = min(int(round(k / n * c.frames)), c.frames)
        Rw, Pw = B.fk(c.lr[f], c.lt[f])
        fz = Rw[s] @ np.array([0, 0, 1.0])
        pitch = np.arctan2(-fz[1], fz[2])   # rotation about +X (Godot rotation.x, + = nose down)
        out.append([round(float(Pw[s][1] - B.rest[s][1]), 4), round(float(pitch), 4), round(float(Pw[s][2] - B.rest[s][2]), 4)])
    return out


def to_tracks(B, c):
    n = c.frames + 1
    times = np.arange(n) / FPS
    rots = {}
    for name, i in B.idx.items():
        if name == 'Root':
            continue
        q = np.array([m2q(c.lr[f, i]) for f in range(n)])
        for f in range(1, n):
            if q[f] @ q[f - 1] < 0:
                q[f] = -q[f]
        rots[name] = q
    trans = {'Pelvis': c.lt[:, B.idx['Pelvis']].copy()}
    return times, rots, trans


# ====================================================================== GLB assembly
def assemble_animal(B, dec_path, out_path, new_anims, tex_size=None):
    replaced = {a[0] for a in new_anims}
    from assemble import resized_png
    src = B.src
    sg = src.g
    dec = Glb(dec_path)
    out = Glb()
    g = out.g
    g['asset'] = {'version': '2.0', 'generator': 'TheLastCrusade animation pipeline (animals)'}
    g['scene'] = 0
    g['scenes'] = copy.deepcopy(sg['scenes'])
    g['nodes'] = copy.deepcopy(sg['nodes'])
    g['materials'] = copy.deepcopy(sg['materials'])
    g['textures'] = copy.deepcopy(sg.get('textures', []))
    g['samplers'] = copy.deepcopy(sg.get('samplers', []))
    g['images'] = []
    for im in sg.get('images', []):
        data = src.view_bytes(im['bufferView'])
        if tex_size:
            data = resized_png(data, tex_size)
        g['images'].append({'bufferView': out.add_view(data), 'mimeType': im.get('mimeType', 'image/png')})
    skin = copy.deepcopy(sg['skins'][0])
    ibm = src.accessor(skin['inverseBindMatrices']).reshape(-1, 16)
    joints = list(skin['joints'])
    node_of = {sg['nodes'][j]['name']: j for j in joints}
    if 'RiderSocket' in B.idx and 'RiderSocket' not in node_of:
        ni = len(g['nodes'])
        back = node_of['Back']
        g['nodes'].append({'name': 'RiderSocket', 'translation': B.t0[B.idx['RiderSocket']].round(5).tolist()})
        g['nodes'][back].setdefault('children', []).append(ni)
        joints.append(ni)
        M = np.eye(4); M[:3, 3] = -B.rest[B.idx['RiderSocket']]
        ibm = np.concatenate([ibm, M.T.reshape(1, 16)])
        node_of['RiderSocket'] = ni
    skin['joints'] = joints
    skin['inverseBindMatrices'] = out.add_accessor(ibm.astype(np.float32), 'MAT4')
    g['skins'] = [skin]
    jidx = {sg['nodes'][j]['name'] if j < len(sg['nodes']) else 'RiderSocket': k for k, j in enumerate(joints)}
    jidx = {g['nodes'][j]['name']: k for k, j in enumerate(joints)}
    dskin = dec.g['skins'][0]
    dnames = [dec.g['nodes'][j]['name'] for j in dskin['joints']]
    remap = np.array([jidx[n] for n in dnames])
    mat_by_name = {m['name']: i for i, m in enumerate(sg['materials'])}
    prims = []
    for p in dec.g['meshes'][0]['primitives']:
        mname = dec.g['materials'][p['material']]['name']
        mi = mat_by_name.get(mname, mat_by_name.get(re.sub(r'\.\d{3}$', '', mname), 0))
        a = p['attributes']
        attrs = {'POSITION': out.add_accessor(dec.accessor(a['POSITION']).astype(np.float32), 'VEC3', 5126, 34962, minmax=True)}
        nr = dec.accessor(a['NORMAL']).astype(np.float32)
        nr /= np.maximum(np.linalg.norm(nr, axis=1, keepdims=True), 1e-8)
        attrs['NORMAL'] = out.add_accessor(nr, 'VEC3', 5126, 34962)
        attrs['TEXCOORD_0'] = out.add_accessor(dec.accessor(a['TEXCOORD_0']).astype(np.float32), 'VEC2', 5126, 34962)
        J = remap[dec.accessor(a['JOINTS_0']).astype(int)]
        W = dec.accessor(a['WEIGHTS_0']).astype(np.float32)
        J[W <= 0] = 0
        W /= np.maximum(W.sum(1, keepdims=True), 1e-8)
        attrs['JOINTS_0'] = out.add_accessor(J.astype(np.uint8), 'VEC4', 5121, 34962)
        attrs['WEIGHTS_0'] = out.add_accessor(W, 'VEC4', 5126, 34962)
        idx = dec.accessor(p['indices']).ravel()
        prims.append({'attributes': attrs, 'indices': out.add_accessor(idx, 'SCALAR', 5123 if idx.max() < 65535 else 5125, 34963),
                      'material': mi, 'mode': 4})
    mesh_node = [i for i, nd in enumerate(g['nodes']) if 'mesh' in nd][0]
    g['meshes'] = [{'name': sg['meshes'][0].get('name', B.name), 'primitives': prims}]
    g['nodes'][mesh_node]['mesh'] = 0
    # animations: the original clips verbatim, then the new ones
    g['animations'] = []
    for a in sg.get('animations', []):
        if a['name'] in replaced:
            continue
        samplers, channels = [], []
        for ch in a['channels']:
            s = a['samplers'][ch['sampler']]
            ti = out.add_accessor(src.accessor(s['input']).astype(np.float32).ravel(), 'SCALAR', 5126, minmax=True)
            o = src.accessor(s['output']).astype(np.float32)
            samplers.append({'input': ti, 'output': out.add_accessor(o, 'VEC4' if o.shape[1] == 4 else 'VEC3'),
                             'interpolation': s.get('interpolation', 'LINEAR')})
            channels.append({'sampler': len(samplers) - 1, 'target': copy.deepcopy(ch['target'])})
        g['animations'].append({'name': a['name'], 'samplers': samplers, 'channels': channels})
    for name, times, rots, trans in new_anims:
        samplers, channels = [], []
        ti = out.add_accessor(np.asarray(times, np.float32), 'SCALAR', 5126, minmax=True)
        for jn, q in rots.items():
            samplers.append({'input': ti, 'output': out.add_accessor(np.asarray(q, np.float32), 'VEC4'), 'interpolation': 'LINEAR'})
            channels.append({'sampler': len(samplers) - 1, 'target': {'node': node_of[jn], 'path': 'rotation'}})
        for jn, tr in trans.items():
            samplers.append({'input': ti, 'output': out.add_accessor(np.asarray(tr, np.float32), 'VEC3'), 'interpolation': 'LINEAR'})
            channels.append({'sampler': len(samplers) - 1, 'target': {'node': node_of[jn], 'path': 'translation'}})
        g['animations'].append({'name': name, 'samplers': samplers, 'channels': channels})
    out.save(out_path)
    return out


def existing_speed(B, clipname):
    """Ground speed implied by an existing loop clip: hoof speed while it is on the ground."""
    from glbview import GlbModel
    M = GlbModel(ANIMAL_SRC / f'{B.name}.glb', max_tris=10)
    if clipname not in M.anims:
        return None
    L = M.length(clipname)
    n = 60
    zs, ys = [], []
    hoof = M.G['nodes'].index(next(nd for nd in M.G['nodes'] if nd.get('name') == 'Hoof_Fore_L'))
    for t in np.linspace(0, L, n, endpoint=False):
        Wm = joint_world(M, clipname, t)
        zs.append(Wm[hoof][2, 3]); ys.append(Wm[hoof][1, 3])
    zs, ys = np.array(zs), np.array(ys)
    dz = (np.roll(zs, -1) - zs) / (L / n)
    st = ys < ys.min() + 0.01
    return float(-np.median(dz[st]))


def joint_world(M, name, t):
    G = M.G
    T = [np.array(nd.get('translation', [0, 0, 0]), float) for nd in G['nodes']]
    R = [np.array(nd.get('rotation', [0, 0, 0, 1]), float) for nd in G['nodes']]
    a = M.anims[name]
    for ch in a['channels']:
        s = a['samplers'][ch['sampler']]
        ti = M.glb.accessor(s['input']).ravel(); o = M.glb.accessor(s['output'])
        k = int(np.clip(np.searchsorted(ti, t) - 1, 0, len(ti) - 2))
        w = float(np.clip((t - ti[k]) / max(ti[k + 1] - ti[k], 1e-9), 0, 1))
        v = o[k] * (1 - w) + o[k + 1] * w
        nd = ch['target']['node']
        if ch['target']['path'] == 'rotation':
            R[nd] = v / np.linalg.norm(v)
        else:
            T[nd] = v
    out = {}

    def Wf(i):
        if i in out:
            return out[i]
        Mx = np.eye(4); Mx[:3, :3] = q2m(R[i]); Mx[:3, 3] = T[i]
        if i in M.parent:
            Mx = Wf(M.parent[i]) @ Mx
        out[i] = Mx
        return Mx
    for i in range(len(G['nodes'])):
        Wf(i)
    return out


def build_one(name):
    STAGE.mkdir(parents=True, exist_ok=True)
    B = Beast(name)
    B.load_mesh()
    clips = []
    if name in MOUNTS:
        clips.append(walk(B))
        clips.append(camel_trot(B) if name == 'Camel' else trot(B))
        clips += [gallop(B), death(B), rear(B)]
    else:
        clips.append(graze(B))
    meta = {}
    anims = []
    for c in clips:
        if c.name == 'Death':
            ground_settle(B, c, int(round(c.meta['ground'] * c.frames)))
        else:
            c.meta['sink'] = round(float(lift_out_of_ground(B, c)), 3)
        if c.loop:
            c.lr[-1] = c.lr[0]; c.lt[-1] = c.lt[0]
        t, r, tr = to_tracks(B, c)
        anims.append((c.name, t, r, tr))
        info = {'length': round(c.frames / FPS, 4), 'loop': c.loop}
        info.update({k: (round(v, 4) if isinstance(v, float) else v) for k, v in c.meta.items()})
        sc = seat_curve(B, c)
        if sc:
            info['seat_curve'] = sc
        if hasattr(c, 'ik_over'):
            info['ik_over'] = round(c.ik_over, 3)
        meta[c.name] = info
    out_main = STAGE / f'{name}.glb'
    out_far = STAGE / f'{name}_far.glb'
    assemble_animal(B, LOD / f'{name}_main.glb', out_main, anims)
    assemble_animal(B, LOD / f'{name}_far.glb', out_far, anims, tex_size=512)
    # verify
    res = {}
    for p in (out_main, out_far):
        g = Glb(p)
        names = [a['name'] for a in g.g['animations']]
        sk = g.g['skins'][0]
        jn = [g.g['nodes'][j]['name'] for j in sk['joints']]
        assert jn == B.names, (jn, B.names)
        assert len(set(names)) == len(names)
        res[p.name] = dict(tris=g.tri_count(), anims=names, joints=len(jn))
    # existing clips: lengths + implied speeds
    for a in B.src.g.get('animations', []):
        if a['name'] in meta:
            continue
        L = max(float(B.src.accessor(s['input']).max()) for s in a['samplers'])
        info = {'length': round(L, 4), 'loop': True}
        if a['name'] in ('Walk', 'Trot'):
            sp = existing_speed(B, a['name'])
            if sp:
                info['speed'] = round(sp, 3)
        if name in MOUNTS and 'RiderSocket' in B.idx:
            info['seat_curve'] = existing_seat_curve(B, a['name'], L)
        meta[a['name']] = info
    rec = dict(tris=res[out_main.name]['tris'], far_tris=res[out_far.name]['tris'], joints=B.names, clips=meta,
               files=res)
    if name in MOUNTS:
        rec['seat'] = round(float(B.rest[B.idx['RiderSocket']][1]), 4) if 'RiderSocket' in B.idx else MOUNTS[name]['seat']
        rec['seat_pos'] = B.rest[B.idx['RiderSocket']].round(4).tolist()
    (STAGE / f'{name}.json').write_text(json.dumps(rec, indent=1))
    return name, rec['tris'], rec['far_tris'], {k: v['length'] for k, v in meta.items()}


def existing_seat_curve(B, clip, L, n=16):
    from glbview import GlbModel
    M = GlbModel(ANIMAL_SRC / f'{B.name}.glb', max_tris=10)
    sock = [i for i, nd in enumerate(M.G['nodes']) if nd.get('name') == 'RiderSocket']
    if not sock:
        # Camel: socket rides on Back
        sock = [i for i, nd in enumerate(M.G['nodes']) if nd.get('name') == 'Back']
        off = B.t0[B.idx['RiderSocket']]
    else:
        off = np.zeros(3)
    s = sock[0]
    W0 = joint_world(M, clip, 0.0)
    rest_y = B.rest[B.idx['RiderSocket']][1]; rest_z = B.rest[B.idx['RiderSocket']][2]
    out = []
    for k in range(n):
        Wm = joint_world(M, clip, L * k / n)[s]
        p = Wm[:3, :3] @ off + Wm[:3, 3]
        fz = Wm[:3, :3] @ np.array([0, 0, 1.0])
        out.append([round(float(p[1] - rest_y), 4), round(float(np.arctan2(-fz[1], fz[2])), 4), round(float(p[2] - rest_z), 4)])
    return out


def lod_all(names):
    import build
    from concurrent.futures import ThreadPoolExecutor
    LOD.mkdir(parents=True, exist_ok=True)

    def one(n):
        src = ANIMAL_SRC / f'{n}.glb'
        r = []
        for tag, tris in (('main', 11000), ('far', 2500)):
            out = LOD / f'{n}_{tag}.glb'
            if out.exists() and out.stat().st_mtime > src.stat().st_mtime:
                continue
            tmp = LOD / f'{n}_{tag}.tmp.glb'
            r += build._blender(src, tmp, tris)
            os.replace(tmp, out)
        return n, r
    with ThreadPoolExecutor(6) as ex:
        for n, r in ex.map(one, names):
            print(n, *[l for l in r if l.startswith('LOD')])


def ship(names):
    import build
    for n in names:
        loops = ['Idle', 'Walk', 'Trot', 'Gallop', 'Graze']
        for suf in ('', '_far'):
            build.ship_file(STAGE / f'{n}{suf}.glb', ANIMALS_OUT / f'{n}{suf}.glb', loops)
        print('SHIPPED', n)


def manifest():
    man = {'_format': {'seat': 'RiderSocket rest height (m)', 'speed': 'm/s at anim_speed 1',
                       'seat_curve': '16 samples over the clip: [dy m, pitch rad about +X (Godot rotation.x, + = nose down), dz m] of RiderSocket relative to its rest',
                       'ground': 'normalised time the body hits the ground'}}
    for n in list(MOUNTS) + HERDS:
        p = STAGE / f'{n}.json'
        if not p.exists() or not (ANIMALS_OUT / f'{n}.glb').exists():
            continue
        rec = json.loads(p.read_text())
        d = {'tris': rec['tris'], 'far_tris': rec['far_tris']}
        if 'seat' in rec:
            d['seat'] = rec['seat']
            d['seat_pos'] = rec['seat_pos']
        d['clips'] = {}
        for c, info in rec['clips'].items():
            e = {k: v for k, v in info.items() if k in ('length', 'loop', 'speed', 'seat_curve', 'ground')}
            d['clips'][c] = e
        man[n] = d
    tmp = ANIMALS_OUT / 'manifest.json.tmp'
    tmp.write_text(json.dumps(man, indent=1))
    os.replace(tmp, ANIMALS_OUT / 'manifest.json')
    return [k for k in man if not k.startswith('_')]


if __name__ == '__main__':
    cmd = sys.argv[1]
    names = sys.argv[2].split(',') if len(sys.argv) > 2 else list(MOUNTS) + HERDS
    if cmd == 'lod':
        lod_all(names)
    elif cmd == 'build':
        from concurrent.futures import ProcessPoolExecutor
        with ProcessPoolExecutor(6) as ex:
            for r in ex.map(build_one, names):
                print('BUILT', *r, flush=True)
    elif cmd == 'ship':
        ship(names)
    elif cmd == 'manifest':
        print(manifest())
