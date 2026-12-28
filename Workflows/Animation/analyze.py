"""Print per-character rest-pose landmarks, prop (weapon) analysis and attribute stats."""
import sys, json
import numpy as np
from glb import Glb
from skel import Skeleton
from common import *


def mesh_data(glb):
    """Concatenate all primitives: positions, joints, weights, prim id."""
    P, J, W, PR = [], [], [], []
    g = glb.g
    for pi, p in enumerate(g['meshes'][0]['primitives']):
        a = p['attributes']
        P.append(glb.accessor(a['POSITION'])); J.append(glb.accessor(a['JOINTS_0']).astype(int))
        W.append(glb.accessor(a['WEIGHTS_0'])); PR.append(np.full(len(P[-1]), pi))
    return np.vstack(P), np.vstack(J), np.vstack(W), np.concatenate(PR)


def analyze(model, verbose=True):
    glb = Glb(source(model))
    sk = Skeleton(glb)
    # bind check
    G = np.zeros((len(sk.names), 4, 4)); G[:, :3, :3] = sk.gr; G[:, :3, 3] = sk.gp; G[:, 3, 3] = 1
    err = max(np.abs(G[i] @ sk.ibm[i] - np.eye(4)).max() for i in range(len(sk.names)))
    P, J, W, PR = mesh_data(glb)
    dom = J[np.arange(len(J)), W.argmax(1)]
    gp = {n: sk.gp[i] for n, i in sk.idx.items()}
    info = {'model': model, 'bind_err': float(err), 'verts': len(P), 'tris': glb.tri_count(),
            'bbox_min': P.min(0).tolist(), 'bbox_max': P.max(0).tolist()}
    info['joints'] = {n: np.round(gp[n], 3).tolist() for n in sk.names}
    props = {}
    for side in ('R', 'L'):
        hj = sk.idx['Hand.' + side]
        hand = gp['Hand.' + side]
        wh = np.where(J == hj, W, 0).sum(1)
        sel = (wh > 0.5)
        d = np.linalg.norm(P - hand, axis=1)
        far = sel & (d > 0.25)
        rec = {'n_hand': int(sel.sum()), 'n_far': int(far.sum())}
        if far.sum() > 30:
            q = P[far]
            c = q.mean(0)
            u, s, vt = np.linalg.svd(q - c, full_matrices=False)
            ax = vt[0]
            proj = (q - hand) @ ax
            rec.update(axis=np.round(ax, 3).tolist(), extent=[float(proj.min()), float(proj.max())],
                       maxdist=float(d[far].max()), far_pt=np.round(P[far][d[far].argmax()], 3).tolist())
        # long-prop vertices that are NOT mostly hand weighted but lie along the prop line
        props[side] = rec
    info['props'] = props
    # how many vertices weighted to each joint
    info['weights'] = {n: int((dom == i).sum()) for n, i in sk.idx.items()}
    if verbose:
        print(json.dumps(info, indent=None)[:3000])
    return info


if __name__ == '__main__':
    out = {}
    for m in (sys.argv[1:] or ALL):
        out[m] = analyze(m)
    (WS / 'analysis.json').write_text(json.dumps(out, indent=1))
