"""Crossbowman: replace the generated crossbow (a stubby T-bar hanging from the fist) with a modelled one.

  python -I Workflows/Roster/xbow_prop.py            -> work/Rigged/Units/Crossbowman.glb + Crossbowman.prop.json

Reads the auto-rigged original (models.py rig output, kept as work/Rigged/Source/Crossbowman.glb; copied there on the
first run), cuts the old prop out of the fist, and appends a crossbow skinned 100 % to Hand.R:
  tiller (stock) through the fist hole, the right hand at the trigger lever; nut 0.17 m ahead of the hand; a 0.62 m
  composite prod at the nose, bridled, with the string spanned to the nut; an iron stirrup in front of the prod.
The prop frame (grip point, axis toward the prod, edge = top of the tiller) goes to the .prop.json sidecar, which
Workflows/Animation/rig.py uses instead of fitting the prop from its vertices.

Frame (bind pose): the tiller runs along the old bar's line through the fist, prod on the thumb side (the forearm
leans toward it, the oblique power grip); the tiller top is chosen so the hand-forearm relation of the bind pose
holds when the crossbow is shouldered level (elbow down and out), which keeps the aiming wrist natural.
"""
import json, shutil, sys, io
from pathlib import Path
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / 'Workflows' / 'Roster' / 'work'
sys.path.insert(0, str(ROOT / 'Workflows' / 'Animation'))
from glb import Glb  # noqa: E402

SRC = WORK / 'Rigged' / 'Source' / 'Crossbowman.glb'
OUT = WORK / 'Rigged' / 'Units' / 'Crossbowman.glb'

# ------------------------------------------------------------------------------------------------ dimensions (m)
NUT_X, PROD_X, SPAN, DRAWBACK = 0.17, 0.46, 0.31, 0.07       # along the tiller from the grip; prod half-span
BRACE_X = 0.34                                                 # resting string (brace height ~0.12 m)
STIRRUP_TIP = 0.69
# tiller stations: (x, half width, half height, centre height)
TILLER = [(-0.34, 0.020, 0.036, -0.022), (-0.26, 0.021, 0.036, -0.020), (-0.13, 0.017, 0.024, -0.006),
          (0.00, 0.016, 0.021, 0.000), (0.10, 0.019, 0.024, 0.002), (0.22, 0.020, 0.025, 0.003),
          (0.42, 0.019, 0.024, 0.002), (0.505, 0.023, 0.028, 0.000)]
TARGET = {'wood': (112, 74, 42), 'prod': (66, 46, 32), 'iron': (72, 72, 74), 'string': (196, 186, 160),
          'nut': (205, 196, 172), 'cord': (58, 44, 34)}


def _colour_classes(g, UV):
    from PIL import Image
    G = g.g
    ti = G['materials'][0]['pbrMetallicRoughness']['baseColorTexture']['index']
    A = np.asarray(Image.open(io.BytesIO(g.view_bytes(G['images'][G['textures'][ti]['source']]['bufferView'])))
                   .convert('RGB')).astype(float)
    h, w = A.shape[:2]
    C = A[np.clip((UV[:, 1] % 1) * h, 0, h - 1).astype(int), np.clip((UV[:, 0] % 1) * w, 0, w - 1).astype(int)]
    r_, b_ = C[:, 0], C[:, 2]
    wood = (b_ / (r_ + 1) < 0.45) & (r_ < 150)
    metal = (np.ptp(C, axis=1) < 28) & (r_ < 135)
    return A, wood, metal


def _frame_dirs(P, wR, wood, metal, jw):
    """grip point, tiller axis (toward the prod) and tiller top, in the bind pose.
    The generated fist is a lump (no hole): the tiller runs along its long axis across the forearm (the knuckle line,
    front-back for this hanging hand, palm toward the thigh), the prod end on the thumb side (forward) and tilted
    toward the fingers like any power grip; the grip point is the lump's centre, a centimetre toward the palm."""
    hand, elbow = jw['Hand.R'], jw['LowerArm.R']
    f = hand - elbow; f /= np.linalg.norm(f)
    fist = P[(wR >= 0.9) & ~wood & ~metal & (np.linalg.norm(P - hand, axis=1) < 0.16) & ((P - hand) @ f > 0.0)]
    c = fist.mean(0)
    e1 = np.linalg.svd(fist - c, full_matrices=False)[2][0]
    e1 = e1 - f * (e1 @ f); e1 /= np.linalg.norm(e1)
    e2 = np.cross(f, e1)
    best = None
    for ang in np.radians(np.arange(0, 180, 3)):
        dv = np.cos(ang) * e1 + np.sin(ang) * e2
        ext = np.ptp((fist - c) @ dv)
        if best is None or ext > best[0]:
            best = (ext, dv)
    long_ = best[1] if best[1][2] > 0 else -best[1]          # thumb forward
    narrow = np.cross(f, long_)                                # palm / back of the hand axis
    palm = narrow if narrow[0] > 0 else -narrow                # the palm faces the thigh (+X = medial for the R hand)
    a = long_ + 0.25 * f; a /= np.linalg.norm(a)
    o = c + 0.01 * palm
    # top of the tiller: keep the bind hand/forearm relation with the crossbow shouldered (forearm up-in-forward)
    fw = np.array([0.5, 0.45, 0.72]); fw /= np.linalg.norm(fw)
    fp = f - a * (a @ f); fp /= np.linalg.norm(fp)
    z = np.array([0, 0, 1.0])
    wp = fw - z * fw[2]; wp /= np.linalg.norm(wp)
    Fb = np.stack([np.cross(fp, a), fp, a], 1)
    Fw = np.stack([np.cross(wp, z), wp, z], 1)
    u = (Fb @ Fw.T) @ np.array([0, 1.0, 0])     # world up in the bind frame
    u -= a * (u @ a); u /= np.linalg.norm(u)
    return o, a, u, f


# ------------------------------------------------------------------------------------------------ geometry
class Mesh:
    def __init__(self):
        self.P, self.N, self.T, self.part = [], [], [], []

    def add(self, P, N, T, part):
        b = sum(len(p) for p in self.P)
        self.P.append(np.asarray(P, float)); self.N.append(np.asarray(N, float))
        self.T.append(np.asarray(T, int) + b); self.part += [part] * len(P)


def _orient(P, T, centre_fn):
    """flip triangles whose normal points toward the inside reference"""
    T = np.array(T)
    a, b, c = P[T[:, 0]], P[T[:, 1]], P[T[:, 2]]
    n = np.cross(b - a, c - a)
    cen = (a + b + c) / 3
    out = cen - centre_fn(cen)
    flip = (n * out).sum(1) < 0
    T[flip] = T[flip][:, [0, 2, 1]]
    return T


def tube(m, pts, sides, rad, part, up=(0, 1, 0), caps=True):
    """loft a ring profile along a polyline. rad: per point (rz, ry) half sizes (z across, y up) or scalar"""
    pts = np.asarray(pts, float)
    n = len(pts)
    rad = [(r, r) if np.isscalar(r) else r for r in (rad if isinstance(rad, (list, tuple)) and len(rad) == n else [rad] * n)]
    tang = np.gradient(pts, axis=0); tang /= np.linalg.norm(tang, axis=1, keepdims=True)
    up = np.asarray(up, float)
    ring, nrm = [], []
    ang = np.pi * 2 * (np.arange(sides) + 0.5) / sides
    for i in range(n):
        t = tang[i]
        yv = up - t * (up @ t)
        if np.linalg.norm(yv) < 1e-6:
            yv = np.array([0, 0, 1.0]) - t * t[2]
        yv /= np.linalg.norm(yv)
        zv = np.cross(t, yv)
        rz, ry = rad[i]
        for a in ang:
            ring.append(pts[i] + zv * np.cos(a) * rz + yv * np.sin(a) * ry)
            nv = zv * np.cos(a) / max(rz, 1e-6) + yv * np.sin(a) / max(ry, 1e-6)
            nrm.append(nv / np.linalg.norm(nv))
    T = []
    for i in range(n - 1):
        for k in range(sides):
            a0, a1 = i * sides + k, i * sides + (k + 1) % sides
            b0, b1 = a0 + sides, a1 + sides
            T += [(a0, b0, b1), (a0, b1, a1)]
    ring = np.array(ring)
    seg = np.repeat(pts, sides, axis=0)
    T = _orient(ring, T, lambda cen: pts[np.argmin(np.linalg.norm(cen[:, None] - pts[None], axis=2), axis=1)])
    m.add(ring, nrm, T, part)
    if caps:
        for i, s in ((0, -1), (n - 1, 1)):
            cp = ring[i * sides:(i + 1) * sides]
            ctr = pts[i]
            P = np.vstack([cp, ctr[None]])
            Tc = [(k, (k + 1) % sides, sides) for k in range(sides)]
            Tc = _orient(P, Tc, lambda cen: cen - tang[i] * s)
            m.add(P, np.tile(tang[i] * s, (sides + 1, 1)), Tc, part)


def box(m, lo, hi, part):
    lo, hi = np.asarray(lo, float), np.asarray(hi, float)
    c = (lo + hi) / 2
    for ax in range(3):
        for s in (-1, 1):
            n = np.zeros(3); n[ax] = s
            u, v = [i for i in range(3) if i != ax]
            q = []
            for du, dv in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                p = c.copy(); p[ax] = hi[ax] if s > 0 else lo[ax]
                p[u] = hi[u] if du > 0 else lo[u]; p[v] = hi[v] if dv > 0 else lo[v]
                q.append(p)
            q = np.array(q)
            T = _orient(q, [(0, 1, 2), (0, 2, 3)], lambda cen: cen - n)
            m.add(q, np.tile(n, (4, 1)), T, part)


def crossbow():
    """local frame: x along the tiller toward the prod, y = tiller top, z = x cross y"""
    m = Mesh()
    xs = np.array([s[0] for s in TILLER])
    tube(m, [(x, yc, 0) for x, _, _, yc in TILLER], 8, [(hw, hh) for _, hw, hh, _ in TILLER], 'wood')
    top = lambda x: float(np.interp(x, xs, [s[3] + s[2] for s in TILLER]))
    # nut (horn) across the tiller top, the string caught on it
    tube(m, [(NUT_X, top(NUT_X) + 0.004, -0.024), (NUT_X, top(NUT_X) + 0.004, 0.024)], 6, 0.015, 'nut', up=(0, 1, 0))
    # prod: a composite bow bent back at the tips by the spanned string
    s = np.linspace(-1, 1, 11)
    pp = [(PROD_X - DRAWBACK * si ** 2, 0.0, SPAN * si) for si in s]
    pr = [(0.009 + 0.006 * (1 - abs(si)), 0.012 + 0.008 * (1 - abs(si))) for si in s]
    # tube() radii are (across the path, up): across = along the tiller here
    tube(m, pp, 6, pr, 'prod', up=(0, 1, 0))
    box(m, (PROD_X - 0.022, -0.032, -0.03), (PROD_X + 0.03, 0.032, 0.03), 'cord')           # bridle lashing
    for sg in (-1, 1):
        tip = np.array([PROD_X - DRAWBACK, 0.0, SPAN * sg])
        nut = np.array([NUT_X + 0.006, top(NUT_X) + 0.012, 0.012 * sg])
        tube(m, [tip, nut], 4, 0.0032, 'string', up=(0, 1, 0), caps=False)
    # stirrup: an iron loop in the plane of the prod, in front of the nose
    st = [(0.49, 0.0, -0.027), (0.56, 0.0, -0.05), (0.63, 0.0, -0.064), (0.675, 0.0, -0.045), (STIRRUP_TIP, 0.0, 0.0),
          (0.675, 0.0, 0.045), (0.63, 0.0, 0.064), (0.56, 0.0, 0.05), (0.49, 0.0, 0.027)]
    tube(m, st, 5, 0.0065, 'iron', up=(0, 1, 0))
    # trigger lever (tickler) under the tiller, pivoting below the nut
    tube(m, [(NUT_X - 0.01, -0.024, 0.0), (0.02, -0.04, 0.0), (-0.20, -0.05, 0.0)], 4, (0.006, 0.008), 'iron', up=(0, 1, 0))
    P = np.vstack(m.P); N = np.vstack(m.N); T = np.vstack(m.T)
    return P, N, T, np.array(m.part)


# ------------------------------------------------------------------------------------------------ texture anchors
def _uv_anchors(A, UV, prop_mask, R=12):
    """per part: the UV of a texel whose (2R+1)^2 neighbourhood is closest to the part colour and most uniform
    (uniform at the far LOD's 512 texture and down the mips)"""
    h, w = A.shape[:2]
    from numpy.lib.stride_tricks import sliding_window_view as swv
    pad = np.pad(A, ((R, R), (R, R), (0, 0)), mode='edge')
    win = swv(pad, (2 * R + 1, 2 * R + 1), axis=(0, 1))
    out = {}
    px = np.clip((UV[:, 0] % 1) * w, 0, w - 1).astype(int); py = np.clip((UV[:, 1] % 1) * h, 0, h - 1).astype(int)
    for part, tgt in TARGET.items():
        pool = np.where(prop_mask)[0] if part in ('wood', 'iron', 'prod', 'cord') else np.arange(len(UV))
        pool = pool[:: max(1, len(pool) // 3000)]
        best = None
        for i in pool:
            patch = win[py[i], px[i]]          # (3, 9, 9)
            mu = patch.reshape(3, -1).mean(1); sd = patch.reshape(3, -1).std(1).mean()
            cost = np.abs(mu - tgt).sum() + 2.0 * sd
            if best is None or cost < best[0]:
                best = (cost, i, mu)
        out[part] = (UV[best[1]].copy(), best[2])
    return out


def build(src=SRC, out=OUT):
    if not src.exists():
        src.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(out, src)       # first run: keep the auto-rigged original
    g = Glb(src)
    G = g.g
    pr = G['meshes'][0]['primitives'][0]
    at = pr['attributes']
    arr = {k: g.accessor(v) for k, v in at.items()}
    P, J, W, UV = arr['POSITION'], arr['JOINTS_0'].astype(int), arr['WEIGHTS_0'], arr['TEXCOORD_0']
    T = g.accessor(pr['indices']).reshape(-1, 3).astype(np.int64)
    sk = G['skins'][0]
    names = [G['nodes'][j]['name'] for j in sk['joints']]
    ibm = g.accessor(sk['inverseBindMatrices']).reshape(-1, 4, 4).transpose(0, 2, 1)
    jw = {n: np.linalg.inv(ibm[i])[:3, 3] for i, n in enumerate(names)}
    hr = names.index('Hand.R')
    wR = np.where(J == hr, W, 0).sum(1)
    A, wood, metal = _colour_classes(g, UV)
    o, a, u, f = _frame_dirs(P, wR, wood, metal, jw)
    zf = np.cross(a, u)

    # ---- the old prop: hand-bound wood and metal, and every hand-bound vertex off the fist
    d = np.linalg.norm(P - o, axis=1)
    above = (P - jw['Hand.R']) @ f < -0.02                      # wrist / sleeve side
    old = (wR >= 0.5) & ~above & ((d > 0.13) | wood | metal)
    anchors = _uv_anchors(A, UV, old)
    keep_t = ~old[T].any(1)
    # crumbs of the old prop left floating by the cut (welded only through deleted triangles)
    T1 = T[keep_t]
    par = np.arange(len(P))

    def find(x):
        while par[x] != x:
            par[x] = par[par[x]]; x = par[x]
        return x
    key = np.unique(np.round(P / 1e-5).astype(np.int64), axis=0, return_inverse=True)[1].ravel()
    for t0, t1, t2 in key[T1]:
        r0, r1, r2 = find(t0), find(t1), find(t2)
        par[r1] = r0; par[find(r2)] = r0
    roots = np.array([find(k) for k in key])
    ids, cnt = np.unique(roots[T1[:, 0]], return_counts=True)
    small = set(ids[cnt < 60].tolist())
    crumb = np.array([roots[t[0]] in small for t in T1]) & (np.linalg.norm(P[T1[:, 0]] - o, axis=1) < 0.4)
    keep_t[np.where(keep_t)[0][crumb]] = False
    T = T[keep_t]
    used = np.zeros(len(P), bool); used[T.ravel()] = True
    remap = -np.ones(len(P), np.int64); remap[used] = np.arange(used.sum())
    T = remap[T]
    arr = {k: v[used] for k, v in arr.items()}
    nv0 = int(used.sum())

    # ---- the new crossbow
    Pl, Nl, Tl, part = crossbow()
    Rm = np.stack([a, u, zf], 1)              # local -> model
    Pn = o + Pl @ Rm.T
    Nn = Nl @ Rm.T
    UVn = np.array([anchors[p][0] for p in part], np.float32)
    tg = np.cross(Nn, np.tile(u, (len(Nn), 1)))
    bad = np.linalg.norm(tg, axis=1) < 1e-4
    tg[bad] = np.cross(Nn[bad], a)
    tg /= np.linalg.norm(tg, axis=1, keepdims=True)
    new = {'POSITION': Pn.astype(np.float32), 'NORMAL': Nn.astype(np.float32), 'TEXCOORD_0': UVn,
           'TANGENT': np.c_[tg, np.ones(len(tg))].astype(np.float32),
           'JOINTS_0': np.tile([hr, 0, 0, 0], (len(Pn), 1)), 'WEIGHTS_0': np.tile([1.0, 0, 0, 0], (len(Pn), 1))}
    for k in list(at):
        ac = G['accessors'][at[k]]
        merged = np.vstack([arr[k].astype(np.float64), new[k].astype(np.float64)])
        at[k] = g.add_accessor(merged, ac['type'], ac['componentType'], target=34962, minmax=(k == 'POSITION'),
                               normalized=bool(ac.get('normalized')))
    Tall = np.vstack([T, Tl + nv0]).astype(np.uint32)
    pr['indices'] = g.add_accessor(Tall.ravel(), 'SCALAR', 5125, target=34963)
    g.compact()
    out.parent.mkdir(parents=True, exist_ok=True)
    tmp = out.with_suffix('.tmp.glb')
    g.save(tmp)
    tmp.replace(out)
    side = {'kind': 'blade', 'joint': 'Hand.R', 'origin': o.round(5).tolist(), 'axis': a.round(5).tolist(),
            'edge': u.round(5).tolist(), 'lo': float(TILLER[0][0]), 'hi': STIRRUP_TIP, 'first_vertex': nv0,
            'nut': NUT_X, 'brace': BRACE_X, 'prod': PROD_X, 'span': 2 * SPAN, 'stirrup': STIRRUP_TIP, 'lod_boost': 6.0,
            'removed_tris': int((~keep_t).sum()), 'added_tris': int(len(Tl)),
            'uv': {k: [round(float(x), 5) for x in v[0]] + [int(c) for c in v[1]] for k, v in anchors.items()}}
    out.with_suffix('.prop.json').write_text(json.dumps(side, indent=1))
    print('crossbow', out, 'removed', side['removed_tris'], 'added', side['added_tris'], 'tris; frame', side['origin'],
          side['axis'], side['edge'])
    return side


def ensure():
    """(re)build when the sidecar is missing or older than this script / the source"""
    sc = OUT.with_suffix('.prop.json')
    me = Path(__file__).stat().st_mtime
    if sc.exists() and OUT.exists() and sc.stat().st_mtime >= me and (not SRC.exists() or sc.stat().st_mtime >= SRC.stat().st_mtime):
        return json.loads(sc.read_text())
    return build()


if __name__ == '__main__':
    build()
