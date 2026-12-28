"""Rotation math + skeleton FK for the 23-joint human rig (glTF space: +Y up, +Z forward, +X = character's left)."""
import numpy as np
from glb import Glb

JOINTS = ['Root', 'Hips', 'Spine', 'Chest', 'UpperChest', 'Neck', 'Head', 'Shoulder.R', 'UpperArm.R', 'LowerArm.R',
          'Hand.R', 'UpperLeg.R', 'LowerLeg.R', 'Foot.R', 'Toes.R', 'Shoulder.L', 'UpperArm.L', 'LowerArm.L', 'Hand.L',
          'UpperLeg.L', 'LowerLeg.L', 'Foot.L', 'Toes.L']


def q2m(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def m2q(m):
    t = np.trace(m)
    if t > 0:
        s = np.sqrt(t + 1.0) * 2
        w = 0.25 * s; x = (m[2, 1] - m[1, 2]) / s; y = (m[0, 2] - m[2, 0]) / s; z = (m[1, 0] - m[0, 1]) / s
    elif m[0, 0] > m[1, 1] and m[0, 0] > m[2, 2]:
        s = np.sqrt(1.0 + m[0, 0] - m[1, 1] - m[2, 2]) * 2
        w = (m[2, 1] - m[1, 2]) / s; x = 0.25 * s; y = (m[0, 1] + m[1, 0]) / s; z = (m[0, 2] + m[2, 0]) / s
    elif m[1, 1] > m[2, 2]:
        s = np.sqrt(1.0 + m[1, 1] - m[0, 0] - m[2, 2]) * 2
        w = (m[0, 2] - m[2, 0]) / s; x = (m[0, 1] + m[1, 0]) / s; y = 0.25 * s; z = (m[1, 2] + m[2, 1]) / s
    else:
        s = np.sqrt(1.0 + m[2, 2] - m[0, 0] - m[1, 1]) * 2
        w = (m[1, 0] - m[0, 1]) / s; x = (m[0, 2] + m[2, 0]) / s; y = (m[1, 2] + m[2, 1]) / s; z = 0.25 * s
    q = np.array([x, y, z, w])
    return q / np.linalg.norm(q)


def rot(axis, ang):
    """Rotation matrix about axis (3-vector) by ang radians."""
    a = np.asarray(axis, float)
    n = np.linalg.norm(a)
    if n < 1e-12 or abs(ang) < 1e-12:
        return np.eye(3)
    a = a / n
    c, s = np.cos(ang), np.sin(ang)
    x, y, z = a
    C = 1 - c
    return np.array([[c + x * x * C, x * y * C - z * s, x * z * C + y * s],
                     [y * x * C + z * s, c + y * y * C, y * z * C - x * s],
                     [z * x * C - y * s, z * y * C + x * s, c + z * z * C]])


def rx(a): return rot((1, 0, 0), a)
def ry(a): return rot((0, 1, 0), a)
def rz(a): return rot((0, 0, 1), a)


def euler(x=0., y=0., z=0.):
    """Character-space rotation: yaw (Y) * pitch (X) * roll (Z)."""
    return ry(y) @ rx(x) @ rz(z)


def align(a, b):
    """Minimal rotation taking direction a onto direction b."""
    a = np.asarray(a, float); b = np.asarray(b, float)
    a = a / np.linalg.norm(a); b = b / np.linalg.norm(b)
    v = np.cross(a, b)
    c = float(np.dot(a, b))
    s = np.linalg.norm(v)
    if s < 1e-9:
        if c > 0:
            return np.eye(3)
        p = np.cross(a, [1, 0, 0])
        if np.linalg.norm(p) < 1e-6:
            p = np.cross(a, [0, 1, 0])
        return rot(p, np.pi)
    return rot(v, np.arctan2(s, c))


def frame(fwd, up):
    """Orthonormal basis matrix whose columns are (side, up', fwd)."""
    f = np.asarray(fwd, float); f = f / np.linalg.norm(f)
    u = np.asarray(up, float)
    s = np.cross(u, f); s /= np.linalg.norm(s)
    u = np.cross(f, s)
    return np.column_stack([s, u, f])


def slerp_m(a, b, t):
    """Interpolate rotation matrices."""
    r = a.T @ b
    ang = np.arccos(np.clip((np.trace(r) - 1) / 2, -1, 1))
    if ang < 1e-9:
        return a.copy()
    ax = np.array([r[2, 1] - r[1, 2], r[0, 2] - r[2, 0], r[1, 0] - r[0, 1]])
    if np.linalg.norm(ax) < 1e-9:
        # 180 degrees
        w, v = np.linalg.eigh(r + r.T)
        ax = v[:, -1]
    return a @ rot(ax, ang * t)


def rot_angle(m):
    return float(np.arccos(np.clip((np.trace(m) - 1) / 2, -1, 1)))


def mat_log(m):
    ang = rot_angle(m)
    if ang < 1e-9:
        return np.zeros(3)
    ax = np.array([m[2, 1] - m[1, 2], m[0, 2] - m[2, 0], m[1, 0] - m[0, 1]])
    n = np.linalg.norm(ax)
    if n < 1e-9:
        w, v = np.linalg.eigh(m + m.T)
        ax = v[:, -1]; n = 1.0
    return ax / n * ang


def mat_exp(v):
    a = np.linalg.norm(v)
    return rot(v, a) if a > 1e-12 else np.eye(3)


class Skeleton:
    def __init__(self, glb: Glb):
        g = glb.g
        skin = g['skins'][0]
        self.joint_nodes = skin['joints']
        names = [g['nodes'][j]['name'] for j in self.joint_nodes]
        self.names = names
        self.idx = {n: i for i, n in enumerate(names)}
        node_to_j = {nd: i for i, nd in enumerate(self.joint_nodes)}
        self.parent = [-1] * len(names)
        for i, nd in enumerate(self.joint_nodes):
            for c in g['nodes'][nd].get('children', []):
                if c in node_to_j:
                    self.parent[node_to_j[c]] = i
        self.lt = np.array([g['nodes'][j].get('translation', [0, 0, 0]) for j in self.joint_nodes], float)
        self.lr = np.array([q2m(g['nodes'][j].get('rotation', [0, 0, 0, 1])) for j in self.joint_nodes])
        for j in self.joint_nodes:
            assert 'scale' not in g['nodes'][j] or np.allclose(g['nodes'][j]['scale'], 1)
        # topological order
        order = []
        seen = set()
        while len(order) < len(names):
            for i in range(len(names)):
                if i not in seen and (self.parent[i] < 0 or self.parent[i] in seen):
                    order.append(i); seen.add(i)
        self.order = order
        self.gr, self.gp = self.fk(self.lr, self.lt)
        self.ibm = glb.accessor(skin['inverseBindMatrices']).reshape(-1, 4, 4).transpose(0, 2, 1)

    def fk(self, lr, lt):
        n = len(self.names)
        gr = np.zeros((n, 3, 3)); gp = np.zeros((n, 3))
        for i in self.order:
            p = self.parent[i]
            if p < 0:
                gr[i] = lr[i]; gp[i] = lt[i]
            else:
                gr[i] = gr[p] @ lr[i]; gp[i] = gp[p] + gr[p] @ lt[i]
        return gr, gp

    def children(self, i):
        return [k for k in range(len(self.names)) if self.parent[k] == i]

    def subtree(self, i):
        out = [i]
        for c in self.children(i):
            out += self.subtree(c)
        return out
