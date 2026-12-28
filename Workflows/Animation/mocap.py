"""CMU mocap takes: loading (120 fps BVH -> metres), ground/heading normalisation, contacts, cycle search,
and stick-figure audition sheets.  Data lives in mocap/cmu/ (downloaded, untrusted, parsed as text only)."""
import numpy as np
from pathlib import Path
from bvh import BVH
from skel import m2q, q2m

MOCAP = Path(__file__).parent / 'mocap' / 'cmu'
FPS_SRC = 120.0

# our joint <- CMU joint (rotation source for the torso chain)
TORSO = {'Hips': 'Hips', 'Spine': 'LowerBack', 'Chest': 'Spine', 'UpperChest': 'Spine1', 'Neck': 'Neck1', 'Head': 'Head'}
BONES = [('Hips', 'LeftUpLeg'), ('LeftUpLeg', 'LeftLeg'), ('LeftLeg', 'LeftFoot'), ('LeftFoot', 'LeftToeBase'),
         ('Hips', 'RightUpLeg'), ('RightUpLeg', 'RightLeg'), ('RightLeg', 'RightFoot'), ('RightFoot', 'RightToeBase'),
         ('Hips', 'Spine'), ('Spine', 'Spine1'), ('Spine1', 'Neck1'), ('Neck1', 'Head'),
         ('Spine1', 'LeftArm'), ('LeftArm', 'LeftForeArm'), ('LeftForeArm', 'LeftHand'),
         ('Spine1', 'RightArm'), ('RightArm', 'RightForeArm'), ('RightForeArm', 'RightHand')]

_cache = {}


def _qslerp(q0, q1, u):
    d = np.sum(q0 * q1, -1, keepdims=True)
    q1 = np.where(d < 0, -q1, q1)
    q = q0 * (1 - u) + q1 * u          # nlerp (frames are 8 ms apart)
    return q / np.linalg.norm(q, axis=-1, keepdims=True)


class Take:
    def __init__(self, name):
        self.name = name
        b = BVH(MOCAP / f'{name}.bvh')
        self.b = b
        G, P = b.fk()
        # drop the synthetic T pose (frame 0) but keep it for reference
        self.G_T, self.P_T = G[0].copy(), P[0].copy()
        self.G, self.P = G[1:], P[1:]
        self.idx = b.idx
        self.n = len(self.G)
        self.dur = (self.n - 1) / FPS_SRC
        I = self.idx
        # toe tips (end sites)
        self.tip = {s: b.end_site(G, P, f'{s}ToeBase')[1:] for s in ('Left', 'Right')}
        # ground: low percentile of the toe / ankle heights
        lows = np.concatenate([self.P[:, I['LeftToeBase'], 1], self.P[:, I['RightToeBase'], 1],
                               self.tip['Left'][:, 1], self.tip['Right'][:, 1]])
        self.ground = float(np.percentile(lows, 2))
        self.P = self.P - np.array([0, self.ground, 0])
        for s in self.tip:
            self.tip[s] = self.tip[s] - np.array([0, self.ground, 0])
        self.P_T = self.P_T - np.array([0, self.ground, 0])
        self.leg = float(np.linalg.norm(self.P_T[I['LeftUpLeg']] - self.P_T[I['LeftLeg']]) +
                         np.linalg.norm(self.P_T[I['LeftLeg']] - self.P_T[I['LeftFoot']]))
        self.arm = float(np.linalg.norm(self.P_T[I['LeftArm']] - self.P_T[I['LeftForeArm']]) +
                         np.linalg.norm(self.P_T[I['LeftForeArm']] - self.P_T[I['LeftHand']]))
        self.Q = None

    def j(self, name):
        return self.idx[name]

    # ------------------------------------------------------------------ sampling at arbitrary times
    def sample(self, t):
        """(G (J,3,3), P (J,3)) at time t seconds (linear / nlerp between 120 fps frames)"""
        if self.Q is None:
            F, J = self.G.shape[:2]
            self.Q = np.array([[m2q(self.G[f, j]) for j in range(J)] for f in range(F)])
        x = np.clip(t * FPS_SRC, 0, self.n - 1)
        i = int(np.floor(x)); i = min(i, self.n - 2); u = x - i
        q = _qslerp(self.Q[i], self.Q[i + 1], u)
        G = np.array([q2m(qq) for qq in q])
        P = self.P[i] * (1 - u) + self.P[i + 1] * u
        return G, P

    def tip_at(self, side, t):
        x = np.clip(t * FPS_SRC, 0, self.n - 1)
        i = int(np.floor(x)); i = min(i, self.n - 2); u = x - i
        return self.tip[side][i] * (1 - u) + self.tip[side][i + 1] * u

    # ------------------------------------------------------------------ analysis
    def heading(self, t0=0, t1=None):
        """average horizontal travel direction (unit) and speed over [t0, t1]"""
        t1 = self.dur if t1 is None else t1
        a = self.P[int(t0 * FPS_SRC), 0]; b = self.P[int(t1 * FPS_SRC), 0]
        d = b - a; d[1] = 0
        sp = np.linalg.norm(d) / max(t1 - t0, 1e-6)
        return d / max(np.linalg.norm(d), 1e-9), sp

    def facing(self, f):
        """horizontal facing of the pelvis at frame f (unit vector), from the hip line"""
        I = self.idx
        lr = self.P[f, I['LeftUpLeg']] - self.P[f, I['RightUpLeg']]
        fw = np.cross(lr, [0, 1, 0])
        fw[1] = 0
        return fw / np.linalg.norm(fw)

    def contacts(self, side, vel_thr=0.35, h_thr=0.06):
        """boolean per frame: the foot (ball or heel) is planted"""
        I = self.idx
        ball = self.P[:, I[side + 'ToeBase']]
        ank = self.P[:, I[side + 'Foot']]
        v = np.zeros(self.n)
        v[1:] = np.linalg.norm(np.diff(ball, axis=0), axis=1) * FPS_SRC
        va = np.zeros(self.n)
        va[1:] = np.linalg.norm(np.diff(ank, axis=0), axis=1) * FPS_SRC
        low = (ball[:, 1] < h_thr) | (ank[:, 1] < h_thr + 0.06)
        return low & (np.minimum(v, va) < vel_thr)


def take(name):
    if name not in _cache:
        _cache[name] = Take(name)
    return _cache[name]


# ---------------------------------------------------------------------- audition sheets
def stick_sheet(name, t0=0.0, t1=None, n=16, out=None, views=('side', 'front'), title=None, extra=None):
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    tk = take(name)
    t1 = tk.dur if t1 is None else t1
    ts = np.linspace(t0, t1, n)
    fig, axes = plt.subplots(len(views), n, figsize=(n * 1.3, 2.6 * len(views)), squeeze=False)
    I = tk.idx
    for r, view in enumerate(views):
        for c, t in enumerate(ts):
            ax = axes[r, c]
            G, P = tk.sample(t)
            fw = tk.facing(min(int(t * FPS_SRC), tk.n - 1))
            # camera frame: side view looks along the actor's left (x axis = forward), front view along -forward
            lf = np.cross([0, 1, 0], fw)
            hx = P[I['Hips']]
            for a, b_ in BONES:
                pa, pb = P[I[a]] - hx, P[I[b_]] - hx
                if view == 'side':
                    xa, xb = pa @ fw, pb @ fw
                else:
                    xa, xb = -(pa @ lf), -(pb @ lf)
                col = 'r' if ('Right' in a or 'Right' in b_) else ('b' if ('Left' in a or 'Left' in b_) else 'k')
                ax.plot([xa, xb], [P[I[a]][1], P[I[b_]][1]], col, lw=1.5)
            if extra:
                extra(ax, tk, t, G, P, view, fw, lf, hx)
            ax.axhline(0, color='g', lw=0.5)
            ax.set_xlim(-1.0, 1.0); ax.set_ylim(-0.05, 2.0); ax.set_aspect('equal')
            ax.set_xticks([]); ax.set_yticks([])
            ax.set_title('%.2f' % t, fontsize=7)
    fig.suptitle(title or name, fontsize=9)
    plt.tight_layout()
    out = out or (Path(__file__).parent / 'out' / 'mocap' / f'{name}.png')
    Path(out).parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=70)
    plt.close(fig)
    return out


if __name__ == '__main__':
    import sys
    nm = sys.argv[1]
    t0 = float(sys.argv[2]) if len(sys.argv) > 2 else 0.0
    t1 = float(sys.argv[3]) if len(sys.argv) > 3 else None
    n = int(sys.argv[4]) if len(sys.argv) > 4 else 16
    print(stick_sheet(nm, t0, t1, n))
