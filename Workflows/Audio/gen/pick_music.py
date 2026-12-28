"""Analyse ACE-Step music candidates (no listening possible) and keep the best per cue.

Metrics per candidate: duration, integrated loudness (BS.1770), max momentary, clipped
samples, silent-block ratio, longest silence, loudness range (std of 3 s short-term),
spectral centroid, low-end ratio, stereo correlation, abrupt start/end.
Score -> pick best; post-process: resample 48k->44.1k, DC block, normalise to -16 LUFS
integrated, peak-limit -1 dBFS, loop crossfade (looping cues) or fade tail, write OGG.

Usage: python pick_music.py [--plot] [--write]
"""
import glob
import json
import os
import sys

import numpy as np
import soundfile as sf
from scipy import signal

import dsp

HERE = os.path.dirname(os.path.abspath(__file__))
RAW = os.path.normpath(os.path.join(HERE, "..", "raw", "music"))
OUT = r"d:/myGame/TheLastCrusade/Crusade/assets/audio/music"
LOOPING = {"menu", "peace", "tension", "battle"}
TARGET = -16.0


def load(p):
    x, sr = sf.read(p, always_2d=True)
    if sr != 44100:
        x = signal.resample_poly(x, 147, 160, axis=0) if sr == 48000 else signal.resample_poly(x, 44100, sr, axis=0)
    return x


def short_term(x, win=3.0, hop=1.0):
    y = dsp._kweight(x)
    w, h = int(win * 44100), int(hop * 44100)
    out = []
    for s in range(0, max(1, len(y) - w), h):
        out.append(-0.691 + 10 * np.log10(np.sum(np.mean(y[s:s + w] ** 2, axis=0)) + 1e-20))
    return np.array(out)


def metrics(x):
    n = len(x)
    m = {}
    m["dur"] = n / 44100
    m["lufs"] = dsp.lufs_integrated(x)
    m["clip"] = int(np.sum(np.abs(x) >= 0.999))
    st = short_term(x, 0.4, 0.1)
    core = st[20:-20] if len(st) > 60 else st
    m["silent_ratio"] = float(np.mean(core < -45))
    run = best = 0
    for v in core:
        run = run + 1 if v < -45 else 0
        best = max(best, run)
    m["max_silence_s"] = best * 0.1
    s3 = short_term(x)
    m["lra"] = float(np.percentile(s3, 95) - np.percentile(s3, 10)) if len(s3) > 3 else 0.0
    mono = x.mean(1)
    f, t, Z = signal.stft(mono[::2], fs=22050, nperseg=2048)
    P = np.abs(Z) ** 2
    m["centroid"] = float(np.sum(f[:, None] * P) / (np.sum(P) + 1e-12))
    m["low_ratio"] = float(np.sum(P[f < 150]) / (np.sum(P) + 1e-12))
    m["corr"] = float(np.corrcoef(x[:, 0], x[:, 1])[0, 1]) if x.shape[1] > 1 else 1.0
    m["start_db"] = float(st[0]) if len(st) else -100
    m["end_db"] = float(st[-1]) if len(st) else -100
    m["dropouts"] = int(np.sum(np.diff((st > -40).astype(int)) == -1))
    return m


def score(cue, m):
    s = 100.0
    s -= 3.0 * max(0.0, abs(m["lufs"] - (-12.0)) - 5.0)
    s -= 300.0 * m["silent_ratio"]
    s -= 8.0 * max(0.0, m["max_silence_s"] - 1.0)
    s -= 2.0 * m["dropouts"]
    s -= min(20.0, m["clip"] / 1000.0)
    s -= 2.0 * max(0.0, m["corr"] - 0.97) * 100
    s -= 3.0 * max(0.0, (88.0 if cue in LOOPING else 70.0) - m["dur"])   # stingers are extended in process()
    if cue in ("battle",):
        s += min(10.0, m["centroid"] / 300.0)          # prefer energy/brightness
        s -= 1.5 * max(0.0, m["lra"] - 8.0)              # steady intensity
    elif cue in ("peace", "menu", "defeat"):
        s -= 1.0 * max(0.0, m["lra"] - 12.0)
        s -= 30.0 * max(0.0, m["low_ratio"] - 0.5)
    elif cue == "tension":
        s -= 1.0 * max(0.0, m["lra"] - 10.0)
    return s


def trim_silence(x, floor=-40.0):
    """Cut leading/trailing blocks quieter than `floor` LUFS (the generator often ends early)."""
    st = short_term(x, 0.4, 0.1)
    on = np.nonzero(st > floor)[0]
    if len(on) == 0:
        return x
    s = int(on[0] * 0.1 * 44100)
    e = min(len(x), int((on[-1] * 0.1 + 0.4) * 44100))
    return x[s:e]


def _frames(m, hop, win):
    """Log-band magnitude frames (40 bands, 60 Hz..10 kHz), unit-normalised, plus frame RMS."""
    n = (len(m) - win) // hop
    idx = np.arange(win)[None, :] + hop * np.arange(n)[:, None]
    spec = np.abs(np.fft.rfft(m[idx] * np.hanning(win), axis=1))
    f = np.fft.rfftfreq(win, 1 / 44100)
    edges = np.geomspace(60, 10000, 41)
    band = np.stack([spec[:, (f >= lo) & (f < hi)].mean(1) for lo, hi in zip(edges[:-1], edges[1:])], 1)
    band = np.log1p(band * 100)
    band -= band.mean(1, keepdims=True)
    band /= np.linalg.norm(band, axis=1, keepdims=True) + 1e-9
    rms = np.sqrt((m[idx] ** 2).mean(1))
    return band, rms


def extend(x, min_dur, xf=1.0):
    """Lengthen a stinger by repeating one section. Splice at the pair of points (b < a) whose
    2 s spectral context is most alike and whose onset envelopes line up, so playback runs to a,
    then jumps back to b with an equal-power crossfade. Adds (a - b) seconds."""
    sr = 44100
    dur = len(x) / sr
    need = min_dur - dur + 1.0
    if need <= 0:
        return x
    m = x.mean(1) if x.ndim == 2 else x
    hop, win = int(0.1 * sr), int(0.4 * sr)
    band, rms = _frames(m, hop, win)
    fps = sr / hop
    loud = rms > 0.5 * np.median(rms)
    ctx = int(1.0 * fps)
    best = (-9.0, 0, 0)
    lo_b, hi_a = int(12 * fps), len(band) - int(18 * fps)
    for b in range(lo_b, hi_a):
        for a in range(b + int(need * fps), min(hi_a, b + int((need + 18) * fps))):
            if not (loud[a] and loud[b]):
                continue
            s = float((band[a - ctx:a + ctx] * band[b - ctx:b + ctx]).sum(1).mean())
            if s > best[0]:
                best = (s, a, b)
    s, a, b = best
    a_s, b_s = a * hop + win // 2, b * hop + win // 2
    # fine alignment: cross-correlate onset envelopes (10 ms hop) within +-250 ms
    env_hop = int(0.01 * sr)
    flux = np.abs(np.diff(np.abs(signal.hilbert(m))[::env_hop]))
    ea, eb = a_s // env_hop, b_s // env_hop
    w = 200
    seg_a = flux[ea - w:ea + w]
    lags = range(-25, 26)
    cc = [float(np.dot(seg_a, flux[eb + k - w:eb + k + w])) for k in lags]
    b_s += lags[int(np.argmax(cc))] * env_hop
    F = int(xf * sr)
    h = F // 2
    t = np.linspace(0, 1, F)[:, None] if x.ndim == 2 else np.linspace(0, 1, F)
    mid = x[a_s - h:a_s - h + F] * np.cos(t * np.pi / 2) + x[b_s - h:b_s - h + F] * np.sin(t * np.pi / 2)
    y = np.concatenate([x[:a_s - h], mid, x[b_s - h + F:]])
    print(f"  extend {dur:.1f}s -> {len(y) / sr:.1f}s: jump {a_s / sr:.1f}s -> {b_s / sr:.1f}s sim={s:.3f}")
    return y


def process(cue, x):
    x = dsp.dc_block(x)
    x = trim_silence(x)
    if cue not in LOOPING:
        x = extend(x, 92.0)
    x = x * dsp.undb(TARGET - dsp.lufs_integrated(x))
    if cue in LOOPING:
        xf = 4.0
        # skip the generator's intro swell so the seam lands in full-texture material
        x = x[int(0.5 * 44100):]
        L = len(x) / 44100 - xf - 0.05
        x = dsp.loopify(x, L, xf)
    else:
        x = dsp.fade(x, 0.02, 3.0)
    return dsp.limiter(x, -1.0)


def main():
    plot = "--plot" in sys.argv
    write = "--write" in sys.argv
    files = sorted(glob.glob(os.path.join(RAW, "*.flac")))
    table = {}
    for p in files:
        name = os.path.splitext(os.path.basename(p))[0]
        cue = name.rsplit("_", 1)[0]
        x = trim_silence(load(p))
        m = metrics(x)
        m["score"] = score(cue, m)
        table[name] = m
        print(f"{name:12s} " + " ".join(f"{k}={v:.2f}" if isinstance(v, float) else f"{k}={v}" for k, v in m.items()), flush=True)
    with open(os.path.join(RAW, "metrics.json"), "w") as f:
        json.dump(table, f, indent=1)
    ranked = {}
    for name, m in table.items():
        ranked.setdefault(name.rsplit("_", 1)[0], []).append(name)
    picks = {}
    for cue, names in ranked.items():
        names.sort(key=lambda nm: -table[nm]["score"])
        keep = [names[0]]
        if cue in ("battle", "peace", "tension") and len(names) > 1 and table[names[1]]["score"] > 45:
            keep.append(names[1])
        picks[cue] = keep
    best = {c: v[0] for c, v in picks.items()}
    print("PICKS", picks)
    if plot:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        names = sorted(table)
        fig, axs = plt.subplots(len(names) // 3, 3, figsize=(15, 2.0 * len(names) // 3))
        for ax, nm in zip(axs.flat, names):
            x = load(os.path.join(RAW, nm + ".flac")).mean(1)
            ax.specgram(x[::2], NFFT=2048, Fs=22050, noverlap=1024, cmap="magma", vmin=-110)
            ax.set_title(f"{nm} s={table[nm]['score']:.0f}", fontsize=8)
            ax.set_ylim(0, 8000)
            ax.tick_params(labelsize=6)
        plt.tight_layout()
        plt.savefig(os.path.join(RAW, "overview.png"), dpi=60)
    if write:
        os.makedirs(OUT, exist_ok=True)
        for old in glob.glob(os.path.join(OUT, "*.ogg")):
            os.remove(old)
        written = {}
        for cue, names in picks.items():
            for r, name in enumerate(names):
                x = process(cue, load(os.path.join(RAW, name + ".flac")))
                dst = os.path.join(OUT, f"{cue}_{r + 1}.ogg")
                dsp.write_ogg(dst, x, quality=0.55)
                written.setdefault(cue, []).append(os.path.basename(dst))
                print("WROTE", dst, f"{len(x) / 44100:.1f}s lufs={dsp.lufs_integrated(x):.1f} from {name}")
        with open(os.path.join(RAW, "picked.json"), "w") as f:
            json.dump({"picks": picks, "written": written, "metrics": {n: table[n] for v in picks.values() for n in v}}, f, indent=1)


if __name__ == "__main__":
    main()
