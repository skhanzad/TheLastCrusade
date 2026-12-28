"""Render any GLB (static or skinned, posed by its own animation clips) with the preview painter.
Used for contact sheets of the FINAL exported files (end-to-end check of the export)."""
import io
import numpy as np
from PIL import Image
from glb import Glb
from skel import q2m
from preview import Painter


class GlbModel:
    def __init__(self, path, max_tris=30000):
        self.glb = g = Glb(path)
        G = g.g
        self.G = G
        mesh_node = [i for i, n in enumerate(G['nodes']) if 'mesh' in n][0]
        self.mesh_node = mesh_node
        Vs, Ts, cols, Js, Ws = [], [], [], [], []
        off = 0
        for p in G['meshes'][G['nodes'][mesh_node]['mesh']]['primitives']:
            a = p['attributes']
            P = g.accessor(a['POSITION']).astype(np.float64)
            I = g.accessor(p['indices']).reshape(-1, 3)
            mat = G['materials'][p.get('material', 0)] if 'materials' in G else {}
            pbr = mat.get('pbrMetallicRoughness', {})
            f = np.array(pbr.get('baseColorFactor', [1, 1, 1, 1])[:3])
            c = np.tile(f, (len(I), 1))
            bct = pbr.get('baseColorTexture')
            if bct is not None and 'TEXCOORD_0' in a:
                img = G['images'][G['textures'][bct['index']]['source']]
                tex = np.asarray(Image.open(io.BytesIO(g.view_bytes(img['bufferView']))).convert('RGB').resize((256, 256))) / 255.0
                uv = g.accessor(a['TEXCOORD_0'])[I].mean(1)
                u = np.clip((uv[:, 0] % 1) * 255, 0, 255).astype(int)
                v = np.clip((uv[:, 1] % 1) * 255, 0, 255).astype(int)
                c = tex[v, u] * f
            if 'COLOR_0' in a:
                vc = g.accessor(a['COLOR_0'])[:, :3][I].mean(1)
                c = c * vc
            Vs.append(P); Ts.append(I + off); cols.append(c)
            if 'JOINTS_0' in a:
                Js.append(g.accessor(a['JOINTS_0']).astype(int)); Ws.append(g.accessor(a['WEIGHTS_0']).astype(np.float64))
            off += len(P)
        self.V = np.concatenate(Vs)
        T = np.concatenate(Ts); col = np.concatenate(cols)
        if len(T) > max_tris:
            sel = np.sort(np.random.default_rng(0).choice(len(T), max_tris, replace=False))
            T, col = T[sel], col[sel]
        self.T, self.col = T, col
        self.skinned = 'skin' in G['nodes'][mesh_node] and Js
        if self.skinned:
            self.J = np.concatenate(Js); self.W = np.concatenate(Ws)
            sk = G['skins'][G['nodes'][mesh_node]['skin']]
            self.joints = sk['joints']
            self.ibm = g.accessor(sk['inverseBindMatrices']).reshape(-1, 4, 4).transpose(0, 2, 1)
        self.parent = {}
        for i, n in enumerate(G['nodes']):
            for ch in n.get('children', []):
                self.parent[ch] = i
        self.anims = {a['name']: a for a in G.get('animations', [])}
        self.painter = Painter.__new__(Painter)
        self.painter.T, self.painter.col = self.T, self.col

    def length(self, name):
        a = self.anims[name]
        return max(float(self.glb.accessor(s['input']).max()) for s in a['samplers'])

    def pose(self, name=None, t=0.0):
        if not self.skinned:
            return self.V
        G = self.G
        n = len(G['nodes'])
        T = [np.array(nd.get('translation', [0, 0, 0]), float) for nd in G['nodes']]
        R = [np.array(nd.get('rotation', [0, 0, 0, 1]), float) for nd in G['nodes']]
        if name:
            a = self.anims[name]
            for ch in a['channels']:
                s = a['samplers'][ch['sampler']]
                ti = self.glb.accessor(s['input']).ravel()
                o = self.glb.accessor(s['output'])
                k = int(np.clip(np.searchsorted(ti, t) - 1, 0, len(ti) - 2))
                w = float(np.clip((t - ti[k]) / max(ti[k + 1] - ti[k], 1e-9), 0, 1))
                v = o[k] * (1 - w) + o[k + 1] * w
                nd = ch['target']['node']
                if ch['target']['path'] == 'rotation':
                    R[nd] = v / np.linalg.norm(v)
                elif ch['target']['path'] == 'translation':
                    T[nd] = v
        world = {}

        def W(i):
            if i in world:
                return world[i]
            M = np.eye(4)
            q = R[i]
            M[:3, :3] = q2m(q)
            M[:3, 3] = T[i]
            if i in self.parent:
                M = W(self.parent[i]) @ M
            world[i] = M
            return M
        mats = np.array([W(j) @ self.ibm[k] for k, j in enumerate(self.joints)])
        Vh = np.concatenate([self.V, np.ones((len(self.V), 1))], 1)
        out = np.zeros((len(self.V), 3))
        for c in range(4):
            Mc = mats[self.J[:, c]]
            out += self.W[:, c:c + 1] * np.einsum('nij,nj->ni', Mc, Vh)[:, :3]
        return out

    def render(self, V, view=35, size=(200, 260), center=(0, 0.9, 0), scale=None, ground=True):
        return self.painter.render(V, view, size=size, center=center, scale=scale, ground=ground)
