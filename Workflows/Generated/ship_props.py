"""Copy finished, reviewed props (final/<Name>.glb + props_stats/<Name>.json) into Crusade/assets/generated/props and
update its manifest.json. python ship_props.py Name [Name ...]"""
import json, shutil, sys
from pathlib import Path
import props

WS = Path(__file__).resolve().parent
DST = WS.parent.parent / 'Crusade' / 'assets' / 'generated' / 'props'
# procedural-only props (proc_palms.py) that have no TRELLIS prompt in props.TABLE: (category, biomes)
EXTRA = {'DatePalm_A': ('tree', ['coast', 'river', 'desert']), 'DatePalm_B': ('tree', ['coast', 'river', 'desert']),
         'Reeds_A': ('shrub', ['river', 'coast'])}


def ship(names):
    DST.mkdir(parents=True, exist_ok=True)
    mp = DST / 'manifest.json'
    man = json.loads(mp.read_text()) if mp.exists() else {}
    for n in names:
        st = json.loads((WS / 'props_stats' / f'{n}.json').read_text())
        cat, biomes = EXTRA[n] if n in EXTRA else (props.TABLE[n][1], props.TABLE[n][4])
        shutil.copyfile(WS / 'final' / f'{n}.glb', DST / f'{n}.glb')
        e = {'file': f'{n}.glb', 'category': cat, 'tris': st['tris'], 'size': st['size'], 'radius': st['radius'],
             'biomes': biomes}
        if cat in ('tree', 'shrub'):
            e['canopy_radius'] = st['canopy_radius']
        man[n] = e
        print('shipped', n, e)
    mp.write_text(json.dumps(dict(sorted(man.items())), indent=1))


if __name__ == '__main__':
    ship(sys.argv[1:])
