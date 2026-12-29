"""Tileable source textures for the citadel building set (local ComfyUI, Z-Image Turbo only).

python Buildings/Workflows/citadel/textures.py [Name ...]       queue + fetch candidates
Candidates land in Buildings/Textures/src/<Name>_s<k>.png; pick one per material in pbr.py PICK.
Graphs are saved beside the outputs (src/<Name>_s<k>.json). Jobs wait for an idle queue.
"""
import json, os, sys, time, shutil, urllib.request
from pathlib import Path

API = 'http://127.0.0.1:8188'
HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent            # Buildings/
SRC = ROOT / 'Textures' / 'src'
OUT = Path(os.environ.get('LOCALAPPDATA', '')) / 'Comfy-Desktop' / 'ComfyUI-Shared' / 'output'
BASE = HERE.parent.parent.parent / 'Workflows' / 'Steel.json'

PROMPTS = {
 'FrankAshlar': 'the weathered outer wall of a twelfth century crusader castle in Syria, large coursed limestone ashlar blocks of varied length laid in 8 level horizontal courses, warm grey and pale ochre stone with darker weathered patches, thin recessed lime mortar joints, tooled faces with diagonal chisel marks, chipped arrises, faint lichen spots and rain stains',
 'Bossage': 'the massive rusticated bossage ashlar wall of the Ayyubid citadel of Aleppo, 6 horizontal courses of huge honey coloured limestone blocks, every block has a rough rounded protruding boss in its middle and a flat smooth drafted margin along its four edges, thin dark joints, sun bleached and weathered',
 'FineAshlar': 'finely dressed pale honey limestone ashlar wall of a medieval Damascus palace, 10 even horizontal courses of smooth rectangular blocks in running bond with hairline joints, subtle warm cream, buff and pale grey variations between blocks, light weathering and dust',
 'Basalt': 'dark charcoal grey basalt ashlar wall from the Hauran, 9 horizontal courses of rectangular volcanic stone blocks with pitted vesicular rough surfaces, thin pale grey lime mortar joints, slight brown iron staining',
 'LimeRender': 'old weathered whitewashed lime render on a stone village house, off white and pale grey plaster with patches flaked away showing rough grey stones beneath, vertical rain streaks, hairline cracks, dirt',
 'MudRender': 'sun dried earthen mud plaster wall mixed with chopped straw, warm ochre brown, rough hand smoothed surface with finger marks, small shrinkage cracks, flecks of straw',
 'Flagstones': 'worn medieval courtyard paving of large rectangular pale grey beige limestone flagstones laid in staggered rows, dusty, cracked and chipped edges, dark dirt and tiny weeds in the joints, seen from directly above',
 'Earth': 'trampled bare packed earth of a medieval building site seen from directly above, dusty brown soil with straw, small pebbles, wood chips, stone dust and faint cart ruts',
 'Lead': 'weathered medieval lead roof sheeting seen flat, dull blue grey metal panels with rolled standing seams running vertically, pale white oxide streaks and dark patina',
 'RubbleCore': 'the broken interior core of a thick medieval castle wall, rough angular rubble stones of grey and ochre limestone packed in pale lime mortar and crushed stone, freshly broken dusty surfaces',
 'Timber': 'the side of an old weathered oak beam, silvery grey brown sun bleached wood with deep vertical grain cracks and splits running from top to bottom, small knots, rough adze marks',
 'OldTile': 'an old Levantine roof of faded terracotta barrel tiles seen from directly above, 12 horizontal overlapping rows of rounded clay tiles, dusty red brown and ochre with dark lichen and soot stains, a few chipped tiles',
 'Shingle': 'an old roof of split oak shingles seen from directly above, 14 overlapping horizontal rows of weathered grey brown wooden shingles, cracks and moss',
 'Leaf': 'a dense canopy of small dark green and silvery olive tree leaves seen from directly above, thousands of overlapping narrow leaves, deep shadows between clumps',
 'Clay': 'the surface of an old unglazed terracotta storage jar, warm orange red fired clay with darker smoke marks, dust and fine scratches',
 'Fieldstone': 'the rubble stone wall of an old Palestinian hill village house, irregular roughly squared pale cream, buff and light ochre limestone fieldstones of mixed sizes laid in rough uneven courses, wide pale lime mortar joints with small chinking stones, sun bleached and dusty, a few darker weathered stones, flat even daylight',
 'Straw': 'coarse twisted hemp rope and dry straw bound tightly together seen up close, golden tan fibres running diagonally',
}
SEEDS = {k: 731000 + 97 * i for i, k in enumerate(PROMPTS)}


def _get(p):
    with urllib.request.urlopen(API + p, timeout=60) as r:
        return json.loads(r.read())


def _post(p, o):
    req = urllib.request.Request(API + p, data=json.dumps(o).encode(), headers={'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read())


def graph(name, seed):
    g = json.loads(BASE.read_text())
    g['11'] = dict(class_type='SeamlessTiling', inputs=dict(model=['6', 0], tile_x=True, tile_y=True))
    g['12'] = dict(class_type='SeamlessTilingVAE', inputs=dict(vae=['3', 0], tile_x=True, tile_y=True))
    g['8']['inputs']['model'] = ['11', 0]
    g['9']['inputs']['vae'] = ['12', 0]
    g['4']['inputs']['text'] = ('Seamless tileable square photorealistic PBR albedo texture of ' + PROMPTS[name] +
        '. Perfectly orthographic flat surface scan cropped edge to edge, uniform soft overcast diffuse lighting, '
        'all over repeating material. No perspective, no cast shadows, no objects, no borders, no text.')
    g['8']['inputs']['seed'] = seed
    g['10']['inputs']['filename_prefix'] = 'TheLastCrusade/Citadel/%s_%d' % (name, seed)
    return g


def run(names, cands=2):
    SRC.mkdir(parents=True, exist_ok=True)
    for n in names:
        for k in range(cands):
            dst = SRC / ('%s_s%d.png' % (n, k))
            if dst.exists():
                continue
            seed = SEEDS[n] + 11 * k
            g = graph(n, seed)
            (SRC / ('%s_s%d.json' % (n, k))).write_text(json.dumps(g, indent=1))
            while True:
                q = _get('/api/queue')
                if not q.get('queue_running') and not q.get('queue_pending'):
                    break
                time.sleep(3)
            pid = _post('/api/prompt', {'prompt': g})['prompt_id']
            t0 = time.time()
            while True:
                h = _get('/history/' + pid)
                if pid in h and (h[pid].get('status', {}).get('completed') or h[pid].get('status', {}).get('status_str') in ('success', 'error')):
                    break
                time.sleep(1.5)
            imgs = [im for o in h[pid].get('outputs', {}).values() for im in o.get('images', [])]
            if not imgs:
                print('FAIL', n, k, h[pid].get('status'))
                continue
            im = imgs[0]
            src = OUT / im.get('subfolder', '') / im['filename']
            shutil.copy(src, dst)
            print('OK', n, k, seed, '%.1fs' % (time.time() - t0), flush=True)


if __name__ == '__main__':
    run(sys.argv[1:] or list(PROMPTS))
