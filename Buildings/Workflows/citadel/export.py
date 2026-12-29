"""Export a Kit: <Model>.glb (Main + Detail + special nodes), <Model>_frac.glb (Voronoi chunks),
<Model>_site.glb (construction kit) and a meta entry."""
import math
import numpy as np
from kit import (Face, Piece, Kit, Glb, tessellate, finish_arrays, dedupe, concat, occluder_boxes, shift, L,
                 STRUCT, ROOF, DECOR, TIMBERWORK, CLOTH, FOLIAGE, _norm, _basis)

INNER = L['RubbleCore']


# --------------------------------------------------------------------------------------------
# Main model
# --------------------------------------------------------------------------------------------
def export_model(K, path, boxes=None, merge_detail=False):
    boxes = occluder_boxes(K.pieces) if boxes is None else boxes
    groups = {}
    for pc in K.pieces:
        groups.setdefault(pc.node, []).append(pc)
    # a handful of small details is not worth its own draw call (wall segments are instanced by the dozen;
    # village houses always merge: they are multimeshed per village, one draw call per model)
    if 'Detail' in groups and (merge_detail or sum(len(pc.faces) for pc in groups['Detail']) < 160):
        groups.setdefault('Main', []).extend(groups.pop('Detail'))
    g = Glb()
    stats = dict(tris=0, verts=0)
    for name, pcs in groups.items():
        faces = [f for pc in pcs for f in pc.faces]
        arr = finish_arrays(tessellate(faces), boxes)
        if arr is None:
            continue
        origin = K.nodes.get(name)
        if origin is not None:
            arr = shift(arr, origin)
        d = dedupe(arr)
        stats['tris'] += len(d['idx']) // 3
        stats['verts'] += len(d['pos'])
        m = g.mesh(name, [('Masonry', d)])
        g.node(name, m, origin)
    g.write(path)
    return stats


def bounds(K):
    p = np.concatenate([pc.points() for pc in K.pieces])
    return p.min(0), p.max(0)


def heights(K):
    st, roof = [0.0], [0.0]
    for pc in K.pieces:
        for f in pc.faces:
            if f.cls == STRUCT and pc.solid and pc.volume() > 1.5:
                st.append(float(f.p[:, 1].max()))
            elif f.cls in (ROOF, TIMBERWORK):
                roof.append(float(f.p[:, 1].max()))
    return max(st), max(roof)


# --------------------------------------------------------------------------------------------
# Voronoi fracture
# --------------------------------------------------------------------------------------------
def clip_solid(faces, n, d, eps=1e-7):
    """Keep the part of a closed convex solid with n.p <= d. Returns faces (with an Inner cap) or None."""
    out = []
    cap = []
    cut = False
    for f in faces:
        s = f.p @ n - d
        if np.all(s <= eps):
            out.append(f)
            continue
        cut = True
        if np.all(s >= -eps):
            for i in range(len(s)):
                if abs(s[i]) <= eps:
                    cap.append(f.p[i])
            continue
        poly = []
        k = len(s)
        for i in range(k):
            a, b = f.p[i], f.p[(i + 1) % k]
            sa, sb = s[i], s[(i + 1) % k]
            ina, inb = sa <= eps, sb <= eps
            if ina:
                poly.append(a)
                if abs(sa) <= eps:
                    cap.append(a)
            if ina != inb:
                t = sa / (sa - sb)
                q = a + (b - a) * t
                poly.append(q)
                cap.append(q)
        if len(poly) >= 3:
            out.append(f.copy_with(np.array(poly)))
    if not out:
        return None
    if not cut:
        return faces
    if len(cap) >= 3:
        cp = np.array(cap)
        # dedupe
        keep = []
        for p in cp:
            if all(np.linalg.norm(p - q) > 1e-5 for q in keep):
                keep.append(p)
        if len(keep) >= 3:
            cp = np.array(keep)
            c = cp.mean(0)
            t, b = _basis(n)
            ang = np.arctan2((cp - c) @ b, (cp - c) @ t)
            cp = cp[np.argsort(ang)]
            fc = Face(cp, INNER, STRUCT, None, inner=True, tint=(1.0, 1.0, 1.0))
            if np.dot(fc.normal(), n) < 0:
                fc.p = cp[::-1].copy()
                fc.n = None
            out.append(fc)
    return out


def _seeds(K, n, rng, top):
    """Voronoi sites: density rises steeply with height and near the outer faces of each solid, so
    the base breaks into big blocks while parapets, merlons and upper courses shatter."""
    sol = [pc for pc in K.pieces if pc.solid and pc.volume() > 0.5]
    vols = np.array([pc.volume() for pc in sol])
    pr = vols / vols.sum()
    S = []
    tries = 0
    while len(S) < n and tries < n * 300:
        tries += 1
        pc = sol[rng.choice(len(sol), p=pr)]
        lo, hi = pc.aabb()
        p = lo + (hi - lo) * rng.random(3)
        h = min(1.0, max(0.0, p[1] / max(top, 1.0)))
        edge = min(p[0] - lo[0], hi[0] - p[0], p[2] - lo[2], hi[2] - p[2], (hi[1] - p[1]) * 0.7)
        dens = 0.1 + 1.3 * h ** 1.4 + 0.6 * math.exp(-max(edge, 0.0) / 0.7)
        if rng.random() * 2.0 > dens:
            continue
        # keep seeds apart a little (closer allowed up high)
        if S and np.min(np.linalg.norm(np.array(S) - p, axis=1)) < 0.75 - 0.35 * h:
            continue
        S.append(p)
    return np.array(S)


_NZ = None


def _noise(P):
    """Smooth deterministic 3D noise in [-1, 1] (sum of sine products), P: (k, 3)."""
    global _NZ
    if _NZ is None:
        r = np.random.default_rng(1187)
        dirs = r.normal(size=(6, 3))
        dirs /= np.linalg.norm(dirs, axis=1)[:, None]
        lam = np.array([1.3, 1.1, 0.62, 0.55, 0.3, 0.27])
        _NZ = (dirs * (2 * np.pi / lam)[:, None], r.random(6) * 6.283)
    A, ph = _NZ
    s = np.sin(P @ A.T + ph)
    return (s[:, 0] * s[:, 1] + 0.55 * s[:, 2] * s[:, 3] + 0.3 * s[:, 4] * s[:, 5]) / 1.25


def rough_cap(f, min_area=0.5):
    """A planar Inner cap -> displaced triangles (broken-stone relief). The boundary stays exact so
    the chunk stays closed; the displacement is a function of position along the plane's canonical
    normal, so both sides of a cut get the same surface and fit together at rest."""
    P = f.p
    m = len(P)
    if m < 3:
        return [f]
    n = f.normal()
    c = P.mean(0)
    area = 0.5 * np.linalg.norm(sum(np.cross(P[i] - c, P[(i + 1) % m] - c) for i in range(m)))
    if area < min_area:
        return [f]
    r_in = min(np.linalg.norm(np.cross(P[(i + 1) % m] - P[i], c - P[i])) / max(np.linalg.norm(P[(i + 1) % m] - P[i]), 1e-6)
               for i in range(m))
    amp = min(0.11 * math.sqrt(area), 0.2 * r_in, 0.32)
    if amp < 0.03:
        return [f]
    nc = n if (n[0], n[1], n[2]) > (0, 0, 0) else -n
    ring = []
    for i in range(m):
        ring.append(c + (P[i] - c) * 0.6)
        ring.append(c + ((P[i] + P[(i + 1) % m]) * 0.5 - c) * 0.6)
    R = np.array(ring + [c])
    R = R + nc[None, :] * (amp * _noise(R))[:, None]
    C = R[-1]
    out = []

    def tri(a, b, d):
        out.append(f.copy_with(np.array([a, b, d])))
    k2 = 2 * m
    for i in range(m):
        a, b = P[i], P[(i + 1) % m]
        r0, r1, r2 = R[2 * i], R[2 * i + 1], R[(2 * i + 2) % k2]
        tri(a, b, r1)
        tri(a, r1, r0)
        tri(b, r2, r1)
    for k in range(k2):
        tri(R[k], R[(k + 1) % k2], C)
    for g in out:
        g.n = None
        if np.dot(g.normal(), n) < -0.2:
            g.p = g.p[::-1].copy()
            g.n = None
    return out


def fracture(K, path, n_chunks=None, seed=7, boxes=None):
    rng = np.random.default_rng(seed)
    pcs = [pc for pc in K.pieces if pc.node in ('Main', 'Detail') or pc.node in K.nodes]
    sol_vol = sum(pc.volume() for pc in pcs if pc.solid)
    lo, hi = bounds(K)
    top = hi[1]
    if n_chunks is None:
        n_chunks = int(np.clip(sol_vol / 26.0, 20, 150))
    S = _seeds(K, n_chunks, rng, top)
    ns = len(S)
    knn = min(ns - 1, 26)
    D = np.linalg.norm(S[:, None, :] - S[None, :, :], axis=2)
    nbr = np.argsort(D, 1)[:, 1:knn + 1]
    chunks = [[] for _ in range(ns)]
    for pc in pcs:
        c = pc.centroid()
        if not pc.solid or pc.volume() < 0.9:
            k = int(np.argmin(np.linalg.norm(S - c, axis=1)))
            chunks[k].extend(pc.faces)
            continue
        blo, bhi = pc.aabb()
        # distance seed->box and farthest-point distance
        dmin = np.linalg.norm(np.maximum(0, np.maximum(blo - S, S - bhi)), axis=1)
        far = np.linalg.norm(np.maximum(np.abs(S - blo), np.abs(S - bhi)), axis=1)
        m = far.min()
        for i in np.nonzero(dmin <= m + 1e-6)[0]:
            fs = pc.faces
            for j in nbr[i]:
                nv = S[j] - S[i]
                ln = np.linalg.norm(nv)
                if ln < 1e-9:
                    continue
                nv = nv / ln
                d = float(nv @ (S[i] + S[j]) * 0.5)
                pts = np.concatenate([f.p for f in fs])
                if np.all(pts @ nv <= d + 1e-7):
                    continue
                fs = clip_solid(fs, nv, d)
                if fs is None:
                    break
            if fs:
                chunks[i].extend(fs)
    boxes = occluder_boxes(K.pieces) if boxes is None else boxes
    g = Glb()
    k = 0
    tri = 0
    for fs in chunks:
        if not fs:
            continue
        outer = [f for f in fs if not f.inner]
        inner = [g for f in fs if f.inner for g in rough_cap(f)]
        ao = finish_arrays(tessellate(outer, cell=(2.0, 1.2)), boxes)
        ai = finish_arrays(tessellate(inner, cell=(2.0, 1.2)), boxes, ao=False)
        allp = concat([a for a in (ao, ai) if a is not None])
        if allp is None:
            continue
        c = allp['pos'].mean(0)
        prims = []
        if ao is not None:
            prims.append(('Masonry', dedupe(shift(ao, c))))
        if ai is not None:
            prims.append(('Inner', dedupe(shift(ai, c))))
        tri += sum(len(p[1]['idx']) // 3 for p in prims)
        m = g.mesh('chunk_%d' % k, prims)
        g.node('chunk_%d' % k, m, c)
        k += 1
    g.write(path)
    return dict(chunks=k, tris=tri)


# --------------------------------------------------------------------------------------------
# Construction site kit
# --------------------------------------------------------------------------------------------
def _in_mass(m, x, z, pad=0.0):
    if m['kind'] == 'round':
        return math.hypot(x - m['x'], z - m['z']) < m['r'] + pad
    c, s = math.cos(m['yaw']), math.sin(m['yaw'])
    dx, dz = x - m['x'], z - m['z']
    lx = dx * c - dz * s
    lz = dx * s + dz * c
    return abs(lx) < m['sx'] * 0.5 + pad and abs(lz) < m['sz'] * 0.5 + pad


def _perimeter(m, off, step):
    pts = []
    if m['kind'] == 'round':
        r = m['r'] + off
        n = max(6, int(2 * math.pi * r / step))
        for i in range(n + 1):
            a = 2 * math.pi * i / n
            pts.append((m['x'] + r * math.cos(a), m['z'] + r * math.sin(a)))
        return [pts]
    hx, hz = m['sx'] * 0.5 + off, m['sz'] * 0.5 + off
    c, s = math.cos(m['yaw']), math.sin(m['yaw'])
    cs = [(-hx, -hz), (hx, -hz), (hx, hz), (-hx, hz), (-hx, -hz)]
    runs = []
    for i in range(4):
        a, b = cs[i], cs[i + 1]
        L_ = math.hypot(b[0] - a[0], b[1] - a[1])
        n = max(1, int(round(L_ / step)))
        run = []
        for k in range(n + 1):
            t = k / n
            lx, lz = a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t
            run.append((m['x'] + lx * c + lz * s, m['z'] - lx * s + lz * c))
        runs.append(run)
    return runs


def site(K, path, size, culture):
    S = Kit(K.name + '_site', seed=11)
    S.tint_jitter = 0.06
    hx, hz = size[0] * 0.5, size[1] * 0.5
    masses = K.masses
    T = L['Timber']
    stone = L['FrankAshlar'] if culture == 'crusader' else L['FineAshlar']
    # --- Ground: earth patch, stakes, lines -------------------------------------------------------
    with S.node_as('Ground'):
        S.box(0, 0.0, 0, size[0] + 1.6, 0.07, size[1] + 1.6, L['Earth'], solid=False, tint=(1, 1, 1))
        for (x, z) in [(-hx, -hz), (hx, -hz), (hx, hz), (-hx, hz), (0, -hz), (0, hz), (-hx, 0), (hx, 0)]:
            S.box(x, 0, z, 0.08, 0.75, 0.08, T, solid=False)
        cs = [(-hx, -hz), (hx, -hz), (hx, hz), (-hx, hz)]
        for i in range(4):
            a, b = cs[i], cs[(i + 1) % 4]
            S.beam((a[0], 0.55, a[1]), (b[0], 0.55, b[1]), 0.02, 0.02, L['Canvas'], solid=False)
        for m in masses:
            for run in _perimeter(m, 0.0, 1.5):
                for i in range(len(run) - 1):
                    a, b = run[i], run[i + 1]
                    S.beam((a[0], 0.08, a[1]), (b[0], 0.08, b[1]), 0.12, 0.02, L['LimeRender'], solid=False, tint=(1.15, 1.15, 1.1))
    # --- Footing ---------------------------------------------------------------------------------
    with S.node_as('Footing'):
        for m in masses:
            if m['kind'] == 'round':
                S.cyl(m['x'], m['z'], m['r'] + 0.35, -0.9, 0.3, 16, L['Fieldstone'], smooth=False)
            else:
                S.box(m['x'], -0.9, m['z'], m['sx'] + 0.6, 1.2, m['sz'] + 0.6, L['Fieldstone'], yaw=m['yaw'])
    # --- Scaffolding -----------------------------------------------------------------------------
    with S.node_as('Scaffold'):
        if not K.no_scaffold:
            for m in masses:
                h = m['y1'] - m['y0']
                if h < 4.0:
                    continue
                top = m['y1'] + 1.0
                for run in _perimeter(m, 0.85, 2.3):
                    ok = []
                    for (x, z) in run:
                        bad = abs(x) > hx + 2.2 or abs(z) > hz + 2.2
                        for o in masses:
                            if o is not m and _in_mass(o, x, z, 0.35):
                                bad = True
                        ok.append(not bad)
                    for i, (x, z) in enumerate(run):
                        if ok[i]:
                            S.beam((x, -0.2, z), (x, top, z), 0.13, 0.13, T)
                    lv = 2.0
                    while lv < top - 0.3:
                        for i in range(len(run) - 1):
                            if not (ok[i] and ok[i + 1]):
                                continue
                            a, b = run[i], run[i + 1]
                            S.beam((a[0], lv, a[1]), (b[0], lv, b[1]), 0.09, 0.09, T)
                            mid = ((a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5)
                            # plank deck on alternate lifts, putlog into the wall
                            if int(lv / 2.0) % 2 == 0:
                                d = np.array([b[0] - a[0], 0, b[1] - a[1]])
                                ln = np.linalg.norm(d)
                                if ln > 0.1:
                                    d /= ln
                                    nrm = np.array([-d[2], 0, d[0]])
                                    cen = np.array([m['x'], 0, m['z']])
                                    if np.dot(nrm, np.array([mid[0], 0, mid[1]]) - cen) > 0:
                                        nrm = -nrm
                                    p0 = np.array([a[0], lv + 0.1, a[1]]) + nrm * 0.35
                                    p1 = np.array([b[0], lv + 0.1, b[1]]) + nrm * 0.35
                                    S.beam(p0, p1, 0.75, 0.05, L['Boards'], roll_up=(0, 1, 0))
                            if (i + int(lv)) % 3 == 0:
                                S.beam((a[0], lv - 2.0 + 0.1, a[1]), (b[0], lv, b[1]), 0.07, 0.07, T)
                        lv += 2.0
                # a ladder on the first long run
                runs = _perimeter(m, 1.6, 2.3)
                r0 = runs[0]
                if len(r0) >= 2:
                    x, z = r0[len(r0) // 2]
                    lad_h = min(top, 6.2)
                    a = np.array([x, 0, z])
                    cen = np.array([m['x'], 0, m['z']])
                    inw = _norm(cen - a) * 0.55
                    side = np.array([-inw[2], 0, inw[0]])
                    side = side / max(np.linalg.norm(side), 1e-6) * 0.25
                    for sgn in (-1, 1):
                        S.beam(a + side * sgn, a + side * sgn + inw + np.array([0, lad_h, 0]), 0.06, 0.06, T)
                    k = 0.35
                    while k < lad_h:
                        t = k / lad_h
                        p = a + inw * t + np.array([0, k, 0])
                        S.beam(p - side, p + side, 0.04, 0.04, T)
                        k += 0.32
    # --- Roof framing ----------------------------------------------------------------------------
    with S.node_as('Frame'):
        for fr in K.frames:
            _frame(S, fr, T)
    # --- Crane (big builds) ---------------------------------------------------------------------
    top_h = heights(K)[0]
    crane = None
    if top_h > 9.0 and not K.no_scaffold:
        crane = _crane(S, K, size, masses, top_h, T)
    # --- Yard: stone blocks, timber, mortar ------------------------------------------------------
    with S.node_as('Yard'):
        spots = _free_spots(K, size, masses)
        for i, (x, z) in enumerate(spots[:4]):
            kind = i % 3
            with S.at(x, 0, z, S.rng.uniform(-0.4, 0.4)):
                if kind == 0:
                    for a in range(3):
                        for b in range(2 if a < 2 else 1):
                            S.box(-0.7 + b * 1.4 + a * 0.35, a * 0.55, 0, 1.25, 0.52, 0.75, stone, solid=False)
                elif kind == 1:
                    for a in range(3):
                        for b in range(3 - a):
                            S.beam((-2.0, 0.15 + a * 0.26, -0.5 + b * 0.32 + a * 0.16), (2.0, 0.15 + a * 0.26, -0.5 + b * 0.32 + a * 0.16), 0.26, 0.26, T)
                else:
                    S.box(0, 0, 0, 1.4, 0.45, 0.8, L['Boards'], solid=False)
                    S.box(0, 0.42, 0, 1.2, 0.04, 0.6, L['LimeRender'], solid=False, tint=(1.2, 1.2, 1.15))
                    S.blob(1.6, 0.1, 0.2, 0.9, 0.45, 0.8, L['Earth'], n=8, tint=(1.25, 1.12, 0.95))
    S.cls = STRUCT
    # export: every node separate so the game can stage them
    g = Glb()
    groups = {}
    for pc in S.pieces:
        groups.setdefault(pc.node, []).append(pc)
    boxes = occluder_boxes(S.pieces)
    for name, pcs in groups.items():
        faces = [f for pc in pcs for f in pc.faces]
        arr = finish_arrays(tessellate(faces), boxes, ao=name in ('Yard', 'Footing'))
        if arr is None:
            continue
        origin = S.nodes.get(name)
        if origin is not None:
            arr = shift(arr, origin)
        d = dedupe(arr)
        m = g.mesh(name, [('Masonry', d)])
        g.node(name, m, origin)
    g.write(path)
    return dict(crane=crane, nodes=sorted(groups))


def _free_spots(K, size, masses):
    hx, hz = size[0] * 0.5, size[1] * 0.5
    out = []
    cand = []
    for fx in (-0.72, -0.35, 0.0, 0.35, 0.72):
        for fz in (-0.78, -0.4, 0.4, 0.78):
            cand.append((fx * hx, fz * hz))
    cand.sort(key=lambda p: -abs(p[1]) - abs(p[0]) * 0.5)
    for (x, z) in cand:
        if any(_in_mass(m, x, z, 2.2) for m in masses):
            continue
        if any(math.hypot(x - a, z - b) < 3.5 for a, b in out):
            continue
        out.append((x, z))
    if len(out) < 2:
        # outside the footprint, front corners
        out += [(-hx - 1.8, hz * 0.6), (hx + 1.8, -hz * 0.6)]
    return out


def _frame(S, fr, T):
    k = fr['kind']
    if k == 'gable':
        a, b = np.array(fr['a']), np.array(fr['b'])   # ridge ends (world, at ridge height)
        half, eave = fr['half'], fr['eave']
        ax = b - a
        L_ = np.linalg.norm(ax)
        ax = ax / L_
        side = np.array([-ax[2], 0, ax[0]])
        n = max(2, int(L_ / 0.75))
        S.beam(a, b, 0.2, 0.25, T)
        for sgn in (-1, 1):
            p0 = a + side * sgn * half
            p0[1] = eave
            p1 = b + side * sgn * half
            p1[1] = eave
            S.beam(p0, p1, 0.22, 0.18, T)
        for i in range(n + 1):
            r = a + ax * (L_ * i / n)
            for sgn in (-1, 1):
                e = r + side * sgn * (half + 0.3)
                e[1] = eave - 0.15
                S.beam(e, r, 0.12, 0.16, T)
            if i % 3 == 0:
                e1 = r + side * half
                e1[1] = eave
                e2 = r - side * half
                e2[1] = eave
                S.beam(e1, e2, 0.18, 0.2, T)
    elif k in ('cone', 'pyramid'):
        c = np.array(fr['c'])
        r, h = fr['r'], fr['h']
        n = 12 if k == 'cone' else 8
        apex = c + np.array([0, h, 0])
        for i in range(n):
            ang = 2 * math.pi * i / n + (math.pi / 4 if k == 'pyramid' else 0)
            e = c + np.array([math.cos(ang) * r, 0, math.sin(ang) * r])
            S.beam(e, apex, 0.12, 0.14, T)
        for j in range(1, 3):
            t = j / 3.0
            rr = r * (1 - t)
            for i in range(n):
                a0 = 2 * math.pi * i / n
                a1 = 2 * math.pi * (i + 1) / n
                p0 = c + np.array([math.cos(a0) * rr, h * t, math.sin(a0) * rr])
                p1 = c + np.array([math.cos(a1) * rr, h * t, math.sin(a1) * rr])
                S.beam(p0, p1, 0.08, 0.08, T)
    elif k == 'dome':
        c = np.array(fr['c'])
        r, h = fr['r'], fr['h']
        ribs = 8
        seg = 8
        for i in range(ribs):
            ang = math.pi * i / ribs
            d = np.array([math.cos(ang), 0, math.sin(ang)])
            pts = []
            for j in range(seg + 1):
                t = -1 + 2 * j / seg
                x = t * r
                y = h * math.sqrt(max(0.0, 1 - t * t))
                pts.append(c + d * x + np.array([0, y, 0]))
            for j in range(seg):
                S.beam(pts[j], pts[j + 1], 0.12, 0.16, T)
        for y in (0.0, 0.45):
            rr = r * math.sqrt(max(0.0, 1 - y * y))
            for i in range(16):
                a0 = 2 * math.pi * i / 16
                a1 = 2 * math.pi * (i + 1) / 16
                S.beam(c + np.array([math.cos(a0) * rr, y * h, math.sin(a0) * rr]),
                       c + np.array([math.cos(a1) * rr, y * h, math.sin(a1) * rr]), 0.1, 0.1, T)
    elif k == 'flat':
        c = np.array(fr['c'])
        sx, sz = fr['sx'], fr['sz']
        yaw = fr['yaw']
        cs, sn = math.cos(yaw), math.sin(yaw)
        n = max(2, int(sx / 0.8))
        for i in range(n + 1):
            lx = -sx * 0.5 + sx * i / n
            p0 = c + np.array([lx * cs + (-sz * 0.5) * sn, 0, -lx * sn + (-sz * 0.5) * cs])
            p1 = c + np.array([lx * cs + (sz * 0.5) * sn, 0, -lx * sn + (sz * 0.5) * cs])
            S.beam(p0, p1, 0.16, 0.22, T)


def _crane(S, K, size, masses, top_h, T):
    """Treadwheel crane at the freest footprint corner, jib leaning over the building."""
    hx, hz = size[0] * 0.5, size[1] * 0.5
    best = None
    for (x, z) in [(-hx + 2.2, hz - 2.2), (hx - 2.2, hz - 2.2), (-hx + 2.2, -hz + 2.2), (hx - 2.2, -hz + 2.2),
                   (-hx - 1.5, 0), (hx + 1.5, 0), (0, hz + 1.5)]:
        if any(_in_mass(m, x, z, 1.6) for m in masses):
            continue
        best = (x, z)
        break
    if best is None:
        best = (-hx - 2.6, hz * 0.4)
    x, z = best
    yaw = math.atan2(-x, -z)     # face the centre
    wheel_r = 2.1
    jib = min(16.0, top_h + 3.0)
    with S.node_as('Crane'):
        with S.at(x, 0, z, yaw):
            # base frame
            S.beam((-1.6, 0.15, -1.2), (1.6, 0.15, -1.2), 0.25, 0.25, T)
            S.beam((-1.6, 0.15, 1.2), (1.6, 0.15, 1.2), 0.25, 0.25, T)
            S.beam((0, 0.15, -1.6), (0, 0.15, 1.6), 0.25, 0.25, T)
            for sx in (-1.3, 1.3):
                S.beam((sx, 0.2, 0), (sx * 0.15, wheel_r + 0.4, 0), 0.18, 0.18, T)
            # mast and jib (leaning in toward the building)
            S.beam((0, 0.2, 0.2), (0, jib * 0.62, 0.6), 0.32, 0.32, T)
            S.beam((0, jib * 0.62, 0.6), (0, jib, 4.2), 0.24, 0.24, T)
            S.beam((0, 0.2, -1.4), (0, jib * 0.62, 0.6), 0.16, 0.16, T)
            S.beam((0, jib, 4.2), (0, 2.8, 4.2), 0.03, 0.03, L['Straw'])
            S.box(0, 2.0, 4.2, 1.1, 0.7, 0.7, L['FineAshlar'], solid=False)
            for a in (-0.25, 0.25):
                S.beam((a, 2.7, 3.9), (0, 3.2, 4.2), 0.02, 0.02, L['Straw'])
                S.beam((a, 2.7, 4.5), (0, 3.2, 4.2), 0.02, 0.02, L['Straw'])
        axle_local = np.array([0.0, wheel_r + 0.4, 0.0])
    c, s = math.cos(yaw), math.sin(yaw)
    axle = np.array([x + axle_local[0] * c + axle_local[2] * s, axle_local[1], z - axle_local[0] * s + axle_local[2] * c])
    S.nodes['CraneWheel'] = [float(v) for v in axle]
    with S.node_as('CraneWheel'):
        with S.at(x, 0, z, yaw):
            for sx in (-0.75, 0.75):
                n = 18
                for i in range(n):
                    a0 = 2 * math.pi * i / n
                    a1 = 2 * math.pi * (i + 1) / n
                    p0 = (sx, wheel_r + 0.4 + math.sin(a0) * wheel_r, math.cos(a0) * wheel_r)
                    p1 = (sx, wheel_r + 0.4 + math.sin(a1) * wheel_r, math.cos(a1) * wheel_r)
                    S.beam(p0, p1, 0.12, 0.2, T)
                for i in range(6):
                    a0 = 2 * math.pi * i / 6
                    S.beam((sx, wheel_r + 0.4, 0), (sx, wheel_r + 0.4 + math.sin(a0) * wheel_r, math.cos(a0) * wheel_r), 0.1, 0.1, T)
            for i in range(18):
                a0 = 2 * math.pi * i / 18
                S.beam((-0.78, wheel_r + 0.4 + math.sin(a0) * (wheel_r - 0.05), math.cos(a0) * (wheel_r - 0.05)),
                       (0.78, wheel_r + 0.4 + math.sin(a0) * (wheel_r - 0.05), math.cos(a0) * (wheel_r - 0.05)), 0.16, 0.04, L['Boards'])
            S.beam((-1.0, wheel_r + 0.4, 0), (1.0, wheel_r + 0.4, 0), 0.2, 0.2, T)
    axis = [c, 0.0, -s]
    return dict(pivot=[float(v) for v in axle], axis=[float(v) for v in axis])
