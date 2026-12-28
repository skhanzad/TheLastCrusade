"""Sample clips for one character, solve every frame, and collect local joint tracks + diagnostics."""
import numpy as np
from rig import Rig
from solve import Solver
from clips import Ctx, build_library, smooth_hips, FPS
from preview import joint_mats, skin

GROUND_CLIPS = ('Death1', 'Death2')


class Baked:
    def __init__(self, name, lr, lt, loop, frames, meta, diag):
        self.name, self.lr, self.lt, self.loop, self.frames, self.meta, self.diag = name, lr, lt, loop, frames, meta, diag


def body_mask(rig):
    """vertices that belong to the body (not hand-held props)"""
    return ~rig.prop_mask


def bake_clip(rig, solver, ctx, clip):
    specs = clip.specs(ctx)
    if clip.loop and any('_hips_lim' in s for s in specs):
        specs = smooth_hips(specs)
    lr = []; lt = []
    solver.reset()
    diag = dict(arm=0.0, leg=0.0, wrist=0.0, worst=None)
    for i, sp in enumerate(specs):
        a, b = solver.solve(sp)
        e = solver.last_err
        for k in ('armL', 'armR'):
            if e[k] > diag['arm']:
                diag['arm'] = e[k]; diag['worst'] = (k, i)
        diag['leg'] = max(diag['leg'], e['legL'], e['legR'])
        diag['wrist'] = max(diag['wrist'], e['wristL'], e['wristR'])
        lr.append(a); lt.append(b)
    lr = np.array(lr); lt = np.array(lt)
    if clip.loop:
        lr[-1] = lr[0]; lt[-1] = lt[0]
    return Baked(clip.name, lr, lt, clip.loop, clip.frames, dict(clip.meta), diag)


def ground_fix(rig, baked, mask=None, clearance=0.0, all_frames=True, settle_from=None):
    """Raise the hips so no body vertex is below the ground; for death clips also drop the final frames
    so the corpse rests on the ground."""
    sk = rig.sk
    m = rig.mesh
    bm = body_mask(rig) if mask is None else mask
    hips = sk.idx['Hips']
    mins = []
    for i in range(len(baked.lr)):
        V = skin(m, joint_mats(sk, baked.lr[i], baked.lt[i]))
        mins.append(float(V[bm, 1].min()))
    mins = np.array(mins)
    shift = np.zeros(len(mins))
    shift = np.maximum(0, clearance - mins)  # lift what sinks
    if settle_from is not None:
        # from the ground-contact frame on, lower floating bodies onto the ground (smoothly)
        f0 = settle_from
        for i in range(len(mins)):
            if i >= f0:
                shift[i] = clearance - mins[i]
            elif i >= f0 - 6:
                w = (i - (f0 - 6)) / 6.0
                shift[i] = max(shift[i], (clearance - mins[i]) * w) if mins[i] > clearance else shift[i]
    baked.lt[:, hips, 1] += shift
    return mins, shift
