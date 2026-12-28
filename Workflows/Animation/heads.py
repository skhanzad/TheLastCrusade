"""Severed-head gibs: python heads.py Model[,Model..]|P0|ALL
Faces dominated by the Head joint (helmet, hair, turban included) from the main LOD, origin at the Neck-Head joint,
the cut capped with a dark blood-red stump and a vertebra disc. Static mesh (no skin), <= 3k triangles, 1K textures.
Writes out/stage/<Model>_head.glb + <Model>_head.json."""
import sys, json, copy, re
import numpy as np
from glb import Glb
from assemble import resized_png
from common import *

STAGE = TMP / 'stage'
LOD = TMP / 'lod'


def head(model, tex=1024, max_tris=3000, lod='main'):
    src = Glb(source(model))
    dec = Glb(LOD / f'{model}_{lod}.glb')
    sg = src.g
    # Head joint rest position from the source IBM
    skin = sg['skins'][0]
    jn = [sg['nodes'][j]['name'] for j in skin['joints']]
    ibm = src.accessor(skin['inverseBindMatrices']).reshape(-1, 4, 4).transpose(0, 2, 1)
    hp = np.linalg.inv(ibm[jn.index('Head')])[:3, 3]
    dskin = dec.g['skins'][0]
    dn = [dec.g['nodes'][j]['name'] for j in dskin['joints']]
    hj = dn.index('Head')
    mat_by_name = {m['name']: i for i, m in enumerate(sg['materials'])}
    color_mats = {p.get('material') for p in sg['meshes'][0]['primitives'] if 'COLOR_0' in p['attributes']}
    parts = []
    for p in dec.g['meshes'][0]['primitives']:
        a = p['attributes']
        P = dec.accessor(a['POSITION']).astype(np.float64)
        J = dec.accessor(a['JOINTS_0']).astype(int)
        W = dec.accessor(a['WEIGHTS_0']).astype(np.float64)
        wh = (W * (J == hj)).sum(1)
        I = dec.accessor(p['indices']).reshape(-1, 3)
        # head-dominated faces near the head (drops quiver arrows / weapon tips that caught Head weights)
        hc = hp + np.array([0.0, 0.09, 0.0])
        sel = (wh[I].mean(1) > 0.5) & (np.linalg.norm(P[I].mean(1) - hc, axis=1) < 0.24)
        if not sel.any():
            continue
        mname = dec.g['materials'][p['material']]['name']
        mi = mat_by_name[mname] if mname in mat_by_name else mat_by_name[re.sub(r'\.\d{3}$', '', mname)]
        parts.append(dict(P=P, N=dec.accessor(a['NORMAL']).astype(np.float64),
                          UV=dec.accessor(a['TEXCOORD_0']).astype(np.float64) if 'TEXCOORD_0' in a else None,
                          C=dec.accessor(a['COLOR_0']).astype(np.float64) if ('COLOR_0' in a and mi in color_mats) else None,
                          I=I, sel=sel, mat=mi))
    # welded topology over all parts to find cut edges (selected face next to an unselected face)
    allP = np.concatenate([q['P'] for q in parts])
    key = np.round(allP / 1e-4).astype(np.int64)
    _, weld = np.unique(key, axis=0, return_inverse=True)
    weld = weld.ravel()
    off = 0
    edges_sel, edges_uns = {}, set()
    for q in parts:
        Iw = weld[q['I'] + off]
        for f, s in zip(Iw, q['sel']):
            for e in ((f[0], f[1]), (f[1], f[2]), (f[2], f[0])):
                if e[0] == e[1]:
                    continue
                if s:
                    edges_sel[e] = edges_sel.get(e, 0) + 1
                else:
                    edges_uns.add((min(e), max(e)))
        q['off'] = off
        off += len(q['P'])
    cut = [e for e in edges_sel if (e[1], e[0]) not in edges_sel and (min(e), max(e)) in edges_uns]
    wpos = np.zeros((weld.max() + 1, 3))
    wpos[weld] = allP
    # connected components of the cut edges
    par = {}

    def find(x):
        while par.setdefault(x, x) != x:
            par[x] = par[par[x]]
            x = par[x]
        return x
    for a_, b_ in cut:
        par[find(a_)] = find(b_)
    comps = {}
    for e in cut:
        comps.setdefault(find(e[0]), []).append(e)
    # output
    out = Glb()
    g = out.g
    g['asset'] = {'version': '2.0', 'generator': 'TheLastCrusade animation pipeline (head gib)'}
    g['materials'] = copy.deepcopy(sg['materials'])
    g['textures'] = copy.deepcopy(sg.get('textures', []))
    g['samplers'] = copy.deepcopy(sg.get('samplers', []))
    g['images'] = []
    for im in sg.get('images', []):
        vi = out.add_view(resized_png(src.view_bytes(im['bufferView']), tex))
        g['images'].append({'bufferView': vi, 'mimeType': 'image/png'})
    flesh = len(g['materials'])
    g['materials'].append({'name': 'Gib stump', 'pbrMetallicRoughness': {'baseColorFactor': [0.30, 0.018, 0.015, 1.0],
                           'metallicFactor': 0.0, 'roughnessFactor': 0.32}})
    bone = flesh + 1
    g['materials'].append({'name': 'Gib bone', 'pbrMetallicRoughness': {'baseColorFactor': [0.80, 0.74, 0.62, 1.0],
                           'metallicFactor': 0.0, 'roughnessFactor': 0.6}})
    prims = []
    tris = 0
    for q in parts:
        I = q['I'][q['sel']]
        used = np.unique(I)
        rm = -np.ones(len(q['P']), int)
        rm[used] = np.arange(len(used))
        attrs = {'POSITION': out.add_accessor((q['P'][used] - hp).astype(np.float32), 'VEC3', 5126, 34962, minmax=True),
                 'NORMAL': out.add_accessor(q['N'][used].astype(np.float32), 'VEC3', 5126, 34962)}
        if q['UV'] is not None:
            attrs['TEXCOORD_0'] = out.add_accessor(q['UV'][used].astype(np.float32), 'VEC2', 5126, 34962)
        if q['C'] is not None:
            attrs['COLOR_0'] = out.add_accessor(q['C'][used].astype(np.float32), 'VEC4' if q['C'].shape[1] == 4 else 'VEC3', 5126, 34962)
        idx = rm[I].ravel().astype(np.uint16 if len(used) < 65535 else np.uint32)
        prims.append({'attributes': attrs, 'indices': out.add_accessor(idx, 'SCALAR', 5123 if idx.dtype == np.uint16 else 5125, 34963),
                      'material': q['mat'], 'mode': 4})
        tris += len(I)
    # caps: fan from each cut component's centroid; edge (a,b) of a selected face -> cap triangle (b,a,c)
    capP, capN, capI, boneP, boneN, boneI = [], [], [], [], [], []
    caps = []
    for comp in comps.values():
        vs = sorted({v for e in comp for v in e})
        c = wpos[vs].mean(0)
        if len(comp) < 3 or c[1] - hp[1] > 0.06:
            continue   # only the neck cut gets a stump; other seams (helmet crest, turban tail) stay as they are
        # outward cap normal: average of the fan triangle normals
        nsum = np.zeros(3)
        for a_, b_ in comp:
            nsum += np.cross(wpos[a_] - c, wpos[b_] - c)
        n = -nsum / max(np.linalg.norm(nsum), 1e-9)
        cc = c + n * 0.004  # stump bulges slightly
        base = len(capP)
        capP.append(cc); capN.append(n)
        for a_, b_ in comp:
            i0 = len(capP); capP.append(wpos[b_]); capN.append(n)
            i1 = len(capP); capP.append(wpos[a_]); capN.append(n)
            capI.append((i0, i1, base))
        r = np.mean([np.linalg.norm(wpos[v] - c) for v in vs])
        caps.append(dict(center=(c - hp).round(4).tolist(), radius=round(float(r), 4), edges=len(comp)))
        if r > 0.03:
            # vertebra disc (12-gon) just outside the stump, a little behind the centre
            u = np.cross(n, [1.0, 0, 0]); u /= np.linalg.norm(u); v = np.cross(n, u)
            bc = cc + n * 0.002 - np.array([0, 0, 0.012])
            rb = min(0.016, r * 0.3)
            b0 = len(boneP); boneP.append(bc); boneN.append(n)
            for k in range(12):
                t = 2 * np.pi * k / 12
                boneP.append(bc + rb * (np.cos(t) * u + np.sin(t) * v)); boneN.append(n)
            for k in range(12):
                boneI.append((b0, b0 + 1 + k, b0 + 1 + (k + 1) % 12))
    for P_, N_, I_, m in ((capP, capN, capI, flesh), (boneP, boneN, boneI, bone)):
        if not I_:
            continue
        P_ = np.array(P_) - hp
        I_ = np.array(I_)
        # orient each triangle to its normal
        fn = np.cross(P_[I_[:, 1]] - P_[I_[:, 0]], P_[I_[:, 2]] - P_[I_[:, 0]])
        flip = (fn * np.array(N_)[I_[:, 0]]).sum(1) < 0
        I_[flip] = I_[flip][:, [0, 2, 1]]
        prims.append({'attributes': {'POSITION': out.add_accessor(P_.astype(np.float32), 'VEC3', 5126, 34962, minmax=True),
                                     'NORMAL': out.add_accessor(np.array(N_, np.float32), 'VEC3', 5126, 34962)},
                      'indices': out.add_accessor(I_.ravel().astype(np.uint16), 'SCALAR', 5123, 34963),
                      'material': m, 'mode': 4})
        tris += len(I_)
    g['meshes'] = [{'name': model + '_head', 'primitives': prims}]
    g['nodes'] = [{'name': model + '_head', 'mesh': 0}]
    g['scenes'] = [{'nodes': [0]}]
    g['scene'] = 0
    # drop materials/textures nobody uses is not needed (Godot ignores unused ones)
    STAGE.mkdir(parents=True, exist_ok=True)
    path = STAGE / f'{model}_head.glb'
    out.save(path)
    allv = np.concatenate([q['P'][np.unique(q['I'][q['sel']])] for q in parts]) - hp
    info = dict(tris=int(tris), caps=caps, bbox_min=allv.min(0).round(3).tolist(), bbox_max=allv.max(0).round(3).tolist(),
                origin='Neck-Head joint', joint_height=round(float(hp[1]), 4))
    (STAGE / f'{model}_head.json').write_text(json.dumps(info))
    if tris > max_tris:
        # too dense (crowns, jewellery): use a coarser body LOD for the gib
        if lod == 'main':
            import build
            mid = LOD / f'{model}_mid.glb'
            if not mid.exists():
                build._blender(source(model), mid, 9000)
            return head(model, tex, max_tris, 'mid')
        raise AssertionError((model, tris))
    return model, info


if __name__ == '__main__':
    a = sys.argv[1]
    ms = P0 if a == 'P0' else ALL if a == 'ALL' else a.split(',')
    for m in ms:
        m_, info = head(m)
        print('HEAD', m, info['tris'], 'caps', [(c['edges'], c['radius'], c['center']) for c in info['caps']], info['bbox_min'], info['bbox_max'])
