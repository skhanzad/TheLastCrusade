"""Reusable physically-inspired sound elements built on dsp.py."""
import numpy as np
from dsp import *  # noqa: F401,F403
from dsp import SR, TAU


# ----------------------------------------------------------------------------
# impacts
# ----------------------------------------------------------------------------
def thump(rng, f0=90.0, dur=0.15, drop=1.8, noise=0.5, cut=900.0, click=0.0):
    """Body/ground thump: pitch-dropping sine + low-passed noise burst."""
    n = n_of(dur)
    t = t_of(n)
    f = f0 * (1 + (drop - 1) * np.exp(-t / 0.012))
    ph = np.cumsum(TAU * f / SR)
    y = np.sin(ph) * np.exp(-t / (dur * 0.28))
    nz = lp(white(rng, n), cut, 2) * np.exp(-t / (dur * 0.12)) * noise
    y = y + nz * 0.6
    if click > 0:
        c = hp(white(rng, n), 2500) * np.exp(-t / 0.0015) * click
        y += c
    y[: int(0.0008 * SR)] *= np.linspace(0, 1, int(0.0008 * SR))
    return y


def crack(rng, dur=0.08, n_clicks=20, lo=1200, hi=6000, res=(500, 1800), decay=0.003):
    """Bone/wood fracture: dense burst of micro-clicks with a mid resonance."""
    n = n_of(dur + 0.05)
    y = np.zeros(n)
    times = np.sort(rng.exponential(dur / 3, n_clicks).clip(0, dur))
    for tt in times:
        m = n_of(decay * rng.uniform(0.5, 2))
        c = white(rng, m) * np.exp(-np.linspace(0, 6, m)) * rng.uniform(0.3, 1.0) ** 2
        place(y, c, tt)
    y = bp(y, lo, hi, 2) + 0.5 * reson(y, rng.uniform(*res), 200) * 3
    return y


def wet(rng, dur=0.18, f_hi=2600, f_lo=500, q=3.0, bubbles=6):
    """Squelch: noise through a resonant bandpass sweeping down + droplets."""
    n = n_of(dur)
    t = t_of(n)
    c = f_hi * (f_lo / f_hi) ** (t / dur)
    y = tv_bandpass(white(rng, n), c, q) * np.exp(-t / (dur * 0.35))
    y *= 1 + 0.6 * jitter_noise(rng, n, 120)
    y[: int(0.002 * SR)] *= np.linspace(0, 1, int(0.002 * SR))
    for _ in range(bubbles):
        place(y, droplet(rng), rng.uniform(0, dur * 0.8), rng.uniform(0.1, 0.4))
    return y


def droplet(rng, f=None):
    """Small liquid droplet/bubble (Minnaert chirp up)."""
    f = f or rng.uniform(900, 3500)
    d = rng.uniform(0.006, 0.02)
    n = n_of(d * 3)
    t = t_of(n)
    fr = f * (1 + 2.5 * t / (d * 3))
    return np.sin(np.cumsum(TAU * fr / SR)) * np.exp(-t / d)


def mail(rng, dur=0.12, count=60, lo=3500, hi=10000):
    """Chainmail jingle: many tiny ring clicks."""
    n = n_of(dur + 0.08)
    y = np.zeros(n)
    for _ in range(count):
        m = n_of(rng.uniform(0.01, 0.05))
        t = t_of(m)
        f = rng.uniform(lo, hi)
        c = np.sin(TAU * f * t + rng.random() * TAU) * np.exp(-t / rng.uniform(0.003, 0.012))
        place(y, c * rng.uniform(0.1, 1.0) ** 2, rng.exponential(dur / 3) % dur)
    return hp(y, 2500)


def wood_knock(rng, f0=400.0, dur=0.25, n_modes=8, t60=0.08, width=0.0006, spread=(1.0, 4.0)):
    """Plank/log strike: damped inharmonic modes + contact pulse."""
    n = n_of(dur)
    fr = f0 * np.sort(rng.uniform(spread[0], spread[1], n_modes))
    fr[0] = f0
    ds = t60 * rng.uniform(0.5, 1.3, n_modes) / (1 + np.arange(n_modes) * 0.15)
    am = rng.uniform(0.3, 1.0, n_modes) / (1 + np.arange(n_modes) * 0.3)
    y = modes_sum(n, fr, ds, am, rng)
    y = strike(y, width)
    t = t_of(n)
    y += lp(white(rng, n), 3000) * np.exp(-t / 0.004) * 0.15
    return y


def metal_clank(rng, f0=300.0, dur=0.4, t60=0.15, width=0.0002, bright=0.8):
    n = n_of(dur)
    y = metal_ring(rng, n, f0, PLATE, t60, bright=bright, detune=0.01)
    return strike(y, width)


def blade_ring(rng, dur=1.2, f_body=None, t60=0.9, n_high=16, hi=(1800, 9000), width=0.00012):
    """Steel blade: bar modes + dense high inharmonic modes with beating."""
    n = n_of(dur)
    f_body = f_body or rng.uniform(380, 900)
    y = metal_ring(rng, n, f_body, BAR_RATIOS, t60 * 0.8, bright=0.95, detune=0.003)
    fr = np.exp(rng.uniform(np.log(hi[0]), np.log(hi[1]), n_high))
    ds = t60 * rng.uniform(0.25, 1.0, n_high) * (2000 / fr) ** 0.4
    am = rng.uniform(0.2, 1.0, n_high) ** 2
    y = y * 0.6 + modes_sum(n, np.concatenate([fr, fr * (1 + rng.uniform(0.001, 0.004, n_high))]),
                             np.concatenate([ds, ds * 0.9]), np.concatenate([am, am * 0.5]), rng)
    return strike(y, width)


def scrape(rng, dur=0.15, freqs=None, rate=(800, 3000), level=1.0):
    """Steel sliding on steel: noise-driven resonator bank with stick-slip roughness."""
    n = n_of(dur)
    t = t_of(n)
    exc = white(rng, n) * (0.5 + jitter_noise(rng, n, rng.uniform(*rate)) ** 2)
    if freqs is None:
        freqs = np.exp(rng.uniform(np.log(1500), np.log(9000), 10))
    y = resonator_bank(exc, freqs, np.full(len(freqs), 25.0), rng.uniform(0.3, 1, len(freqs)))
    y += hp(exc, 3000) * 0.015
    env = np.sin(np.pi * np.clip(t / dur, 0, 1)) ** 0.7
    return y * env * level


def whoosh(rng, dur=0.3, f0=300, f1=1500, f2=None, q=2.0, peak_at=0.5, color=-3.0):
    """Swing/flight whoosh: coloured noise through a sweeping bandpass with bell envelope."""
    n = n_of(dur)
    t = t_of(n) / dur
    f2 = f2 or f0
    c = np.where(t < peak_at, f0 * (f1 / f0) ** (t / peak_at), f1 * (f2 / f1) ** ((t - peak_at) / (1 - peak_at + 1e-9)))
    y = tv_bandpass(colored(rng, n, color), c, q)
    env = np.where(t < peak_at, (t / peak_at) ** 2, ((1 - t) / (1 - peak_at + 1e-9)) ** 1.5)
    return y * env


def debris(rng, dur=1.0, rate=60.0, lo=800, hi=7000, decay=None, size=(0.002, 0.008), tilt=1.0):
    """Granular rubble/gravel trickle: Poisson clicks with decaying rate."""
    n = n_of(dur + 0.05)
    y = np.zeros(n)
    decay = decay or dur * 0.35
    tt = 0.0
    while tt < dur:
        lam = rate * np.exp(-tt / decay) + 0.5
        tt += rng.exponential(1.0 / lam)
        if tt >= dur:
            break
        m = n_of(rng.uniform(*size))
        f = np.exp(rng.uniform(np.log(lo), np.log(hi)))
        tm = t_of(m)
        g = rng.uniform(0.1, 1.0) ** 2 * np.exp(-tt / decay * tilt)
        c = (np.sin(TAU * f * tm) * 0.6 + white(rng, m) * 0.4) * np.exp(-tm / (m / SR / 4))
        place(y, c * g, tt)
    return bp(y, lo * 0.6, min(hi * 1.4, 19000))


def stick_slip(rng, dur=0.8, rate0=25.0, rate1=60.0, res=(220, 480, 900, 1500), bws=(40, 60, 90, 150), irregular=0.3):
    """Wood creak / door groan: irregular impulse train through wooden resonances."""
    n = n_of(dur)
    y = np.zeros(n)
    tt = 0.0
    while tt < dur:
        r = rate0 + (rate1 - rate0) * (tt / dur)
        tt += (1.0 / r) * (1 + irregular * rng.normal())
        if 0 <= tt < dur:
            i = int(tt * SR)
            y[i] += rng.uniform(0.5, 1.0) * np.sin(np.pi * tt / dur) ** 0.5
    out = resonator_bank(y, res, bws, [1, 0.8, 0.6, 0.4]) * 40
    return out + hp(y, 2000) * 0.04


def pluck(rng, f0=110.0, dur=0.4, t60=0.25, bright=0.7, bend=-0.03, inharm=0.0008, n_h=40):
    """Bow/ballista string: additive pluck with pitch sag and bright attack."""
    n = n_of(dur)
    t = t_of(n)
    f = f0 * (1 + bend * (1 - np.exp(-t / 0.05)))
    ph = np.cumsum(TAU * f / SR)
    y = np.zeros(n)
    for k in range(1, n_h + 1):
        fk = k * f0 * np.sqrt(1 + inharm * k * k)
        if fk > SR * 0.45:
            break
        a = (bright ** (k - 1)) / k ** 0.5
        y += a * np.sin(k * ph * np.sqrt(1 + inharm * k * k) + rng.random() * TAU) * np.exp(-6.9 * t / (t60 / (1 + 0.08 * k)))
    return y


def splinter(rng, dur=0.6, count=25):
    """Wood splintering: cracks + snapping fibres."""
    n = n_of(dur + 0.1)
    y = np.zeros(n)
    for _ in range(count):
        tt = rng.exponential(dur / 4) % dur
        c = crack(rng, dur=rng.uniform(0.005, 0.03), n_clicks=rng.integers(3, 12), lo=800, hi=7000, res=(300, 1500))
        place(y, c * rng.uniform(0.2, 1.0), tt)
    return y


def rumble(rng, dur=3.0, cut=140, attack=0.3, decay=1.5):
    n = n_of(dur)
    t = t_of(n)
    y = lp(brown(rng, n), cut, 4)
    env = np.clip(t / attack, 0, 1) ** 2 * np.exp(-np.maximum(0, t - attack) / decay)
    return y * env * (1 + 0.3 * jitter_noise(rng, n, 8))


# ----------------------------------------------------------------------------
# voices
# ----------------------------------------------------------------------------
def shout(rng, dur, f0_pts, segs, amp_pts, effort=0.8, rough=0.2, breath=0.08, jitter=0.012, scale_f=1.0,
          noise_pts=None, vib=(5.5, 0.0), nasal=0.0, fmax=8500.0):
    n = n_of(dur)
    f0 = curve(n, f0_pts, "log")
    if vib[1] > 0:
        f0 = f0 * (1 + vib[1] * np.sin(TAU * vib[0] * t_of(n) + rng.random() * TAU))
    nf = int(dur / 0.005) + 2
    F = formant_track(nf, segs)
    amp = env_points(n, amp_pts)
    namp = env_points(n, noise_pts) if noise_pts else None
    return voice(rng, f0, F, amp, namp, effort=effort, jitter=jitter, rough=rough, breath=breath,
                 scale_f=scale_f, nasal=nasal, fmax=fmax)


def gurgle(rng, dur=0.6, rate=18.0, f=(150, 600)):
    """Wet choking/blood gurgle: bubbling pulses + low wet noise."""
    n = n_of(dur)
    t = t_of(n)
    y = np.zeros(n)
    tt = 0.0
    while tt < dur:
        tt += rng.exponential(1.0 / rate)
        m = n_of(rng.uniform(0.015, 0.05))
        tm = t_of(m)
        fr = rng.uniform(*f) * (1 + 1.5 * tm / tm[-1])
        place(y, np.sin(np.cumsum(TAU * fr / SR)) * np.exp(-tm / (tm[-1] * 0.4)) * rng.uniform(0.3, 1), tt)
    y += lp(white(rng, n), 700) * 0.25 * (0.5 + 0.5 * jitter_noise(rng, n, rate))
    return y * np.sin(np.pi * np.clip(t / dur, 0, 1)) ** 0.5


def breath_burst(rng, dur=0.15, vowel="ah", level=1.0):
    """Exhalation through a vowel-shaped tract (no voicing)."""
    n = n_of(dur)
    f0 = np.full(n, 120.0)
    F = static_formants(n, vowel)
    t = t_of(n)
    nz = np.exp(-t / (dur * 0.4)) * np.clip(t / 0.01, 0, 1) * level
    return voice(rng, f0, F, np.zeros(n), nz * 6.0, effort=0.3, breath=0.0)


def male_scale(rng):
    """Random speaker: formant scale (vocal tract length) and pitch scale."""
    return rng.uniform(0.92, 1.08), rng.uniform(0.85, 1.18)


# phonetic chant builder ------------------------------------------------------
def chant_voice(rng, phones, f0_base, tempo=1.0, effort=0.85, rough=0.15, scale_f=1.0, t0=0.0, total=None):
    """phones: list of (dur, kind, vowel, f0_mult, amp) with kind in
    'v' vowel, 's' sibilant, 'b' burst (t/k/d), 'h' aspiration, 'r' trill, 'g' gap.
    Returns a voice rendered from t0 within `total` seconds."""
    tl = []
    t = t0
    for d, kind, v, fm, a in phones:
        d *= tempo * rng.uniform(0.9, 1.1)
        tl.append((t, d, kind, v, fm, a))
        t += d
    total = total or (t + 0.4)
    n = n_of(total)
    f0_pts = [(0.0, f0_base)]
    amp_pts = [(0.0, 0.0)]
    noise_pts = [(0.0, 0.0)]
    segs = []
    for (ts, d, kind, v, fm, a) in tl:
        vow = v or "uh"
        segs.append((ts, vow))
        f0_pts.append((ts + d * 0.5, f0_base * fm))
        if kind == "v":
            amp_pts += [(ts + 0.015, a), (ts + d - 0.01, a)]
            noise_pts += [(ts, 0.0), (ts + d, 0.0)]
        elif kind == "r":
            amp_pts += [(ts + 0.01, a), (ts + d, a * 0.8)]
            noise_pts += [(ts, 0.0)]
        elif kind == "s":
            amp_pts += [(ts + 0.01, 0.0), (ts + d - 0.01, 0.0)]
            noise_pts += [(ts + 0.01, a), (ts + d - 0.01, a)]
        elif kind == "h":
            amp_pts += [(ts + 0.01, a * 0.15), (ts + d - 0.01, a * 0.15)]
            noise_pts += [(ts + 0.01, a * 0.6), (ts + d - 0.01, a * 0.6)]
        elif kind == "b":
            amp_pts += [(ts + 0.005, 0.0), (ts + d - 0.004, 0.0)]
            noise_pts += [(ts + d - 0.006, 0.0), (ts + d - 0.003, a * 1.5), (ts + d, 0.0)]
        elif kind == "g":
            amp_pts += [(ts + 0.01, a * 0.1), (ts + d - 0.01, a * 0.1)]
            noise_pts += [(ts, 0.0)]
    end = tl[-1][0] + tl[-1][1]
    amp_pts += [(end + 0.05, 0.0), (total, 0.0)]
    noise_pts += [(end + 0.02, 0.0), (total, 0.0)]
    f0_pts.append((total, f0_base * 0.8))
    # monotone time ordering
    amp_pts = sorted(amp_pts)
    noise_pts = sorted(noise_pts)
    f0_pts = sorted(f0_pts)
    f0 = curve(n, f0_pts, "log")
    nf = int(total / 0.005) + 2
    F = formant_track(nf, segs, smooth=0.035)
    amp = env_points(n, amp_pts)
    namp = env_points(n, noise_pts)
    # trill AM for 'r'
    for (ts, d, kind, v, fm, a) in tl:
        if kind == "r":
            s, e = int(ts * SR), min(n, int((ts + d) * SR))
            tt = t_of(e - s)
            amp[s:e] *= 0.55 + 0.45 * np.cos(TAU * 26 * tt)
    return voice(rng, f0, F, amp, namp * 5.0, effort=effort, rough=rough, jitter=0.015, breath=0.12,
                 scale_f=scale_f, fmax=7000.0)


def crowd(rng, n_voices, total, render_fn, dist=(3, 40), spread_t=0.08, ir=None, stereo=False):
    """Layer many rendered voices with distance cues. render_fn(rng, k) -> mono voice."""
    n = n_of(total)
    out = np.zeros((n, 2)) if stereo else np.zeros(n)
    for k in range(n_voices):
        v = render_fn(rng, k)
        d = rng.uniform(*dist)
        v = lp(v, 16000 / (1 + d / 50)) * (8.0 / (8.0 + d))
        dt = abs(rng.normal(0, spread_t)) + d / 343.0
        if stereo:
            p = rng.uniform(-1, 1)
            l, r = np.cos((p + 1) * np.pi / 4), np.sin((p + 1) * np.pi / 4)
            tmp = np.zeros(n)
            place(tmp, v, dt)
            out[:, 0] += tmp * l
            out[:, 1] += tmp * r
        else:
            place(out, v, dt)
    return out


def stereo_reverb(rng, x, t60=1.5, wet=0.4):
    irl = make_ir(rng, t60)
    irr = make_ir(rng, t60)
    if x.ndim == 1:
        x = np.stack([x, x], 1)
    l = reverb(x[:, 0], irl, wet)
    r = reverb(x[:, 1], irr, wet)
    m = min(len(l), len(r))
    return np.stack([l[:m], r[:m]], 1)
