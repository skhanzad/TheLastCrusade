"""Keyframe tracks with time-scaled Catmull-Rom (cardinal) interpolation; loops wrap, one-shots ease at the ends."""
import numpy as np


class Keys:
    def __init__(self, keys, length, loop, base):
        """keys: list of dicts with 't' plus channels. Missing channels carry over from the previous key
        (or `base` for the first key). Key flag 'stop': zero velocity at that key."""
        self.length = length
        self.loop = loop
        keys = sorted(keys, key=lambda k: k['t'])
        full = []
        prev = dict(base)
        for k in keys:
            cur = dict(prev)
            for c, v in k.items():
                if c in ('t', 'stop'):
                    continue
                cur[c] = v
            cur = {c: (None if v is None else np.atleast_1d(np.asarray(v, float))) for c, v in cur.items()}
            full.append((k['t'], cur, k.get('stop', False)))
            prev = cur
        # fill channels introduced later back into earlier keys from base
        chans = set()
        for _, c, _ in full:
            chans.update(c.keys())
        self.chans = sorted(chans)
        self.T = np.array([t for t, _, _ in full])
        self.V = [c for _, c, _ in full]
        self.S = [s for _, _, s in full]
        self.base = base

    def sample(self, t):
        T = self.T
        n = len(T)
        out = {}
        if self.loop:
            t = t % self.length
        else:
            t = min(max(t, T[0]), T[-1])
        # segment
        if self.loop:
            ext_T = np.concatenate([T - self.length, T, T + self.length])
            ext_V = self.V * 3
            ext_S = self.S * 3
            i = np.searchsorted(ext_T, t, side='right') - 1
        else:
            ext_T, ext_V, ext_S = T, self.V, self.S
            i = min(np.searchsorted(T, t, side='right') - 1, n - 2) if n > 1 else 0
        if n == 1:
            return {c: (None if v is None else v.copy()) for c, v in self.V[0].items()}
        j = i + 1
        t0, t1 = ext_T[i], ext_T[j]
        u = 0.0 if t1 <= t0 else (t - t0) / (t1 - t0)
        h00 = 2 * u ** 3 - 3 * u ** 2 + 1; h10 = u ** 3 - 2 * u ** 2 + u
        h01 = -2 * u ** 3 + 3 * u ** 2; h11 = u ** 3 - u ** 2
        dt = t1 - t0

        def tangent(k):
            if ext_S[k]:
                return None
            if k - 1 < 0 or k + 1 >= len(ext_T):
                return None
            return k
        for c in self.chans:
            v0 = ext_V[i].get(c); v1 = ext_V[j].get(c)
            if v0 is None or v1 is None:
                out[c] = v0 if u < 0.5 else v1
                if out[c] is None:
                    out[c] = v1 if v1 is not None else v0
                continue

            def m(k):
                if tangent(k) is None:
                    return np.zeros_like(ext_V[k][c])
                a = ext_V[k - 1].get(c); b = ext_V[k + 1].get(c)
                if a is None or b is None:
                    return np.zeros_like(ext_V[k][c])
                return (b - a) / (ext_T[k + 1] - ext_T[k - 1])
            out[c] = h00 * v0 + h10 * dt * m(i) + h01 * v1 + h11 * dt * m(j)
        return out


def smooth(u):
    u = np.clip(u, 0, 1)
    return u * u * (3 - 2 * u)


def ease_in(u):
    u = np.clip(u, 0, 1)
    return u * u
