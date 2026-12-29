"""Roster expansion (round 4): heraldic / dyed-cloth variants of the shipped unit bodies.

A variant is the base model's shipped GLBs (main, _far, _head: same mesh, skin and 20 baked clips)
with the albedo atlas recoloured by hue/saturation/value masks that keep the folds, wear and dirt of
the original texture (the new colour is scaled by the pixel's own luminance). The normal and
metal/roughness maps of the main and head GLBs are halved to 1024 px to keep the extra VRAM small.

  python Workflows/Roster/variants.py preview [Name ..]   atlas previews -> Workflows/Roster/out/preview
  python Workflows/Roster/variants.py build [Name ..]     GLBs -> Workflows/Roster/out/glb
  python Workflows/Roster/variants.py ship [Name ..]      copy into Crusade/assets/units (+ .import),
                                                          merge their manifest entries (only these keys)
Run tools/import.sh afterwards. Heraldry: Hospitaller black with a white cross, secular Frankish
arms (azure/or, gules/or), dyed Levantine and Ayyubid cloth (indigo, madder, crimson, saffron).
No text or religious inscriptions anywhere.
"""
import io, json, os, re, struct, sys, shutil
from pathlib import Path
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
UNITS = ROOT / 'Crusade' / 'assets' / 'units'
OUT = ROOT / 'Workflows' / 'Roster' / 'out'
# loop flags and the locked manifest update come from the animation pipeline (Workflows/Animation/build.py)
sys.path.insert(0, str(ROOT / 'Workflows' / 'Animation'))
import build as _anim  # noqa: E402
LOOPS = [c for c in _anim.CLIPS if c in _anim.LOOPS]


# ----------------------------------------------------------------------------------------- GLB io
def read_glb(p):
    b = Path(p).read_bytes()
    assert b[:4] == b'glTF'
    jl = struct.unpack('<I', b[12:16])[0]
    j = json.loads(b[20:20 + jl])
    o = 20 + jl
    bl = struct.unpack('<I', b[o:o + 4])[0]
    binc = b[o + 8:o + 8 + bl]
    return j, binc


def write_glb(p, j, views):
    """views: list of bytes per bufferView (in order); rebuilds buffer 0."""
    out = bytearray()
    for i, data in enumerate(views):
        while len(out) % 16:
            out += b'\0'
        j['bufferViews'][i]['byteOffset'] = len(out)
        j['bufferViews'][i]['byteLength'] = len(data)
        j['bufferViews'][i]['buffer'] = 0
        out += data
    while len(out) % 4:
        out += b'\0'
    j['buffers'] = [{'byteLength': len(out)}]
    js = json.dumps(j, separators=(',', ':')).encode()
    while len(js) % 4:
        js += b' '
    total = 12 + 8 + len(js) + 8 + len(out)
    with open(p, 'wb') as f:
        f.write(b'glTF' + struct.pack('<II', 2, total))
        f.write(struct.pack('<I', len(js)) + b'JSON' + js)
        f.write(struct.pack('<I', len(out)) + b'BIN\0' + bytes(out))


def views_of(j, binc):
    return [bytes(binc[v.get('byteOffset', 0):v.get('byteOffset', 0) + v['byteLength']]) for v in j['bufferViews']]


# ----------------------------------------------------------------------------------------- colour
def hsv(a):
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    mx = a.max(-1)
    mn = a.min(-1)
    d = mx - mn
    h = np.zeros_like(mx)
    m = d > 1e-6
    rr = (mx == r) & m
    gg = (mx == g) & m & ~rr
    bb = m & ~rr & ~gg
    h[rr] = ((g - b)[rr] / d[rr]) % 6
    h[gg] = ((b - r)[gg] / d[gg]) + 2
    h[bb] = ((r - g)[bb] / d[bb]) + 4
    return h * 60.0, np.where(mx > 0, d / np.maximum(mx, 1e-6), 0), mx


def band(x, lo, hi, soft):
    """1 inside [lo, hi], linear falloff over `soft` outside."""
    return np.clip(np.minimum((x - lo) / soft + 1.0, (hi - x) / soft + 1.0), 0.0, 1.0)


def hue_band(h, lo, hi, soft=8.0):
    if lo <= hi:
        return band(h, lo, hi, soft)
    return np.maximum(band(h, lo, 360.0 + soft, soft), band(h, -soft, hi, soft))


def lum(a):
    return a[..., 0] * 0.30 + a[..., 1] * 0.59 + a[..., 2] * 0.11


def tint(a, mask, rgb, ref=None, contrast=1.0):
    """Recolour the masked pixels to rgb, keeping each pixel's relative luminance (folds, dirt)."""
    L = lum(a)
    sel = mask > 0.5
    if ref is None:
        ref = float(np.median(L[sel])) if sel.any() else 0.5
    rel = np.clip((L / max(ref, 1e-3)) ** contrast, 0.0, 2.2)
    out = np.clip(np.asarray(rgb, np.float32)[None, None, :] * rel[..., None], 0.0, 1.0)
    return a * (1 - mask[..., None]) + out * mask[..., None]


# Each rule: (mask fn(h, s, v) -> weight, target rgb, contrast). Masks are evaluated on the original.
def cream(h, s, v):        # Templar / undyed linen surcoat
    return hue_band(h, 18, 62, 10) * band(s, 0.03, 0.34, 0.05) * band(v, 0.50, 1.0, 0.08)


def bleached(h, s, v):     # chalk-white shield face and bleached linen (no hue to test)
    return band(s, 0.0, 0.05, 0.03) * band(v, 0.80, 1.0, 0.06)


def knight_red(h, s, v):   # the red cross pattee
    return hue_band(h, 350, 9, 3) * band(s, 0.72, 1.0, 0.10) * band(v, 0.30, 0.85, 0.10)


def maroon(h, s, v):       # sergeant's madder tunic
    return hue_band(h, 328, 12, 6) * band(s, 0.30, 1.0, 0.06) * band(v, 0.06, 0.62, 0.06)


def tan(h, s, v):          # archer's tan wool
    return hue_band(h, 25, 50, 5) * band(s, 0.20, 0.62, 0.06) * band(v, 0.30, 0.78, 0.06)


def green(h, s, v):        # Turkic bowman's green coat
    return hue_band(h, 95, 185, 12) * band(s, 0.16, 1.0, 0.06) * band(v, 0.05, 1.0, 0.05)


def blue(h, s, v):         # faris blue coat
    return hue_band(h, 185, 245, 12) * band(s, 0.16, 1.0, 0.06) * band(v, 0.05, 1.0, 0.05)


def brown_robe(h, s, v):   # grower's brown wool
    return hue_band(h, 14, 42, 5) * band(s, 0.30, 0.80, 0.06) * band(v, 0.12, 0.52, 0.06)


VARIANTS = {
    # name: (base, [(mask, rgb, contrast), ...], note)
    'Hospitaller': ('Knight', [(cream, (0.085, 0.080, 0.078), 1.15), (bleached, (0.085, 0.080, 0.078), 1.0), (knight_red, (0.86, 0.84, 0.79), 0.6)],
                    'Order of St John: black mantle, white cross'),
    'FrankKnight': ('Knight', [(cream, (0.13, 0.21, 0.47), 1.05), (bleached, (0.13, 0.21, 0.47), 1.0), (knight_red, (0.86, 0.66, 0.22), 0.8)],
                    'secular arms: azure, crosses or'),
    'FrankKnightB': ('Knight', [(cream, (0.50, 0.085, 0.07), 1.05), (bleached, (0.50, 0.085, 0.07), 1.0), (knight_red, (0.88, 0.70, 0.26), 0.8)],
                     'secular arms: gules, crosses or'),
    'HospSergeant': ('Spearman', [(maroon, (0.075, 0.070, 0.068), 1.1)], 'Hospitaller sergeant: black tunic, white cross'),
    'Maronite': ('Archer', [(tan, (0.17, 0.21, 0.33), 1.05), (maroon, (0.17, 0.21, 0.33), 0.9)],
                 'Lebanese mountain archer: indigo-dyed wool'),
    'Turcopole': ('Bowman', [(green, (0.74, 0.70, 0.60), 0.9)], 'Turcopole: undyed linen coat'),
    'Rami': ('Bowman', [(green, (0.13, 0.19, 0.37), 1.05)], 'Arab foot archer: indigo'),
    'GhulamArcher': ('Bowman', [(green, (0.47, 0.075, 0.08), 1.05)], 'ghulam archer: crimson'),
    'Kurd': ('Faris', [(blue, (0.44, 0.085, 0.07), 1.05)], 'Kurdish horseman: madder red'),
    'Tawashi': ('Faris', [(blue, (0.70, 0.52, 0.17), 0.95)], 'tawashi: Ayyubid saffron'),
    'Mutatawwi': ('Grower', [(brown_robe, (0.19, 0.21, 0.25), 1.05)], 'volunteer: slate-dyed robe'),
}


def recolour(img, rules):
    a = np.asarray(img.convert('RGB'), np.float32) / 255.0
    h, s, v = hsv(a)
    masks = [(m(h, s, v), rgb, c) for m, rgb, c in rules]
    out = a.copy()
    for mk, rgb, c in masks:
        out = tint(out, mk, rgb, contrast=c)
    return Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8), 'RGB')


def png_bytes(img):
    bio = io.BytesIO()
    img.save(bio, 'PNG', optimize=False, compress_level=6)
    return bio.getvalue()


def build_one(name):
    base, rules, _ = VARIANTS[name]
    (OUT / 'glb').mkdir(parents=True, exist_ok=True)
    for suf in ('', '_far', '_head'):
        src = UNITS / f'{base}{suf}.glb'
        if not src.exists():
            continue
        j, binc = read_glb(src)
        views = views_of(j, binc)
        mats = j['materials']
        base_tex = mats[0]['pbrMetallicRoughness']['baseColorTexture']['index']
        albedo_img = j['textures'][base_tex]['source']
        shrink = set()
        if suf != '_far':
            mr = mats[0]['pbrMetallicRoughness'].get('metallicRoughnessTexture')
            if mr:
                shrink.add(j['textures'][mr['index']]['source'])
            nt = mats[0].get('normalTexture')
            if nt:
                shrink.add(j['textures'][nt['index']]['source'])
        for ii, im in enumerate(j['images']):
            bv = im['bufferView']
            if ii == albedo_img:
                views[bv] = png_bytes(recolour(Image.open(io.BytesIO(views[bv])), rules))
            elif ii in shrink:
                pic = Image.open(io.BytesIO(views[bv]))
                if pic.width > 1024:
                    pic = pic.resize((1024, 1024), Image.LANCZOS)
                    views[bv] = png_bytes(pic)
        for m in mats:
            if m.get('name', '').startswith(base + ' |'):
                m['name'] = name + m['name'][len(base):]
        write_glb(OUT / 'glb' / f'{name}{suf}.glb', j, views)
    print('BUILT', name, 'from', base, flush=True)


def preview(names):
    (OUT / 'preview').mkdir(parents=True, exist_ok=True)
    for n in names:
        base, rules, _ = VARIANTS[n]
        src = Image.open(UNITS / f'{base}_0.png').convert('RGB').resize((768, 768))
        dst = recolour(src, rules)
        c = Image.new('RGB', (1536, 768))
        c.paste(src, (0, 0))
        c.paste(dst, (768, 0))
        c.save(OUT / 'preview' / f'{n}.jpg', quality=85)
        print('PREVIEW', n)


# ----------------------------------------------------------------------------------------- ship
SUBRES = '_subresources={"animations": {%s}}'


def import_text(dest, loops):
    imp = Path(str(dest) + '.import')
    sub = SUBRES % ', '.join('"%s": {"save_to_file/enabled": false, "settings/loop_mode": 1}' % c for c in loops)
    if imp.exists():
        return _anim.import_text(dest, loops)     # keeps uid/remap, refreshes the loop flags (new clips)
    tpl = (UNITS / 'Knight.glb.import').read_text(encoding='utf-8')
    params = tpl[tpl.index('[params]'):]
    params = re.sub(r'_subresources=.*?(?=\n[a-z_]+/|\n[a-z_]+=|\Z)', sub.replace('\\', '\\\\'), params, flags=re.S)
    return '[remap]\n\nimporter="scene"\nimporter_version=1\n\n' + params


def ship(names):
    for n in names:
        for suf in ('', '_far', '_head'):
            st = OUT / 'glb' / f'{n}{suf}.glb'
            if not st.exists():
                continue
            dest = UNITS / f'{n}{suf}.glb'
            txt = import_text(dest, [] if suf == '_head' else LOOPS)
            Path(str(dest) + '.import.tmp').write_text(txt, encoding='utf-8', newline='\n')
            shutil.copyfile(st, str(dest) + '.tmp')
            os.replace(str(dest) + '.import.tmp', str(dest) + '.import')
            os.replace(str(dest) + '.tmp', dest)
    # manifest: locked read-modify-write (build.update_manifest), touch only these keys (copies of the base entries)
    def fn(man):
        for n in names:
            base = VARIANTS[n][0]
            e = json.loads(json.dumps(man['models'][base]))
            if 'head' in e:
                e['head'] = f'{n}_head.glb'
            e['variant_of'] = base
            man['models'][n] = e
    _anim.update_manifest(fn)
    print('SHIPPED', *names)


if __name__ == '__main__':
    cmd = sys.argv[1]
    names = sys.argv[2:] or list(VARIANTS)
    if cmd == 'preview':
        preview(names)
    elif cmd == 'build':
        from concurrent.futures import ProcessPoolExecutor
        with ProcessPoolExecutor(min(6, len(names))) as ex:
            list(ex.map(build_one, names))
    elif cmd == 'ship':
        ship(names)
