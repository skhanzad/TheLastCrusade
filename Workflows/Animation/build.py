"""Batch pipeline for the human units.
  python build.py lod   Model[,Model..]|P0|ALL     Blender LODs (main ~12.5k, far ~3k) -> out/lod/
  python build.py bake  Model..                    bake the CLIPS, assemble main/_far GLBs -> out/stage/, verify
  python build.py ship  Model..                    write .import (loop flags), atomic move into assets/units, merge
                                                   their manifest entries
  python build.py manifest [Model..]               merge out/stage/<Model>.json -> assets/units/manifest.json (locked
                                                   read-modify-write: other models' entries are never touched)
Then import with bash Crusade/tools/import.sh (see README.md).
"""
import sys, os, json, subprocess, time, re, contextlib
from concurrent.futures import ThreadPoolExecutor, ProcessPoolExecutor
import numpy as np
from common import *

CLIPS = ['Idle', 'Walk', 'Run', 'Attack1', 'Attack2', 'Block', 'Hit', 'Death1', 'Death2', 'Shoot', 'Ride', 'RideAttack',
         'RideShoot', 'Work', 'Cheer', 'Brace', 'Push', 'Guard', 'Attack3', 'Thrust', 'ParryL', 'ParryR', 'Idle2']
LOOPS = {'Idle', 'Walk', 'Run', 'Ride', 'Work', 'Cheer', 'Brace', 'Push', 'Guard', 'Idle2'}
# model-specific one-shots baked after CLIPS when the library has them (crossbow.py: the crossbow reload cycle)
EXTRA_CLIPS = ['CrossbowAim', 'CrossbowLoose', 'CrossbowSpan', 'CrossbowLoad']
SPEEDS = {'Walk': 1.4, 'Run': 3.5, 'Push': 0.7}
JOINTS23 = ['Root', 'Hips', 'Spine', 'Chest', 'UpperChest', 'Neck', 'Head', 'Shoulder.R', 'UpperArm.R', 'LowerArm.R',
            'Hand.R', 'UpperLeg.R', 'LowerLeg.R', 'Foot.R', 'Toes.R', 'Shoulder.L', 'UpperArm.L', 'LowerArm.L', 'Hand.L',
            'UpperLeg.L', 'LowerLeg.L', 'Foot.L', 'Toes.L']
STAGE = TMP / 'stage'
LOD = TMP / 'lod'
MAIN_TRIS, FAR_TRIS = 12500, 3000


def models_arg(a):
    if a == 'P0':
        return list(P0)
    if a == 'ALL':
        return list(ALL)
    if a == 'P1':
        return [m for m in ALL if m not in P0]
    return a.split(',')


# ------------------------------------------------------------------------------------------------ LOD
def _blender(src, out, tris, boost=None):
    args = [BLENDER, '-b', '--factory-startup', '--python-exit-code', '3', '-P', str(WS / 'lod_blender.py'), '--',
            str(src), str(out), str(tris)] + ([str(boost)] if boost else [])
    r = subprocess.run(args, capture_output=True, text=True)
    lines = [l for l in r.stdout.splitlines() if l.startswith(('LOD', 'EXPORTED', 'PARTS'))]
    if r.returncode != 0 or not os.path.exists(out):
        raise RuntimeError('blender failed %s\n%s\n%s' % (out, r.stdout[-2000:], r.stderr[-2000:]))
    return lines


def lod(model, force=False):
    src = source(model)
    LOD.mkdir(parents=True, exist_ok=True)
    res = []
    sc = src.with_suffix('.prop.json')      # a modelled prop may ask for more of the budget (thin string, stirrup)
    boost = json.loads(sc.read_text()).get('lod_boost') if sc.exists() else None
    for tag, tris in (('main', MAIN_TRIS), ('far', FAR_TRIS)):
        out = LOD / f'{model}_{tag}.glb'
        if out.exists() and not force and out.stat().st_mtime > src.stat().st_mtime:
            continue
        tmp = LOD / f'{model}_{tag}.tmp.glb'
        res += _blender(src, tmp, tris, boost)
        os.replace(tmp, out)
    return model, res


# ------------------------------------------------------------------------------------------------ bake
def verify(path, anims_expected, tri_range):
    from glb import Glb
    g = Glb(path)
    G = g.g
    skin = G['skins'][0]
    names = [G['nodes'][j]['name'] for j in skin['joints']]
    assert names == JOINTS23, names
    assert len(G['skins']) == 1 and len(G['meshes']) == 1
    tris = 0
    for p in G['meshes'][0]['primitives']:
        idx = g.accessor(p['indices'])
        n = len(g.accessor(p['attributes']['POSITION']))
        assert idx.max() < n
        J = g.accessor(p['attributes']['JOINTS_0'])
        W = g.accessor(p['attributes']['WEIGHTS_0'])
        assert J.max() < 23 and np.allclose(W.sum(1), 1, atol=1e-3)
        assert np.isfinite(g.accessor(p['attributes']['POSITION'])).all()
        tris += idx.size // 3
    assert tri_range[0] <= tris <= tri_range[1], tris
    an = [a['name'] for a in G.get('animations', [])]
    assert an == anims_expected, an
    jset = set(skin['joints'])
    for a in G.get('animations', []):
        for ch in a['channels']:
            assert ch['target']['node'] in jset
        for s in a['samplers']:
            o = g.accessor(s['output'])
            assert np.isfinite(o).all()
            if o.shape[-1] == 4:
                assert np.allclose(np.linalg.norm(o, axis=1), 1, atol=1e-3)
    return tris


def bake(model):
    from rig import Rig
    from solve import Solver
    from clips import Ctx, build_library, FPS
    from bake import bake_clip, ground_fix, body_mask
    from assemble import assemble, tracks_from_baked
    from preview import joint_mats, skin
    t0 = time.time()
    STAGE.mkdir(parents=True, exist_ok=True)
    rig = Rig(model); sol = Solver(rig); ctx = Ctx(rig)
    lib = build_library(ctx)
    anims = []
    meta = {}
    diags = {}
    bm = body_mask(rig)
    names = CLIPS + [c for c in EXTRA_CLIPS if c in lib]
    from assemble import hem_lift, prop_frames, rigid_props
    props = prop_frames(rig)
    Jr, Wr, nrig = rigid_props(rig.mesh['P'], rig.mesh['J'], rig.mesh['W'], props, rig.sk.idx)
    rig.mesh = dict(rig.mesh, P=hem_lift(rig.mesh['P'], rig.mesh['J'], rig.mesh['W'], rig.sk.idx['Hips']), J=Jr, W=Wr)   # as shipped
    for cn in names:
        clip = lib[cn]
        b = bake_clip(rig, sol, ctx, clip)
        info = {'length': round(clip.frames / FPS, 4)}
        for k in ('impact', 'release', 'ground'):
            if k in clip.meta:
                info[k] = round(float(clip.meta[k]), 3)
        if 'loop' in clip.meta:
            info['loop'] = bool(clip.meta['loop'])
        if cn.startswith('Death'):
            ground_fix(rig, b, settle_from=int(round(clip.meta['ground'] * clip.frames)))
            Vt = skin(rig.mesh, joint_mats(rig.sk, b.lr[-1], b.lt[-1]))
            y = Vt[bm, 1]
            diags[cn + '_rest'] = dict(min=round(float(y.min()), 3), max=round(float(y.max()), 3),
                                       prop_min=round(float(Vt[~bm, 1].min()), 3) if (~bm).any() else None)
        elif not cn.startswith('Ride'):
            # diagnostics only: deepest body point below the ground over the clip (riding clips are lifted)
            sink = 0.0
            for i in range(0, len(b.lr), 2):
                Vt = skin(rig.mesh, joint_mats(rig.sk, b.lr[i], b.lt[i]))
                sink = max(sink, -float(Vt[bm, 1].min()))
            diags[cn + '_sink'] = round(sink, 3)
        meta[cn] = info
        diags[cn] = {k: (round(float(v), 3) if isinstance(v, (float, np.floating)) else v) for k, v in b.diag.items()}
        t, r, tr = tracks_from_baked(rig.sk, b)
        anims.append((cn, t, r, tr))
    src = source(model)
    out_main = STAGE / f'{model}.glb'
    out_far = STAGE / f'{model}_far.glb'
    assemble(src, LOD / f'{model}_main.glb', out_main, anims, props=props)
    assemble(src, LOD / f'{model}_far.glb', out_far, anims, tex_size=512, props=props)
    tm = verify(out_main, names, (8000, 16000))
    tf = verify(out_far, names, (1800, 4000))
    hips_h = float(rig.sk.gp[rig.sk.idx['Hips']][1])
    rec = {'tris': tm, 'far_tris': tf, 'hips_rest_height': round(hips_h, 4), 'height': round(float(rig.height), 3),
           'class': rig.cls, 'clips': meta, 'diag': diags, 'rigid_prop_verts': nrig,
           'size_main': os.path.getsize(out_main), 'size_far': os.path.getsize(out_far), 'secs': round(time.time() - t0, 1)}
    (STAGE / f'{model}.json').write_text(json.dumps(rec, indent=1))
    return model, tm, tf, rec['secs']


# ------------------------------------------------------------------------------------------------ ship
SUBRES = '_subresources={"animations": {%s}}'


def import_text(dest, loops):
    """.import text for dest with the loop flags set; keeps an existing file's uid/remap lines."""
    sub = SUBRES % ', '.join('"%s": {"save_to_file/enabled": false, "settings/loop_mode": 1}' % c for c in loops)
    imp = str(dest) + '.import'
    if os.path.exists(imp):
        txt = open(imp, encoding='utf-8').read()
        # _subresources may span several lines in Godot's own formatting: replace up to the next key line
        txt2 = re.sub(r'_subresources=.*?(?=\n[a-z_]+/|\n[a-z_]+=|\Z)', sub.replace('\\', '\\\\'), txt, flags=re.S)
        assert sub in txt2
        return txt2
    tpl = open(UNITS_OUT / 'Knight.glb.import', encoding='utf-8').read()
    params = tpl[tpl.index('[params]'):]
    params = re.sub(r'_subresources=.*?(?=\n[a-z_]+/|\n[a-z_]+=|\Z)', sub.replace('\\', '\\\\'), params, flags=re.S)
    return '[remap]\n\nimporter="scene"\nimporter_version=1\n\n' + params


def ship_file(staged, dest, loops):
    txt = import_text(dest, loops)
    tmpi = str(dest) + '.import.tmp'
    open(tmpi, 'w', encoding='utf-8', newline='\n').write(txt)
    tmpg = str(dest) + '.tmp'
    with open(staged, 'rb') as f:
        data = f.read()
    with open(tmpg, 'wb') as f:
        f.write(data)
    os.replace(tmpi, str(dest) + '.import')
    os.replace(tmpg, dest)


def ship(model):
    for suf in ('', '_far'):
        ship_file(STAGE / f'{model}{suf}.glb', UNITS_OUT / f'{model}{suf}.glb', [c for c in CLIPS if c in LOOPS])
    hd = STAGE / f'{model}_head.glb'
    if hd.exists():
        ship_file(hd, UNITS_OUT / f'{model}_head.glb', [])
    return model


# ------------------------------------------------------------------------------------------------ manifest
# assets/units/manifest.json is shared with other writers (Workflows/Roster/variants.py adds recoloured variants, new
# body models are added one by one): every write is a read-modify-write of the current file under an exclusive lock
# file, touching only the entries this pipeline owns.  Other tools should use update_manifest() (or the same lock).
MANIFEST = UNITS_OUT / 'manifest.json'
MANIFEST_LOCK = UNITS_OUT / 'manifest.json.lock'


@contextlib.contextmanager
def manifest_lock(timeout=180.0, stale=300.0):
    t0 = time.time()
    while True:
        try:
            fd = os.open(MANIFEST_LOCK, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
            os.write(fd, ('%d %.1f' % (os.getpid(), time.time())).encode())
            os.close(fd)
            break
        except FileExistsError:
            try:
                if time.time() - MANIFEST_LOCK.stat().st_mtime > stale:     # a crashed writer: break its lock
                    os.remove(MANIFEST_LOCK)
                    continue
            except FileNotFoundError:
                continue
            if time.time() - t0 > timeout:
                raise TimeoutError('manifest lock held: %s' % MANIFEST_LOCK)
            time.sleep(0.2)
    try:
        yield
    finally:
        try:
            os.remove(MANIFEST_LOCK)
        except FileNotFoundError:
            pass


def update_manifest(fn):
    """fn(man) mutates the freshly read manifest dict in place; written atomically while holding the lock"""
    with manifest_lock():
        man = json.loads(MANIFEST.read_text(encoding='utf-8')) if MANIFEST.exists() else {}
        fn(man)
        tmp = MANIFEST.with_name('manifest.json.%d.tmp' % os.getpid())
        tmp.write_text(json.dumps(man, indent=1), encoding='utf-8', newline='\n')
        for k in range(50):     # Windows: a reader may hold the file for a moment
            try:
                os.replace(tmp, MANIFEST)
                break
            except PermissionError:
                if k == 49:
                    raise
                time.sleep(0.1)
        return man


def model_entry(m):
    rec = json.loads((STAGE / f'{m}.json').read_text())
    d = {'tris': rec['tris'], 'far_tris': rec['far_tris'], 'hips_rest_height': rec['hips_rest_height'],
         'height': rec['height']}
    if (UNITS_OUT / f'{m}_head.glb').exists():
        d['head'] = f'{m}_head.glb'
        hr = STAGE / f'{m}_head.json'
        if hr.exists():
            d['head_info'] = json.loads(hr.read_text())
    d['clips'] = rec['clips']
    return d


def manifest(models=None):
    """merge the staged records of `models` (default: every staged model that is shipped) into the manifest; other
    models' entries, and keys this pipeline does not write, are kept"""
    if models is None:
        models = sorted(p.stem for p in STAGE.glob('*.json') if not p.stem.endswith('_head'))
    models = [m for m in models if (STAGE / f'{m}.json').exists() and (UNITS_OUT / f'{m}.glb').exists()]
    entries = {m: model_entry(m) for m in models}

    def fn(man):
        man['fps'] = 30
        man['bones'] = JOINTS23
        cl = man.setdefault('clips', {})
        for c in CLIPS:
            e = dict(cl.get(c, {}), loop=c in LOOPS)
            if c in SPEEDS:
                e['speed'] = SPEEDS[c]
            cl[c] = e
        mods = man.setdefault('models', {})
        for m, d in entries.items():
            e = mods.get(m, {})
            e.update(d)
            mods[m] = e
    update_manifest(fn)
    return len(entries)


if __name__ == '__main__':
    cmd = sys.argv[1]
    if cmd == 'manifest':
        print('manifest models', manifest(models_arg(sys.argv[2]) if len(sys.argv) > 2 else None))
        sys.exit()
    ms = models_arg(sys.argv[2])
    if cmd == 'lod':
        force = '--force' in sys.argv
        with ThreadPoolExecutor(8) as ex:
            for m, lines in ex.map(lambda m: lod(m, force), ms):
                print(m, *lines, flush=True)
    elif cmd == 'bake':
        with ProcessPoolExecutor(min(len(ms), 12)) as ex:
            for r in ex.map(bake, ms):
                print('BAKED', *r, flush=True)
    elif cmd == 'ship':
        for m in ms:
            print('SHIPPED', ship(m), flush=True)
        print('manifest models', manifest(ms))
        man = json.loads(MANIFEST.read_text(encoding='utf-8'))
        stale = sorted(k for k, v in man.get('models', {}).items() if v.get('variant_of') in ms)
        if stale:   # recoloured copies of these bodies (Workflows/Roster/variants.py) still carry the old clips
            print('NOTE re-run: python Workflows/Roster/variants.py build %s && ... ship %s' % (' '.join(stale), ' '.join(stale)))
