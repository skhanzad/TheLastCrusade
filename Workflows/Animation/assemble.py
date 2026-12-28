"""Build final GLBs: original skeleton + skin + materials/textures, decimated primitives, baked animations."""
import io, copy, json, re
import numpy as np
from PIL import Image
from glb import Glb
from skel import m2q


def resized_png(data: bytes, size: int) -> bytes:
    im = Image.open(io.BytesIO(data))
    if max(im.size) > size:
        im = im.resize((size, size), Image.LANCZOS)
    b = io.BytesIO()
    im.save(b, 'PNG', optimize=True)
    return b.getvalue()


def assemble(src_path, dec_path, out_path, anims=None, tex_size=None, keep_color_on=None, extra=None):
    """anims: list of (name, times(np), {joint_name: quats (n,4)}, {joint_name: translations (n,3)})"""
    src = Glb(src_path)
    dec = Glb(dec_path)
    out = Glb()
    g = out.g
    sg = src.g
    g['asset'] = {'version': '2.0', 'generator': 'TheLastCrusade animation pipeline'}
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
        vi = out.add_view(data)
        g['images'].append({'bufferView': vi, 'mimeType': 'image/png'})
    # skin (original joints order + IBMs)
    skin = copy.deepcopy(sg['skins'][0])
    ibm = src.accessor(skin['inverseBindMatrices'])
    skin['inverseBindMatrices'] = out.add_accessor(ibm, 'MAT4')
    g['skins'] = [skin]
    jnames = [sg['nodes'][j]['name'] for j in skin['joints']]
    jidx = {n: i for i, n in enumerate(jnames)}
    dskin = dec.g['skins'][0]
    dnames = [dec.g['nodes'][j]['name'] for j in dskin['joints']]
    remap = np.array([jidx[n] for n in dnames])
    # check: decimated skin bind must agree with the original bind (same model space)
    dibm = dec.accessor(dskin['inverseBindMatrices']).reshape(-1, 4, 4).transpose(0, 2, 1)
    oibm = ibm.reshape(-1, 4, 4).transpose(0, 2, 1)
    for k, n in enumerate(dnames):
        # world joint positions from IBM inverse
        a = np.linalg.inv(dibm[k])[:3, 3]; b = np.linalg.inv(oibm[jidx[n]])[:3, 3]
        assert np.linalg.norm(a - b) < 2e-3, (n, a, b)
    mat_by_name = {m['name']: i for i, m in enumerate(sg['materials'])}
    src_prims = sg['meshes'][0]['primitives']
    color_mats = {p.get('material') for p in src_prims if 'COLOR_0' in p['attributes']}
    prims = []
    for p in dec.g['meshes'][0]['primitives']:
        mname = dec.g['materials'][p['material']]['name']
        mi = mat_by_name[mname] if mname in mat_by_name else mat_by_name[re.sub(r'\.\d{3}$', '', mname)]
        a = p['attributes']
        attrs = {}
        pos = dec.accessor(a['POSITION']).astype(np.float32)
        attrs['POSITION'] = out.add_accessor(pos, 'VEC3', 5126, 34962, minmax=True)
        nrm = dec.accessor(a['NORMAL']).astype(np.float32)
        nrm /= np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-8)
        attrs['NORMAL'] = out.add_accessor(nrm, 'VEC3', 5126, 34962)
        src_has_uv = any('TEXCOORD_0' in sp['attributes'] for sp in src_prims if sp.get('material') == mi)
        if 'TEXCOORD_0' in a and src_has_uv:
            attrs['TEXCOORD_0'] = out.add_accessor(dec.accessor(a['TEXCOORD_0']).astype(np.float32), 'VEC2', 5126, 34962)
        if 'COLOR_0' in a and mi in color_mats:
            col = dec.accessor(a['COLOR_0']).astype(np.float32)
            attrs['COLOR_0'] = out.add_accessor(col, 'VEC4' if col.shape[1] == 4 else 'VEC3', 5126, 34962)
        J = dec.accessor(a['JOINTS_0']).astype(int)
        W = dec.accessor(a['WEIGHTS_0']).astype(np.float32)
        J = remap[J]
        J[W <= 0] = 0
        W /= np.maximum(W.sum(1, keepdims=True), 1e-8)
        attrs['JOINTS_0'] = out.add_accessor(J.astype(np.uint8), 'VEC4', 5121, 34962)
        attrs['WEIGHTS_0'] = out.add_accessor(W, 'VEC4', 5126, 34962)
        idx = dec.accessor(p['indices']).ravel()
        it = 5123 if len(pos) < 65535 else 5125
        prims.append({'attributes': attrs, 'indices': out.add_accessor(idx, 'SCALAR', it, 34963), 'material': mi, 'mode': 4})
    mesh_node = [i for i, n in enumerate(g['nodes']) if 'mesh' in n][0]
    g['meshes'] = [{'name': sg['meshes'][0].get('name', 'Body'), 'primitives': prims}]
    g['nodes'][mesh_node]['mesh'] = 0
    # animations
    if anims:
        node_of = {sg['nodes'][j]['name']: j for j in skin['joints']}
        g['animations'] = []
        for name, times, rots, trans in anims:
            samplers, channels = [], []
            ti = out.add_accessor(np.asarray(times, np.float32), 'SCALAR', 5126, minmax=True)
            for jn, q in rots.items():
                q = np.asarray(q, np.float32)
                si = len(samplers)
                samplers.append({'input': ti, 'output': out.add_accessor(q, 'VEC4'), 'interpolation': 'LINEAR'})
                channels.append({'sampler': si, 'target': {'node': node_of[jn], 'path': 'rotation'}})
            for jn, tr in trans.items():
                si = len(samplers)
                samplers.append({'input': ti, 'output': out.add_accessor(np.asarray(tr, np.float32), 'VEC3'), 'interpolation': 'LINEAR'})
                channels.append({'sampler': si, 'target': {'node': node_of[jn], 'path': 'translation'}})
            g['animations'].append({'name': name, 'samplers': samplers, 'channels': channels})
    if extra:
        g.setdefault('extras', {}).update(extra)
    out.save(out_path)
    return out


def tracks_from_baked(sk, baked, fps=30):
    """Convert baked local rotations/translations to glTF channel data."""
    n = baked.lr.shape[0]
    times = np.arange(n) / fps
    rots = {}
    for name, i in sk.idx.items():
        if name == 'Root':
            continue
        q = np.array([m2q(baked.lr[f, i]) for f in range(n)])
        for f in range(1, n):
            if q[f] @ q[f - 1] < 0:
                q[f] = -q[f]
        rots[name] = q
    trans = {'Hips': baked.lt[:, sk.idx['Hips']].copy()}
    return times, rots, trans
