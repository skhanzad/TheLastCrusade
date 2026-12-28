"""Fast software preview: skin the mesh for a pose and paint flat-shaded triangles with PIL."""
import io
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from skel import Skeleton


def joint_mats(sk: Skeleton, lr, lt):
    gr, gp = sk.fk(lr, lt)
    n = len(sk.names)
    Gm = np.zeros((n, 4, 4)); Gm[:, :3, :3] = gr; Gm[:, :3, 3] = gp; Gm[:, 3, 3] = 1
    return Gm @ sk.ibm


def skin(mesh, mats):
    P = mesh['P']; J = mesh['J']; W = mesh['W']
    Ph = np.concatenate([P, np.ones((len(P), 1))], 1)
    out = np.zeros((len(P), 3))
    for k in range(4):
        m = mats[J[:, k]]  # (n,4,4)
        out += W[:, k:k + 1] * np.einsum('nij,nj->ni', m[:, :3, :], Ph)
    return out


class Painter:
    def __init__(self, rig, max_tris=60000):
        self.rig = rig
        m = rig.mesh
        g = rig.glb.g
        # per-triangle base color
        tex = None
        mat0 = g['materials'][g['meshes'][0]['primitives'][0].get('material', 0)]
        bct = mat0.get('pbrMetallicRoughness', {}).get('baseColorTexture')
        if bct is not None:
            img = g['images'][g['textures'][bct['index']]['source']]
            tex = np.asarray(Image.open(io.BytesIO(rig.glb.view_bytes(img['bufferView']))).convert('RGB').resize((256, 256)))
        T = m['T']
        if len(T) > max_tris:
            sel = np.random.default_rng(0).choice(len(T), max_tris, replace=False)
            T = T[np.sort(sel)]
        self.T = T
        col = np.zeros((len(T), 3))
        uv = m['UV'][T].mean(1)
        prim = m['TP'][np.searchsorted(np.arange(len(m['T'])), 0)] if False else None
        tp = m['TP'] if len(T) == len(m['T']) else m['TP'][np.sort(np.random.default_rng(0).choice(len(m['T']), max_tris, replace=False))]
        for pi, p in enumerate(g['meshes'][0]['primitives']):
            mat = g['materials'][p.get('material', 0)]
            f = mat.get('pbrMetallicRoughness', {}).get('baseColorFactor', [1, 1, 1, 1])
            sel = tp == pi
            if pi == 0 and tex is not None:
                u = np.clip((uv[sel, 0] % 1) * 255, 0, 255).astype(int)
                v = np.clip((uv[sel, 1] % 1) * 255, 0, 255).astype(int)
                col[sel] = tex[v, u] / 255.0
            else:
                col[sel] = np.array(f[:3])
        self.col = col

    def render(self, V, view='front', size=(360, 480), center=(0, 0.95, 0), scale=None, ground=True, extra_lines=()):
        """view: yaw angle in degrees (0 = looking at the character's front) or names."""
        yaw = {'front': 0, 'side': 90, 'back': 180, 'q': 35, 'left': -90}.get(view, view)
        a = np.radians(yaw)
        # camera looks along -Z' where Z' is rotated; character front faces +Z so camera at +Z looking -Z
        c, s = np.cos(a), np.sin(a)
        Ry = np.array([[c, 0, -s], [0, 1, 0], [s, 0, c]])
        pitch = np.radians(12)
        Rx = np.array([[1, 0, 0], [0, np.cos(pitch), -np.sin(pitch)], [0, np.sin(pitch), np.cos(pitch)]])
        R = Rx @ Ry
        W, H = size
        sc = scale or H / 2.6
        Q = (V - np.array(center)) @ R.T
        tri = Q[self.T]
        n = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
        nn = np.linalg.norm(n, axis=1, keepdims=True) + 1e-12
        n = n / nn
        light = np.array([0.4, 0.7, 0.6]); light /= np.linalg.norm(light)
        shade = 0.35 + 0.65 * np.abs(n @ light)
        depth = tri[:, :, 2].mean(1)
        order = np.argsort(depth)  # far (negative z) first; camera at +z
        img = Image.new('RGB', (W, H), (52, 58, 70))
        d = ImageDraw.Draw(img)
        if ground:
            # ground line / grid
            for gx in np.linspace(-2, 2, 9):
                pts = np.array([[gx, 0, -2], [gx, 0, 2]]) - np.array(center)
                pts = pts @ R.T
                d.line([(W / 2 + p[0] * sc, H / 2 - p[1] * sc) for p in pts], fill=(80, 88, 100))
            for gz in np.linspace(-2, 2, 9):
                pts = np.array([[-2, 0, gz], [2, 0, gz]]) - np.array(center)
                pts = pts @ R.T
                d.line([(W / 2 + p[0] * sc, H / 2 - p[1] * sc) for p in pts], fill=(80, 88, 100))
        xy = np.stack([W / 2 + tri[:, :, 0] * sc, H / 2 - tri[:, :, 1] * sc], -1)
        cols = (np.clip(self.col * shade[:, None], 0, 1) * 255).astype(int)
        for i in order:
            p = xy[i]
            d.polygon([(p[0, 0], p[0, 1]), (p[1, 0], p[1, 1]), (p[2, 0], p[2, 1])], fill=tuple(cols[i]))
        for (a3, b3, colr) in extra_lines:
            pts = (np.array([a3, b3]) - np.array(center)) @ R.T
            d.line([(W / 2 + p[0] * sc, H / 2 - p[1] * sc) for p in pts], fill=colr, width=2)
        return img


def sheet(images, cols, labels=None, title=None):
    w, h = images[0].size
    rows = (len(images) + cols - 1) // cols
    top = 24 if title else 0
    out = Image.new('RGB', (w * cols, h * rows + top), (30, 30, 34))
    d = ImageDraw.Draw(out)
    if title:
        d.text((6, 5), title, fill=(255, 255, 255))
    for k, im in enumerate(images):
        x, y = (k % cols) * w, (k // cols) * h + top
        out.paste(im, (x, y))
        if labels:
            d.text((x + 4, y + 3), labels[k], fill=(255, 255, 160))
    return out
