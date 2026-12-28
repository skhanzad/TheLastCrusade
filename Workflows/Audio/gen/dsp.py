"""Physically inspired DSP toolkit for The Last Crusade sound banks.

Everything is numpy/scipy, vectorised. 44.1 kHz float64 internally.
Building blocks: noise colours, filters, envelopes, modal synthesis (damped mode sums and
noise-driven resonator banks), formant-shaped additive voices with jitter/shimmer/roughness,
STFT time-varying filtering, synthetic outdoor reverb, BS.1770 loudness, limiter, trimming,
seamless loop crossfades and writers.
"""
import numpy as np
import soundfile as sf
from scipy import signal
from scipy.ndimage import minimum_filter1d, uniform_filter1d

SR = 44100
TAU = 2.0 * np.pi


# ----------------------------------------------------------------------------
# basics
# ----------------------------------------------------------------------------
def n_of(dur):
    return max(1, int(round(dur * SR)))


def t_of(n):
    return np.arange(n) / SR


def white(rng, n):
    return rng.standard_normal(n)


def colored(rng, n, slope_db_oct):
    """Noise with spectral slope in dB/octave (0 white, -3 pink, -6 brown)."""
    x = rng.standard_normal(n)
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1 / SR)
    f[0] = f[1] if n > 1 else 1.0
    X *= (f / 1000.0) ** (slope_db_oct / 6.0206)
    y = np.fft.irfft(X, n)
    return y / (np.std(y) + 1e-12)


def pink(rng, n):
    return colored(rng, n, -3.0)


def brown(rng, n):
    return colored(rng, n, -6.0)


def smooth_noise(rng, n, rate_hz, lo=0.0, hi=1.0):
    """Slow random control signal in [lo, hi] (cosine-interpolated random points)."""
    pts = max(2, int(n / SR * rate_hz) + 3)
    v = rng.random(pts)
    x = np.linspace(0, pts - 2, n)
    i = np.floor(x).astype(int)
    fr = x - i
    w = (1 - np.cos(np.pi * fr)) * 0.5
    y = v[i] * (1 - w) + v[i + 1] * w
    return lo + (hi - lo) * y


def jitter_noise(rng, n, cutoff):
    """Zero-mean band-limited noise, unit std."""
    x = rng.standard_normal(n)
    y = lp(x, cutoff, 2)
    return y / (np.std(y) + 1e-12)


# ----------------------------------------------------------------------------
# filters
# ----------------------------------------------------------------------------
def _sos(order, wn, btype):
    return signal.butter(order, wn, btype=btype, fs=SR, output="sos")


def lp(x, f, order=2):
    f = min(f, SR * 0.49)
    return signal.sosfilt(_sos(order, f, "low"), x)


def hp(x, f, order=2):
    return signal.sosfilt(_sos(order, max(f, 5.0), "high"), x)


def bp(x, lo, hi, order=2):
    lo = max(lo, 5.0)
    hi = min(hi, SR * 0.49)
    if hi <= lo * 1.01:
        hi = lo * 1.05
    return signal.sosfilt(_sos(order, [lo, hi], "band"), x)


def peak(x, f, q, gain_db):
    """RBJ peaking EQ."""
    A = 10 ** (gain_db / 40)
    w0 = TAU * f / SR
    al = np.sin(w0) / (2 * q)
    b = [1 + al * A, -2 * np.cos(w0), 1 - al * A]
    a = [1 + al / A, -2 * np.cos(w0), 1 - al / A]
    return signal.lfilter(b, a, x)


def reson(x, f, bw):
    """Two-pole resonator with peak gain ~1 at f (bandwidth bw Hz)."""
    r = np.exp(-np.pi * bw / SR)
    w = TAU * f / SR
    a = [1.0, -2 * r * np.cos(w), r * r]
    g = (1 - r * r) * 0.5
    return signal.lfilter([g, 0, -g], a, x)


def tv_lowpass(x, cut, order_blocks=256):
    """Piecewise time-varying one-pole-ish lowpass: cut is per-sample array (Hz). Block-wise sos."""
    y = np.zeros_like(x)
    zi = None
    n = len(x)
    for s in range(0, n, order_blocks):
        e = min(n, s + order_blocks)
        c = float(np.clip(np.mean(cut[s:e]), 30, SR * 0.45))
        b, a = signal.butter(1, c, fs=SR)
        if zi is None:
            zi = signal.lfilter_zi(b, a) * x[0]
        y[s:e], zi = signal.lfilter(b, a, x[s:e], zi=zi)
    return y


def tv_bandpass(x, center, q, block=256):
    """Time-varying resonant bandpass via state-variable filter blocks (per-sample center array)."""
    y = np.zeros_like(x)
    n = len(x)
    zi = np.zeros(2)
    for s in range(0, n, block):
        e = min(n, s + block)
        c = float(np.clip(np.mean(center[s:e]), 20, SR * 0.45))
        bw = c / q
        r = np.exp(-np.pi * bw / SR)
        w = TAU * c / SR
        a = [1.0, -2 * r * np.cos(w), r * r]
        g = (1 - r * r) * 0.5
        y[s:e], zi = signal.lfilter([g, 0, -g], a, x[s:e], zi=zi)
    return y


def stft_filter(x, gain_fn, nper=1024, hop=256):
    """Time-varying spectral filter. gain_fn(freqs[F], times[T]) -> [F, T] linear gains."""
    f, t, Z = signal.stft(x, fs=SR, nperseg=nper, noverlap=nper - hop, boundary="even", padded=True)
    G = gain_fn(f, t)
    _, y = signal.istft(Z * G, fs=SR, nperseg=nper, noverlap=nper - hop, boundary=True)
    return y[: len(x)] if len(y) >= len(x) else np.pad(y, (0, len(x) - len(y)))


# ----------------------------------------------------------------------------
# envelopes and utilities
# ----------------------------------------------------------------------------
def env_exp(n, t60, attack=0.0005):
    t = t_of(n)
    e = np.exp(-6.9078 * t / max(t60, 1e-4))
    na = int(attack * SR)
    if na > 1:
        e[:na] *= np.linspace(0, 1, na) ** 1.5
    return e


def env_adsr(n, a, d, s, r, hold=None):
    """a,d,r seconds, s level; release occupies the tail."""
    e = np.zeros(n)
    na, nd, nr = int(a * SR), int(d * SR), int(r * SR)
    nh = n - na - nd - nr if hold is None else int(hold * SR)
    nh = max(0, nh)
    i = 0
    seg = [(np.linspace(0, 1, na, endpoint=False) if na else np.array([])),
           (1 - (1 - s) * (1 - np.exp(-5 * np.linspace(0, 1, nd)))) if nd else np.array([]),
           np.full(nh, s), s * np.exp(-6.9 * np.linspace(0, 1, nr)) if nr else np.array([])]
    for g in seg:
        m = min(len(g), n - i)
        e[i:i + m] = g[:m]
        i += m
    return e


def env_points(n, pts):
    """Piecewise-linear envelope from [(t, v), ...]."""
    ts = np.array([p[0] for p in pts]) * SR
    vs = np.array([p[1] for p in pts], dtype=float)
    return np.interp(np.arange(n), ts, vs)


def curve(n, pts, kind="lin"):
    """Control curve from (t, value) points, linear or log interpolation."""
    ts = np.array([p[0] for p in pts]) * SR
    vs = np.array([p[1] for p in pts], dtype=float)
    if kind == "log":
        return np.exp(np.interp(np.arange(n), ts, np.log(vs)))
    return np.interp(np.arange(n), ts, vs)


def place(out, x, t0, gain=1.0):
    """Mix x into out at time t0 (s). Clips at edges."""
    s = int(round(t0 * SR))
    if s >= len(out) or s + len(x) <= 0:
        return out
    a = max(0, -s)
    b = min(len(x), len(out) - s)
    seg = x[a:b]
    # never let a layer stop on a non-zero sample (clicks): 4 ms cosine tail if needed
    m = min(len(seg), int(0.004 * SR))
    if m > 8:
        tail = np.abs(seg[-m:]).max() if seg.ndim == 1 else np.abs(seg[-m:]).max()
        if tail > 1e-3 * (np.abs(seg).max() + 1e-12):
            seg = seg.copy()
            w = 0.5 + 0.5 * np.cos(np.linspace(0, np.pi, m))
            seg[-m:] *= w if seg.ndim == 1 else w[:, None]
    out[s + a:s + b] += seg * gain
    return out


def pad_to(x, n):
    return x[:n] if len(x) >= n else np.pad(x, (0, n - len(x)))


def fade(x, fin=0.0, fout=0.0):
    x = x.copy()
    a = int(fin * SR)
    b = int(fout * SR)
    if a > 1:
        w = 0.5 - 0.5 * np.cos(np.linspace(0, np.pi, a))
        x[:a] *= w if x.ndim == 1 else w[:, None]
    if b > 1:
        w = 0.5 + 0.5 * np.cos(np.linspace(0, np.pi, b))
        x[-b:] *= w if x.ndim == 1 else w[:, None]
    return x


def db(g):
    return 20 * np.log10(np.maximum(g, 1e-12))


def undb(d):
    return 10 ** (d / 20.0)


def norm_peak(x, p=1.0):
    m = np.max(np.abs(x)) + 1e-12
    return x * (p / m)


def softclip(x, drive=1.0):
    return np.tanh(x * drive) / np.tanh(drive)


def pitch_shift_resample(x, ratio):
    """Change speed/pitch by ratio (>1 higher & shorter)."""
    n = int(len(x) / ratio)
    idx = np.arange(n) * ratio
    return np.interp(idx, np.arange(len(x)), x)


def doppler_pass(x, speed, closest, dur_total=None):
    """Fly-by: variable delay from a straight path past the listener (speed m/s, closest m)."""
    n = len(x)
    t = t_of(n)
    tc = t[-1] * 0.5
    pos = (t - tc) * speed
    dist = np.sqrt(pos ** 2 + closest ** 2)
    delay = dist / 343.0
    src_t = t - (delay - delay.min())
    y = np.interp(src_t * SR, np.arange(n), x, left=0, right=0)
    g = closest / dist
    return y * g


# ----------------------------------------------------------------------------
# modal synthesis
# ----------------------------------------------------------------------------
def modes_sum(n, freqs, t60s, amps, rng=None, phases=None):
    t = t_of(n)
    y = np.zeros(n)
    for i, (f, d, a) in enumerate(zip(freqs, t60s, amps)):
        if f >= SR * 0.48 or a == 0:
            continue
        ph = rng.random() * TAU if rng is not None else (phases[i] if phases is not None else 0.0)
        y += a * np.exp(-6.9078 * t / d) * np.sin(TAU * f * t + ph)
    return y


def contact_pulse(width):
    """Half-sine force pulse: contact time controls brightness (short = bright)."""
    m = max(2, int(width * SR))
    p = np.sin(np.linspace(0, np.pi, m))
    return p / p.sum()


def strike(modal, width):
    return signal.fftconvolve(modal, contact_pulse(width))[: len(modal)]


def resonator_bank(x, freqs, bws, gains):
    y = np.zeros_like(x)
    for f, b, g in zip(freqs, bws, gains):
        if f < SR * 0.48:
            y += g * reson(x, f, b)
    return y


BAR_RATIOS = [1.0, 2.756, 5.404, 8.933, 13.344, 18.638]          # free-free beam
MEMBRANE = [1.0, 1.594, 2.136, 2.296, 2.653, 2.918, 3.156, 3.501, 3.600, 3.652, 4.06, 4.15]
TIMPANI = [1.0, 1.504, 1.742, 2.0, 2.245, 2.494, 2.80, 2.98]     # air-loaded kettle drum
BELL = [0.5, 1.0, 1.183, 1.506, 2.0, 2.514, 2.662, 3.011, 4.166, 5.433, 6.796]
PLATE = [1.0, 1.42, 1.98, 2.22, 2.58, 3.06, 3.48, 3.92, 4.42, 5.0, 5.67, 6.2]


def metal_ring(rng, n, f0, ratios, t60, bright=1.0, detune=0.004, beat_pairs=True):
    """Steel modes with slight detuned pairs (beating), higher modes decay faster."""
    fr, ds, am = [], [], []
    for k, r in enumerate(ratios):
        f = f0 * r * (1 + rng.normal(0, detune))
        a = (1.0 / (1 + k * 0.6)) * (bright ** k) * rng.uniform(0.5, 1.0)
        d = t60 / (1 + 0.35 * k) * rng.uniform(0.7, 1.2)
        fr.append(f); ds.append(d); am.append(a)
        if beat_pairs:
            fr.append(f * (1 + rng.uniform(0.0015, 0.006))); ds.append(d * 0.9); am.append(a * rng.uniform(0.3, 0.8))
    return modes_sum(n, fr, ds, am, rng)


# ----------------------------------------------------------------------------
# voices (formant-shaped additive synthesis)
# ----------------------------------------------------------------------------
# male formants F1..F5 (Hz) and bandwidths
VOWELS = {
    "a": [800, 1200, 2500, 3400, 4300], "ah": [730, 1090, 2440, 3400, 4300], "ae": [690, 1660, 2490, 3500, 4400],
    "e": [530, 1840, 2480, 3500, 4400], "i": [300, 2250, 3000, 3600, 4500], "o": [570, 860, 2410, 3400, 4300],
    "u": [330, 800, 2250, 3300, 4200], "uh": [640, 1190, 2390, 3400, 4300], "er": [490, 1350, 1690, 3300, 4200],
    "aa": [850, 1250, 2600, 3500, 4500], "ou": [450, 900, 2300, 3300, 4200], "m": [280, 1100, 2300, 3300, 4200],
    "l": [380, 900, 2500, 3300, 4200], "n": [300, 1500, 2500, 3300, 4200], "eh": [600, 1700, 2500, 3500, 4400],
}
BW = [90, 110, 160, 250, 300]


def formant_gain(freq, F, B):
    """Cascade resonator magnitude (DC gain 1). freq: [..], F,B: [5] or broadcastable."""
    g = np.ones_like(freq)
    for i in range(len(F)):
        Fi = F[i]
        Bi = B[i]
        g = g * (Fi * Fi) / np.sqrt((Fi * Fi - freq * freq) ** 2 + (Bi * freq) ** 2 + 1e-9)
    return g


def voice(rng, f0, formants, voiced_amp, noise_amp=None, effort=0.6, jitter=0.01, shimmer=0.08,
          rough=0.0, breath=0.05, fmax=9000.0, frame=0.005, scale_f=1.0, nasal=0.0, bw_scale=1.0):
    """Additive harmonic voice.
    f0: per-sample Hz array; formants: (frames x 5) array of F1..F5 sampled every `frame` s;
    voiced_amp / noise_amp: per-sample envelopes. effort 0..1 brightens the source.
    rough: subharmonic/period-doubling and irregular AM (screams, growls).
    """
    n = len(f0)
    f0 = f0 * (1 + jitter * jitter_noise(rng, n, 30.0))
    if rough > 0:
        f0 = f0 * (1 + rough * 0.03 * jitter_noise(rng, n, 80.0))
    ph = np.cumsum(TAU * f0 / SR)
    nf = formants.shape[0]
    ft = np.arange(nf) * frame * SR
    idx = np.arange(n)
    F = formants * scale_f
    # slow formant drift (tract instability) makes static vowels sound less synthetic
    # (frame-rate series: a 3 Hz drift is cutoff 3 * SR * frame in sample-rate units)
    drift = np.stack([1 + 0.025 * jitter_noise(rng, nf, 3.0 * SR * frame) for _ in range(5)], 1) if nf > 16 else 1.0
    F = F * drift
    B = np.array(BW, dtype=float) * bw_scale * (1 + 0.4 * effort)
    f0f = np.interp(ft, idx, f0)
    kmax = int(min(fmax, SR * 0.45) / max(40.0, np.min(f0)))
    kmax = max(1, min(kmax, 160))
    slope = 1.9 - 1.3 * effort
    y = np.zeros(n)
    for k in range(1, kmax + 1):
        fk = k * f0f
        # per-frame gain of harmonic k
        gk = np.ones(nf)
        for i in range(5):
            Fi = F[:, i]
            gk *= (Fi * Fi) / np.sqrt((Fi * Fi - fk * fk) ** 2 + (B[i] * fk) ** 2 + 1e-9)
        if nasal > 0:
            gk *= 1 - nasal * 0.8 * np.exp(-((fk - 900) / 250) ** 2)   # anti-formant
            gk *= 1 + nasal * 2.0 * np.exp(-((fk - 250) / 120) ** 2)   # nasal murmur
        gk *= k ** (-slope)
        gk[fk > SR * 0.45] = 0
        gk[fk > fmax] *= 0.2
        a = np.interp(idx, ft, gk)
        y += a * np.sin(k * ph)
    if rough > 0:
        sub = np.sin(0.5 * ph + rng.random() * TAU)
        am = 1 + rough * (0.55 * sub + 0.35 * jitter_noise(rng, n, 60.0))
        y = y * am
    y *= (1 + shimmer * jitter_noise(rng, n, 25.0))
    y *= voiced_amp
    # aspiration / breath, glottally modulated, formant shaped
    nz = white(rng, n)
    glot = 0.6 + 0.4 * (0.5 + 0.5 * np.cos(ph))
    namp = (voiced_amp * breath * glot) + (noise_amp if noise_amp is not None else 0.0)
    if np.max(np.abs(namp)) > 0:
        Fn = F

        def gfun(fr, tt):
            fi = np.clip((tt / frame).astype(int), 0, nf - 1)
            G = np.ones((len(fr), len(tt)))
            for i in range(4):
                Fi = Fn[fi, i][None, :]
                G *= (Fi * Fi) / np.sqrt((Fi * Fi - fr[:, None] ** 2) ** 2 + ((B[i] * 1.6) * fr[:, None]) ** 2 + 1e-9)
            return np.minimum(G, 30.0) * (fr[:, None] > 120)
        asp = stft_filter(nz, gfun)
        y += asp * namp * 0.08
    return y


def formant_track(n_frames, segs, frame=0.005, smooth=0.03):
    """segs: [(t_start, vowel_or_formant_list), ...] -> (n_frames x 5) smoothed formant track."""
    out = np.zeros((n_frames, 5))
    times = np.arange(n_frames) * frame
    for i, (t0, v) in enumerate(segs):
        F = VOWELS[v] if isinstance(v, str) else v
        t1 = segs[i + 1][0] if i + 1 < len(segs) else 1e9
        m = (times >= t0) & (times < t1)
        out[m] = F
    first = segs[0][1]
    out[times < segs[0][0]] = VOWELS[first] if isinstance(first, str) else first
    k = max(1, int(smooth / frame))
    for i in range(5):
        out[:, i] = uniform_filter1d(out[:, i], k, mode="nearest")
    return out


def static_formants(n, vowel, frame=0.005, shift=1.0):
    nf = int(n / SR / frame) + 2
    F = np.array(VOWELS[vowel] if isinstance(vowel, str) else vowel, dtype=float) * shift
    return np.tile(F, (nf, 1))


# ----------------------------------------------------------------------------
# space: synthetic outdoor reverb
# ----------------------------------------------------------------------------
def make_ir(rng, t60=1.2, predelay=0.012, early=6, damp_hz=3500, size=1.0, density_hz=None):
    n = n_of(t60 * 1.2 + predelay + 0.05)
    t = t_of(n)
    lo = lp(white(rng, n), 600) * np.exp(-6.9 * t / (t60 * 1.25))
    mid = bp(white(rng, n), 600, 3000) * np.exp(-6.9 * t / t60)
    hi = hp(white(rng, n), 3000) * np.exp(-6.9 * t / (t60 * 0.45))
    tail = lo * 1.1 + mid * 0.8 + hi * 0.35
    tail = lp(tail, damp_hz, 1)
    tail *= np.clip(t / 0.03, 0, 1)
    ir = np.zeros(n)
    p = int(predelay * SR)
    ir[p:] += tail[: n - p] * 0.25
    for _ in range(early):
        d = int((predelay + rng.uniform(0.004, 0.06) * size) * SR)
        if d < n:
            ir[d] += rng.uniform(0.15, 0.45) * (1 if rng.random() < 0.7 else -1)
    ir[0] = 1.0
    return ir


def reverb(x, ir, wet=0.25, tail_s=None):
    w = signal.fftconvolve(x, ir[1:])
    y = np.pad(x, (0, len(w) - len(x)))
    y = y + wet * w * (np.std(x) / (np.std(w[: len(x)]) + 1e-12)) * 0.6
    if tail_s is not None:
        y = y[: len(x) + int(tail_s * SR)]
    return y


def distance(x, meters, rng=None, ir=None):
    """Air absorption + level + more reverb for distant sources."""
    cut = 18000 / (1 + meters / 60.0)
    y = lp(x, max(cut, 600), 2)
    y *= 10.0 / (10.0 + meters)
    if ir is not None:
        y = reverb(y, ir, wet=min(1.5, 0.2 + meters / 150.0))
    return y


# ----------------------------------------------------------------------------
# loudness (ITU-R BS.1770-4 K-weighting) / normalisation / limiting
# ----------------------------------------------------------------------------
def _kweight(x):
    G, Q, fc = 3.99984385397, 0.7071752369554193, 1681.9744509555319
    A = 10 ** (G / 40); w0 = TAU * fc / SR; al = np.sin(w0) / (2 * Q); c = np.cos(w0)
    b = [A * ((A + 1) + (A - 1) * c + 2 * np.sqrt(A) * al), -2 * A * ((A - 1) + (A + 1) * c),
         A * ((A + 1) + (A - 1) * c - 2 * np.sqrt(A) * al)]
    a = [(A + 1) - (A - 1) * c + 2 * np.sqrt(A) * al, 2 * ((A - 1) - (A + 1) * c),
         (A + 1) - (A - 1) * c - 2 * np.sqrt(A) * al]
    y = signal.lfilter(b, a, x, axis=0)
    fc2, Q2 = 38.13547087613982, 0.5003270373253953
    w0 = TAU * fc2 / SR; al = np.sin(w0) / (2 * Q2); c = np.cos(w0)
    b = [(1 + c) / 2, -(1 + c), (1 + c) / 2]
    a = [1 + al, -2 * c, 1 - al]
    return signal.lfilter(b, a, y, axis=0)


def _blocks(x):
    y = _kweight(x)
    if y.ndim == 1:
        y = y[:, None]
    blk, step = int(0.4 * SR), int(0.1 * SR)
    if len(y) < blk:
        y = np.pad(y, ((0, blk - len(y)), (0, 0)))
    ms = []
    for s in range(0, len(y) - blk + 1, step):
        ms.append(np.sum(np.mean(y[s:s + blk] ** 2, axis=0)))
    return np.array(ms)


def lufs_integrated(x):
    z = _blocks(x)
    l = -0.691 + 10 * np.log10(z + 1e-20)
    z1 = z[l > -70]
    if len(z1) == 0:
        return -100.0
    rel = -0.691 + 10 * np.log10(np.mean(z1)) - 10
    z2 = z[(l > -70) & (l > rel)]
    return float(-0.691 + 10 * np.log10(np.mean(z2) + 1e-20))


def lufs_max_momentary(x):
    z = _blocks(x)
    return float(-0.691 + 10 * np.log10(np.max(z) + 1e-20))


def limiter(x, ceiling_db=-1.0, look=0.002):
    c = undb(ceiling_db)
    a = np.abs(x) if x.ndim == 1 else np.max(np.abs(x), axis=1)
    g = np.minimum(1.0, c / (a + 1e-12))
    L = max(3, int(look * SR)) | 1
    g = minimum_filter1d(g, L, mode="nearest")
    g = uniform_filter1d(g, L, mode="nearest")
    # release smoothing (only allow gain to rise slowly)
    g = np.minimum(g, uniform_filter1d(minimum_filter1d(g, L * 8, mode="nearest"), L * 8, mode="nearest") + 0.0)
    y = x * (g if x.ndim == 1 else g[:, None])
    return np.clip(y, -c, c)


def normalize(x, target, mode="momentary", ceiling_db=-1.0, max_reduction_db=6.0):
    """Loudness-normalise then peak-limit. If limiting would exceed max_reduction_db the target drops."""
    cur = lufs_max_momentary(x) if mode == "momentary" else lufs_integrated(x)
    g = undb(target - cur)
    y = x * g
    pk = np.max(np.abs(y))
    over = db(pk) - ceiling_db
    if over > max_reduction_db:
        y *= undb(-(over - max_reduction_db))
    return limiter(y, ceiling_db)


def trim(x, thresh_db=-62.0, pre=0.003, fout=0.03):
    a = np.abs(x) if x.ndim == 1 else np.max(np.abs(x), axis=1)
    pk = np.max(a) + 1e-12
    th = pk * undb(thresh_db)
    above = np.nonzero(a > th)[0]
    if len(above) == 0:
        return x
    s = max(0, above[0] - int(pre * SR))
    # tail: last point where a smoothed envelope is above threshold
    env = uniform_filter1d(a, int(0.01 * SR) + 1)
    above2 = np.nonzero(env > th)[0]
    e = min(len(x), above2[-1] + int(0.01 * SR)) if len(above2) else len(x)
    y = x[s:e].copy()
    nf = min(len(y) // 4, int(fout * SR))
    if nf > 1:
        w = 0.5 + 0.5 * np.cos(np.linspace(0, np.pi, nf))
        y[-nf:] *= w if y.ndim == 1 else w[:, None]
    ni = min(len(y) // 8, int(0.0015 * SR))
    if s > 0 and ni > 1:
        w = np.linspace(0, 1, ni)
        y[:ni] *= w if y.ndim == 1 else w[:, None]
    return y


def dc_block(x):
    return signal.sosfilt(_sos(2, 18.0, "high"), x, axis=0)


def loopify(x, length_s, xfade_s=1.5):
    """Seamless loop: take length L, crossfade the material after L into the head (equal power)."""
    L = n_of(length_s)
    C = n_of(xfade_s)
    assert len(x) >= L + C, "need L + C samples"
    y = x[:L].copy()
    t = np.linspace(0, 1, C)
    fi = np.sin(t * np.pi / 2)
    fo = np.cos(t * np.pi / 2)
    if y.ndim == 1:
        y[:C] = x[:C] * fi + x[L:L + C] * fo
    else:
        y[:C] = x[:C] * fi[:, None] + x[L:L + C] * fo[:, None]
    return y


# ----------------------------------------------------------------------------
# writers
# ----------------------------------------------------------------------------
def write_wav(path, x):
    x = np.clip(x, -1, 1)
    d = (np.random.default_rng(0).random(x.shape) - np.random.default_rng(1).random(x.shape)) / 32768.0
    sf.write(path, np.clip(x + d, -1, 1), SR, subtype="PCM_16")


def write_ogg(path, x, quality=0.5, sr=SR):
    """Chunked Vorbis writer (libsndfile crashes on very large single writes)."""
    x = np.clip(x, -1, 1)
    ch = 1 if x.ndim == 1 else x.shape[1]
    with sf.SoundFile(path, "w", samplerate=sr, channels=ch, format="OGG", subtype="VORBIS",
                      compression_level=1.0 - quality) as f:
        for s in range(0, len(x), 32768):
            f.write(x[s:s + 32768])
