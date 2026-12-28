"""Map props: Z-Image reference -> Pixal3D/TRELLIS.2 GLB (graph = Frontier/Workflows/Camel_3D.json with the
decimation target set to the prop budget and 1024 bakes) -> Blender finishing (finish_props.py).

  python props.py ref  [Name ...]           reference images (2 seeds each) -> raw/prop_<Name>_s<j>_00001_.png
  python props.py mesh Name[:stem] ...      image -> 3D for the chosen reference -> raw/mesh_<Name>_00001_.glb
"""
import json, shutil, sys, copy
from pathlib import Path
import comfy

WS = Path(__file__).resolve().parent
BASE3D = WS.parent.parent / 'Frontier' / 'Workflows' / 'Camel_3D.json'

STUDIO = (' Photorealistic studio photograph, three-quarter view from slightly above, the entire object fully inside the '
          'frame with generous empty margins on every side, centered. Isolated on a plain seamless neutral mid-grey '
          'studio background, soft even diffuse lighting, no ground, no shadow, no other objects, no people, no text.')

# name: (prompt, category, budget tris, scale rule (axis, metres), biomes, seed, (w, h))
TABLE = {
    'OliveTree_A': ('A single ancient olive tree with a thick gnarled twisted grey trunk split into three stout leaning '
                    'limbs, carrying a very dense compact silver-green canopy made of five or six big solid rounded clumps '
                    'of foliage, so dense that no sky shows through the leaves, like a well pruned orchard tree.',
                    'tree', 7000, ('h', 5.5), ['levant', 'river', 'coast'], 71001, (1024, 1024)),
    'OliveTree_B': ('A single old olive tree with a short massive gnarled hollow grey trunk leaning to one side and a broad '
                    'flat-topped umbrella canopy much wider than it is tall, made of big solid dense masses of dusty '
                    'silver-green foliage with no gaps, like a well pruned orchard tree.',
                    'tree', 6000, ('h', 4.5), ['levant', 'river', 'coast'], 71101, (1024, 1024)),
    'Shrub_A': ('A single dense rounded Mediterranean shrub, compact bushy mound of small dusty sage-green leaves, '
                'chunky full foliage, a few woody twigs at the base.', 'shrub', 1500, ('h', 1.2), ['levant', 'river', 'coast'], 71201, (1024, 1024)),
    'Shrub_B': ('A single low wide desert scrub bush, dense spiny grey-green thorny burnet shrub forming a compact cushion '
                'mound, dry woody base.', 'shrub', 1500, ('h', 0.9), ['levant', 'desert'], 71301, (1024, 1024)),
    'DeadTree': ('A single dead leafless old tree, a thick twisted bare weathered silver-grey trunk that forks into three '
                 'thick crooked stubby limbs with broken ends, no thin twigs, no leaves, dry cracked wood.', 'tree', 3000, ('h', 5.0), ['levant', 'desert'], 71401, (1024, 1024)),
    'LevantHouse_A': ('A single small medieval Levantine village house of pale cream limestone blocks, one storey, cube shaped, '
                      'flat roof with a low parapet, small arched wooden door and two small dark windows, weathered stone.',
                      'house', 8000, ('w', 7.0), ['levant', 'river', 'coast', 'desert'], 71501, (1216, 960)),
    'LevantHouse_B': ('A single medieval Levantine village house of pale limestone, two storeys, flat roof with a low '
                      'parapet, an outside stone staircase along one wall up to the roof, small arched door and small windows.',
                      'house', 8000, ('w', 8.0), ['levant', 'river', 'coast'], 71601, (1216, 960)),
    'MudBrickHouse': ('A single small rustic mud brick house of ochre adobe with rounded plastered edges, one storey, '
                      'flat roof of wooden poles and straw, a dark doorway and one tiny window.', 'house', 6000, ('w', 6.0),
                      ['desert', 'river', 'levant'], 71701, (1216, 960)),
    'CrusaderPavilion': ('A single medieval crusader war pavilion tent, large rectangular canvas tent with vertical red and '
                         'white stripes, peaked roof, scalloped valance, open front flaps, guy ropes and wooden pegs.',
                         'tent', 5000, ('w', 6.0), ['levant', 'desert', 'river', 'coast'], 71801, (1216, 960)),
    'AyyubidTent': ('A single round medieval Arab army tent, circular canvas tent with a conical roof in deep green and '
                    'cream bands, gold trim, open door flap, ropes and pegs.', 'tent', 5000, ('w', 6.0),
                    ['levant', 'desert', 'river', 'coast'], 71901, (1024, 1024)),
    'DesertBoulder_A': ('A single large weathered sandstone desert boulder, rounded and eroded, tan and ochre layered rock '
                        'with cracks.', 'rock', 2000, ('w', 2.6), ['desert', 'levant'], 72001, (1216, 960)),
    'DesertBoulder_B': ('A single angular pale limestone boulder, blocky fractured rock with sharp edges and weathered '
                        'grey-tan surface.', 'rock', 2000, ('w', 1.7), ['levant', 'desert', 'river', 'coast'], 72101, (1024, 1024)),
    'RuinedColumn': ('A single ruined ancient column stump: a square stone plinth carrying only the lower half of a thick '
                     'fluted cream limestone column shaft that is snapped off with a jagged broken top, no capital, '
                     'chipped and cracked weathered stone, a few broken fragments lying at its foot.', 'ruin', 3000, ('h', 3.6),
                     ['levant', 'desert', 'coast'], 72201, (960, 1216)),
    'Haystack': ('A single large round haystack of golden dry hay piled in a dome around a wooden pole, loose straw.',
                 'farm', 2000, ('h', 2.6), ['levant', 'river'], 72301, (1024, 1024)),
    'FarmCart': ('A single simple medieval two-wheeled wooden farm cart with large spoked wooden wheels, plank bed with '
                 'low sides and two long shafts, weathered wood.', 'farm', 4000, ('w', 3.4), ['levant', 'river', 'coast', 'desert'],
                 72401, (1216, 960)),
    # ---- P2
    'Watermill': ('A single small medieval Levantine stone watermill house of pale limestone with a flat roof and a large '
                  'wooden water wheel mounted on its side wall, sturdy and compact.', 'house', 8000, ('w', 8.0),
                  ['river'], 72501, (1216, 960)),
    'VillageWell': ('A single round village well built of rough pale limestone blocks with a low circular wall, a wooden '
                    'crossbeam frame with a rope pulley and a bucket.', 'misc', 3000, ('w', 2.4), ['levant', 'river', 'desert'],
                    72601, (1024, 1024)),
    'CrusaderGraves': ('A small group of three simple crusader graves: low mounds of earth and stones, each with a plain '
                       'weathered wooden cross at its head, one with a dented helmet hung on the cross.', 'misc', 3000,
                       ('w', 3.0), ['levant', 'desert', 'river', 'coast'], 72701, (1216, 960)),
    'MarketStall': ('A single medieval Levantine market stall: a wooden frame with a faded striped cloth awning, a plank '
                    'counter with baskets of oranges, dates and spices, clay jars beside it.', 'misc', 5000, ('w', 3.2),
                    ['levant', 'river', 'coast'], 72801, (1216, 960)),
}


def ref(names):
    for n in names:
        text, *_m, seed, (w, h) = TABLE[n]
        for j in range(2):
            comfy.gen_image(f'prop_{n}_s{j}', text + STUDIO, seed + j * 7, w=w, h=h, sub='props')


def mesh(n, stem=None, seed=56):
    budget = TABLE[n][2]
    stem = stem or f'prop_{n}_s0_00001_'
    src = WS / 'raw' / (stem + '.png')
    shutil.copyfile(src, WS / 'refs' / (n + '.png'))
    inp = f'TLC_Gen_{n}.png'
    shutil.copyfile(src, comfy.INP / inp)
    g = json.loads(BASE3D.read_text())
    g['122']['inputs']['image'] = inp
    g['186']['inputs']['target_face_count'] = budget
    g['288']['inputs']['value'] = 1024           # atlas / base colour bake size
    g['224']['inputs']['resolution'] = 1024      # normal bake
    g['233']['inputs']['resolution'] = 1024      # AO bake
    g['94']['inputs']['target_resolution'] = 1024  # 1536 took ~5 min of sampling; 1024 is plenty for <=8k tris
    g['241']['inputs']['resolution'] = 512
    g['3']['inputs']['seed'] = seed
    g['322']['inputs']['filename_prefix'] = comfy.PREFIX + 'props/mesh_' + n
    files = comfy.run(g, f'mesh_{n}', {'kind': 'pixal3d', 'ref': stem, 'budget': budget, 'seed': seed})
    return [f for f in files if f.suffix.lower() == '.glb']


if __name__ == '__main__':
    mode, names = sys.argv[1], sys.argv[2:] or list(TABLE)
    if mode == 'ref':
        ref(names)
    else:
        for a in names:
            n, _, stem = a.partition(':')
            print(mesh(n, stem or None))
