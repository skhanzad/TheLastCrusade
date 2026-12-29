"""Death1 (fall backward onto the back) and Death2 (crumple forward onto the front/side).
Hands use world-space channels (relative to the moving shoulder) so the arms and props end on the ground;
bake.ground_fix later rests the corpse exactly on y=0 from the ground-contact frame on."""
import numpy as np
from clips import Clip, keyed, V, nrm, FPS
from library import K, world_hands, rest_v


def death_clips(ctx):
    w0 = world_hands(ctx, rest_v(ctx))
    kl = ctx.kl

    def flat(sd, aim, arm=None, flip=False):
        # prop lying flat: axis horizontal, edge horizontal (blade / bow / axe-bit flat on the ground).
        # With the arm direction given, the axis is made perpendicular to the (horizontal) forearm line,
        # which is the natural grip angle, so the capped wrist can actually reach it.
        a = V(aim[0], 0.0, aim[2])
        if arm is not None:
            h = nrm(V(arm[0], 0.0, arm[2]))
            a = a - h * (a @ h)
        a = nrm(a)
        e = nrm(np.cross(V(0, 1, 0), a))
        if ctx.r.prop[sd]['kind'] == 'shield':
            e = V(0, 1, 0)          # shield: outward face up, lying on the forearm
        return {'wa' + sd: a, 'we' + sd: -e if flip else e}
    long_prop = ctx.r.prop['R']['kind'] in ('shaft',) or ctx.two
    # ------------------------------------------------------------------ Death1: backward
    T1, g1 = 1.5, 0.78
    lieR = V(-0.50, -0.12, -0.30)
    lieL = V(0.48, -0.12, -0.10)
    a1 = [
        K(0.0, **w0, look=V(0)),
        K(0.12, chest=V(-14, 6, 0), upper=V(-6, 0, 0), head=V(-22, 10, 0), neck=V(-8, 0, 0), hips=V(0, -0.04, -0.06),
          wHR=V(-0.32, 0.05, 0.25), wHL=V(0.34, 0.02, 0.28), pR=V(-1, 0, -0.3), pL=V(1, 0, -0.3),
          fR=V(0, 0.03, -0.06)),
        K(0.42, pelvis=V(-45, 4, 0), spine=V(-6, 0, 0), chest=V(-8, 6, 0), head=V(-15, 15, 0),
          hips=V(0, -0.44 * kl, -0.30 * kl), fL=V(0.02, 0.0, 0.04), fR=V(-0.03, 0.02, -0.02),
          wHR=V(-0.45, 0.10, -0.05), wHL=V(0.45, 0.10, 0.05), kL=V(0.2, 0.3, 1), kR=V(-0.2, 0.3, 1)),
        K(g1, pelvis=V(-88, 6, 0), spine=V(-3, 0, 0), chest=V(-3, 4, 0), upper=V(0, 0, 0), neck=V(0, 0, 0),
          head=V(6, 35, 0), hips=V(0, -0.80 * kl, -0.62 * kl), fL=V(0.06, -0.01, 0.20 * kl), fR=V(-0.08, 0.0, -0.08 * kl),
          rL=V(-82, 8, 0), rR=V(-60, -10, 0), kL=V(0.1, 1, 0.3), kR=V(-0.2, 1, 0.2),
          wHR=lieR, wHL=lieL, pR=V(-0.3, 1, 0), pL=V(0.3, 1, 0),
          **flat('R', V(-0.4, 0.0, 0.9) if long_prop else V(-0.8, 0.0, 0.6), lieR), **flat('L', V(0.5, 0.0, 0.85), lieL), stop=True),
        K(g1 + 0.12, hips=V(0, -0.77 * kl, -0.63 * kl), chest=V(-6, 4, 0), head=V(10, 38, 0)),
        K(g1 + 0.30, hips=V(0, -0.80 * kl, -0.64 * kl), chest=V(-3, 4, 0), head=V(6, 40, 0)),
        K(T1, hips=V(0, -0.80 * kl, -0.64 * kl)),
    ]
    # the bow / shield / two-handed props keep their rest-relative orientation on the left
    if ctx.cls == 'bow':
        a1[3].update(flat('L', V(0.2, 0.0, 1.0)))
    # ------------------------------------------------------------------ Death2: crumple forward / onto the side
    T2, g2 = 1.6, 0.88
    b1 = [
        K(0.0, **w0, look=V(0)),
        K(0.15, chest=V(16, -4, 0), upper=V(8, 0, 0), head=V(20, -6, 0), spine=V(6, 0, 0), hips=V(0, -0.08, 0.02),
          wHR=V(0.12, -0.42, 0.28), wHL=V(-0.12, -0.42, 0.28), pR=V(-1, -0.3, -0.3), pL=V(1, -0.3, -0.3)),
        K(0.48, pelvis=V(22, -6, -6), spine=V(12, 0, 0), chest=V(18, -4, 0), head=V(16, -10, 0),
          hips=V(0, -0.44 * kl, 0.06), fL=V(0.02, 0.02, -0.20 * kl), fR=V(-0.04, 0.0, -0.12 * kl), rL=V(25, 0, 0), rR=V(15, 0, 0),
          kL=V(0.1, -0.2, 1), kR=V(-0.1, -0.2, 1),
          wHR=V(-0.15, -0.55, 0.35), wHL=V(0.1, -0.55, 0.4)),
        K(g2, pelvis=V(84, -10, -24), spine=V(4, 0, -4), chest=V(4, -4, -4), upper=V(0, 0, 0), neck=V(-10, 0, 0),
          head=V(-14, -72, 0), hips=V(0.04, -0.80 * kl, 0.50 * kl), fL=V(0.10, 0.0, -0.30 * kl), fR=V(-0.12, 0.08, -0.02 * kl),
          rL=V(70, 0, 0), rR=V(40, -20, 0), kL=V(0.1, -1, 0.3), kR=V(-0.6, -0.6, 0.3),
          wHR=V(-0.30, -0.10, 0.48), wHL=V(0.38, -0.12, -0.32), pR=V(-0.3, 1, 0), pL=V(0.5, 1, 0),
          **flat('R', V(-0.6, 0.0, -0.4), V(-0.30, -0.10, 0.48)), **flat('L', V(0.4, 0.0, -0.9)), stop=True),
        K(g2 + 0.12, hips=V(0.04, -0.77 * kl, 0.52 * kl), chest=V(2, -4, -4)),
        K(g2 + 0.30, hips=V(0.04, -0.80 * kl, 0.53 * kl), chest=V(4, -4, -4)),
        K(T2, hips=V(0.04, -0.80 * kl, 0.53 * kl)),
    ]
    if ctx.cls == 'bow':
        b1[3].update(flat('L', V(0.3, 0.0, -1.0), flip=True))   # bow flat, string side the wrist can reach
    if ctx.two:
        # two-handed weapons stay clasped in front of the chest (effigy pose on the back; under the body face-down)
        for seq in (a1, b1):
            tor = {}
            for k in seq[1:]:
                if not any(c in k for c in ('pelvis', 'spine', 'chest', 'upper')):
                    continue
                tor.update({c: k[c] for c in ('pelvis', 'spine', 'chest', 'upper') if c in k})   # carried forward
                wv = world_hands(ctx, rest_v(ctx, tor))
                k.update({c: wv[c] for c in ('wHR', 'waR', 'weR')})
    d1 = Clip('Death1', int(round(T1 * FPS)), False, keyed(ctx, a1, T1, False), dict(ground=g1 / T1))
    d2 = Clip('Death2', int(round(T2 * FPS)), False, keyed(ctx, b1, T2, False), dict(ground=g2 / T2))
    return [d1, d2]
