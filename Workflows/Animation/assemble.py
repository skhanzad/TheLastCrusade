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


HEM_TOP, HEM_LIFT = 0.45, 0.09


def hem_lift(P, J, W, hips):
    """floor-length robes (King, Sultan) are skinned to the Hips alone, so every crouch, lunge or pelvis tilt pushes
    the hem through the ground.  Shorten them to ankle length: hips-dominant vertices below HEM_TOP are remapped
    from [0, HEM_TOP] to [HEM_LIFT, HEM_TOP] (the shader also clamps what is left at the ground plane)."""
    dom = J[np.arange(len(J)), np.argmax(W, 1)]
    sel = (dom == hips) & (P[:, 1] < HEM_TOP)
    if sel.any():
        P = P.copy()
        y = np.maximum(P[sel, 1], 0.0)
        P[sel, 1] = HEM_LIFT + y * (HEM_TOP - HEM_LIFT) / HEM_TOP
    return P


PROP_TUBE = {'shaft': 0.06, 'blade': 0.12, 'shield': 0.35}
PROP_HEAD = 0.25    # shaft business end (axe / poleaxe / spear head, banner cloth): wider radius


def prop_frames(rig):
    """world-space frame of each hand-held prop, for rigid_props"""
    out = []
    for s, pr in rig.prop.items():
        if pr['kind'] not in PROP_TUBE:
            continue        # empty hand: virtual frame only
        hn = 'Hand.' + s
        out.append(dict(joint=hn, hand=rig.p[hn].copy(), gp=rig.p[hn] + rig.R[hn] @ pr['grip'], ax=pr['axis_w'].copy(),
                        lo=pr['lo'], hi=pr['hi'], kind=pr['kind'], bow=rig.cls == 'bow',
                        hands=np.array([rig.p['Hand.R'], rig.p['Hand.L']])))
    return out


def _prop_select(P, J, W, props, jidx):
    """-> (vertices to rebind to the hand(s), vertices to strip of hand weights, vertices inside a prop's volume
    clear of the wrist)"""
    hands = [jidx[n] for n in ('Hand.R', 'Hand.L') if n in jidx]
    sel = np.zeros(len(P), bool)
    strip = np.zeros(len(P), bool)
    vol = np.zeros(len(P), bool)
    for pr in props:
        wh = np.where(J == jidx[pr['joint']], W, 0).sum(1)
        rel = P - pr['gp']
        t = rel @ pr['ax']
        perp = np.linalg.norm(rel - np.outer(t, pr['ax']), axis=1)
        d = np.linalg.norm(P - pr['hand'], axis=1)
        inside = (t > pr['lo'] - 0.03) & (t < pr['hi'] + 0.03)
        if pr['bow']:
            tube = perp < 0.2
        elif pr['kind'] == 'shaft':
            tube = np.where(t > max(0.55 * pr['hi'], 0.15), perp < PROP_HEAD, perp < PROP_TUBE['shaft'])
        else:
            tube = perp < PROP_TUBE.get(pr['kind'], 0.12)
        sel |= inside & tube & (wh >= 0.5) & (d > 0.2)
        vol |= inside & tube & (d > 0.2)
        if pr['kind'] == 'shaft' and not pr['bow']:
            # a haft's partly hand-weighted verts well clear of the wrist are prop too (the Baron's butt: 0.2-0.5
            # hand, rest toes; the dane axe haft on the hips); only the thin haft, not the head's wider radius
            dh = np.min([np.linalg.norm(P - h, axis=1) for h in pr.get('hands', [pr['hand']])], axis=0)
            along = (t > pr['lo'] - 0.08) & (t < pr['hi'] + 0.03) & (dh > 0.3)    # clear of both wrists
            butt = along & (perp < 0.08)
            sel |= butt & (wh >= 0.12)
            vol |= butt
            # body verts just outside the haft that the auto-weights bled a little hand into (the boot under the
            # Baron's butt, 0.08-0.14 m from the haft): pure body again, away from the grip (forearm)
            strip |= along & (perp >= 0.08) & (perp < 0.2) & (np.abs(t) > 0.35) & (wh > 0) & (wh < 0.5)
    wh_all = np.where(np.isin(J, hands), W, 0).sum(1)
    return sel & (wh_all < 0.999), strip & ~sel, vol


def rigid_props(P, J, W, props, jidx):
    """Props are fused into the body mesh and some of their vertices also carry weights of the bones they rest against
    in the bind pose (the Baron's poleaxe butt on his toes, haft on the hips, shield on the thigh).  Those drag the
    prop out of shape as soon as the pose leaves the bind pose.  Inside each prop's volume, vertices that are mostly
    hand-weighted (on a haft: partly, when over 0.3 m from the wrist) keep only their hand weights (two-handed fused
    props keep both hands); body vertices just outside a haft lose the hand weight bled into them."""
    if not props:
        return J, W, 0
    hands = [jidx[n] for n in ('Hand.R', 'Hand.L') if n in jidx]
    ish = np.isin(J, hands)
    sel, strip, _ = _prop_select(P, J, W, props, jidx)
    if not sel.any() and not strip.any():
        return J, W, 0
    J = J.copy(); W = W.copy()
    W[sel] = np.where(ish[sel], W[sel], 0)
    W[strip] = np.where(ish[strip], 0, W[strip])
    fix = sel | strip
    W[fix] /= W[fix].sum(1, keepdims=True)
    J[fix] = np.where(W[fix] > 0, J[fix], 0)
    return J, W, int(fix.sum())


def prop_seams(P, J, W, props, jidx, tris):
    """Triangles welding a rigid prop vertex (clear of the wrist) to a body vertex: the fused contact where a prop rests
    on the body in the bind pose (the Baron's poleaxe butt on his boot).  Once the prop is rigid they stretch into
    long slivers from prop to body, so they are dropped.  Call after rigid_props.  -> keep mask over tris"""
    if not props or len(tris) == 0:
        return np.ones(len(tris), bool)
    hands = [jidx[n] for n in ('Hand.R', 'Hand.L') if n in jidx]
    wh = np.where(np.isin(J, hands), W, 0).sum(1)
    _, _, vol = _prop_select(P, J, W, props, jidx)
    prop = vol & (wh >= 0.999)
    body = wh < 0.12
    return ~(prop[tris].any(1) & body[tris].any(1))


def assemble(src_path, dec_path, out_path, anims=None, tex_size=None, keep_color_on=None, extra=None, props=None):
    """anims: list of (name, times(np), {joint_name: quats (n,4)}, {joint_name: translations (n,3)})
    props: prop_frames(rig) -> rigid_props on the shipped mesh"""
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
        pos = hem_lift(pos, J, W, jidx['Hips'])
        J, W, _ = rigid_props(pos, J, W, props, jidx)
        attrs['POSITION'] = out.add_accessor(pos, 'VEC3', 5126, 34962, minmax=True)
        attrs['JOINTS_0'] = out.add_accessor(J.astype(np.uint8), 'VEC4', 5121, 34962)
        attrs['WEIGHTS_0'] = out.add_accessor(W, 'VEC4', 5126, 34962)
        idx = dec.accessor(p['indices']).reshape(-1, 3)
        idx = idx[prop_seams(pos, J, W, props, jidx, idx)].ravel()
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
