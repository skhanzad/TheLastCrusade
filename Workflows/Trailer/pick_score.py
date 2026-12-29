"""Rank the generated trailer score candidates against the film's loudness arc.

Usage: .venv/Scripts/python.exe pick_score.py [--pick K]
Reads score/raw/trailer_<k>.flac (gen_score.py), decodes them with the imageio-ffmpeg binary,
measures a 1-second RMS envelope (dB) and correlates it with the target arc below
(quiet dawn -> build -> full battle -> dusk dip -> siege climax -> outro). Writes
score/ranking.json and copies the best (or --pick K) to score/trailer_score.wav (48 kHz stereo).
"""
import json
import os
import subprocess
import sys

import imageio_ffmpeg
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
RAW = os.path.join(HERE, "score", "raw")
FF = imageio_ffmpeg.get_ffmpeg_exe()
SR = 48000

# (time s, relative level 0..1): the cut's acts (see edit.json)
ARC = [(0, 0.25), (17, 0.3), (19, 0.7), (48, 0.9), (60, 0.95), (63, 0.55), (74, 0.6), (78, 0.95), (108, 1.0),
       (112, 0.5), (124, 0.2)]


def decode(path):
    cmd = [FF, "-v", "error", "-i", path, "-f", "f32le", "-ac", "2", "-ar", str(SR), "-"]
    raw = subprocess.run(cmd, capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype=np.float32).reshape(-1, 2)


def envelope(a):
    n = len(a) // SR
    m = a[: n * SR].reshape(n, SR, 2)
    rms = np.sqrt((m.astype(np.float64) ** 2).mean(axis=(1, 2)) + 1e-12)
    return 20 * np.log10(rms)


def target(n):
    t = np.arange(n) + 0.5
    xs = [p[0] for p in ARC]
    ys = [p[1] for p in ARC]
    return np.interp(t, xs, ys)


def score(env):
    tg = target(len(env))
    e = (env - env.mean()) / (env.std() + 1e-6)
    g = (tg - tg.mean()) / (tg.std() + 1e-6)
    corr = float((e * g).mean())
    dyn = float(np.percentile(env, 95) - np.percentile(env, 10))
    # dead air or a hard stop mid-cue are bad
    silent = int((env < env.max() - 40).sum())
    tail = float(env[-3:].mean() - env.max())
    return corr, dyn, silent, tail


def main():
    pick = None
    if "--pick" in sys.argv:
        pick = int(sys.argv[sys.argv.index("--pick") + 1])
    rows = []
    for f in sorted(os.listdir(RAW)):
        if not f.endswith(".flac"):
            continue
        k = int(f.split("_")[1].split(".")[0])
        a = decode(os.path.join(RAW, f))
        env = envelope(a)
        corr, dyn, silent, tail = score(env)
        total = corr + min(dyn, 24) / 60.0 - silent * 0.03
        rows.append({"k": k, "file": f, "dur": round(len(a) / SR, 1), "corr": round(corr, 3), "dyn_db": round(dyn, 1),
                     "silent_s": silent, "tail_db": round(tail, 1), "score": round(total, 3),
                     "env": [round(float(x), 1) for x in env]})
    rows.sort(key=lambda r: -r["score"])
    for r in rows:
        print("trailer_%d  score %.3f  corr %.3f  dyn %.1f dB  silent %d s  tail %.1f dB  dur %.1f" % (
            r["k"], r["score"], r["corr"], r["dyn_db"], r["silent_s"], r["tail_db"], r["dur"]))
    best = pick if pick is not None else rows[0]["k"]
    with open(os.path.join(HERE, "score", "ranking.json"), "w", encoding="utf-8") as fh:
        json.dump({"picked": best, "arc": ARC, "rows": rows}, fh, indent=1)
    src = os.path.join(RAW, "trailer_%d.flac" % best)
    dst = os.path.join(HERE, "score", "trailer_score.wav")
    subprocess.run([FF, "-y", "-v", "error", "-i", src, "-ac", "2", "-ar", str(SR), "-c:a", "pcm_s16le", dst], check=True)
    print("PICKED trailer_%d -> %s" % (best, dst))


if __name__ == "__main__":
    main()
