"""Per-character calibration of the shared 23-joint rig: lengths, foot pivots, weapon frames, classes."""
import json
from pathlib import Path
import numpy as np
from glb import Glb
from skel import Skeleton, frame, align
from common import source

M = np.diag([-1.0, 1.0, 1.0])  # character-space mirror (left <-> right)

# Weapon class per model. Classes drive the clip library.
CLASS = {
    'Knight': 'sword_shield', 'Faris': 'sword_shield',
    'King': 'greatsword', 'Sultan': 'greatsword',
    'Duke': 'lord', 'Emir': 'lord',
    'Spearman': 'spear', 'Spearguard': 'spear',
    'StandardBearer': 'banner', 'AlamBearer': 'banner',
    'Axeman': 'dane_axe', 'AxeGuard': 'poleaxe', 'Baron': 'poleaxe',
    'Archer': 'bow', 'Bowman': 'bow',
    'Farmer': 'tool', 'Grower': 'tool', 'Bishop': 'staff', 'Qadi': 'staff', 'Wali': 'cane',
    'Monk': 'carry', 'Villager': 'carry', 'Weaver': 'carry', 'Scribe': 'carry',
}
# Both hands share one fused prop (the Blender rigs drive them with the Carry control).
TWO_HANDED = {'King', 'Sultan', 'Axeman', 'Monk', 'Villager', 'Weaver', 'Scribe'}


def mesh_arrays(glb):
    P, N, J, W, UV, T, PR, MAT = [], [], [], [], [], [], [], []
    base = 0
    g = glb.g
    for pi, p in enumerate(g['meshes'][0]['primitives']):
        a = p['attributes']
        pos = glb.accessor(a['POSITION'])
        P.append(pos)
        N.append(glb.accessor(a['NORMAL']) if 'NORMAL' in a else np.zeros_like(pos))
        J.append(glb.accessor(a['JOINTS_0']).astype(int)); W.append(glb.accessor(a['WEIGHTS_0']))
        UV.append(glb.accessor(a['TEXCOORD_0']) if 'TEXCOORD_0' in a else np.full((len(pos), 2), -1.0, np.float32))
        idx = glb.accessor(p['indices']).reshape(-1, 3).astype(int) + base
        T.append(idx); PR.append(np.full(len(idx), pi)); MAT.append(p.get('material', 0))
        base += len(pos)
    return dict(P=np.vstack(P), N=np.vstack(N), J=np.vstack(J), W=np.vstack(W), UV=np.vstack(UV), T=np.vstack(T),
                TP=np.concatenate(PR), MAT=MAT)


class Rig:
    def __init__(self, model, path=None):
        self.model = model
        self.cls = CLASS[model]
        self.two_handed = model in TWO_HANDED
        self.src = Path(path or source(model))
        self.glb = Glb(self.src)
        sk = self.sk = Skeleton(self.glb)
        self.mesh = mesh_arrays(self.glb)
        I = sk.idx
        self.I = I
        gp = sk.gp
        self.p = {n: gp[i].copy() for n, i in I.items()}
        self.R = {n: sk.gr[i].copy() for n, i in I.items()}
        L = lambda a, b: float(np.linalg.norm(gp[I[a]] - gp[I[b]]))
        self.arm = {s: (L('UpperArm.' + s, 'LowerArm.' + s), L('LowerArm.' + s, 'Hand.' + s)) for s in 'LR'}
        self.leg = {s: (L('UpperLeg.' + s, 'LowerLeg.' + s), L('LowerLeg.' + s, 'Foot.' + s)) for s in 'LR'}
        self.hips_h = float(self.p['Hips'][1])
        self.height = float(self.mesh['P'][:, 1].max())
        self.arm_len = np.mean([sum(v) for v in self.arm.values()])
        self.leg_len = np.mean([sum(v) for v in self.leg.values()])
        self._dominant()
        self._feet()
        self._props()

    # ------------------------------------------------------------------
    def _dominant(self):
        m = self.mesh
        self.dom = m['J'][np.arange(len(m['J'])), m['W'].argmax(1)]

    def wsum(self, names):
        ids = [self.I[n] for n in names]
        m = self.mesh
        return np.where(np.isin(m['J'], ids), m['W'], 0).sum(1)

    def _feet(self):
        P = self.mesh['P']
        self.foot = {}
        for s in 'LR':
            w = self.wsum(['Foot.' + s, 'Toes.' + s])
            sel = (w > 0.5) & (P[:, 1] < 0.035)
            q = P[sel]
            ank = self.p['Foot.' + s]; toe = self.p['Toes.' + s]
            d = toe - ank; d[1] = 0; d /= np.linalg.norm(d)
            proj = (q - ank) @ d
            heel = q[proj.argmin()].copy() if len(q) else ank.copy()
            heel[1] = 0.0
            tip = q[proj.argmax()].copy() if len(q) else toe.copy()
            ball = toe.copy(); ball[1] = 0.0
            yaw = np.arctan2(d[0], d[2])
            self.foot[s] = dict(heel=heel, ball=ball, tip=tip, yaw=float(yaw), ankle=ank.copy(), dir=d)

    def _props(self):
        """Weapon frames: axis toward the business end + edge, expressed in the hand's local frame."""
        P = self.mesh['P']
        self.prop = {}
        self.prop_mask = np.zeros(len(P), bool)
        for s in 'RL':
            hn = 'Hand.' + s
            hand = self.p[hn]
            w = self.wsum([hn])
            d = np.linalg.norm(P - hand, axis=1)
            far = (w > 0.5) & (d > 0.25)
            if far.sum() < 30:
                continue
            q = P[far]
            # whole fused prop: hand-weighted verts more than 0.12 m from the wrist, connected along the prop
            near = (w > 0.5) & (d > 0.12)
            self.prop_mask |= far
            c = q.mean(0)
            u, sv, vt = np.linalg.svd(q - c, full_matrices=False)
            ax = vt[0]
            proj = (q - hand) @ ax
            lo, hi = proj.min(), proj.max()
            shaft_cls = self.cls in ('spear', 'banner', 'poleaxe', 'tool', 'staff', 'dane_axe', 'bow')
            brace = 0.0
            bc = None
            if shaft_cls:
                below = q[((q - hand) @ np.array([0, -1.0, 0])) > 0.3]
                if len(below) > 30 and self.cls not in ('dane_axe', 'bow'):
                    bc = below[np.argsort(below[:, 1])[:max(10, len(below) // 20)]].mean(0)
                    ax = below.mean(0) - bc
                    ax /= np.linalg.norm(ax)
                if ax[1] < 0:
                    ax = -ax
                kind = 'shaft'
            else:
                if abs(lo) > abs(hi):
                    ax = -ax
                kind = 'blade'
            ax /= np.linalg.norm(ax)
            proj = (q - hand) @ ax
            # point on the prop line closest to the wrist = grip point
            lc = q.mean(0) if bc is None else bc
            gpnt = lc + ax * ((hand - lc) @ ax)
            # edge: centroid offset of the business half from the axis line, else 2nd principal axis
            head = q[proj > (proj.max() * 0.55 if kind == 'shaft' else proj.max() * 0.3)]
            rel = head - (gpnt + np.outer((head - gpnt) @ ax, ax))
            off = rel.mean(0)
            if np.linalg.norm(off) > 0.02:
                edge = off
            else:
                r2 = rel - rel.mean(0)
                _, _, vt2 = np.linalg.svd(r2, full_matrices=False)
                edge = vt2[0]
                if edge[2] < 0:
                    edge = -edge
            if self.cls == 'sword_shield' and s == 'L':
                # shield: axis = long axis (up), edge = outward face normal
                c0 = q.mean(0)
                _, _, vt3 = np.linalg.svd(q - c0, full_matrices=False)
                nrm_ = vt3[2]
                fore = (self.p['LowerArm.L'] + self.p['Hand.L']) / 2
                if (c0 - fore) @ nrm_ < 0:
                    nrm_ = -nrm_
                ax = vt3[0] if vt3[0][1] > 0 else -vt3[0]
                edge = nrm_
                kind = 'shield'
            if self.cls == 'bow' and s == 'L':
                # bow facing (toward the target): a braced bow's grip always stands forward of its string, which runs
                # tip to tip.  (The limb middles are no guide: reflex bows bulge forward of the grip, so the old
                # grip-minus-limb-middles rule turned these bows string-forward and twisted the bow wrist ~120 deg.)
                pj = (q - hand) @ ax
                top, bot = q[np.argmax(pj)], q[np.argmin(pj)]
                ch = (top - bot) / np.linalg.norm(top - bot)
                facing = gpnt - (bot + ch * ((gpnt - bot) @ ch))
                brace = float(np.linalg.norm(facing))     # brace height: string to grip
                edge = facing
            edge = edge - ax * (edge @ ax)
            edge /= np.linalg.norm(edge)
            Rh = self.R[hn]
            self.prop[s] = dict(kind=kind, axis_w=ax, edge_w=edge, axis=Rh.T @ ax, edge=Rh.T @ edge, brace=brace,
                                grip=Rh.T @ (gpnt - hand), lo=float(proj.min()), hi=float(proj.max()),
                                len_fwd=float(proj.max()), len_back=float(-proj.min()))
        # a modelled prop with an explicit frame (<source>.prop.json, e.g. Workflows/Roster/xbow_prop.py): its grip
        # point, axis and edge are exact (a crossbow's prod spans as wide as its tiller is long: no fit tells them apart)
        sc = self.src.with_suffix('.prop.json')
        if sc.exists():
            d = json.loads(sc.read_text())
            hn = d.get('joint', 'Hand.R')
            s = hn[-1]
            Rh = self.R[hn]
            ax, e = np.array(d['axis'], float), np.array(d['edge'], float)
            self.prop[s] = dict(d, kind=d.get('kind', 'blade'), axis_w=ax, edge_w=e, axis=Rh.T @ ax, edge=Rh.T @ e,
                                brace=0.0, grip=Rh.T @ (np.array(d['origin'], float) - self.p[hn]), lo=float(d['lo']),
                                hi=float(d['hi']), len_fwd=float(d['hi']), len_back=float(-d['lo']),
                                crossbow='stirrup' in d, pin=True)
            if 'first_vertex' in d:
                self.prop_mask[int(d['first_vertex']):] = True
        # empty hands get a virtual frame: axis = forearm direction, edge = character forward
        for s in 'RL':
            if s in self.prop:
                continue
            hn = 'Hand.' + s
            ax = self.p[hn] - self.p['LowerArm.' + s]
            ax /= np.linalg.norm(ax)
            e = np.array([0, 0, 1.0]) - ax * ax[2]
            e /= np.linalg.norm(e)
            Rh = self.R[hn]
            self.prop[s] = dict(kind='empty', axis_w=ax, edge_w=e, axis=Rh.T @ ax, edge=Rh.T @ e,
                                grip=Rh.T @ (ax * 0.08), lo=0.0, hi=0.1, len_fwd=0.1, len_back=0.0)
        # L-hand mirror grip of the R-hand prop (for the off hand sliding on a shaft)
        pr = self.prop['R']
        self.offgrip = dict(axis=M @ pr['axis'], edge=M @ pr['edge'])
        # two-handed: L hand fixed in R-hand frame
        RR = self.R['Hand.R']
        self.carry_L = (RR.T @ (self.p['Hand.L'] - self.p['Hand.R']), RR.T @ self.R['Hand.L'])

    # ------------------------------------------------------------------
    def hand_rot_for(self, side, aim, edge=None, base=None):
        """Global hand rotation that points the prop axis along `aim` (and edge toward `edge`)."""
        pr = self.prop[side]
        if edge is None:
            base = self.R['Hand.' + side] if base is None else base
            cur = base @ pr['axis']
            return align(cur, aim) @ base
        F_des = frame(aim, edge)          # columns: side, up'=edge-ish, fwd=aim  (frame(fwd, up))
        F_loc = frame(pr['axis'], pr['edge'])
        return F_des @ F_loc.T

    def offhand_rot_for(self, aim, edge):
        F_des = frame(aim, edge)
        F_loc = frame(self.offgrip['axis'], self.offgrip['edge'])
        return F_des @ F_loc.T

    def summary(self):
        out = dict(model=self.model, cls=self.cls, hips=self.hips_h, height=self.height, arm=self.arm, leg=self.leg)
        out['props'] = {s: {k: (np.round(v, 3).tolist() if isinstance(v, np.ndarray) else v) for k, v in p.items()}
                        for s, p in self.prop.items()}
        out['feet'] = {s: {k: (np.round(v, 3).tolist() if isinstance(v, np.ndarray) else round(v, 3)) for k, v in f.items()}
                       for s, f in self.foot.items()}
        return out


if __name__ == '__main__':
    import sys, json
    from common import ALL
    for m in sys.argv[1:] or ALL:
        r = Rig(m)
        s = r.summary()
        print(m, s['cls'], 'hips %.3f h %.2f' % (s['hips'], s['height']),
              'arm', [round(sum(v), 3) for v in r.arm.values()], 'leg', [round(sum(v), 3) for v in r.leg.values()])
        for k, p in s['props'].items():
            print('   ', k, p['kind'], 'axis_w', p['axis_w'], 'edge_w', p['edge_w'], 'fwd %.2f back %.2f' % (p['len_fwd'], p['len_back']))
        for k, f in s['feet'].items():
            print('   foot', k, 'heel', f['heel'], 'ball', f['ball'], 'yaw', round(np.degrees(f['yaw']), 1))
