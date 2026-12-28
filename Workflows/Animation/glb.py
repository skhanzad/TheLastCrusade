"""Minimal GLB reader/writer (numpy). Used by the animation pipeline."""
import json, struct
import numpy as np
from pathlib import Path

CT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
DIM = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}


class Glb:
    def __init__(self, path=None):
        self.g = {}
        self.bin = bytearray()
        if path:
            self.load(path)

    def load(self, path):
        d = Path(path).read_bytes()
        magic, ver, total = struct.unpack_from('<4sII', d, 0)
        assert magic == b'glTF', path
        off = 12
        while off < len(d):
            ln, typ = struct.unpack_from('<I4s', d, off)
            chunk = d[off + 8: off + 8 + ln]
            if typ == b'JSON':
                self.g = json.loads(chunk)
            elif typ == b'BIN\x00':
                self.bin = bytearray(chunk)
            off += 8 + ln
        return self

    # ------------------------------------------------------------------ read
    def view_bytes(self, vi):
        v = self.g['bufferViews'][vi]
        o = v.get('byteOffset', 0)
        return bytes(self.bin[o:o + v['byteLength']])

    def accessor(self, ai):
        ac = self.g['accessors'][ai]
        dim = DIM[ac['type']]
        dt = np.dtype(CT[ac['componentType']])
        n = ac['count']
        if 'bufferView' not in ac:
            return np.zeros((n, dim), dt)
        v = self.g['bufferViews'][ac['bufferView']]
        off = v.get('byteOffset', 0) + ac.get('byteOffset', 0)
        stride = v.get('byteStride', 0)
        isz = dt.itemsize * dim
        if stride and stride != isz:
            raw = np.frombuffer(bytes(self.bin), np.uint8, count=stride * (n - 1) + isz, offset=off)
            out = np.empty((n, dim), dt)
            for i in range(n):
                out[i] = np.frombuffer(raw[i * stride:i * stride + isz].tobytes(), dt)
        else:
            out = np.frombuffer(bytes(self.bin), dt, count=n * dim, offset=off).reshape(n, dim).copy()
        if ac.get('normalized') and dt != np.float32:
            out = out.astype(np.float32) / np.iinfo(dt).max
        return out

    # ----------------------------------------------------------------- write
    def add_view(self, data: bytes, target=None):
        while len(self.bin) % 4:
            self.bin.append(0)
        v = {'buffer': 0, 'byteOffset': len(self.bin), 'byteLength': len(data)}
        if target:
            v['target'] = target
        self.bin.extend(data)
        self.g.setdefault('bufferViews', []).append(v)
        return len(self.g['bufferViews']) - 1

    def add_accessor(self, arr, typ, ctype=5126, target=None, minmax=False, normalized=False):
        arr = np.ascontiguousarray(arr, dtype=CT[ctype])
        vi = self.add_view(arr.tobytes(), target)
        n = arr.shape[0]
        ac = {'bufferView': vi, 'componentType': ctype, 'count': int(n), 'type': typ}
        if normalized:
            ac['normalized'] = True
        if minmax:
            a2 = arr.reshape(n, -1)
            ac['min'] = [float(x) for x in a2.min(0)]
            ac['max'] = [float(x) for x in a2.max(0)]
        self.g.setdefault('accessors', []).append(ac)
        return len(self.g['accessors']) - 1

    def compact(self):
        """Drop unreferenced accessors/bufferViews and rebuild the BIN chunk."""
        g = self.g
        used_acc = set()

        def walk_acc(o):
            pass
        for m in g.get('meshes', []):
            for p in m['primitives']:
                used_acc.update(p['attributes'].values())
                if 'indices' in p:
                    used_acc.add(p['indices'])
                for t in p.get('targets', []):
                    used_acc.update(t.values())
        for s in g.get('skins', []):
            if 'inverseBindMatrices' in s:
                used_acc.add(s['inverseBindMatrices'])
        for a in g.get('animations', []):
            for sm in a['samplers']:
                used_acc.add(sm['input']); used_acc.add(sm['output'])
        acc_order = sorted(used_acc)
        acc_map = {o: i for i, o in enumerate(acc_order)}
        used_views = set(g['accessors'][a]['bufferView'] for a in acc_order if 'bufferView' in g['accessors'][a])
        for im in g.get('images', []):
            if 'bufferView' in im:
                used_views.add(im['bufferView'])
        view_order = sorted(used_views)
        view_map = {o: i for i, o in enumerate(view_order)}
        newbin = bytearray()
        views = []
        for vi in view_order:
            v = dict(g['bufferViews'][vi])
            data = self.view_bytes(vi)
            while len(newbin) % 4:
                newbin.append(0)
            v['byteOffset'] = len(newbin)
            v['byteLength'] = len(data)
            newbin.extend(data)
            views.append(v)
        accs = []
        for ai in acc_order:
            ac = dict(g['accessors'][ai])
            if 'bufferView' in ac:
                ac['bufferView'] = view_map[ac['bufferView']]
            accs.append(ac)
        for m in g.get('meshes', []):
            for p in m['primitives']:
                p['attributes'] = {k: acc_map[v] for k, v in p['attributes'].items()}
                if 'indices' in p:
                    p['indices'] = acc_map[p['indices']]
                if 'targets' in p:
                    p['targets'] = [{k: acc_map[v] for k, v in t.items()} for t in p['targets']]
        for s in g.get('skins', []):
            if 'inverseBindMatrices' in s:
                s['inverseBindMatrices'] = acc_map[s['inverseBindMatrices']]
        for a in g.get('animations', []):
            for sm in a['samplers']:
                sm['input'] = acc_map[sm['input']]; sm['output'] = acc_map[sm['output']]
        for im in g.get('images', []):
            if 'bufferView' in im:
                im['bufferView'] = view_map[im['bufferView']]
        g['accessors'] = accs
        g['bufferViews'] = views
        self.bin = newbin

    def save(self, path):
        g = self.g
        while len(self.bin) % 4:
            self.bin.append(0)
        g['buffers'] = [{'byteLength': len(self.bin)}]
        js = json.dumps(g, separators=(',', ':')).encode()
        js += b' ' * (-len(js) % 4)
        out = struct.pack('<4sII', b'glTF', 2, 12 + 8 + len(js) + 8 + len(self.bin))
        out += struct.pack('<I4s', len(js), b'JSON') + js
        out += struct.pack('<I4s', len(self.bin), b'BIN\x00') + bytes(self.bin)
        Path(path).write_bytes(out)

    # --------------------------------------------------------------- helpers
    def node_index(self, name):
        for i, n in enumerate(self.g['nodes']):
            if n.get('name') == name:
                return i
        return -1

    def tri_count(self):
        t = 0
        for m in self.g.get('meshes', []):
            for p in m['primitives']:
                if 'indices' in p:
                    t += self.g['accessors'][p['indices']]['count'] // 3
                else:
                    t += self.g['accessors'][p['attributes']['POSITION']]['count'] // 3
        return t
