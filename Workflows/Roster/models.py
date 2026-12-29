"""Roster expansion (round 4): finish, measure and rig the new TRELLIS.2 bodies.

Same steps as Sultanate/Workflows (finish.py, joints.py, grips.py, skin.py) with this roster's data:
  python Workflows/Roster/models.py view Name..     normalise the scan, write front/side sheets with a
                                                     100 mm grid -> out/sheets (for measuring FITS)
  python Workflows/Roster/models.py finish Name..   -> Workflows/Roster/work/Units/<Name>.glb (metres, +Y up, +Z fwd)
  python Workflows/Roster/models.py rig Name..      -> Workflows/Roster/work/Rigged/Units/<Name>.glb
  python Workflows/Roster/models.py check Name..    joints and weights overlay sheets
Coordinates in FITS / grips are millimetres in the finished model space (x = character's left).
"""
import io, json, os, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
WS = ROOT / 'Workflows' / 'Roster'
WORK = WS / 'work'
sys.path[:0] = [str(ROOT / 'Workflows' / 'Finishing'), str(ROOT / 'Workflows' / 'Rigging')]
from glb import Model, root as COMFY  # noqa: E402

SRC = {'Crossbowman': 'Crossbowman_00003.glb', 'Pilgrim': 'Pilgrim_00003.glb', 'Javelineer': 'Javelineer_00003.glb'}
# overall height including equipment (m), from the reference: body height x tallest prop ratio
HEIGHTS = {'Crossbowman': 1.84, 'Pilgrim': 1.94, 'Javelineer': 1.88}
# extra (dx, dz) mm after centring
OFFSETS = {}


def load(n):
    return Model(COMFY / 'Roster' / SRC[n])


def albedo(m):
    j = m.j
    mat = j['materials'][m.prim.get('material', 0)]
    ti = mat['pbrMetallicRoughness']['baseColorTexture']['index']
    im = j['images'][j['textures'][ti]['source']]
    bv = j['bufferViews'][im['bufferView']]
    o = bv.get('byteOffset', 0)
    return Image.open(io.BytesIO(bytes(m.bin[o:o + bv['byteLength']]))).convert('RGB')


def normalise(m, n):
    v = m.v
    v[:, 1] -= v[:, 1].min()
    v *= HEIGHTS[n] / v[:, 1].max()
    x, y, z = v.T
    head = (y > 1.45) & (y < 1.62)
    feet = (y > .03) & (y < .12)
    cx = np.median(x[head & (abs(x - np.median(x[head])) < .2)])
    x -= cx
    z -= np.median(z[feet & (abs(x) < .3)])
    dx, dz = OFFSETS.get(n, (0, 0))
    x += dx * .001
    z += dz * .001
    return m


def colours(m):
    uv = m.attr(m.prim['attributes']['TEXCOORD_0'], 2)
    tex = np.asarray(albedo(m), np.float32) / 255.0
    h, w = tex.shape[:2]
    px = np.clip((uv[:, 0] % 1.0) * (w - 1), 0, w - 1).astype(int)
    py = np.clip((uv[:, 1] % 1.0) * (h - 1), 0, h - 1).astype(int)
    return tex[py, px]


def raster(v, f, col, axis, mm=2.5, pad=60):
    """Orthographic flat-shaded rasteriser. axis 'front' looks down -Z (x right = character's left on
    screen right? no: screen right = +x), 'side' looks down -X (screen right = +z)."""
    P = v * 1000.0
    if axis == 'front':
        sx, sy, depth = P[:, 0], P[:, 1], P[:, 2]
    else:
        sx, sy, depth = P[:, 2], P[:, 1], -P[:, 0]
    x0, x1 = sx.min() - pad, sx.max() + pad
    y0, y1 = -pad, sy.max() + pad
    W = int((x1 - x0) / mm) + 1
    H = int((y1 - y0) / mm) + 1
    zb = np.full((H, W), -1e9, np.float32)
    img = np.ones((H, W, 3), np.float32) * 0.93
    X = (sx - x0) / mm
    Y = (y1 - sy) / mm
    # face normals for shading
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    nrm = np.cross(b - a, c - a)
    nrm /= np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-12)
    view = np.array([0, 0, 1.0]) if axis == 'front' else np.array([1.0, 0, 0]) * -1
    light = np.array([0.35, 0.6, 0.72]) if axis == 'front' else np.array([-0.7, 0.6, 0.35])
    light /= np.linalg.norm(light)
    shade = 0.45 + 0.55 * np.clip(np.abs(nrm @ light), 0, 1)
    fc = (col[f[:, 0]] + col[f[:, 1]] + col[f[:, 2]]) / 3.0 * shade[:, None]
    fd = (depth[f[:, 0]] + depth[f[:, 1]] + depth[f[:, 2]]) / 3.0
    order = np.argsort(fd)
    for i in order:   # painter's algorithm, far to near (48k faces: fine)
        ia, ib, ic = f[i]
        xs = (X[ia], X[ib], X[ic])
        ys = (Y[ia], Y[ib], Y[ic])
        lo_x, hi_x = int(min(xs)), int(max(xs)) + 1
        lo_y, hi_y = int(min(ys)), int(max(ys)) + 1
        if hi_x - lo_x <= 1 and hi_y - lo_y <= 1:
            img[lo_y:hi_y, lo_x:hi_x] = fc[i]
            continue
        gx, gy = np.meshgrid(np.arange(lo_x, hi_x), np.arange(lo_y, hi_y))
        d = (ys[1] - ys[2]) * (xs[0] - xs[2]) + (xs[2] - xs[1]) * (ys[0] - ys[2])
        if abs(d) < 1e-9:
            continue
        l1 = ((ys[1] - ys[2]) * (gx + .5 - xs[2]) + (xs[2] - xs[1]) * (gy + .5 - ys[2])) / d
        l2 = ((ys[2] - ys[0]) * (gx + .5 - xs[2]) + (xs[0] - xs[2]) * (gy + .5 - ys[2])) / d
        inside = (l1 >= -0.01) & (l2 >= -0.01) & (l1 + l2 <= 1.01)
        img[gy[inside], gx[inside]] = fc[i]
    out = Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8))
    dr = ImageDraw.Draw(out)
    for gxm in range(int(x0 // 100) * 100, int(x1) + 1, 100):
        px_ = (gxm - x0) / mm
        dr.line([(px_, 0), (px_, H)], fill=(255, 0, 0) if gxm == 0 else (120, 160, 255), width=1)
        dr.text((px_ + 2, 2), str(gxm), fill=(0, 0, 160))
    for gym in range(0, int(y1) + 1, 100):
        py_ = (y1 - gym) / mm
        dr.line([(0, py_), (W, py_)], fill=(255, 0, 0) if gym == 0 else (120, 160, 255), width=1)
        dr.text((2, py_ + 1), str(gym), fill=(0, 0, 160))
    return out, (x0, y1, mm)


def view(n, marks=None):
    m = normalise(load(n), n)
    col = colours(m)
    (WS / 'out' / 'sheets').mkdir(parents=True, exist_ok=True)
    f = m.f.astype(int)
    for axis in ('front', 'side'):
        img, (x0, y1, mm) = raster(m.v, f, col, axis)
        if marks:
            dr = ImageDraw.Draw(img)
            for p in marks:
                sx = p[0] if axis == 'front' else p[2]
                px_, py_ = (sx - x0) / mm, (y1 - p[1]) / mm
                dr.ellipse([px_ - 4, py_ - 4, px_ + 4, py_ + 4], outline=(255, 0, 255), width=2)
        img.save(WS / 'out' / 'sheets' / f'{n}_{axis}.png')
    print('VIEW', n, np.rint(m.v.min(0) * 1000).astype(int), np.rint(m.v.max(0) * 1000).astype(int))


if __name__ == '__main__':
    cmd = sys.argv[1]
    names = sys.argv[2:] or list(SRC)
    if cmd == 'view':
        for n in names:
            view(n)


# ----------------------------------------------------------------------------------------- texture fixes
def _hsv(a):
    sys.path.insert(0, str(WS))
    from variants import hsv
    return hsv(a)


def fix_texture(n, img):
    """Per-model albedo corrections of reconstruction colour drift."""
    sys.path.insert(0, str(WS))
    from variants import hsv, hue_band, band, tint
    a = np.asarray(img, np.float32) / 255.0
    h, s, v = hsv(a)
    if n == 'Javelineer':
        # the fur hat came out lilac: brown-grey sheepskin
        fur = hue_band(h, 262, 345, 10) * band(s, 0.06, 0.55, 0.05) * band(v, 0.40, 1.0, 0.08)
        a = tint(a, fur, (0.43, 0.34, 0.26), contrast=1.0)
    return Image.fromarray((np.clip(a, 0, 1) * 255 + .5).astype(np.uint8), 'RGB')


# ----------------------------------------------------------------------------------------- finish
def finish(n):
    sys.path.insert(0, str(WS))
    from variants import write_glb, views_of, png_bytes
    m = normalise(load(n), n)
    j = m.j
    # shoes flat on the ground (as Sultanate finish.py)
    x, y, z = m.v.T
    for sign in (-1, 1):
        idx = (y < .130) & (x * sign > .018) & (x * sign < .33) & (z > -.18) & (z < .26)
        if idx.any():
            dy = y[idx].min()
            if dy < .075:
                y[idx] = np.maximum(0, y[idx] - (dy + .004) * np.clip((.13 - y[idx]) / .052, 0, 1))
    m.ac.update(min=m.v.min(0).tolist(), max=m.v.max(0).tolist())
    for k in ['meshes', 'nodes', 'materials']:
        j[k][0]['name'] = n + (' | PBR' if k == 'materials' else '')
    mat = j['materials'][0]
    alb = j['images'][j['textures'][mat['pbrMetallicRoughness']['baseColorTexture']['index']]['source']]
    views = views_of(j, bytes(m.bin))
    views[alb['bufferView']] = png_bytes(fix_texture(n, albedo(m)))
    if n in WEB:
        # TRELLIS fuses a pole's butt to the shoe with a thin web of triangles; cut
        # it so the staff/spear can leave the ground without dragging a sheet along.
        f = m.f.astype(np.int64)
        v = m.v * 1000
        pole = RIGID(n, *v.T)[0][0]
        c = v[f].mean(1)
        some = pole[f].any(1)
        cut = (c[:, 1] < 150) & ~pole[f].all(1) & (some | (c[:, 0] < WEB[n]))
        keep = f[~cut].astype(np.uint32)
        ia = m.prim['indices']
        j['accessors'][ia]['count'] = int(keep.size)
        j['accessors'][ia]['componentType'] = 5125
        j['accessors'][ia].pop('byteOffset', None)
        views[j['accessors'][ia]['bufferView']] = keep.tobytes()
        print('  web cut', n, int(cut.sum()), 'triangles')
    (WORK / 'Units').mkdir(parents=True, exist_ok=True)
    write_glb(WORK / 'Units' / f'{n}.glb', j, views)
    print('FINISHED', n, len(m.f), np.rint(m.v.min(0) * 1000).astype(int), np.rint(m.v.max(0) * 1000).astype(int))


# ----------------------------------------------------------------------------------------- joints
# Per body: pelvis, middle chest, neck, skull pivot, crown.
# Each side: shoulder, elbow, wrist, palm end, knee, ankle, ball, toe. (R = character's right = -x)
FITS = {}
FITS['Javelineer'] = [[[0, 955, 0], [0, 1268, -6], [0, 1532, -22], [0, 1612, -8], [0, 1840, 0]],
    [[-186, 1442, -40], [-286, 1192, -24], [-396, 1112, 112], [-424, 1110, 214], [-150, 492, 14], [-180, 95, -12], [-236, 40, 110], [-266, 35, 172]],
    [[192, 1445, -40], [282, 1186, -14], [316, 1052, 150], [326, 1004, 232], [160, 492, 14], [202, 95, -12], [246, 40, 110], [276, 35, 172]]]

FITS['Pilgrim'] = [[[0, 985, 0], [0, 1300, -5], [0, 1560, -15], [0, 1640, -10], [0, 1830, 0]],
    [[-190, 1462, -35], [-300, 1240, -40], [-405, 1255, 130], [-440, 1255, 225], [-180, 505, 15], [-195, 95, -55], [-260, 40, 95], [-300, 35, 155]],
    [[190, 1462, -35], [270, 1180, -40], [275, 905, 20], [265, 815, 40], [95, 505, 15], [105, 95, -55], [125, 40, 100], [140, 35, 160]]]

FITS['Crossbowman'] = [[[0, 925, 0], [0, 1190, -10], [0, 1450, -20], [0, 1525, -5], [0, 1745, 0]],
    [[-200, 1360, -25], [-290, 1095, -40], [-320, 880, 60], [-335, 800, 100], [-140, 470, 10], [-165, 92, -40], [-205, 40, 80], [-230, 35, 150]],
    [[205, 1360, -25], [285, 1090, -40], [290, 850, 40], [285, 760, 80], [140, 470, 10], [170, 92, -40], [215, 40, 80], [245, 35, 150]]]


def grips(n, x, y, z, island, body, boots, hold):
    if n == 'Javelineer':
        body(y < 760)
        hold(x < -366)                                         # spear (and the fist round it)
        hold((x > 322) & (y > 700) & (y < 1330), 'Hand.L')     # round shield on the left forearm
    if n == 'Pilgrim':
        body(y < 770)
        hold(x < -398)                                         # palmer's staff
    if n == 'Crossbowman':
        body(y < 720)
        hold((x < -292) & (y < 850) & (z > -80))               # crossbow hanging from the right hand
        hold((z < -150) & (y > 700), 'UpperChest')             # pavise slung on the back


# Props that must not bend: after the smoothing passes, their vertices are bound 100% to one bone
# (a long staff touching a shoe otherwise picks up foot weights along its length).
def shaft(x, y, z, pre, bands, r=30.0, ends=60.0, lo=120, hi=1650):
    """Vertices of a straight pole (staff, spear): fit its axis x(y), z(y) on
    clean bands of vertices beyond `pre`, then take everything within `r` mm of
    the axis (and within `ends` mm near the butt and the head, which flare)."""
    sel = (x < pre) & np.any([(y > a) & (y < b) for a, b in bands], axis=0)
    A = np.c_[y[sel], np.ones(int(sel.sum()))]
    ax = np.linalg.lstsq(A, x[sel], rcond=None)[0]
    az = np.linalg.lstsq(A, z[sel], rcond=None)[0]
    d = np.hypot(x - (ax[0] * y + ax[1]), z - (az[0] * y + az[1]))
    return (d < r) | ((d < ends) & ((y < lo) | (y > hi)))


# Shoe-side limit (mm, -x) beyond which ground-level triangles belong to the web, not the shoe.
WEB = {'Pilgrim': -325, 'Javelineer': -290}


def RIGID(n, x, y, z):
    if n == 'Javelineer':
        return [(shaft(x, y, z, -366, [(150, 950), (1250, 1550)]), 'Hand.R'),
                ((x > 322) & (y > 700) & (y < 1330), 'Hand.L')]
    if n == 'Pilgrim':
        return [(shaft(x, y, z, -400, [(250, 950), (1350, 1650)]), 'Hand.R')]
    if n == 'Crossbowman':
        return [((x < -295) & (y < 850) & (z > -80) & ~((y < 130) & (x > -300)), 'Hand.R'),
                ((z < -150) & (y > 700), 'UpperChest')]
    return []


def rigid(n, v, w, bones):
    keys = list(bones)
    x, y, z = v.T
    for mask, bone in RIGID(n, x, y, z):
        w[mask] = 0.0
        w[mask, keys.index(bone)] = 1.0
        print('  rigid', n, bone, int(mask.sum()))
    return w


def rig(names):
    sys.path[:0] = [str(ROOT / 'Sultanate' / 'Workflows')]
    import skin as sk   # Sultanate/Workflows/skin.py (weights by joint distance, grips, smoothing)
    import bind
    for n in names:
        sk.FITS[n] = FITS[n]
        bind.FITS[n] = FITS[n]
    orig = sk.grips

    def g(n, *a):
        if n in FITS:
            return grips(n, *a)
        return orig(n, *a)
    sk.grips = g
    cwd = os.getcwd()
    (WORK / 'Rigged' / 'Units').mkdir(parents=True, exist_ok=True)
    os.chdir(WORK)
    try:
        poses = {}
        dst = WORK / 'bind_pose.json'
        if dst.exists():
            poses = json.loads(dst.read_text())
        for n in names:
            poses[n] = bind.rig(n, lambda nm, v, f, bones: rigid(nm, v, sk.skin(nm, v, f, bones), bones), sk.owners)
            print('RIGGED', n, len(poses[n]))
        dst.write_text(json.dumps(poses))
    finally:
        os.chdir(cwd)


def check(n):
    pts = [p for grp in FITS[n] for p in grp]
    view(n, pts)


if __name__ == '__main__' and sys.argv[1] in ('finish', 'rig', 'check'):
    cmd = sys.argv[1]
    names = sys.argv[2:] or list(FITS)
    if cmd == 'finish':
        for n in names:
            finish(n)
    elif cmd == 'rig':
        rig(names)
    elif cmd == 'check':
        for n in names:
            check(n)
