"""Roster order, reference names and physical scale. Heights include equipment."""
from pathlib import Path
import sys
project=Path(__file__).resolve().parents[2]
sys.path.extend([str(project/'Workflows'/'Finishing'),str(project/'Workflows'/'Rigging')])
heights=dict(Faris=1.874,Spearguard=2.015,AxeGuard=1.914,Sultan=1.929,Emir=1.879,Wali=1.875,Grower=1.772,Weaver=1.656,Scribe=1.783,Qadi=1.843,Bowman=1.962,AlamBearer=2.249)
def source(n):
    return 'MaceGuard' if n=='AxeGuard' else n

