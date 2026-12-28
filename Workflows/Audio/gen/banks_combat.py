"""Combat, gore, voice and animal banks. Each b_<name>(rng, i) returns a mono float array."""
import numpy as np
from sfx_lib import *  # noqa: F401,F403
from dsp import SR, TAU


def _room(rng, x, t60=0.6, wet=0.18):
    return reverb(x, make_ir(rng, t60, predelay=0.008, early=5, damp_hz=5000), wet)


def _mix(n, *parts):
    y = np.zeros(n)
    for p, t0, g in parts:
        place(y, p, t0, g)
    return y


# ----------------------------------------------------------------------------
# steel
# ----------------------------------------------------------------------------
def b_sword_clash(rng, i):
    dur = rng.uniform(0.9, 1.4)
    n = n_of(dur + 0.4)
    ring = pad_to(blade_ring(rng, dur, t60=rng.uniform(0.5, 1.1)), n)
    ring2 = pad_to(blade_ring(rng, dur * 0.8, t60=rng.uniform(0.3, 0.7)), n) * rng.uniform(0.4, 0.9)
    click = hp(white(rng, n_of(0.006)), 3000) * np.exp(-np.linspace(0, 8, n_of(0.006)))
    y = ring + place(np.zeros(n), ring2, rng.uniform(0.0, 0.004))
    place(y, click, 0, 0.35 * np.max(np.abs(ring)))
    if i % 2 == 0:
        sc = scrape(rng, rng.uniform(0.08, 0.2))
        place(y, sc, rng.uniform(0.01, 0.04), 0.18 * np.max(np.abs(ring)) / (np.max(np.abs(sc)) + 1e-9))
    place(y, thump(rng, rng.uniform(140, 220), 0.08, noise=0.3, cut=2500), 0, 0.15 * np.max(np.abs(ring)))
    if i % 3 == 1:   # second quick exchange
        r3 = blade_ring(rng, 0.7, t60=0.5)
        place(y, r3, rng.uniform(0.18, 0.32), rng.uniform(0.5, 0.8))
    return _room(rng, y, 0.7, 0.15)


def b_parry(rng, i):
    dur = rng.uniform(0.6, 1.0)
    n = n_of(dur + 0.4)
    ring = pad_to(blade_ring(rng, dur, f_body=rng.uniform(600, 1200), t60=rng.uniform(0.35, 0.7), hi=(2500, 11000)), n)
    sc = scrape(rng, rng.uniform(0.12, 0.3), rate=(1500, 5000))
    y = ring * 0.8
    place(y, sc, rng.uniform(0.0, 0.02), 0.6 * np.max(np.abs(ring)) / (np.max(np.abs(sc)) + 1e-9))
    click = hp(white(rng, n_of(0.004)), 4000) * np.exp(-np.linspace(0, 8, n_of(0.004)))
    place(y, click, 0, 0.4 * np.max(np.abs(ring)))
    return _room(rng, y, 0.6, 0.14)


def _flesh(rng, heavy=1.0):
    n = n_of(0.35)
    y = np.zeros(n)
    place(y, thump(rng, rng.uniform(80, 140) / heavy ** 0.3, 0.16 * heavy, drop=2.2, noise=0.7, cut=1200), 0, 1.0)
    place(y, wet(rng, rng.uniform(0.12, 0.22) * heavy, f_hi=rng.uniform(2200, 3500), f_lo=rng.uniform(400, 700),
                 bubbles=rng.integers(2, 8)), rng.uniform(0.0, 0.01), 0.7)
    return y


def b_sword_hit(rng, i):
    n = n_of(0.6)
    y = np.zeros(n)
    place(y, _flesh(rng, 1.0), 0.0, 1.0)
    sl = whoosh(rng, rng.uniform(0.08, 0.14), 4000, 1800, 900, q=2.5, peak_at=0.15, color=0)
    place(y, sl, 0.0, 0.6)
    if i % 2 == 0:
        place(y, mail(rng, rng.uniform(0.06, 0.12), rng.integers(30, 80)), rng.uniform(0, 0.01), 0.5)
    if i % 3 == 0:
        place(y, crack(rng, 0.03, 8), 0.005, 0.3)
    place(y, blade_ring(rng, 0.3, t60=0.12), 0.0, 0.12)
    return _room(rng, y, 0.5, 0.12)


def b_axe_hit(rng, i):
    n = n_of(0.8)
    y = np.zeros(n)
    place(y, _flesh(rng, 1.4), 0.0, 1.0)
    place(y, thump(rng, rng.uniform(60, 90), 0.22, drop=2.5, noise=0.9, cut=700), 0, 0.9)
    place(y, crack(rng, rng.uniform(0.04, 0.09), rng.integers(12, 30), res=(400, 1200)), rng.uniform(0.003, 0.015), 0.7)
    if i % 2 == 1:
        place(y, mail(rng, 0.1, 50), 0.0, 0.4)
    place(y, wet(rng, 0.25, 1800, 350, q=2.5, bubbles=8), 0.02, 0.5)
    return _room(rng, y, 0.5, 0.12)


def b_spear_stab(rng, i):
    n = n_of(0.7)
    y = np.zeros(n)
    w = whoosh(rng, rng.uniform(0.1, 0.16), 500, 2200, 1500, q=2.0, peak_at=0.8)
    place(y, w, 0.0, 0.5)
    t0 = len(w) / SR * 0.85
    place(y, thump(rng, rng.uniform(150, 220), 0.06, drop=1.6, noise=0.4, cut=2000, click=0.3), t0, 0.8)
    place(y, wet(rng, rng.uniform(0.18, 0.3), rng.uniform(1400, 2200), rng.uniform(250, 400), q=4.0, bubbles=10), t0 + 0.005, 0.9)
    if i % 2 == 0:
        sc = scrape(rng, 0.08, freqs=np.exp(rng.uniform(np.log(1200), np.log(6000), 6)))
        place(y, sc, t0, 0.25 / (np.max(np.abs(sc)) + 1e-9) * 0.3)
    return _room(rng, y, 0.5, 0.12)


def b_blunt_hit(rng, i):
    n = n_of(0.7)
    y = np.zeros(n)
    place(y, thump(rng, rng.uniform(55, 85), 0.25, drop=2.8, noise=1.0, cut=600), 0, 1.0)
    clank = metal_clank(rng, rng.uniform(180, 360), 0.4, t60=rng.uniform(0.08, 0.2), width=0.0006, bright=0.6)
    place(y, clank, 0.0, 0.5 * (1.0 if i % 2 == 0 else 0.25) / (np.max(np.abs(clank)) + 1e-9))
    place(y, crack(rng, 0.05, 14, lo=900, hi=4000), 0.004, 0.5)
    place(y, wet(rng, 0.15, 1500, 400, bubbles=3), 0.01, 0.35)
    return _room(rng, y, 0.5, 0.12)


def b_shield_block(rng, i):
    n = n_of(0.8)
    y = np.zeros(n)
    wk = wood_knock(rng, rng.uniform(140, 240), 0.5, n_modes=10, t60=rng.uniform(0.08, 0.16), width=0.0008, spread=(1.0, 6.0))
    place(y, wk / (np.max(np.abs(wk)) + 1e-9), 0, 1.0)
    place(y, thump(rng, rng.uniform(90, 130), 0.12, noise=0.6, cut=1500), 0, 0.6)
    if i % 2 == 0:   # iron boss / rim
        c = metal_clank(rng, rng.uniform(500, 900), 0.6, t60=rng.uniform(0.2, 0.4), bright=0.85)
        place(y, c / (np.max(np.abs(c)) + 1e-9), 0.001, 0.35)
    if i % 3 == 2:
        sc = scrape(rng, 0.1)
        place(y, sc / (np.max(np.abs(sc)) + 1e-9), 0.02, 0.15)
    place(y, debris(rng, 0.1, 80, 1500, 6000), 0.005, 0.2)
    return _room(rng, y, 0.5, 0.12)


# ----------------------------------------------------------------------------
# archery
# ----------------------------------------------------------------------------
def _loose(rng, scale=1.0):
    n = n_of(0.5)
    y = np.zeros(n)
    p = pluck(rng, rng.uniform(85, 140) * scale, 0.35, t60=rng.uniform(0.12, 0.25), bright=0.75, bend=-0.04)
    place(y, p / (np.max(np.abs(p)) + 1e-9), 0, 0.8)
    place(y, thump(rng, 220, 0.03, noise=0.8, cut=4000, click=0.5), 0, 0.5)   # string slaps bracer
    w = whoosh(rng, 0.25, 2500, 1200, 700, q=3, peak_at=0.1, color=0)
    place(y, w / (np.max(np.abs(w)) + 1e-9), 0.005, 0.35)
    return y


def b_arrow_loose(rng, i):
    y = _loose(rng)
    if i % 3 == 0:   # creak of the draw before release
        c = stick_slip(rng, 0.25, 30, 60, res=(500, 900, 1400, 2200), bws=(60, 80, 100, 150))
        y = np.concatenate([c / (np.max(np.abs(c)) + 1e-9) * 0.12, y])
    return _room(rng, y, 0.5, 0.12)


def _arrow_flight(rng, dur):
    n = n_of(dur)
    t = t_of(n)
    nz = colored(rng, n, -1.5)
    flut = 1 + 0.5 * np.sin(TAU * rng.uniform(60, 140) * t + rng.random() * TAU)
    y = bp(nz, rng.uniform(1200, 2000), rng.uniform(3500, 6000), 2) * flut
    return y


def b_arrow_volley(rng, i):
    dur = 3.4
    n = n_of(dur)
    y = np.zeros(n)
    count = rng.integers(25, 70)
    spread = rng.uniform(0.35, 0.9)
    for _ in range(count):
        tt = abs(rng.normal(0, spread / 2.5)) + 0.02
        d = rng.uniform(4, 40)
        lo = _loose(rng, rng.uniform(0.85, 1.2))
        place(y, lp(lo, 14000 / (1 + d / 40)) * (6.0 / (6 + d)), tt)
    # the swarm: many shafts leaving, sweeping down as they recede
    sw = np.zeros(n)
    for _ in range(40):
        fd = rng.uniform(1.2, 2.6)
        f = _arrow_flight(rng, fd)
        tt = abs(rng.normal(0, spread / 2.5)) + 0.05
        env = np.exp(-t_of(len(f)) / (fd * 0.4)) * np.clip(t_of(len(f)) / 0.05, 0, 1)
        f = tv_lowpass(f * env, np.linspace(9000, 1500, len(f)))
        place(sw, f, tt, rng.uniform(0.3, 1.0))
    y = y / (np.max(np.abs(y)) + 1e-9) + 0.6 * sw / (np.max(np.abs(sw)) + 1e-9)
    return reverb(y, make_ir(rng, 1.4), 0.25)


def b_arrow_whiz(rng, i):
    dur = rng.uniform(0.5, 0.8)
    f = _arrow_flight(rng, dur + 0.3)
    tone = np.sin(TAU * rng.uniform(900, 1800) * t_of(len(f))) * 0.15
    y = doppler_pass(f + tone, rng.uniform(45, 65), rng.uniform(0.6, 2.5))
    return fade(y, 0.05, 0.08)


def b_arrow_hit_flesh(rng, i):
    n = n_of(0.4)
    y = np.zeros(n)
    place(y, thump(rng, rng.uniform(110, 170), 0.07, drop=1.8, noise=0.8, cut=1800, click=0.2), 0, 1.0)
    place(y, wet(rng, rng.uniform(0.06, 0.14), rng.uniform(2000, 3200), 500, q=3, bubbles=rng.integers(0, 4)), 0.002, 0.6)
    if i % 3 == 0:
        place(y, mail(rng, 0.05, 25), 0, 0.3)
    # shaft quiver
    q = np.sin(TAU * rng.uniform(35, 60) * t_of(n_of(0.15))) * np.exp(-t_of(n_of(0.15)) / 0.04)
    place(y, bp(white(rng, n_of(0.15)), 300, 1200) * (0.5 + 0.5 * q) * 0.15, 0.01)
    return _room(rng, y, 0.4, 0.1)


def b_arrow_hit_shield(rng, i):
    n = n_of(0.6)
    y = np.zeros(n)
    wk = wood_knock(rng, rng.uniform(500, 900), 0.3, n_modes=8, t60=rng.uniform(0.05, 0.1), width=0.0003, spread=(1.0, 4.0))
    place(y, wk / (np.max(np.abs(wk)) + 1e-9), 0, 1.0)
    d = 0.35
    qt = t_of(n_of(d))
    fl = (0.5 + 0.5 * np.sin(TAU * rng.uniform(28, 55) * qt)) * np.exp(-qt / 0.09)
    place(y, bp(white(rng, len(qt)), 250, 2500) * fl * 0.35, 0.005)
    place(y, thump(rng, 160, 0.05, noise=0.5, cut=2000), 0, 0.4)
    return _room(rng, y, 0.4, 0.1)


def b_arrow_hit_ground(rng, i):
    n = n_of(0.5)
    y = np.zeros(n)
    place(y, thump(rng, rng.uniform(90, 150), 0.08, drop=1.5, noise=1.0, cut=rng.uniform(900, 1600)), 0, 1.0)
    place(y, debris(rng, 0.25, 50, 1000, 6000), 0.003, 0.35)
    if i % 2 == 0:
        q = t_of(n_of(0.2))
        place(y, bp(white(rng, len(q)), 300, 1500) * (0.5 + 0.5 * np.sin(TAU * 40 * q)) * np.exp(-q / 0.05) * 0.2, 0.004)
    return _room(rng, y, 0.4, 0.08)


# ----------------------------------------------------------------------------
# gore
# ----------------------------------------------------------------------------
def b_bone_crunch(rng, i):
    n = n_of(0.6)
    y = np.zeros(n)
    for k in range(rng.integers(1, 4)):
        place(y, crack(rng, rng.uniform(0.03, 0.12), rng.integers(10, 40), lo=700, hi=5000, res=(350, 1100)),
              k * rng.uniform(0.04, 0.1), rng.uniform(0.6, 1.0))
    place(y, thump(rng, rng.uniform(90, 140), 0.1, noise=0.8, cut=900), 0, 0.5)
    place(y, wet(rng, 0.2, 1500, 300, q=3, bubbles=4), 0.01, 0.4)
    return _room(rng, y, 0.4, 0.1)


def b_gore_splat(rng, i):
    dur = rng.uniform(0.35, 0.7)
    n = n_of(dur + 0.2)
    y = np.zeros(n)
    slap = bp(white(rng, n_of(0.05)), 250, 3500) * np.exp(-np.linspace(0, 7, n_of(0.05)))
    place(y, slap, 0, 1.0)
    place(y, wet(rng, rng.uniform(0.15, 0.3), 2500, 350, q=2.5, bubbles=12), 0.005, 0.9)
    for _ in range(rng.integers(8, 25)):
        place(y, droplet(rng, rng.uniform(700, 3000)), rng.exponential(dur / 3) % dur, rng.uniform(0.05, 0.3))
    place(y, thump(rng, 120, 0.08, noise=0.6, cut=1200), 0, 0.4)
    return _room(rng, y, 0.4, 0.1)


def _spray(rng, dur):
    n = n_of(dur)
    t = t_of(n)
    pulse = 0.55 + 0.45 * np.sin(TAU * rng.uniform(1.4, 2.2) * t) ** 2
    hiss = bp(white(rng, n), 1500, 7000) * (0.6 + 0.4 * jitter_noise(rng, n, 200)) * pulse
    return hiss * np.exp(-t / (dur * 0.45)) * np.clip(t / 0.02, 0, 1)


def b_decapitate(rng, i):
    n = n_of(2.0)
    y = np.zeros(n)
    place(y, whoosh(rng, 0.18, 400, 2600, 900, q=2, peak_at=0.85), 0, 0.5)
    t0 = 0.15
    place(y, b_axe_hit(rng, i) if i % 2 else b_sword_hit(rng, i), t0, 1.0)
    place(y, crack(rng, 0.08, 30, res=(500, 1300)), t0 + 0.01, 0.8)
    place(y, _spray(rng, rng.uniform(0.8, 1.3)), t0 + 0.03, 0.25)
    tf = t0 + rng.uniform(0.45, 0.75)   # head hits the ground
    place(y, thump(rng, rng.uniform(110, 160), 0.12, noise=0.8, cut=1300), tf, 0.5)
    place(y, debris(rng, 0.2, 30, 800, 4000), tf, 0.15)
    place(y, thump(rng, 120, 0.1, noise=0.8, cut=1000), tf + rng.uniform(0.15, 0.25), 0.25)   # bounce/roll
    return _room(rng, y, 0.5, 0.12)


def b_body_fall(rng, i):
    n = n_of(1.0)
    y = np.zeros(n)
    place(y, thump(rng, rng.uniform(55, 85), 0.3, drop=2.0, noise=1.0, cut=700), 0, 1.0)
    place(y, thump(rng, rng.uniform(80, 120), 0.15, noise=0.8, cut=1000), rng.uniform(0.08, 0.18), 0.6)
    place(y, mail(rng, 0.25, 90, 2500, 8000), 0.0, 0.6)
    c = metal_clank(rng, rng.uniform(300, 600), 0.4, t60=0.15, bright=0.7)
    place(y, c / (np.max(np.abs(c)) + 1e-9), rng.uniform(0.05, 0.2), 0.2)
    place(y, debris(rng, 0.35, 40, 600, 4000), 0.01, 0.25)
    return _room(rng, y, 0.5, 0.1)


# ----------------------------------------------------------------------------
# voices
# ----------------------------------------------------------------------------
def b_scream_death(rng, i):
    sf_, pf = male_scale(rng)
    kind = i % 4
    if kind == 0:     # long agonised scream breaking into a groan
        d = rng.uniform(1.4, 2.2)
        f0 = [(0, 360 * pf), (0.1, 600 * pf), (d * 0.45, 540 * pf), (d * 0.75, 300 * pf), (d, 170 * pf)]
        segs = [(0, "aa"), (d * 0.4, "ah"), (d * 0.7, "uh"), (d * 0.85, "o")]
        amp = [(0, 0), (0.04, 1), (d * 0.5, 0.9), (d * 0.8, 0.45), (d, 0)]
        v = shout(rng, d, f0, segs, amp, effort=0.97, rough=rng.uniform(0.25, 0.5), breath=0.15, jitter=0.02, scale_f=sf_)
        v = softclip(v / (np.max(np.abs(v)) + 1e-9), 2.8)
        g = gurgle(rng, 0.6)
        v = np.concatenate([v, np.zeros(n_of(0.4))])
        place(v, g / (np.max(np.abs(g)) + 1e-9), d - 0.35, 0.25)
    elif kind == 1:   # short scream, choked off
        d = rng.uniform(0.6, 0.95)
        f0 = [(0, 420 * pf), (0.08, 700 * pf), (d * 0.8, 620 * pf), (d, 400 * pf)]
        segs = [(0, "ae"), (d * 0.5, "aa")]
        amp = [(0, 0), (0.03, 1), (d * 0.85, 1), (d, 0)]
        v = shout(rng, d, f0, segs, amp, effort=1.0, rough=rng.uniform(0.3, 0.6), breath=0.2, jitter=0.025, scale_f=sf_)
        v = softclip(v / (np.max(np.abs(v)) + 1e-9), 3.2)
        g = gurgle(rng, 0.5, rate=24)
        v = np.concatenate([v, np.zeros(n_of(0.55))])
        place(v, g / (np.max(np.abs(g)) + 1e-9), d - 0.02, 0.35)
    elif kind == 2:   # dying groan, wet
        d = rng.uniform(1.2, 1.8)
        f0 = [(0, 190 * pf), (0.15, 230 * pf), (d * 0.6, 150 * pf), (d, 85 * pf)]
        segs = [(0, "o"), (d * 0.4, "uh"), (d * 0.8, "m")]
        amp = [(0, 0), (0.08, 1), (d * 0.6, 0.8), (d, 0)]
        v = shout(rng, d, f0, segs, amp, effort=0.6, rough=rng.uniform(0.5, 0.8), breath=0.35, jitter=0.03, scale_f=sf_)
        v = softclip(v / (np.max(np.abs(v)) + 1e-9), 1.6)
        g = gurgle(rng, d * 0.8, rate=14)
        place(v, g / (np.max(np.abs(g)) + 1e-9), d * 0.3, 0.3)
    else:             # shriek with sobbing breaks
        d = rng.uniform(1.0, 1.6)
        f0 = [(0, 500 * pf), (0.06, 760 * pf), (d * 0.3, 680 * pf), (d * 0.5, 720 * pf), (d, 260 * pf)]
        segs = [(0, "ae"), (d * 0.3, "a"), (d * 0.7, "uh")]
        amp = [(0, 0), (0.03, 1), (d * 0.28, 1), (d * 0.32, 0.25), (d * 0.38, 1), (d * 0.7, 0.8), (d, 0)]
        v = shout(rng, d, f0, segs, amp, effort=1.0, rough=0.4, breath=0.2, jitter=0.03, scale_f=sf_, vib=(7, 0.02))
        v = softclip(v / (np.max(np.abs(v)) + 1e-9), 3.0)
    v = np.concatenate([breath_burst(rng, 0.08, "ah", 0.4) * 0.3, v])
    return _room(rng, v, 0.8, 0.2)


def b_scream_pain(rng, i):
    sf_, pf = male_scale(rng)
    kind = i % 4
    if kind == 0:    # "AAGH!"
        d = rng.uniform(0.4, 0.7)
        v = shout(rng, d, [(0, 300 * pf), (0.05, 480 * pf), (d * 0.7, 420 * pf), (d, 250 * pf)],
                  [(0, "aa"), (d * 0.6, "uh")], [(0, 0), (0.02, 1), (d * 0.7, 0.9), (d, 0)],
                  effort=0.95, rough=0.35, breath=0.18, jitter=0.02, scale_f=sf_)
        v = softclip(v / (np.max(np.abs(v)) + 1e-9), 2.5)
    elif kind == 1:  # "UGH" punched
        d = rng.uniform(0.25, 0.4)
        v = shout(rng, d, [(0, 200 * pf), (0.04, 260 * pf), (d, 140 * pf)], [(0, "uh"), (d * 0.5, "o")],
                  [(0, 0), (0.015, 1), (d * 0.4, 0.7), (d, 0)], effort=0.8, rough=0.4, breath=0.4, scale_f=sf_)
        v = softclip(v / (np.max(np.abs(v)) + 1e-9), 1.8)
    elif kind == 2:  # "ARRGH" through gritted teeth
        d = rng.uniform(0.6, 0.9)
        v = shout(rng, d, [(0, 240 * pf), (0.1, 330 * pf), (d, 220 * pf)], [(0, "a"), (0.15, "er"), (d * 0.8, "uh")],
                  [(0, 0), (0.05, 1), (d * 0.8, 0.9), (d, 0)], effort=0.9, rough=0.7, breath=0.3, scale_f=sf_,
                  noise_pts=[(0, 0), (0.1, 0.3), (d, 0)])
        v = softclip(v / (np.max(np.abs(v)) + 1e-9), 2.2)
    else:            # high yelp
        d = rng.uniform(0.3, 0.5)
        v = shout(rng, d, [(0, 420 * pf), (0.04, 640 * pf), (d, 380 * pf)], [(0, "ae"), (d * 0.5, "ah")],
                  [(0, 0), (0.015, 1), (d * 0.5, 0.8), (d, 0)], effort=1.0, rough=0.3, breath=0.2, scale_f=sf_)
        v = softclip(v / (np.max(np.abs(v)) + 1e-9), 2.8)
    return _room(rng, v, 0.6, 0.16)


def b_grunt(rng, i):
    sf_, pf = male_scale(rng)
    d = rng.uniform(0.14, 0.32)
    vow = ["uh", "ah", "m", "o", "uh", "eh"][i % 6]
    v = shout(rng, d, [(0, rng.uniform(110, 150) * pf), (0.03, rng.uniform(150, 200) * pf), (d, rng.uniform(90, 120) * pf)],
              [(0, vow)], [(0, 0), (0.012, 1), (d * 0.5, 0.6), (d, 0)], effort=0.7, rough=rng.uniform(0.2, 0.5),
              breath=0.35, scale_f=sf_, nasal=0.6 if vow == "m" else 0.0,
              noise_pts=[(0, 0.4), (0.03, 0.15), (d, 0)])
    v = softclip(v / (np.max(np.abs(v)) + 1e-9), 1.5)
    return _room(rng, np.concatenate([np.zeros(n_of(0.005)), v]), 0.5, 0.12)


# crowd chants -----------------------------------------------------------------
DEUS_VULT = [(0.05, "b", "e", 1.0, 0.9), (0.18, "v", "e", 1.0, 0.9), (0.16, "v", "u", 0.97, 0.85),
             (0.11, "s", "u", 0.95, 0.5), (0.05, "g", "u", 0.95, 0.3), (0.06, "v", [300, 1000, 2200, 3300, 4200], 1.05, 0.6),
             (0.28, "v", "uh", 1.25, 1.0), (0.08, "v", "l", 1.15, 0.8), (0.05, "b", "l", 1.0, 0.9)]
DEUS_LO_VULT = [(0.05, "b", "e", 1.0, 0.9), (0.16, "v", "e", 1.0, 0.9), (0.12, "v", "u", 0.97, 0.85),
                (0.08, "s", "u", 0.95, 0.5), (0.07, "v", "l", 1.0, 0.7), (0.16, "v", "o", 1.05, 0.9),
                (0.06, "v", [300, 1000, 2200, 3300, 4200], 1.05, 0.6), (0.3, "v", "uh", 1.25, 1.0),
                (0.08, "v", "l", 1.15, 0.8), (0.05, "b", "l", 1.0, 0.9)]
ALLAHU_AKBAR = [(0.14, "v", "a", 1.0, 0.9), (0.06, "v", "l", 1.05, 0.8), (0.22, "v", "aa", 1.2, 1.0),
                (0.06, "h", "u", 1.1, 0.7), (0.12, "v", "u", 1.05, 0.8), (0.05, "g", "uh", 1.0, 0.2),
                (0.1, "v", "a", 1.05, 0.9), (0.06, "b", "a", 1.0, 0.9), (0.03, "v", "u", 1.1, 0.6),
                (0.26, "v", "aa", 1.3, 1.0), (0.12, "r", "er", 1.2, 0.8)]


def _roar_voice(rng, d, f0b, sf_):
    vow = ["aa", "a", "ah", "o", "ae"][rng.integers(0, 5)]
    a1 = rng.uniform(0.15, 0.4)
    return shout(rng, d, [(0, f0b * 0.9), (a1, f0b * rng.uniform(1.1, 1.35)), (d, f0b * 0.85)], [(0, vow), (d * 0.6, "ah")],
                 [(0, 0), (a1, 1), (d * 0.6, 0.7), (d, 0)], effort=0.9, rough=0.3, breath=0.15, jitter=0.02, scale_f=sf_,
                 fmax=6500)


def _war_cry(rng, i, phrase, tail_roar=True, reps=1, gap=0.45, tempo=1.0):
    nv = rng.integers(28, 44)
    plen = sum(p[0] for p in phrase) * tempo
    total = 0.3 + reps * (plen + gap) + (2.2 if tail_roar else 0.6)

    def render(r, k):
        sf_, pf = male_scale(r)
        f0b = r.uniform(170, 240) * pf
        v = np.zeros(n_of(total))
        for rep in range(reps):
            ph = chant_voice(r, phrase, f0b * (1 + 0.04 * rep), tempo=tempo, effort=0.92, rough=r.uniform(0.15, 0.45),
                             scale_f=sf_, total=plen * 1.3 + 0.5)
            place(v, softclip(ph / (np.max(np.abs(ph)) + 1e-9), 2.0), 0.2 + rep * (plen + gap) + r.normal(0, 0.03))
        if tail_roar and r.random() < 0.8:
            d = r.uniform(1.0, 2.2)
            rv = _roar_voice(r, d, f0b * 1.05, sf_)
            place(v, softclip(rv / (np.max(np.abs(rv)) + 1e-9), 2.0) * r.uniform(0.5, 0.9),
                  0.2 + reps * (plen + gap) - gap * 0.6 + r.uniform(0, 0.3))
        return v

    y = crowd(rng, nv, total + 0.3, render, dist=(4, 45), spread_t=0.05)
    y = y + 0.15 * lp(brown(rng, len(y)), 300) * np.std(y) * env_points(len(y), [(0, 0), (0.3, 1), (total, 1), (total + 0.3, 0)])
    return reverb(y, make_ir(rng, 1.6, predelay=0.02), 0.35)


def b_war_cry_crusader(rng, i):
    phrase = DEUS_LO_VULT if i == 3 else DEUS_VULT
    reps = [1, 2, 3, 1][i % 4]
    return _war_cry(rng, i, phrase, tail_roar=True, reps=reps, gap=[0.4, 0.35, 0.3, 0.4][i % 4], tempo=[1.0, 0.95, 0.9, 1.0][i % 4])


def b_war_cry_sultanate(rng, i):
    reps = [1, 2, 3, 1][i % 4]
    return _war_cry(rng, i, ALLAHU_AKBAR, tail_roar=True, reps=reps, gap=[0.35, 0.3, 0.25, 0.35][i % 4],
                    tempo=[1.0, 0.95, 0.9, 1.05][i % 4])


def b_crowd_panic(rng, i):
    total = rng.uniform(2.5, 3.5)

    def render(r, k):
        v = np.zeros(n_of(total))
        for _ in range(r.integers(1, 3)):
            s = b_scream_pain(r, r.integers(0, 4)) if r.random() < 0.6 else b_scream_death(r, r.integers(0, 4))
            place(v, s / (np.max(np.abs(s)) + 1e-9), r.uniform(0, total - 0.6))
        return v
    y = crowd(rng, 18, total, render, dist=(5, 60), spread_t=0.2)
    return reverb(y, make_ir(rng, 1.5), 0.3)


def b_crowd_cheer(rng, i):
    total = rng.uniform(3.5, 4.5)

    def render(r, k):
        sf_, pf = male_scale(r)
        v = np.zeros(n_of(total))
        t = r.uniform(0, 0.4)
        while t < total - 1.0:
            d = r.uniform(0.6, 1.5)
            f0b = r.uniform(180, 260) * pf
            s = shout(r, d, [(0, f0b), (d * 0.3, f0b * 1.3), (d, f0b * 1.1)], [(0, "a"), (d * 0.3, "aa"), (d * 0.8, "ae")],
                      [(0, 0), (0.08, 1), (d * 0.7, 0.9), (d, 0)], effort=0.85, rough=0.15, scale_f=sf_, fmax=6500)
            place(v, softclip(s / (np.max(np.abs(s)) + 1e-9), 1.6), t)
            t += d + r.uniform(0.1, 0.6)
        return v
    y = crowd(rng, 30, total, render, dist=(4, 50), spread_t=0.1)
    return reverb(y, make_ir(rng, 1.6), 0.35)


# ----------------------------------------------------------------------------
# horses and camels
# ----------------------------------------------------------------------------
HORSE_F = [700, 1600, 2700, 3800, 4800]


def _hoof(rng, hard=1.0, ground_cut=900):
    n = n_of(0.18)
    y = thump(rng, rng.uniform(55, 90), 0.14, drop=2.0, noise=1.2, cut=ground_cut)
    c = bp(white(rng, n_of(0.01)), 1500, 5000) * np.exp(-np.linspace(0, 6, n_of(0.01))) * 0.5 * hard
    place(y, c, 0, 1.0)
    place(y, debris(rng, 0.1, 30, 1500, 6000), 0.01, 0.2)
    return pad_to(y, n)


def _gallop(rng, dur, stride_hz, ground_cut=900, tack=True, breath=True, spread=0.0):
    n = n_of(dur)
    y = np.zeros(n)
    t = rng.uniform(0, 0.1)
    offs = np.array([0.0, 0.07, 0.16, 0.23]) * (2.3 / stride_hz)
    while t < dur:
        for k, o in enumerate(offs):
            place(y, _hoof(rng, 1.0, ground_cut), t + o + rng.normal(0, 0.006 + spread), [0.8, 0.7, 1.0, 0.9][k] * rng.uniform(0.8, 1.1))
        if tack:
            place(y, mail(rng, 0.12, 25, 3000, 7000), t + 0.12, 0.25)
        if breath and rng.random() < 0.9:
            b = bp(white(rng, n_of(0.18)), 200, 1800) * np.sin(np.linspace(0, np.pi, n_of(0.18))) ** 2
            b *= 1 + 0.6 * np.sin(TAU * 35 * t_of(len(b)))
            place(y, b * 0.35, t + 0.3 / stride_hz * 2.3)
        t += 1.0 / stride_hz * rng.uniform(0.97, 1.03)
    return y


def b_horse_gallop(rng, i):
    dur = rng.uniform(2.6, 3.4)
    y = _gallop(rng, dur, rng.uniform(2.0, 2.5), ground_cut=rng.uniform(700, 1300))
    y *= env_points(len(y), [(0, 0.2), (0.4, 1), (dur - 0.6, 1), (dur, 0)])
    return _room(rng, y, 0.5, 0.1)


def _neigh(rng, scream=False):
    pf = rng.uniform(0.85, 1.15)
    d1, d2 = rng.uniform(0.35, 0.55), rng.uniform(0.6, 0.9)
    d = d1 + d2 + (0.0 if scream else rng.uniform(0.3, 0.5))
    n = n_of(d)
    t = t_of(n)
    pts = [(0, 650 * pf), (0.08, 1050 * pf), (d1, 980 * pf), (d1 + d2, 430 * pf), (d, 180 * pf)]
    f0 = curve(n, pts, "log")
    f0 *= 1 + 0.035 * np.sin(TAU * rng.uniform(10, 14) * t)
    am = np.ones(n)
    m2 = (t > d1) & (t < d1 + d2)
    am[m2] = 0.35 + 0.65 * (0.5 + 0.5 * np.cos(TAU * rng.uniform(8, 11) * (t[m2] - d1)))
    m3 = t >= d1 + d2
    am[m3] = 0.2 + 0.8 * (0.5 + 0.5 * np.cos(TAU * 7.5 * (t[m3] - d1 - d2))) ** 2
    amp = env_points(n, [(0, 0), (0.04, 1), (d1, 1), (d1 + d2, 0.6), (d, 0)]) * am
    nf = int(d / 0.005) + 2
    F = formant_track(nf, [(0, [900, 2000, 3200, 4200, 5200]), (d1, HORSE_F), (d1 + d2, [500, 1100, 2400, 3500, 4500])])
    v = voice(rng, f0, F, amp, None, effort=0.85, jitter=0.02 if not scream else 0.05, rough=0.6 if scream else 0.15,
              breath=0.3 if not scream else 0.5, bw_scale=1.6, fmax=9000)
    v = softclip(v / (np.max(np.abs(v)) + 1e-9), 3.0 if scream else 1.6)
    # nostril blow
    bl = lp(bp(white(rng, n_of(0.35)), 150, 2200), 2500, 4) * (1 + 0.8 * np.sin(TAU * rng.uniform(30, 45) * t_of(n_of(0.35))))
    bl *= np.sin(np.linspace(0, np.pi, len(bl))) ** 1.5
    y = np.concatenate([v, np.zeros(n_of(0.45))])
    place(y, bl / (np.max(np.abs(bl)) + 1e-9) * 0.18, d - 0.05)
    return y


def b_horse_neigh(rng, i):
    return _room(rng, _neigh(rng), 0.9, 0.22)


def b_horse_scream(rng, i):
    y = _neigh(rng, scream=True)
    if i % 2 == 0:
        place(y, _neigh(rng, scream=True) * 0.7, rng.uniform(0.25, 0.5))
    return _room(rng, y, 0.9, 0.22)


def b_horse_snort(rng, i):
    d = rng.uniform(0.3, 0.6)
    n = n_of(d)
    t = t_of(n)
    y = bp(white(rng, n), 120, 2500) * (1 + 0.9 * np.sin(TAU * rng.uniform(25, 45) * t))
    y *= np.sin(np.pi * t / d) ** 1.2
    return _room(rng, y, 0.6, 0.15)


def b_camel_grunt(rng, i):
    d = rng.uniform(0.9, 2.0)
    n = n_of(d)
    t = t_of(n)
    base = rng.uniform(60, 95)
    f0 = curve(n, [(0, base), (d * 0.3, base * rng.uniform(1.4, 2.2)), (d * 0.7, base * 1.3), (d, base * 0.8)], "log")
    if i % 2 == 1:   # moaning bellow segment
        f0 = f0 * curve(n, [(0, 1), (d * 0.4, 2.6), (d * 0.6, 2.2), (d, 1)], "log")
    nf = int(d / 0.005) + 2
    F = formant_track(nf, [(0, "o"), (d * 0.3, "a"), (d * 0.7, "uh")]) * 0.78
    amp = env_points(n, [(0, 0), (0.1, 1), (d * 0.8, 0.8), (d, 0)])
    amp *= 0.6 + 0.4 * np.abs(np.sin(TAU * rng.uniform(5, 9) * t))   # gurgling pulses
    v = voice(rng, f0, F, amp, None, effort=0.7, jitter=0.05, rough=0.9, breath=0.35, bw_scale=1.5, nasal=0.3)
    v = softclip(v / (np.max(np.abs(v)) + 1e-9), 2.0)
    g = gurgle(rng, d * 0.9, rate=22, f=(90, 350))
    place(v, g / (np.max(np.abs(g)) + 1e-9), d * 0.1, 0.45)
    return _room(rng, v, 0.7, 0.15)


def b_charge_impact(rng, i):
    dur = 3.0
    n = n_of(dur)
    y = np.zeros(n)
    for _ in range(rng.integers(6, 12)):   # bodies and horses colliding
        place(y, thump(rng, rng.uniform(45, 80), 0.35, drop=2.5, noise=1.2, cut=500), abs(rng.normal(0, 0.12)), rng.uniform(0.5, 1.0))
    for _ in range(rng.integers(3, 7)):   # lances / shields splintering
        place(y, splinter(rng, rng.uniform(0.15, 0.4), 10), abs(rng.normal(0.05, 0.15)), rng.uniform(0.15, 0.35))
    for _ in range(rng.integers(5, 10)):
        c = metal_clank(rng, rng.uniform(200, 700), 0.5, t60=rng.uniform(0.1, 0.3))
        place(y, c / (np.max(np.abs(c)) + 1e-9), abs(rng.normal(0.05, 0.2)), rng.uniform(0.1, 0.3))
    place(y, mail(rng, 0.6, 300, 2500, 8000), 0, 0.5)
    for _ in range(2):
        s = _neigh(rng, scream=True)
        place(y, lp(s, 6000) / (np.max(np.abs(s)) + 1e-9), rng.uniform(0.1, 0.5), 0.2)
    for _ in range(3):
        s = b_scream_pain(rng, rng.integers(0, 4))
        place(y, lp(s, 7000) / (np.max(np.abs(s)) + 1e-9), rng.uniform(0.05, 0.6), 0.15)
    place(y, rumble(rng, 1.6, 120, 0.05, 0.6), 0, 0.8 * np.std(y) / 0.05)
    place(y, _gallop(rng, 1.2, 2.4, spread=0.04), 0, 0.3)
    return reverb(y, make_ir(rng, 1.3), 0.25)


def b_trample(rng, i):
    n = n_of(1.2)
    y = np.zeros(n)
    for k in range(rng.integers(3, 6)):
        place(y, _hoof(rng, 1.0), k * rng.uniform(0.08, 0.16), 1.0)
    place(y, b_bone_crunch(rng, i), rng.uniform(0.05, 0.2), 0.6)
    place(y, wet(rng, 0.2, 1500, 300), 0.1, 0.4)
    if i % 2 == 0:
        g = b_grunt(rng, i)
        place(y, g / (np.max(np.abs(g)) + 1e-9), 0.03, 0.4)
    return _room(rng, y, 0.5, 0.12)


def b_heartbeat(rng, i):
    """Loop (1 s per beat at ~60-70 bpm): lub-dub with chest resonance."""
    bpm = [62, 92, 130][i % 3]
    period = 60.0 / bpm
    beats = 8
    n = n_of(period * beats + 1.5)
    y = np.zeros(n)
    for k in range(beats + 1):
        t0 = k * period
        place(y, thump(rng, 48, 0.16, drop=1.3, noise=0.3, cut=180), t0, 1.0)
        place(y, thump(rng, 62, 0.12, drop=1.2, noise=0.3, cut=200), t0 + period * 0.32, 0.65)
    y = lp(y, 300)
    return loopify(y, period * beats, 0.05)
