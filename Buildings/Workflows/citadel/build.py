"""Build citadel-set models into the Godot project.

python Buildings/Workflows/citadel/build.py [Model ...] [--no-frac] [--no-site]
  writes Crusade/assets/buildings/<Model>.glb, <Model>_frac.glb, <Model>_site.glb (wall kit pieces go
  to Crusade/assets/props, village houses to Crusade/assets/buildings/village), their .import files (materials mapped to look/building*.tres), and
  updates bounds.json + meta.json. Then run: bash Crusade/tools/import.sh
"""
import sys, json, time, re, os
from pathlib import Path
import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from kit import Kit
import export as E
import importlib, traceback

PROJ = HERE.parent.parent.parent / 'Crusade'
BDIR = PROJ / 'assets' / 'buildings'
PDIR = PROJ / 'assets' / 'props'
VDIR = BDIR / 'village'      # rural village houses (world/life/life.gd), scenery without fracture or site
LOOK = 'res://assets/buildings/look/'

TABLE = {}
CHUNKS = {}        # optional per-model fracture chunk counts (module-level CHUNKS dicts)
PLAIN = set()      # models without fracture/site files (module-level PLAIN sets, e.g. ruins)
for modname, cul in (('crusader', 'crusader'), ('ayyubid', 'sultanate'), ('walls', None), ('village', None)):
    # tolerate a broken module (parallel editing): only its own models become unavailable
    try:
        mod = importlib.import_module(modname)
    except Exception:
        print('WARNING: %s.py failed to import:' % modname)
        traceback.print_exc()
        continue
    CHUNKS.update(getattr(mod, 'CHUNKS', {}))
    PLAIN.update(getattr(mod, 'PLAIN', set()))
    for k, v in mod.TABLE.items():
        TABLE[k] = (v[0], v[1], cul or v[2], v[3] if len(v) > 3 else 'building')

IMPORT = """[remap]

importer="scene"
importer_version=1
type="PackedScene"
{uid}
[deps]

source_file="{res}"

[params]

nodes/root_type=""
nodes/root_name=""
nodes/root_script=null
nodes/apply_root_scale=true
nodes/root_scale=1.0
nodes/import_as_skeleton_bones=false
nodes/use_name_suffixes=false
nodes/use_node_type_suffixes=false
meshes/ensure_tangents=true
meshes/generate_lods={lods}
meshes/create_shadow_meshes=true
meshes/light_baking=1
meshes/lightmap_texel_size=0.2
meshes/force_disable_compression=false
skins/use_named_skins=true
animation/import=false
animation/fps=30
animation/trimming=false
animation/remove_immutable_tracks=true
animation/import_rest_as_RESET=false
import_script/path=""
materials/extract=0
materials/extract_format=0
materials/extract_path=""
_subresources={{
"materials": {{
"Inner": {{
"use_external/enabled": true,
"use_external/fallback_path": "{look}building_inner.tres",
"use_external/path": "{look}building_inner.tres"
}},
"Masonry": {{
"use_external/enabled": true,
"use_external/fallback_path": "{look}building.tres",
"use_external/path": "{look}building.tres"
}}
}}
}}
gltf/naming_version=2
gltf/embedded_image_handling=0
gltf/texture_map_mode=1
"""


class _Lock:
    def __init__(self, path):
        self.path = str(path)

    def __enter__(self):
        for _ in range(600):
            try:
                os.mkdir(self.path)
                return self
            except FileExistsError:
                if time.time() - os.path.getmtime(self.path) > 60:
                    os.rmdir(self.path)
                time.sleep(0.1)
        raise TimeoutError(self.path)

    def __exit__(self, *a):
        os.rmdir(self.path)


def write_import(path, lods=True):
    imp = Path(str(path) + '.import')
    uid = ''
    if imp.exists():
        m = re.search(r'^uid="([^"]+)"', imp.read_text(), re.M)
        if m:
            uid = 'uid="%s"\n' % m.group(1)
    res = 'res://' + path.relative_to(PROJ).as_posix()
    imp.write_text(IMPORT.format(uid=uid, res=res, lods='true' if lods else 'false', look=LOOK))


def write_keep(path):
    """Fracture files are parsed raw at runtime by fx/frac.gd (GLTFDocument), so Godot keeps them
    as plain files instead of importing a scene nobody instances (halves their export size)."""
    Path(str(path) + '.import').write_text('[remap]\n\nimporter="keep"\n')


def build(name, frac=True, site=True):
    fn, size, culture, kind = TABLE[name]
    if name in PLAIN:
        frac = site = False
    t0 = time.time()
    K = Kit(name, seed=abs(hash(name)) % 100000)
    fn(K)
    out = PDIR if kind == 'prop' else (VDIR if kind == 'village' else BDIR)
    out.mkdir(parents=True, exist_ok=True)
    boxes = E.occluder_boxes(K.pieces)
    st = E.export_model(K, out / (name + '.glb'), boxes, merge_detail=(kind == 'village'))
    write_import(out / (name + '.glb'))
    lo, hi = E.bounds(K)
    struct_h, roof_h = E.heights(K)
    meta = dict(size=list(size), min=[round(float(v), 2) for v in lo], max=[round(float(v), 2) for v in hi],
                struct=round(struct_h, 2), roof=round(roof_h, 2), tris=st['tris'], culture=culture, kind=kind)
    if frac:
        fs = E.fracture(K, out / (name + '_frac.glb'), n_chunks=CHUNKS.get(name), boxes=boxes)
        write_keep(out / (name + '_frac.glb'))
        meta['chunks'] = fs['chunks']
        meta['frac_tris'] = fs['tris']
    if site:
        ss = E.site(K, out / (name + '_site.glb'), size, culture)
        write_import(out / (name + '_site.glb'), lods=False)
        meta['crane'] = ss['crane']
    meta['secs'] = round(time.time() - t0, 1)
    # bounds.json (same format as before) + meta.json, under a lock (parallel builders)
    with _Lock(BDIR / '.meta_lock'):
        bp = out / 'bounds.json'
        b = json.loads(bp.read_text()) if bp.exists() else {}
        b[name] = dict(min=meta['min'], max=meta['max'])
        bp.write_text(json.dumps(dict(sorted(b.items())), indent=1))
        mp = BDIR / 'meta.json'
        m = json.loads(mp.read_text()) if mp.exists() else {}
        m[name] = meta
        mp.write_text(json.dumps(dict(sorted(m.items())), indent=1))
    print('%-18s %6d tris  %s chunks  struct %.1f  top %.1f  size %s  %.1fs' % (name, st['tris'], meta.get('chunks', '-'),
          struct_h, hi[1], size, meta['secs']), flush=True)
    return meta


if __name__ == '__main__':
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    frac = '--no-frac' not in sys.argv
    site = '--no-site' not in sys.argv
    names = args or list(TABLE)
    for n in names:
        build(n, frac, site)
