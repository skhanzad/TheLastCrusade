"""Minimal BVH reader (text only, nothing from the data folder is ever executed) + vectorised forward kinematics.

The CMU (cgspeed 2010) BVHs: Y up, the actor faces +Z in the frame-one T pose, +X = actor's left,
units 1/0.45 inch (x 0.056444 -> metres), sampled at 120 fps. Joint rotation = product of the channel
rotations in the order they are listed (Z Y X -> Rz @ Ry @ Rx)."""
import numpy as np

CMU_SCALE = (1.0 / 0.45) * 2.54 / 100.0


def _axis_mats(axis, ang):
    c, s = np.cos(ang), np.sin(ang)
    n = len(ang)
    m = np.zeros((n, 3, 3))
    if axis == 'X':
        m[:, 0, 0] = 1; m[:, 1, 1] = c; m[:, 1, 2] = -s; m[:, 2, 1] = s; m[:, 2, 2] = c
    elif axis == 'Y':
        m[:, 1, 1] = 1; m[:, 0, 0] = c; m[:, 0, 2] = s; m[:, 2, 0] = -s; m[:, 2, 2] = c
    else:
        m[:, 2, 2] = 1; m[:, 0, 0] = c; m[:, 0, 1] = -s; m[:, 1, 0] = s; m[:, 1, 1] = c
    return m


class BVH:
    def __init__(self, path, scale=CMU_SCALE):
        txt = open(path, 'r', encoding='ascii', errors='replace').read()
        head, motion = txt.split('MOTION', 1)
        tok = head.split()
        self.names, self.parent, self.offset, self.chans = [], [], [], []
        self.end_offset = {}
        stack = []
        i = 0
        cur = -1
        while i < len(tok):
            t = tok[i]
            if t in ('ROOT', 'JOINT'):
                name = tok[i + 1]
                self.names.append(name)
                self.parent.append(stack[-1] if stack else -1)
                self.offset.append(np.zeros(3)); self.chans.append([])
                cur = len(self.names) - 1
                i += 2
            elif t == 'End':
                # End Site { OFFSET x y z }
                j = tok.index('OFFSET', i)
                self.end_offset[stack[-1]] = np.array([float(x) for x in tok[j + 1:j + 4]]) * scale
                k = tok.index('}', j)
                i = k + 1
            elif t == '{':
                stack.append(cur)
                i += 1
            elif t == '}':
                stack.pop()
                i += 1
            elif t == 'OFFSET':
                self.offset[cur] = np.array([float(x) for x in tok[i + 1:i + 4]]) * scale
                i += 4
            elif t == 'CHANNELS':
                n = int(tok[i + 1])
                self.chans[cur] = tok[i + 2:i + 2 + n]
                i += 2 + n
            else:
                i += 1
        lines = motion.strip().splitlines()
        nf = int(lines[0].split(':')[1])
        self.dt = float(lines[1].split(':')[1])
        data = np.array([[float(x) for x in l.split()] for l in lines[2:2 + nf]])
        self.data = data
        self.idx = {n: k for k, n in enumerate(self.names)}
        self.offset = np.array(self.offset)
        self.scale = scale
        self.nf = len(data)

    def fk(self, frames=None):
        """Global rotations (F,J,3,3) and positions (F,J,3) in metres."""
        d = self.data if frames is None else self.data[frames]
        F = len(d)
        J = len(self.names)
        G = np.zeros((F, J, 3, 3)); P = np.zeros((F, J, 3))
        col = 0
        for j in range(J):
            R = np.broadcast_to(np.eye(3), (F, 3, 3)).copy()
            pos = None
            for ch in self.chans[j]:
                v = d[:, col]; col += 1
                if ch.endswith('position'):
                    if pos is None:
                        pos = np.zeros((F, 3))
                    pos[:, 'XYZ'.index(ch[0])] = v * self.scale
                else:
                    R = R @ _axis_mats(ch[0], np.radians(v))
            p = self.parent[j]
            if p < 0:
                G[:, j] = R
                P[:, j] = (pos if pos is not None else 0) + self.offset[j]
            else:
                G[:, j] = G[:, p] @ R
                P[:, j] = P[:, p] + np.einsum('fij,j->fi', G[:, p], self.offset[j]) + \
                    (np.einsum('fij,fj->fi', G[:, p], pos) if pos is not None else 0)
        return G, P

    def end_site(self, G, P, j):
        """global position of joint j's end site"""
        name = self.names[j] if isinstance(j, int) else j
        k = self.idx[name]
        return P[:, k] + np.einsum('fij,j->fi', G[:, k], self.end_offset[k])
