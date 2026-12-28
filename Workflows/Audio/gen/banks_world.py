"""Siege, destruction, fire, signals, UI, economy and ambience banks."""
import numpy as np
from sfx_lib import *  # noqa: F401,F403
from dsp import SR, TAU
import banks_combat as bc


def _out(rng, x, t60=1.6, wet=0.3, pre=0.02):
    return reverb(x, make_ir(rng, t60, predelay=pre, early=8, damp_hz=3000, size=2.0), wet)


def _echo(rng, x, delays=(0.45, 0.9), gains=(0.25, 0.1), cut=2500):
    """Valley echoes for horns and bells."""
    n = len(x) + n_of(max(delays) + 0.1)
    y = pad_to(x, n)
    for d, g in zip(delays, gains):
        place(y, lp(x, cut), d + rng.uniform(-0.03, 0.03), g)
    return y


def _nz(x):
    return x / (np.max(np.abs(x)) + 1e-9)


# ----------------------------------------------------------------------------
# siege engines
# ----------------------------------------------------------------------------
def b_trebuchet_release(rng, i):
    dur = 5.0
    y = np.zeros(n_of(dur))
    cr = stick_slip(rng, rng.uniform(0.6, 1.0), 18, 45, res=(160, 330, 640, 1100), bws=(25, 40, 70, 120))
    place(y, _nz(cr) * 0.35, 0.0)
    t0 = len(cr) / SR
    place(y, _nz(wood_knock(rng, rng.uniform(110, 160), 0.6, 10, t60=0.25, width=0.001)), t0, 0.7)   # trigger
    place(y, crack(rng, 0.02, 10, lo=2000, hi=9000), t0, 0.4)                                        # rope pin
    w = whoosh(rng, rng.uniform(1.0, 1.4), 120, 520, 160, q=1.5, peak_at=0.45, color=-4.5)
    place(y, _nz(w) * 0.9, t0 + 0.05)
    w2 = whoosh(rng, 0.7, 800, 2500, 900, q=3, peak_at=0.6)   # sling whip
    place(y, _nz(w2) * 0.35, t0 + 0.45)
    th = thump(rng, rng.uniform(38, 52), 0.6, drop=2.0, noise=1.2, cut=300)
    place(y, _nz(th) * 1.0, t0 + 0.35)                                                               # counterweight bottoms out
    place(y, _nz(stick_slip(rng, 0.9, 40, 12, res=(140, 300, 520, 900), bws=(20, 35, 60, 100))) * 0.3, t0 + 0.5)
    place(y, mail(rng, 0.4, 60, 2000, 6000) * 0.5, t0 + 0.4)                                         # chains
    for k in range(3):
        place(y, _nz(wood_knock(rng, rng.uniform(90, 200), 0.4, 8, t60=0.15)) * 0.3, t0 + 0.5 + k * rng.uniform(0.15, 0.3))
    return _out(rng, y, 1.8, 0.3)


def b_mangonel_release(rng, i):
    y = np.zeros(n_of(3.0))
    cr = stick_slip(rng, 0.35, 40, 90, res=(260, 520, 900, 1500), bws=(30, 50, 80, 120))
    place(y, _nz(cr) * 0.25, 0)
    t0 = 0.3
    w = whoosh(rng, 0.35, 250, 1100, 400, q=1.8, peak_at=0.7, color=-3)
    place(y, _nz(w) * 0.7, t0)
    tb = t0 + 0.28
    place(y, _nz(wood_knock(rng, rng.uniform(70, 110), 0.9, 12, t60=rng.uniform(0.3, 0.5), width=0.0015)), tb, 1.0)
    place(y, _nz(thump(rng, rng.uniform(45, 60), 0.5, noise=1.2, cut=400)) * 0.9, tb)
    place(y, _nz(whoosh(rng, 0.9, 1200, 600, 300, q=2, peak_at=0.15)) * 0.35, tb)   # stone leaves
    place(y, _nz(stick_slip(rng, 0.6, 30, 10)) * 0.2, tb + 0.15)
    return _out(rng, y, 1.5, 0.28)


def b_ballista_fire(rng, i):
    y = np.zeros(n_of(2.0))
    p = pluck(rng, rng.uniform(55, 75), 0.6, t60=0.35, bright=0.85, bend=-0.06, n_h=60)
    place(y, _nz(p) * 0.8, 0)
    place(y, _nz(thump(rng, 160, 0.06, noise=1.0, cut=5000, click=1.0)) * 0.9, 0)
    place(y, _nz(wood_knock(rng, rng.uniform(250, 400), 0.4, 8, t60=0.1, width=0.0005)) * 0.8, 0.005)
    f = bc._arrow_flight(rng, 1.2)
    f = tv_lowpass(f * np.exp(-t_of(len(f)) / 0.4), np.linspace(7000, 1200, len(f)))
    place(y, _nz(f) * 0.5, 0.01)
    return _out(rng, y, 1.2, 0.22)


def b_boulder_impact(rng, i):
    dur = 3.0
    y = np.zeros(n_of(dur))
    place(y, _nz(thump(rng, rng.uniform(32, 45), 0.7, drop=2.5, noise=1.5, cut=250)), 0, 1.0)
    b = lp(brown(rng, n_of(0.8)), 500, 2) * np.exp(-t_of(n_of(0.8)) / 0.2)
    place(y, _nz(b) * 0.8, 0)
    place(y, _nz(crack(rng, 0.06, 30, lo=600, hi=5000, res=(300, 900))) * 0.6, 0.002)
    place(y, _nz(debris(rng, 2.0, 120, 500, 6000, decay=0.5)) * 0.5, 0.03)
    place(y, _nz(bp(white(rng, n_of(1.5)), 1500, 8000) * np.exp(-t_of(n_of(1.5)) / 0.5)) * 0.08, 0.05)   # dust hiss
    if i % 2 == 0:
        place(y, _nz(thump(rng, 60, 0.3, noise=1.0, cut=400)) * 0.4, rng.uniform(0.3, 0.5))   # bounce
    return _out(rng, y, 1.8, 0.3)


def b_boulder_roll(rng, i):
    dur = rng.uniform(2.6, 3.6)
    n = n_of(dur)
    t = t_of(n)
    rot = rng.uniform(1.5, 3.5)
    bumps = 0.5 + 0.5 * np.abs(np.sin(np.pi * rot * t)) ** 6
    y = lp(brown(rng, n), 180, 4) * (0.6 + 0.8 * bumps) * (1 + 0.3 * jitter_noise(rng, n, 6))
    for k in range(int(dur * rng.uniform(3, 6))):
        place(y, _nz(thump(rng, rng.uniform(40, 70), 0.2, noise=1.2, cut=400)) * rng.uniform(0.3, 0.8) * np.std(y) * 4,
              rng.uniform(0, dur))
    place(y, _nz(debris(rng, dur, 40, 800, 5000, decay=dur)) * np.std(y) * 2, 0)
    y *= env_points(n, [(0, 0), (0.15, 1), (dur - 0.8, 1), (dur, 0)])
    return _out(rng, y, 1.2, 0.2)


def b_wood_crash(rng, i):
    dur = 3.0
    y = np.zeros(n_of(dur))
    place(y, _nz(crack(rng, 0.05, 40, lo=700, hi=8000, res=(250, 900))), 0, 1.0)
    place(y, _nz(splinter(rng, rng.uniform(0.4, 0.9), 30)) * 0.7, 0.02)
    for k in range(rng.integers(4, 9)):
        place(y, _nz(wood_knock(rng, rng.uniform(90, 350), 0.5, 10, t60=rng.uniform(0.1, 0.3), width=0.001)) * rng.uniform(0.3, 0.8),
              0.1 + abs(rng.normal(0.3, 0.35)))
    place(y, _nz(thump(rng, rng.uniform(50, 80), 0.4, noise=1.2, cut=500)) * 0.8, 0.03)
    place(y, _nz(debris(rng, 1.5, 60, 400, 4000, decay=0.5)) * 0.3, 0.1)
    return _out(rng, y, 1.5, 0.25)


def b_stone_crash(rng, i):
    dur = 3.5
    y = np.zeros(n_of(dur))
    place(y, _nz(thump(rng, rng.uniform(40, 60), 0.6, drop=2.0, noise=1.5, cut=350)), 0, 1.0)
    st = modes_sum(n_of(0.3), rng.uniform(300, 2500, 12), rng.uniform(0.02, 0.06, 12), rng.uniform(0.2, 1, 12), rng)
    place(y, _nz(strike(st, 0.0008)) * 0.6, 0)
    for k in range(rng.integers(3, 7)):
        place(y, _nz(thump(rng, rng.uniform(50, 110), 0.3, noise=1.5, cut=600)) * rng.uniform(0.3, 0.7), 0.05 + abs(rng.normal(0.25, 0.3)))
    place(y, _nz(debris(rng, 2.5, 220, 400, 6000, decay=0.7, size=(0.002, 0.012))) * 0.6, 0.02)
    place(y, _nz(rumble(rng, 2.0, 160, 0.05, 0.6)) * 0.5, 0)
    return _out(rng, y, 1.7, 0.28)


def b_building_collapse(rng, i):
    dur = rng.uniform(7.0, 9.0)
    y = np.zeros(n_of(dur))
    gr = stick_slip(rng, rng.uniform(0.8, 1.4), 12, 35, res=(90, 190, 380, 700), bws=(15, 25, 45, 80), irregular=0.5)
    place(y, _nz(gr) * 0.4, 0)
    t0 = len(gr) / SR
    place(y, _nz(crack(rng, 0.08, 50, lo=500, hi=7000, res=(200, 700))), t0, 0.9)
    place(y, _nz(rumble(rng, dur - t0, 120, 1.2, 2.2)), t0, 1.0)
    for k in range(rng.integers(8, 15)):
        tt = t0 + abs(rng.normal(0.8, 0.8))
        if rng.random() < 0.5:
            place(y, _nz(thump(rng, rng.uniform(35, 80), 0.6, noise=1.5, cut=400)) * rng.uniform(0.4, 0.9), tt)
        else:
            place(y, _nz(wood_knock(rng, rng.uniform(70, 250), 0.6, 10, t60=0.2, width=0.0015)) * rng.uniform(0.3, 0.7), tt)
    place(y, _nz(splinter(rng, 1.5, 40)) * 0.4, t0 + 0.2)
    place(y, _nz(debris(rng, dur - t0 - 0.5, 200, 400, 6000, decay=1.6, size=(0.002, 0.012))) * 0.55, t0 + 0.3)
    dust = bp(white(rng, n_of(dur - t0)), 1000, 6000) * env_points(n_of(dur - t0), [(0, 0), (1.0, 1), (dur - t0, 0)])
    place(y, _nz(dust) * 0.06, t0)
    y = fade(y, 0, 1.0)
    return _out(rng, y, 2.5, 0.35)


def b_ram_hit(rng, i):
    y = np.zeros(n_of(2.5))
    place(y, _nz(whoosh(rng, 0.35, 90, 260, 120, q=1.5, peak_at=0.8, color=-5)) * 0.25, 0)
    t0 = 0.3
    door = modes_sum(n_of(1.4), np.array([1.0, 1.7, 2.3, 3.1, 4.4, 5.2, 6.9]) * rng.uniform(55, 75),
                     rng.uniform(0.3, 0.8, 7), [1, 0.7, 0.6, 0.5, 0.35, 0.3, 0.2], rng)
    place(y, _nz(strike(door, 0.004)), t0, 1.0)
    place(y, _nz(thump(rng, rng.uniform(40, 55), 0.6, noise=1.5, cut=300)), t0, 0.9)
    place(y, _nz(metal_clank(rng, rng.uniform(150, 260), 1.0, t60=0.5, width=0.001, bright=0.6)) * 0.3, t0 + 0.003)
    place(y, _nz(crack(rng, 0.04, 15, lo=600, hi=4000)) * 0.3, t0)
    place(y, mail(rng, 0.5, 40, 2000, 5000) * 0.5, t0 + 0.05)   # chains swinging
    place(y, _nz(stick_slip(rng, 0.5, 25, 10)) * 0.15, t0 + 0.2)
    place(y, _nz(debris(rng, 0.8, 40, 600, 4000)) * 0.15, t0 + 0.05)
    return _out(rng, y, 1.4, 0.3)


def b_gate_break(rng, i):
    y = np.zeros(n_of(5.0))
    place(y, b_ram_hit(rng, i)[: n_of(1.0)], 0, 0.8)
    place(y, b_wood_crash(rng, i), 0.3, 1.0)
    sc = scrape(rng, 0.8, freqs=rng.uniform(300, 2500, 10), rate=(100, 600))
    place(y, _nz(sc) * 0.3, 0.4)
    place(y, _nz(metal_clank(rng, 140, 1.5, t60=0.8, bright=0.5)) * 0.4, 0.6)
    place(y, _nz(thump(rng, 38, 0.8, noise=1.5, cut=250)) * 1.0, rng.uniform(1.0, 1.4))
    place(y, _nz(debris(rng, 2.5, 120, 400, 5000, decay=0.8)) * 0.4, 1.1)
    return _out(rng, y, 2.0, 0.3)


# ----------------------------------------------------------------------------
# fire
# ----------------------------------------------------------------------------
def fire_texture(rng, dur, size=1.0):
    """Roar bed + flicker + crackles + pops + hiss."""
    n = n_of(dur)
    t = t_of(n)
    flick = 0.6 + 0.4 * smooth_noise(rng, n, 2.5) * (0.7 + 0.3 * smooth_noise(rng, n, 0.3))
    roar = lp(brown(rng, n), 350 + 250 / size, 2) * flick * (0.6 + 0.4 * size)
    mid = bp(pink(rng, n), 300, 1800) * flick ** 2 * 0.25
    y = roar + mid
    sd = np.std(y)
    cr = np.zeros(n)
    rate = 18 + 25 * size
    tt = 0.0
    while tt < dur:
        tt += rng.exponential(1.0 / rate)
        m = n_of(rng.uniform(0.0008, 0.004))
        c = white(rng, m) * np.exp(-np.linspace(0, 5, m)) * min(3.0, rng.pareto(2.5) + 0.2)
        place(cr, c, tt)
    cr = bp(cr, 1200, 9000)
    pops = np.zeros(n)
    for _ in range(int(dur * (1.5 + 2 * size))):
        pp = reson(white(rng, n_of(0.01)) * np.exp(-np.linspace(0, 8, n_of(0.01))), rng.uniform(250, 1200), 60) * 8
        place(pops, pp * rng.uniform(0.3, 1), rng.uniform(0, dur))
    hiss = hp(white(rng, n), 3500) * (smooth_noise(rng, n, 0.15) ** 4) * 0.05
    y = y * 1.6
    y = y + sd * (cr / (np.std(cr) + 1e-9) * 0.22 + pops / (np.max(np.abs(pops)) + 1e-9) * 0.9) + hiss * sd * 3
    y = y / (np.percentile(np.abs(y), 99.7) + 1e-9) * 0.6
    return np.tanh(y)


def b_fire_loop(rng, i):
    size = [0.6, 1.0, 1.6][i % 3]
    x = fire_texture(rng, 14.5, size)
    return loopify(x, 12.0, 2.0)


def b_fire_ignite(rng, i):
    dur = 2.2
    n = n_of(dur)
    t = t_of(n)
    sw = colored(rng, n, -3)
    cut = curve(n, [(0, 150), (0.25, 3500), (0.6, 1200), (dur, 600)], "log")
    y = tv_lowpass(sw, cut) * env_points(n, [(0, 0), (0.18, 1), (0.5, 0.7), (dur, 0)])
    th = thump(rng, rng.uniform(45, 70), 0.5, drop=1.4, noise=1.5, cut=250)
    place(y, _nz(th) * np.max(np.abs(y)) * 0.8, 0.05)
    ft = fire_texture(rng, dur - 0.2, 1.0) * env_points(n_of(dur - 0.2), [(0, 0), (0.2, 1), (dur - 0.2, 0.2)])
    place(y, _nz(ft) * np.max(np.abs(y)) * 0.6, 0.15)
    return _out(rng, y, 1.0, 0.2)


def b_fire_whoosh(rng, i):
    dur = 1.4
    n = n_of(dur)
    t = t_of(n)
    y = bp(colored(rng, n, -2), 150, 2000) * (1 + 0.6 * np.sin(TAU * rng.uniform(14, 28) * t))
    cr = fire_texture(rng, dur, 0.5)
    y = _nz(y) + 0.5 * _nz(cr)
    y = doppler_pass(y, rng.uniform(35, 55), rng.uniform(2, 5))
    return fade(_out(rng, y, 0.8, 0.15), 0.05, 0.1)


# ----------------------------------------------------------------------------
# signals: horns, drums, bells
# ----------------------------------------------------------------------------
def brass(rng, notes, bright=0.8, nasal=False, breath=0.08, fc=1000.0):
    """notes: [(t0, dur, f0, level)]; brass spectral enrichment with loudness, lip scoop, bell formant."""
    total = max(a + b for a, b, _, _ in notes) + 0.3
    n = n_of(total)
    y = np.zeros(n)
    for (t0, d, f0, lev) in notes:
        m = n_of(d)
        t = t_of(m)
        env = env_points(m, [(0, 0), (0.06, 0.6), (0.18, 1.0), (d - 0.25, 0.95), (d, 0)]) * lev
        f = f0 * (1 - 0.06 * np.exp(-t / 0.05)) * (1 + 0.003 * jitter_noise(rng, m, 8)) * (1 + 0.01 * smooth_noise(rng, m, 0.5, -1, 1))
        ph = np.cumsum(TAU * f / SR)
        s = np.zeros(m)
        for k in range(1, 40):
            if k * f0 > 9000:
                break
            ak = (0.88 * env) ** (1 + bright * 0.35 * (k - 1)) / k ** 0.5 / (1 + (k * f0 / fc) ** 2.2)
            s += ak * np.sin(k * ph + rng.random() * TAU)
        if nasal:
            s = peak(s, 1500, 1.2, 8) + 0.3 * peak(s, 2600, 2, 6)
        else:
            s = peak(s, 600, 0.8, 5)
        bn = bp(white(rng, m), 800, 4000) * env * breath
        place(y, s + bn, t0)
    return lp(y, 8000)


def b_horn_crusader(rng, i):
    f = rng.uniform(98, 125)
    calls = [
        [(0.0, 3.2, f, 1.0)],
        [(0.0, 1.4, f, 1.0), (1.55, 2.2, f * 1.5, 1.0)],
        [(0.0, 0.5, f, 0.9), (0.65, 0.5, f, 0.9), (1.3, 2.0, f * 1.335, 1.0)],
        [(0.0, 1.0, f, 0.9), (1.1, 1.0, f * 1.5, 1.0), (2.2, 2.4, f * 2.0, 1.0)],
    ][i % 4]
    y = brass(rng, calls, bright=0.55, breath=0.12, fc=850.0)
    y = _echo(rng, y, (0.55, 1.2), (0.25, 0.12))
    return _out(rng, y, 2.4, 0.4)


def b_horn_sultanate(rng, i):
    f = rng.uniform(220, 270)
    calls = [
        [(0.0, 3.0, f, 1.0)],
        [(0.0, 0.7, f, 1.0), (0.8, 0.7, f * 1.335, 1.0), (1.6, 0.7, f, 1.0), (2.4, 1.6, f * 1.335, 1.0)],
        [(0.0, 0.3, f, 0.9), (0.35, 0.3, f, 0.9), (0.7, 0.3, f, 0.9), (1.1, 2.2, f * 1.5, 1.0)],
        [(0.0, 2.0, f * 0.75, 1.0), (2.1, 2.0, f, 1.0)],
    ][i % 4]
    y = brass(rng, calls, bright=0.9, nasal=True, breath=0.06, fc=1900.0)
    # karnay-like second horn a fifth below
    y2 = brass(rng, [(c[0] + 0.02, c[1], c[2] * 0.5, c[3] * 0.5) for c in calls], bright=0.6, nasal=True, fc=1200.0)
    y = pad_to(y, max(len(y), len(y2))) + pad_to(y2, max(len(y), len(y2)))
    y = _echo(rng, y, (0.5, 1.1), (0.22, 0.1))
    return _out(rng, y, 2.2, 0.38)


def drum_hit(rng, f0, ratios=MEMBRANE, t60=0.6, width=0.003, stick=0.3, drop=0.08, n=None, snare=0.0):
    n = n or n_of(t60 * 1.5 + 0.1)
    t = t_of(n)
    y = np.zeros(n)
    for k, r in enumerate(ratios):
        f = f0 * r * (1 + drop * np.exp(-t / 0.04))
        a = rng.uniform(0.4, 1.0) / (1 + k * 0.5)
        y += a * np.sin(np.cumsum(TAU * f / SR) + rng.random() * TAU) * np.exp(-6.9 * t / (t60 / (1 + 0.25 * k)))
    y = strike(y, width)
    y += lp(white(rng, n), 4000) * np.exp(-t / 0.006) * stick
    if snare > 0:
        sn = bp(white(rng, n), 1800, 7000) * np.exp(-t / 0.07) * (0.6 + 0.4 * jitter_noise(rng, n, 300))
        y += sn / (np.max(np.abs(sn)) + 1e-9) * np.max(np.abs(y)) * snare * 0.5
    return y


def _pattern(rng, total, hits):
    y = np.zeros(n_of(total))
    for (t0, x, g) in hits:
        place(y, x, t0 + rng.normal(0, 0.004), g)
    return y


def b_drums(rng, i):
    kind = i % 5
    if kind == 0:     # massed war drums (tabl/kus)
        bpm = rng.uniform(96, 112)
        b = 60 / bpm
        hits = []
        pat = [1, 0, 0, 0.6, 1, 0, 0.5, 0, 1, 0, 0, 0.6, 1, 0.5, 0.8, 0.9]
        for bar in range(2):
            for k, a in enumerate(pat):
                if a:
                    for d in range(5):
                        hits.append((bar * 16 * b / 2 + k * b / 2 + rng.normal(0, 0.012),
                                     drum_hit(rng, rng.uniform(52, 70), t60=0.9, width=0.004, stick=0.4), a * rng.uniform(0.7, 1)))
        y = _pattern(rng, 32 * b / 2 + 1.5, hits)
    elif kind == 1:   # naqqara kettle-drum pair rolls
        b = 60 / rng.uniform(120, 140)
        hits = []
        for k in range(28):
            hi = (k % 2 == 0)
            f = rng.uniform(170, 190) if hi else rng.uniform(115, 130)
            a = 1.0 if k % 8 in (0, 4) else 0.6
            hits.append((k * b / 2, drum_hit(rng, f, TIMPANI, t60=0.5, width=0.0015, stick=0.5, drop=0.04), a))
        for k in range(10):
            hits.append((14 * b / 2 * 2 + k * b / 4, drum_hit(rng, 180, TIMPANI, t60=0.4, width=0.0015, stick=0.5), 0.5 + k * 0.05))
        y = _pattern(rng, 28 * b / 2 + 10 * b / 4 + 1.0, hits)
    elif kind == 2:   # huge slow kus booms
        hits = []
        for k in range(4):
            hits.append((k * 1.2, drum_hit(rng, rng.uniform(38, 46), TIMPANI, t60=1.8, width=0.006, stick=0.3, drop=0.12), 1.0))
            hits.append((k * 1.2 + 0.6, drum_hit(rng, rng.uniform(48, 56), TIMPANI, t60=1.4, width=0.006, stick=0.3), 0.5))
        y = _pattern(rng, 6.5, hits)
    elif kind == 3:   # frankish tabor march with snare
        b = 60 / rng.uniform(100, 116)
        hits = []
        pat = [(0, 1.0, 1), (1, 0.5, 0), (1.5, 0.5, 0), (2, 0.8, 1), (3, 0.6, 0), (3.5, 0.4, 0)]
        for bar in range(4):
            for (p, a, big) in pat:
                f = rng.uniform(70, 85) if big else rng.uniform(180, 210)
                hits.append((bar * 4 * b + p * b, drum_hit(rng, f, t60=0.4 if big else 0.25, width=0.002, stick=0.4,
                                                          snare=0.0 if big else 0.6), a))
        y = _pattern(rng, 16 * b + 1.0, hits)
    else:             # daf frame drum with jingles
        b = 60 / rng.uniform(92, 104)
        hits = []
        pat = [(0, "dum", 1), (1, "tek", 0.6), (1.5, "tek", 0.5), (2, "dum", 0.9), (3, "tek", 0.6), (3.5, "tek", 0.6), (3.75, "tek", 0.4)]
        for bar in range(4):
            for (p, kk, a) in pat:
                if kk == "dum":
                    x = drum_hit(rng, rng.uniform(75, 90), t60=0.5, width=0.003, stick=0.2)
                else:
                    x = drum_hit(rng, rng.uniform(300, 380), t60=0.12, width=0.0006, stick=0.6)
                place(x, _nz(mail(rng, 0.15, 20, 4000, 9000)), 0.0, 0.18 * np.max(np.abs(x)))
                hits.append((bar * 4 * b + p * b, x, a))
        y = _pattern(rng, 16 * b + 1.0, hits)
    return _out(rng, y, 1.6, 0.3)


def b_bell(rng, i):
    kind = i % 3
    if kind == 0:
        nom, strikes, gap, t60 = rng.uniform(260, 320), 3, 2.4, 6.0
    elif kind == 1:
        nom, strikes, gap, t60 = rng.uniform(560, 700), 8, 0.45, 3.0
    else:
        nom, strikes, gap, t60 = rng.uniform(380, 440), 4, 1.3, 4.5
    total = strikes * gap + t60 * 0.8
    y = np.zeros(n_of(total))
    for s in range(strikes):
        n = n_of(t60 * 0.9)
        amps = [0.5, 0.6, 0.5, 0.25, 1.0, 0.3, 0.25, 0.2, 0.12, 0.08, 0.05]
        decs = [t60 * 1.3, t60, t60 * 0.8, t60 * 0.6, t60 * 0.5, t60 * 0.3, t60 * 0.3, t60 * 0.25, t60 * 0.15, t60 * 0.1, t60 * 0.08]
        fr = np.array(BELL) * nom * 0.5
        fr2 = fr * (1 + rng.uniform(0.0008, 0.003, len(fr)))
        x = modes_sum(n, np.concatenate([fr, fr2]), decs + decs, amps + [a * 0.6 for a in amps], rng)
        x = strike(x, 0.0006)
        x += hp(white(rng, n), 1500) * np.exp(-t_of(n) / 0.01) * 0.05
        place(y, x, s * gap, 1.0 if kind != 1 else (0.8 + 0.2 * (s % 2)))
    y = _echo(rng, y, (0.6,), (0.2,))
    return _out(rng, y, 2.5, 0.35)


# ----------------------------------------------------------------------------
# UI (dry, close)
# ----------------------------------------------------------------------------
def b_ui_click(rng, i):
    y = np.zeros(n_of(0.2))
    place(y, _nz(wood_knock(rng, rng.uniform(700, 1100), 0.12, 6, t60=0.03, width=0.0003)), 0)
    place(y, _nz(thump(rng, 180, 0.05, noise=0.4, cut=2000)) * 0.3, 0)
    return reverb(y, make_ir(rng, 0.25), 0.1)


def b_ui_select(rng, i):
    y = np.zeros(n_of(0.35))
    place(y, mail(rng, 0.09, rng.integers(15, 30), 3000, 9000), 0)
    place(y, _nz(thump(rng, 140, 0.06, noise=0.6, cut=1500)) * 0.3 * np.max(np.abs(y)), 0)
    if i % 2:
        place(y, _nz(metal_clank(rng, rng.uniform(900, 1400), 0.3, t60=0.12)) * 0.3 * np.max(np.abs(y)), 0.02)
    return reverb(y, make_ir(rng, 0.3), 0.12)


def b_ui_build(rng, i):
    y = np.zeros(n_of(0.9))
    for k in range(2 + i % 2):
        x = wood_knock(rng, rng.uniform(250, 380), 0.3, 8, t60=0.07, width=0.0004)
        place(y, _nz(x) * (0.8 if k else 1.0), k * 0.16)
        place(y, _nz(metal_clank(rng, rng.uniform(1800, 2600), 0.2, t60=0.06)) * 0.15, k * 0.16)
    return reverb(y, make_ir(rng, 0.4), 0.12)


def b_ui_train(rng, i):
    y = np.zeros(n_of(1.3))
    sc = scrape(rng, rng.uniform(0.35, 0.5), rate=(2000, 6000))
    sc *= np.linspace(0.3, 1, len(sc))
    place(y, _nz(sc) * 0.6, 0)
    place(y, _nz(blade_ring(rng, 0.8, t60=0.5)) * 0.3, len(sc) / SR - 0.02)
    place(y, _nz(drum_hit(rng, rng.uniform(60, 75), t60=0.6, width=0.004, stick=0.3)) * 0.8, len(sc) / SR - 0.02)
    return reverb(y, make_ir(rng, 0.6), 0.15)


def b_ui_error(rng, i):
    y = np.zeros(n_of(0.6))
    f = rng.uniform(140, 180)
    place(y, _nz(wood_knock(rng, f, 0.25, 6, t60=0.06, width=0.001)), 0)
    place(y, _nz(wood_knock(rng, f * 0.8, 0.25, 6, t60=0.07, width=0.001)), 0.14, 0.9)
    return reverb(y, make_ir(rng, 0.3), 0.1)


# ----------------------------------------------------------------------------
# economy
# ----------------------------------------------------------------------------
def b_chop_wood(rng, i):
    y = np.zeros(n_of(0.8))
    place(y, _nz(wood_knock(rng, rng.uniform(220, 380), 0.5, 10, t60=rng.uniform(0.08, 0.16), width=0.0004, spread=(1, 5))), 0)
    place(y, _nz(crack(rng, 0.03, 12, lo=1500, hi=7000)) * 0.4, 0.002)
    place(y, _nz(thump(rng, 120, 0.08, noise=0.6, cut=1500)) * 0.4, 0)
    if i % 2:
        place(y, _nz(debris(rng, 0.25, 30, 1500, 6000)) * 0.15, 0.01)
    return _out(rng, y, 0.9, 0.18)


def b_mine_stone(rng, i):
    y = np.zeros(n_of(0.7))
    place(y, _nz(metal_clank(rng, rng.uniform(1100, 1900), 0.4, t60=rng.uniform(0.1, 0.2), width=0.0001, bright=0.9)), 0, 0.8)
    st = modes_sum(n_of(0.2), rng.uniform(800, 4000, 10), rng.uniform(0.01, 0.04, 10), rng.uniform(0.2, 1, 10), rng)
    place(y, _nz(strike(st, 0.0002)) * 0.6, 0)
    place(y, _nz(debris(rng, 0.35, 60, 1500, 8000, decay=0.15)) * 0.35, 0.005)
    return _out(rng, y, 0.9, 0.18)


def b_farm_work(rng, i):
    y = np.zeros(n_of(0.9))
    if i % 2 == 0:   # hoe into soil
        place(y, _nz(thump(rng, rng.uniform(90, 130), 0.12, noise=1.2, cut=1200)), 0, 0.8)
        d = rng.uniform(0.2, 0.35)
        sc = bp(white(rng, n_of(d)), 700, 3500) * (0.4 + 0.6 * jitter_noise(rng, n_of(d), 90) ** 2) * np.sin(np.linspace(0, np.pi, n_of(d)))
        place(y, _nz(sc) * 0.5, 0.03)
    else:            # sickle through grain
        w = whoosh(rng, rng.uniform(0.25, 0.4), 2500, 6000, 3000, q=1.5, peak_at=0.5, color=0)
        place(y, _nz(w) * 0.6, 0)
        place(y, _nz(debris(rng, 0.3, 120, 2500, 9000, size=(0.001, 0.003))) * 0.4, 0.08)
    return _out(rng, y, 0.8, 0.15)


def b_build_hammer(rng, i):
    y = np.zeros(n_of(0.7))
    place(y, _nz(wood_knock(rng, rng.uniform(300, 600), 0.4, 8, t60=rng.uniform(0.05, 0.12), width=0.0003)), 0)
    if i % 2 == 0:
        place(y, _nz(metal_clank(rng, rng.uniform(2200, 3500), 0.25, t60=0.08, width=0.0001)) * 0.3, 0)
    place(y, _nz(thump(rng, 160, 0.05, noise=0.5, cut=2500)) * 0.3, 0)
    return _out(rng, y, 1.0, 0.2)


def _step(rng, surface="dirt", armour=0.5):
    n = n_of(0.25)
    y = np.zeros(n)
    cut = {"dirt": 1200, "sand": 2500, "stone": 4000}[surface]
    place(y, _nz(thump(rng, rng.uniform(70, 110), 0.08, noise=1.0, cut=cut)) * 0.7, 0)
    sc = bp(white(rng, n_of(0.06)), 600, cut * 2) * np.exp(-np.linspace(0, 5, n_of(0.06)))
    place(y, _nz(sc) * (0.6 if surface == "sand" else 0.35), 0.005)
    if armour > 0:
        place(y, mail(rng, 0.08, int(10 + 30 * armour), 2500, 8000) * armour * 0.8, rng.uniform(0.0, 0.03))
    return y


def b_footsteps_march(rng, i):
    surface = ["dirt", "dirt", "sand", "stone"][i % 4]
    armour = [0.5, 1.0, 0.3, 0.7][i % 4]
    dur = 10.0
    y = np.zeros(n_of(dur + 2))
    men = 36
    cadence = rng.uniform(1.75, 1.95)   # steps per second (each foot)
    for m in range(men):
        ph = rng.normal(0, 0.05) + (0.5 / cadence if rng.random() < 0.25 else 0.0)   # most in step
        d = rng.uniform(2, 25)
        g = 6.0 / (6.0 + d)
        t = ph % (1 / cadence)
        while t < dur + 1.5:
            place(y, lp(_step(rng, surface, armour), 14000 / (1 + d / 30)), t + rng.normal(0, 0.012), g)
            t += 1.0 / cadence * rng.uniform(0.98, 1.02)
    # gear rattle bed: scabbards, shields knocking
    for _ in range(int(dur * 6)):
        place(y, _nz(wood_knock(rng, rng.uniform(300, 700), 0.1, 5, t60=0.03)) * 0.05, rng.uniform(0, dur + 1.5))
    return loopify(y, dur, 0.8)


def b_cavalry_gallop(rng, i):
    dur = 8.0
    y = np.zeros(n_of(dur + 1.5))
    for h in range(14):
        d = rng.uniform(3, 30)
        g = bc._gallop(rng, dur + 1.5, rng.uniform(2.0, 2.6), ground_cut=rng.uniform(600, 1200), breath=h % 3 == 0)
        place(y, lp(g, 12000 / (1 + d / 30)) * (6 / (6 + d)), 0)
    y += lp(brown(rng, len(y)), 90, 4) * np.std(y) * 1.2
    return loopify(y, dur, 0.8)


def b_splash(rng, i):
    y = np.zeros(n_of(1.0))
    place(y, _nz(thump(rng, rng.uniform(70, 120), 0.1, noise=0.4, cut=800)) * 0.5, 0)
    for _ in range(rng.integers(20, 60)):
        place(y, droplet(rng, rng.uniform(400, 2500)) * rng.uniform(0.1, 0.5), abs(rng.normal(0.08, 0.12)))
    place(y, _nz(bp(white(rng, n_of(0.4)), 800, 6000) * np.exp(-t_of(n_of(0.4)) / 0.08)) * 0.5, 0)
    return _out(rng, y, 0.6, 0.12)


# ----------------------------------------------------------------------------
# animals & ambience
# ----------------------------------------------------------------------------
def bird_syllable(rng, kind):
    if kind == "chirp":
        d = rng.uniform(0.03, 0.09)
        n = n_of(d)
        t = t_of(n)
        f = curve(n, [(0, rng.uniform(3000, 5000)), (d * 0.5, rng.uniform(4500, 7500)), (d, rng.uniform(2500, 5000))], "log")
        a = np.sin(np.pi * t / d) ** 2
    elif kind == "trill":
        d = rng.uniform(0.25, 0.7)
        n = n_of(d)
        t = t_of(n)
        fc = rng.uniform(3500, 6000)
        f = fc * (1 + 0.15 * np.sin(TAU * rng.uniform(18, 35) * t))
        a = np.sin(np.pi * t / d) * (0.5 + 0.5 * np.sin(TAU * rng.uniform(18, 35) * t) ** 2)
    elif kind == "whistle":
        d = rng.uniform(0.15, 0.4)
        n = n_of(d)
        t = t_of(n)
        f = curve(n, [(0, rng.uniform(1800, 2600)), (d, rng.uniform(2200, 3400))], "log")
        a = np.sin(np.pi * t / d) ** 1.5
    else:   # coo (turtle dove)
        d = rng.uniform(0.35, 0.6)
        n = n_of(d)
        t = t_of(n)
        f = curve(n, [(0, 520), (d * 0.3, 600), (d, 480)], "log") * rng.uniform(0.9, 1.1)
        a = np.sin(np.pi * t / d) ** 2 * (0.7 + 0.3 * np.sin(TAU * 12 * t))
        ph = np.cumsum(TAU * f / SR)
        return a * (np.sin(ph) + 0.3 * np.sin(2 * ph)) * 0.6
    ph = np.cumsum(TAU * f / SR)
    return a * (np.sin(ph) + 0.15 * np.sin(2 * ph))


def bird_song(rng, species):
    out = []
    if species == 0:   # lark: long trilling chatter
        for _ in range(rng.integers(6, 14)):
            out.append(bird_syllable(rng, rng.choice(["chirp", "trill", "chirp"])))
            out.append(np.zeros(n_of(rng.uniform(0.02, 0.08))))
    elif species == 1:   # sparrow chips
        for _ in range(rng.integers(3, 8)):
            out.append(bird_syllable(rng, "chirp"))
            out.append(np.zeros(n_of(rng.uniform(0.08, 0.25))))
    elif species == 2:   # bulbul whistles
        for _ in range(rng.integers(2, 5)):
            out.append(bird_syllable(rng, "whistle"))
            out.append(np.zeros(n_of(rng.uniform(0.05, 0.15))))
    else:                 # dove coo
        for _ in range(rng.integers(3, 5)):
            out.append(bird_syllable(rng, "coo"))
            out.append(np.zeros(n_of(rng.uniform(0.15, 0.3))))
    return np.concatenate(out)


def _stereo_scatter(rng, dur, events, dist=(15, 120)):
    """events: list of (t, mono) -> stereo with random pan + distance filtering."""
    n = n_of(dur)
    y = np.zeros((n, 2))
    for (t0, x) in events:
        d = rng.uniform(*dist)
        x = lp(x, 16000 / (1 + d / 80)) * (20.0 / (20.0 + d))
        p = rng.uniform(-1, 1)
        tmp = np.zeros(n)
        place(tmp, x, t0)
        y[:, 0] += tmp * np.cos((p + 1) * np.pi / 4)
        y[:, 1] += tmp * np.sin((p + 1) * np.pi / 4)
    return y


def wind_bed(rng, dur, strength=1.0, leaves=0.5, sand=0.0, whistle=0.3):
    n = n_of(dur)
    out = np.zeros((n, 2))
    gust = 0.35 + 0.65 * smooth_noise(rng, n, 0.12) ** 1.5
    for ch in range(2):
        g = gust * (0.85 + 0.15 * smooth_noise(rng, n, 0.5))
        base = tv_bandpass(pink(rng, n), 200 + 500 * g * strength, 1.2) * g
        body = lp(brown(rng, n), 120) * g * 0.5
        y = base + body
        if leaves > 0:
            rust = hp(white(rng, n), 2500) * (g ** 2) * (0.5 + 0.5 * jitter_noise(rng, n, 30) ** 2) * leaves * 0.12
            y += rust
        if sand > 0:
            y += hp(white(rng, n), 4000) * g ** 3 * sand * 0.12
        if whistle > 0:
            wc = 700 + 600 * smooth_noise(rng, n, 0.08)
            y += tv_bandpass(white(rng, n), wc, 40) * g ** 3 * whistle * 0.8
        out[:, ch] = y
    return out


def b_ambient_wind(rng, i):
    dur = 46.0
    if i == 0:
        y = wind_bed(rng, dur + 4, 0.8, leaves=0.8, whistle=0.15)    # levant olive groves
    elif i == 1:
        y = wind_bed(rng, dur + 4, 1.1, leaves=0.0, sand=1.0, whistle=0.4)   # desert
    else:
        y = wind_bed(rng, dur + 4, 1.5, leaves=0.0, whistle=0.6)     # altitude (high camera)
    return loopify(y, dur, 3.0)


def b_ambient_birds(rng, i):
    dur = 42.0
    total = dur + 4
    ev = []
    dens = [1.6, 1.2, 0.35][i % 3]
    species = [[0, 1, 2, 3], [1, 2, 0], [3, 1]][i % 3]
    t = 0.0
    while t < total:
        t += rng.exponential(1.0 / dens)
        sp = rng.choice(species)
        ev.append((t, bird_song(rng, sp) * rng.uniform(0.3, 1.0)))
    y = _stereo_scatter(rng, total, ev, (10, 90))
    y += wind_bed(rng, total, 0.4, leaves=0.4, whistle=0.0) * 0.04
    if i == 1:   # river reeds: frogs croak trains
        fr = []
        for _ in range(int(total / 3)):
            t0 = rng.uniform(0, total)
            for k in range(rng.integers(3, 8)):
                d = 0.05
                tt = t_of(n_of(d))
                c = np.sin(TAU * rng.uniform(300, 500) * tt) * (0.5 + 0.5 * np.sign(np.sin(TAU * 60 * tt))) * np.sin(np.pi * tt / d)
                fr.append((t0 + k * 0.12, c * 0.3))
        y += _stereo_scatter(rng, total, fr, (20, 80))
    return loopify(y, dur, 3.0)


def _bleat(rng, f0=None, goat=False):
    d = rng.uniform(0.5, 0.9)
    n = n_of(d)
    t = t_of(n)
    f0 = f0 or (rng.uniform(300, 420) if goat else rng.uniform(180, 260))
    f = curve(n, [(0, f0 * 0.9), (0.08, f0), (d, f0 * 0.85)], "log") * (1 + 0.06 * np.sin(TAU * rng.uniform(6, 9) * t))
    amp = env_points(n, [(0, 0), (0.05, 1), (d * 0.8, 0.8), (d, 0)]) * (0.6 + 0.4 * np.abs(np.sin(TAU * rng.uniform(6, 9) * t)))
    nf = int(d / 0.005) + 2
    F = formant_track(nf, [(0, "e"), (0.1, "ae"), (d * 0.7, "ah")])
    return voice(rng, f, F, amp, None, effort=0.6, jitter=0.03, rough=0.3, breath=0.2, scale_f=1.1, nasal=0.4)


def _rooster(rng):
    segs = [(0.12, 500), (0.12, 620), (0.18, 700), (0.55, 640)]
    out = []
    for d, f in segs:
        n = n_of(d)
        t = t_of(n)
        ff = curve(n, [(0, f * 0.9), (d * 0.3, f * 1.1), (d, f * 0.9)], "log")
        amp = np.sin(np.pi * t / d) ** 0.7
        F = static_formants(n, "ae", shift=1.3)
        out.append(voice(rng, ff, F, amp, None, effort=0.9, rough=0.4, jitter=0.03, breath=0.2))
        out.append(np.zeros(n_of(0.03)))
    return softclip(_nz(np.concatenate(out)), 1.8)


def _hen(rng):
    out = []
    for _ in range(rng.integers(3, 7)):
        d = rng.uniform(0.06, 0.12)
        n = n_of(d)
        f = np.full(n, rng.uniform(380, 520))
        F = static_formants(n, "ah", shift=1.4)
        out.append(voice(rng, f, F, np.sin(np.pi * t_of(n) / d), None, effort=0.7, rough=0.5, breath=0.3))
        out.append(np.zeros(n_of(rng.uniform(0.08, 0.3))))
    return np.concatenate(out)


def _dog(rng):
    out = []
    for _ in range(rng.integers(1, 4)):
        d = rng.uniform(0.12, 0.2)
        n = n_of(d)
        f = curve(n, [(0, 380), (0.03, 600), (d, 350)], "log") * rng.uniform(0.8, 1.2)
        F = formant_track(int(d / 0.005) + 2, [(0, "a"), (d * 0.5, "uh")])
        out.append(softclip(_nz(voice(rng, f, F, env_points(n, [(0, 0), (0.01, 1), (d, 0)]), None, effort=0.95, rough=0.6, breath=0.4)), 2))
        out.append(np.zeros(n_of(rng.uniform(0.2, 0.4))))
    return np.concatenate(out)


def _babble(rng, dur, voices=10):
    """Distant conversation: random syllables, unintelligible."""
    n = n_of(dur)
    y = np.zeros(n)
    vows = ["a", "e", "i", "o", "u", "ah", "eh"]
    for v in range(voices):
        sf_, pf = male_scale(rng)
        fem = rng.random() < 0.4
        f0b = (rng.uniform(190, 240) if fem else rng.uniform(100, 140)) * pf
        t = rng.uniform(0, 2)
        while t < dur:
            nsyl = rng.integers(3, 12)
            seg_d = nsyl * rng.uniform(0.15, 0.22)
            m = n_of(seg_d)
            tt = t_of(m)
            f0 = f0b * (1 + 0.15 * smooth_noise(rng, m, 3, -1, 1)) * curve(m, [(0, 1.1), (seg_d, 0.85)])
            segs = [(k * seg_d / nsyl, vows[rng.integers(0, len(vows))]) for k in range(nsyl)]
            F = formant_track(int(seg_d / 0.005) + 2, segs, smooth=0.04)
            amp = (0.4 + 0.6 * np.abs(np.sin(np.pi * tt * nsyl / seg_d))) * env_points(m, [(0, 0), (0.05, 1), (seg_d - 0.1, 1), (seg_d, 0)])
            vv = voice(rng, f0, F, amp, None, effort=0.4, breath=0.1, scale_f=sf_ * (1.15 if fem else 1.0), fmax=5000)
            place(y, vv * rng.uniform(0.3, 1.0), t)
            t += seg_d + rng.uniform(0.5, 4.0)
    return y


def b_ambient_village(rng, i):
    dur = 40.0
    total = dur + 3
    n = n_of(total)
    y = lp(_babble(rng, total, 12), 4000) * 0.5
    sd = np.std(y) + 1e-6
    ev = []
    for _ in range(int(total / 3)):
        ev.append((rng.uniform(0, total), _hen(rng) * 0.6))
    for _ in range(int(total / 6)):
        ev.append((rng.uniform(0, total), _bleat(rng, goat=rng.random() < 0.5)))
    for _ in range(int(total / 12)):
        ev.append((rng.uniform(0, total), _dog(rng) * 0.7))
    if i == 0:
        ev.append((rng.uniform(5, 30), _rooster(rng) * 0.6))
    # smithy: hammer on anvil groups
    t0 = rng.uniform(2, 8)
    while t0 < total - 3:
        for k in range(rng.integers(3, 8)):
            x = metal_clank(rng, rng.uniform(900, 1300), 0.8, t60=0.6, width=0.0002)
            ev.append((t0 + k * 0.55, _nz(x) * 0.25))
        t0 += rng.uniform(8, 15)
    # wood chopping
    t0 = rng.uniform(5, 15)
    while t0 < total - 3:
        for k in range(rng.integers(3, 6)):
            ev.append((t0 + k * rng.uniform(1.0, 1.4), b_chop_wood(rng, k) * 0.4))
        t0 += rng.uniform(12, 20)
    for (t, x) in ev:
        d = rng.uniform(5, 50)
        place(y, lp(x, 14000 / (1 + d / 40)) * sd * 6 * (10 / (10 + d)) / (np.std(x) + 1e-6) * 0.3, t)
    y += lp(brown(rng, n), 300) * sd * 0.3
    return loopify(y, dur, 2.5)


def _croak(rng):
    d = rng.uniform(0.3, 0.6)
    n = n_of(d)
    f = curve(n, [(0, 420), (0.05, 520), (d, 380)], "log") * rng.uniform(0.85, 1.2)
    F = formant_track(int(d / 0.005) + 2, [(0, "aa"), (d * 0.6, "ah")]) * 1.2
    v = voice(rng, f, F, env_points(n, [(0, 0), (0.03, 1), (d * 0.7, 0.8), (d, 0)]), None, effort=0.95, rough=0.9, jitter=0.05, breath=0.5)
    return softclip(_nz(v), 2.5)


def _hiss(rng):
    d = rng.uniform(0.4, 1.0)
    n = n_of(d)
    return bp(white(rng, n), 1500, 7000) * env_points(n, [(0, 0), (0.05, 1), (d * 0.6, 0.7), (d, 0)]) * (1 + 0.5 * jitter_noise(rng, n, 40))


def _wings(rng, flaps=4):
    out = np.zeros(n_of(flaps * 0.35 + 0.3))
    for k in range(flaps):
        w = whoosh(rng, 0.22, 200, 700, 250, q=1.2, peak_at=0.4, color=-4)
        place(out, _nz(w) * rng.uniform(0.6, 1.0), k * rng.uniform(0.28, 0.38))
    return out


def _kite(rng):
    d = rng.uniform(0.8, 1.4)
    n = n_of(d)
    t = t_of(n)
    f = curve(n, [(0, 2800), (0.1, 3300), (d, 2200)], "log") * (1 + 0.03 * np.sin(TAU * 25 * t))
    return np.sin(np.cumsum(TAU * f / SR)) * env_points(n, [(0, 0), (0.05, 1), (d * 0.6, 0.6), (d, 0)]) * (0.7 + 0.3 * jitter_noise(rng, n, 50))


def b_vultures(rng, i):
    dur = 4.0
    y = np.zeros(n_of(dur))
    kind = i % 5
    if kind in (0, 3):   # carrion crows / ravens
        t = 0.0
        while t < dur - 0.8:
            place(y, _croak(rng) * rng.uniform(0.5, 1.0), t)
            t += rng.uniform(0.4, 0.9)
    if kind in (1, 3, 4):   # vultures squabbling: hisses + grunts + wings
        place(y, _hiss(rng) * 0.4, rng.uniform(0, 1))
        place(y, _wings(rng, rng.integers(3, 6)) * 0.6, rng.uniform(0.5, 1.5))
        g = shout(rng, 0.3, [(0, 140), (0.3, 110)], [(0, "uh")], [(0, 0), (0.03, 1), (0.3, 0)], effort=0.6, rough=0.9, breath=0.5)
        place(y, _nz(g) * 0.5, rng.uniform(1.5, 2.5))
    if kind in (2, 4):   # raptor circling overhead
        place(y, _kite(rng) * 0.4, rng.uniform(0, 1.5))
        place(y, _kite(rng) * 0.25, rng.uniform(2.0, 2.6))
    return _out(rng, y, 1.4, 0.3)


def b_sheep_goat(rng, i):
    y = np.zeros(n_of(1.4))
    place(y, _nz(_bleat(rng, goat=i % 2 == 1)), 0)
    return _out(rng, y, 0.8, 0.2)


def b_water_river(rng, i):
    dur = 30.0
    total = dur + 3
    n = n_of(total)
    rush = [0.5, 1.2, 0.25][i % 3]   # river, rapids, gentle stream/irrigation channel
    bed = lp(brown(rng, n), 400 + 400 * rush, 2) * (0.8 + 0.2 * smooth_noise(rng, n, 0.5))
    hiss = bp(pink(rng, n), 800, 6000) * (0.6 + 0.4 * smooth_noise(rng, n, 1.5)) * 0.25 * rush
    y = bed + hiss
    sd = np.std(y)
    bub = np.zeros(n)
    count = int(total * (120 + 200 * rush))
    times = rng.uniform(0, total, count)
    for tt in times:
        r_mm = rng.pareto(2.5) + 0.8
        f = min(6000, 3260 / r_mm)
        d = rng.uniform(0.008, 0.03) * (2 / r_mm) ** 0.5
        m = n_of(d * 4)
        tm = t_of(m)
        fr = f * (1 + rng.uniform(0.5, 1.5) * tm / tm[-1])
        place(bub, np.sin(np.cumsum(TAU * fr / SR)) * np.exp(-tm / d) * rng.uniform(0.2, 1.0) * (r_mm ** 0.3), tt)
    y = y + bub / (np.std(bub) + 1e-9) * sd * 0.6
    return loopify(y, dur, 2.5)


# ----------------------------------------------------------------------------
# battle beds (stereo) and melee din (mono positional)
# ----------------------------------------------------------------------------
_CACHE = {}


def _pool(rng, name, fn, k):
    key = name
    if key not in _CACHE:
        _CACHE[key] = [fn(np.random.default_rng(1000 + j), j) for j in range(k)]
    return _CACHE[key]


def _battle_events(rng, total, density, dist):
    clashes = _pool(rng, "clash", bc.b_sword_clash, 8)
    parr = _pool(rng, "parry", bc.b_parry, 4)
    hits = _pool(rng, "hits", bc.b_sword_hit, 6) + _pool(rng, "axe", bc.b_axe_hit, 4) + _pool(rng, "blunt", bc.b_blunt_hit, 4)
    shields = _pool(rng, "shield", bc.b_shield_block, 6)
    pains = _pool(rng, "pain", bc.b_scream_pain, 8)
    deaths = _pool(rng, "death", bc.b_scream_death, 8)
    grunts = _pool(rng, "grunt", bc.b_grunt, 6)
    ev = []
    cats = [(clashes, 1.0, 0.8), (parr, 0.3, 0.7), (hits, 0.7, 0.8), (shields, 0.6, 0.8), (pains, 0.35, 0.5),
            (deaths, 0.12, 0.6), (grunts, 0.5, 0.45)]
    for pool, rate, gain in cats:
        t = 0.0
        while t < total:
            t += rng.exponential(1.0 / (rate * density))
            x = pool[rng.integers(0, len(pool))]
            x = pitch_shift_resample(x, rng.uniform(0.9, 1.1))
            ev.append((t, _nz(x) * gain * rng.uniform(0.4, 1.0)))
    return _stereo_scatter(rng, total, ev, dist)


def _roar_bed(rng, total, voices, dist, level):
    def render(r, k):
        v = np.zeros(n_of(total))
        t = r.uniform(-0.5, 1.0)
        sf_, pf = male_scale(r)
        while t < total:
            d = r.uniform(0.8, 2.5)
            x = bc._roar_voice(r, d, r.uniform(150, 260) * pf, sf_)
            place(v, softclip(_nz(x), 2.0) * r.uniform(0.3, 1.0), t)
            t += d + r.uniform(0.2, 2.0)
        return v
    return crowd(rng, voices, total, render, dist=dist, spread_t=0.0, stereo=True) * level


def b_ambient_battle(rng, i):
    """i: 0 far, 1 mid, 2 near (stereo beds, 40 s loops)."""
    dur = 40.0
    total = dur + 3.0
    n = n_of(total)
    if i == 0:
        roar = _roar_bed(rng, total, 40, (150, 600), 1.0)
        ev = _battle_events(rng, total, 4.0, (200, 600))
        y = roar + ev * 0.6
        y = np.stack([lp(y[:, 0], 1800), lp(y[:, 1], 1800)], 1)
        y += np.stack([lp(brown(rng, n), 120, 4), lp(brown(rng, n), 120, 4)], 1) * np.std(y) * 0.8
        y = stereo_reverb(rng, y, 3.0, 0.8)
    elif i == 1:
        roar = _roar_bed(rng, total, 50, (40, 220), 1.0)
        ev = _battle_events(rng, total, 10.0, (40, 200))
        y = roar + ev * 1.0
        y = stereo_reverb(rng, y, 2.2, 0.5)
    else:
        roar = _roar_bed(rng, total, 40, (10, 90), 1.0)
        ev = _battle_events(rng, total, 18.0, (6, 60))
        y = roar * 0.8 + ev * 1.4
        y = stereo_reverb(rng, y, 1.6, 0.35)
    return loopify(y[:n_of(total)], dur, 3.0)


def b_melee_din(rng, i):
    dur = 20.0
    total = dur + 2.0
    y = _battle_events(rng, total, 14.0, (3, 30)).mean(1)
    roar = _roar_bed(rng, total, 20, (5, 30), 1.0).mean(1)
    y = y + roar * 0.6
    y = reverb(y, make_ir(rng, 1.2), 0.3)[: n_of(total)]
    return loopify(y, dur, 1.5)
