"""Shared paths and model lists."""
from pathlib import Path

ROOT = Path('d:/myGame/TheLastCrusade')
WS = ROOT / 'Workflows/Animation'
GAME = ROOT / 'Crusade'
UNITS_OUT = GAME / 'assets/units'
ANIMALS_OUT = GAME / 'assets/animals'
TMP = WS / 'out'
SHEETS = WS / 'sheets'
BLENDER = 'C:/Program Files/Blender Foundation/Blender 5.3/blender.exe'

CRUSADER = ['Knight', 'Spearman', 'Axeman', 'Archer', 'StandardBearer', 'King', 'Duke', 'Baron', 'Bishop', 'Monk',
            'Farmer', 'Villager']
SULTANATE = ['Faris', 'Spearguard', 'AxeGuard', 'Bowman', 'AlamBearer', 'Sultan', 'Emir', 'Wali', 'Qadi', 'Scribe',
             'Grower', 'Weaver']
ALL = CRUSADER + SULTANATE
P0 = ['Knight', 'Spearman', 'Axeman', 'Archer', 'StandardBearer', 'King', 'Faris', 'Spearguard', 'AxeGuard', 'Bowman',
      'AlamBearer', 'Sultan', 'Farmer', 'Grower']


def source(model):
    p = ROOT / 'Rigged/Units' / (model + '.glb')
    if p.exists():
        return p
    return ROOT / 'Sultanate/Rigged/Units' / (model + '.glb')


ANIMAL_SRC = ROOT / 'Frontier/Kit/Animals'
