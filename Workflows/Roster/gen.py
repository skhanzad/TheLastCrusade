"""Roster expansion (round 4): concept references and TRELLIS.2 meshes for the new soldier bodies.

Uses the same local ComfyUI graphs as the original units (Workflows/Knight.json = Z-Image Turbo
reference, Workflows/Knight_3D.json = BiRefNet + MoGe + Pixal3D/TRELLIS.2 reconstruction).
Local models only. Jobs are submitted one at a time and only when the shared queue is idle.

  python Workflows/Roster/gen.py refs [Name ...]        concept photographs (2 seeds each)
  python Workflows/Roster/gen.py mesh Name=file.png ...  reconstruct from a chosen reference
  python Workflows/Roster/gen.py status
"""
import json, os, sys, time, shutil, urllib.request
from pathlib import Path

API = 'http://127.0.0.1:8188'
ROOT = Path(__file__).resolve().parents[2]
WS = ROOT / 'Workflows' / 'Roster'
SHARED = Path(os.environ.get('LOCALAPPDATA', '')) / 'Comfy-Desktop' / 'ComfyUI-Shared'
OUT = SHARED / 'output' / 'TheLastCrusade' / 'Roster'
PREFIX = 'TheLastCrusade/Roster/'

EUROPE = ('An extremely realistic full length studio photograph of one single person from the time of the '
          'Crusades, Kingdom of Jerusalem, 12th century. Entire body from head to soles of both shoes visible, '
          'with white margin on all sides. ')
ISLAM = ('An extremely realistic full length studio photograph of a single person from the medieval Islamic '
         'world during the Crusades, Ayyubid era, 12th century. Entire body from head to soles of both shoes '
         'visible with white margin on all sides. ')
TAIL = (' Standing facing the camera in a natural balanced stance, feet slightly apart. Authentic gritty '
        'historical reenactment clothing with realistic fabric folds, subtle dirt and wear, intricate tactile '
        'material details. Life size natural human proportions, anatomically accurate. Clean solid pure white '
        'seamless background, isolated, no scenery or floor, soft even studio lighting, crisp focus. Eye level '
        '85mm lens, centered, no writing.')

DESCS = {
    'Crossbowman': EUROPE + (
        'A Genoese crossbowman serving the crusader kingdom, a lean weathered Italian man in his thirties with '
        'dark stubble. Wide brimmed steel kettle hat over a mail coif. Thick quilted off white linen gambeson '
        'to mid thigh, a small red cross badge sewn on the chest, brown leather belt with a leather bolt case '
        'of short crossbow bolts at the hip, dark wool hose, leather ankle boots. A tall rectangular wooden '
        'pavise shield painted white with a red cross is slung on his back, its top edge visible above his '
        'shoulders. His right hand holds a single heavy wooden crossbow by the stock, hanging down beside his '
        'right leg on the left of the picture, steel bow and stirrup pointing at the ground, the whole crossbow '
        'clearly visible. Other arm relaxed at his side.'),
    'Pilgrim': EUROPE + (
        'An armed pilgrim of the crusade, a gaunt sunburnt man of forty with a ragged brown beard. Wide brimmed '
        'brown felt pilgrim hat with a scallop shell badge on the upturned brim. Long coarse undyed wool tunic '
        'with a large red cloth cross sewn on the right shoulder, short dark hooded cape, rope belt, leather '
        'satchel at his hip, cloth leg wrappings and worn leather shoes. His right hand grips a tall stout '
        'wooden pilgrim staff with an iron spike and a round wooden knob, standing upright with its foot '
        'planted beside his right foot on the left of the picture, the knob above head height. Other arm '
        'relaxed at his side.'),
    'Javelineer': EUROPE + (
        'An Armenian light infantryman allied to the crusader principality of Antioch, a wiry dark eyed man '
        'with a thick black beard. Round fur trimmed felt cap. Short padded ochre jerkin with leather '
        'shoulder pieces over a long sleeved madder red tunic, wide leather belt with a long dagger, dark '
        'baggy trousers tucked into soft leather boots. A small round wicker and leather shield on his left '
        'forearm facing the camera. His right hand holds three slender wooden javelins with narrow iron '
        'heads upright at his side, butts on the ground beside his right foot on the left of the picture, '
        'points above his head.'),
    'Naffat': ISLAM + (
        'A naffat, a naphtha thrower of the Ayyubid army, a sturdy man with a short black beard. A thick '
        'protective hooded coat of brown felt and leather reaching his knees, the hood pulled over a close '
        'iron cap, a scarf wrapped over his mouth and neck, heavy leather gloves and apron, wide belt with a '
        'leather bag holding round clay pots. His right hand holds one round unglazed clay naphtha grenade '
        'the size of a melon with a cloth wick, at his side on the left of the picture. Other arm relaxed at '
        'his side. Soot stains on the clothing.'),
    'SyrianCrossbow': ISLAM + (
        'A Syrian crossbowman of the Ayyubid garrison of Damascus, a solid man with a trimmed black beard. '
        'White cotton turban wound around a pointed iron helmet. Knee length quilted indigo blue cotton coat '
        'with a leather belt and a leather case of crossbow bolts at the hip, loose dark trousers and tall '
        'leather boots. His right hand holds a single heavy wooden crossbow by the stock, hanging down beside '
        'his right leg on the left of the picture, the bow and iron stirrup pointing at the ground, the whole '
        'crossbow clearly visible. Other arm relaxed at his side.'),
    'Daylami': ISLAM + (
        'A Daylami infantryman from the mountains south of the Caspian Sea, in Ayyubid service, a tall wiry '
        'man with a thick dark beard and long hair. Dark felt cap, short quilted brown coat over a mail shirt, '
        'red sash, loose trousers with leg wrappings, leather shoes. On his left arm a tall rounded wooden '
        'shield painted with bold red and ochre geometric patterns, facing the camera, two short javelins '
        'tucked behind it. His right hand grips a short stout spear with a broad leaf shaped iron head, held '
        'upright beside his body on the left of the picture, butt on the ground beside his right foot.'),
    'Bedouin': ISLAM + (
        'A Bedouin Arab light horseman on foot, a lean sunburnt young man with a short black beard and dark '
        'kohl lined eyes. A loose white cotton headcloth wrapped around his head and neck. A long loose white '
        'tunic under an open dark brown and cream striped camel hair cloak, leather belt with a curved dagger, '
        'bare ankles and leather sandals. His right hand grips a very long slender bamboo lance with a narrow '
        'iron head, held upright beside his body on the left of the picture, butt on the ground beside his '
        'right foot, the lance tip far above his head.'),
}


def _get(path):
    with urllib.request.urlopen(API + path, timeout=60) as r:
        return json.loads(r.read())


def _post(path, obj):
    req = urllib.request.Request(API + path, data=json.dumps(obj).encode(), headers={'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read())


def busy():
    q = _get('/api/queue')
    return len(q.get('queue_running', [])) + len(q.get('queue_pending', []))


def submit(graph, name):
    (WS / 'graphs').mkdir(exist_ok=True)
    (WS / 'graphs' / (name + '.json')).write_text(json.dumps(graph, indent=1))
    while busy():
        time.sleep(3.0)
    pid = _post('/api/prompt', {'prompt': graph})['prompt_id']
    with open(WS / 'jobs.txt', 'a') as f:
        f.write('%s %s %s\n' % (time.strftime('%H:%M:%S'), name, pid))
    print(name, pid, flush=True)
    return pid


def wait(pid, timeout=1800):
    t0 = time.time()
    while time.time() - t0 < timeout:
        h = _get('/history/' + pid)
        if pid in h:
            st = h[pid].get('status', {})
            if st.get('completed') or st.get('status_str') in ('success', 'error'):
                return st.get('status_str', 'success'), time.time() - t0
        time.sleep(2.0)
    return 'timeout', time.time() - t0


def ref(name, seed):
    g = json.load(open(ROOT / 'Workflows' / 'Knight.json'))
    g['4']['inputs']['text'] = DESCS[name] + TAIL
    g['8']['inputs']['seed'] = seed
    g['10']['inputs']['filename_prefix'] = PREFIX + name
    return submit(g, name + '_%d' % seed)


def mesh(name, png):
    g = json.load(open(ROOT / 'Workflows' / 'Knight_3D.json'))
    src = Path(png)
    if not src.is_absolute():
        src = OUT / png
    (WS / 'refs').mkdir(exist_ok=True)
    shutil.copyfile(src, WS / 'refs' / (name + '.png'))
    shutil.copyfile(src, SHARED / 'input' / ('TLC_R_' + name + '.png'))
    g['122']['inputs']['image'] = 'TLC_R_' + name + '.png'
    g['322']['inputs']['filename_prefix'] = PREFIX + name
    pid = submit(g, name + '_3D')
    st, secs = wait(pid, 3600)
    print(name, '3D', st, '%.0fs' % secs, flush=True)


if __name__ == '__main__':
    cmd = sys.argv[1]
    if cmd == 'refs':
        names = sys.argv[2:] or list(DESCS)
        for i, n in enumerate(names):
            for k in range(2):
                ref(n, 51870 + 101 * list(DESCS).index(n) + k)
    elif cmd == 'mesh':
        for a in sys.argv[2:]:
            n, png = a.split('=')
            mesh(n, png)
    elif cmd == 'status':
        print('queue', busy())
