"""Cut the trailer from the rendered sequences (render.sh) and the edit list (edit.json).

Usage: .venv/Scripts/python.exe assemble.py [--edit edit.json] [--out path.mp4] [--no-encode]

For every sequence in renders/<seq>/: cuts.json (Crusade/cinema/director.gd), frames/NNNNNN.png
(1920x1080, numbered by engine process frame) and audio.avi (Godot Movie Maker; only its PCM track
is used: process frame N <-> samples [N*1600, (N+1)*1600) at 48 kHz, checked against the magenta
sync flash). Builds:
  renders/_cut/NNNNNN.png      the picture, hard links into the sequence frames (black PNG for gaps)
  renders/_cut/sfx.wav         the game sound of the chosen frames, short fades at every cut
  renders/_cut/mix.wav         sfx + score (score/trailer_score.wav, pick_score.py)
  <out>.mp4                    H.264 (libx264 CRF 18, max 24 Mbit/s, yuv420p, BT.709) + AAC 256k, loudness -14 LUFS
  <out>_contact.png            one labelled frame per shot
  <out>_edl.json               the timeline (timecodes per shot)
"""
import json
import os
import shutil
import subprocess
import sys

import imageio_ffmpeg
import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
RENDERS = os.path.join(HERE, "renders")
CUT = os.path.join(RENDERS, "_cut")
FF = imageio_ffmpeg.get_ffmpeg_exe()
SR = 48000
FPS = 30
SPF = SR // FPS
W, H = 1920, 1080
FONT = os.path.join(ROOT, "Crusade", "ui", "fonts", "Cinzel.ttf")


def arg(name, default=None):
    if name in sys.argv:
        return sys.argv[sys.argv.index(name) + 1]
    return default


def load_audio(path):
    cmd = [FF, "-v", "error", "-i", path, "-vn", "-f", "f32le", "-ac", "2", "-ar", str(SR), "-"]
    raw = subprocess.run(cmd, capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype=np.float32).reshape(-1, 2).copy()


def avi_frame(path, k):
    """RGB mean of AVI video frame k (to check the sync flash)."""
    cmd = [FF, "-v", "error", "-i", path, "-vf", "select=eq(n\\,%d),scale=32:18" % k, "-frames:v", "1",
           "-f", "rawvideo", "-pix_fmt", "rgb24", "-"]
    raw = subprocess.run(cmd, capture_output=True).stdout
    if len(raw) < 32 * 18 * 3:
        return None
    return np.frombuffer(raw, dtype=np.uint8).reshape(-1, 3).mean(axis=0)


def is_magenta(c):
    return c is not None and c[0] > 170 and c[2] > 170 and c[1] < 90


def audio_offset(seq_dir, cuts):
    """Samples to add to frame*SPF: 0 when AVI frame N is process frame N (checked on the first flash)."""
    avi = os.path.join(seq_dir, "audio.avi")
    fl = cuts.get("flash", [])
    if not fl or not os.path.exists(avi):
        return 0
    f0 = int(fl[0])
    for d in [0, -1, 1, -2, 2, -3, 3]:
        if f0 + d >= 0 and is_magenta(avi_frame(avi, f0 + d)):
            if d != 0:
                print("  audio: flash found at AVI frame %d (process frame %d): shifting %d frames" % (f0 + d, f0, d))
            return d * SPF
    print("  audio: WARNING sync flash not found in the AVI near frame %d; assuming no offset" % f0)
    return 0


def find_shot(cuts, prefix):
    for s in cuts["shots"]:
        n = s["name"]
        if n == prefix or n.split(" ")[0] == prefix:
            return s
    raise KeyError("shot %s not in %s" % (prefix, cuts.get("seq")))


def db(x):
    return 10 ** (x / 20.0)


def fade_edges(a, n):
    n = min(n, len(a) // 2)
    if n <= 0:
        return a
    r = np.linspace(0, 1, n, dtype=np.float32)[:, None]
    a[:n] *= r
    a[-n:] *= r[::-1]
    return a


def main():
    edit_path = arg("--edit", os.path.join(HERE, "edit.json"))
    with open(edit_path, encoding="utf-8") as fh:
        ed = json.load(fh)
    out = arg("--out", os.path.join(ROOT, ed.get("out", "Release/Trailer/TheLastCrusade_Trailer_draft.mp4")))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    if os.path.isdir(CUT):
        shutil.rmtree(CUT)
    os.makedirs(CUT)
    black = os.path.join(CUT, "_black.png")
    Image.new("RGB", (W, H), (0, 0, 0)).save(black)

    seqs = {}
    audio = {}
    offs = {}
    timeline = []
    k = 0
    sfx_parts = []
    sfx_gain = db(float(ed.get("sfx", {}).get("gain_db", 0.0)))
    for e in ed["edit"]:
        if "black" in e:
            n = int(round(float(e["black"]) * FPS))
            for i in range(n):
                os.link(black, os.path.join(CUT, "%06d.png" % k))
                k += 1
            sfx_parts.append(np.zeros((n * SPF, 2), np.float32))
            timeline.append({"black": e["black"], "t0": round((k - n) / FPS, 2), "frames": n})
            continue
        sq = e["seq"]
        if sq not in seqs:
            d = os.path.join(RENDERS, sq)
            with open(os.path.join(d, "cuts.json"), encoding="utf-8") as fh:
                seqs[sq] = json.load(fh)
            avi = os.path.join(d, "audio.avi")
            audio[sq] = load_audio(avi) if os.path.exists(avi) else None
            offs[sq] = audio_offset(d, seqs[sq])
            print("seq %s: %d shots, audio %s" % (sq, len(seqs[sq]["shots"]),
                                                 "%.1f s" % (len(audio[sq]) / SR) if audio[sq] is not None else "none"))
        cuts = seqs[sq]
        s = find_shot(cuts, e["shot"])
        f_in, f_out = int(s["in"]), int(s["out"])
        if "sync" in e and int(s.get("sync_frame", -1)) >= 0:
            a = int(s["sync_frame"]) + int(round(float(e["sync"]) * FPS))
        else:
            a = f_in + int(round(float(e.get("start", 0.0)) * FPS))
        a = max(a, int(s["first"]))
        b = f_out if "dur" not in e else a + int(round(float(e["dur"]) * FPS)) - 1
        if b > f_out:
            print("  %s %s: wants %d frames past the out-point; shifting the start back" % (sq, s["name"], b - f_out))
            a = max(int(s["first"]), a - (b - f_out))
            b = f_out
        frames_dir = os.path.join(RENDERS, sq, "frames")
        missing = 0
        for f in range(a, b + 1):
            src = os.path.join(frames_dir, "%06d.png" % f)
            if not os.path.exists(src):
                missing += 1
                src = black
            os.link(src, os.path.join(CUT, "%06d.png" % k))
            k += 1
        n = b - a + 1
        if missing:
            print("  WARNING %s %s: %d frames missing" % (sq, s["name"], missing))
        # its sound
        au = audio[sq]
        g = sfx_gain * db(float(e.get("sfx_db", s.get("sfx_db", 0.0))))
        if au is not None:
            s0 = a * SPF + offs[sq]
            seg = np.zeros((n * SPF, 2), np.float32)
            src = au[max(0, s0): max(0, s0) + n * SPF]
            seg[: len(src)] = src
            sfx_parts.append(fade_edges(seg * g, int(SR * 0.012)))
        else:
            sfx_parts.append(np.zeros((n * SPF, 2), np.float32))
        timeline.append({"seq": sq, "shot": s["name"], "t0": round((k - n) / FPS, 2), "dur": round(n / FPS, 2),
                         "src": [a, b], "sync": s.get("sync_frame", -1), "mid": k - n + n // 2})
        print("%6.2fs  %-34s %5.2fs  [%d..%d]" % ((k - n) / FPS, s["name"], n / FPS, a, b))
    total = k
    print("TOTAL %d frames = %.2f s" % (total, total / FPS))

    # --- sound -----------------------------------------------------------------
    sfx = np.concatenate(sfx_parts) if sfx_parts else np.zeros((total * SPF, 2), np.float32)
    mix = sfx.copy()
    mu = ed.get("music", {})
    mpath = os.path.join(HERE, mu.get("file", "score/trailer_score.wav"))
    if os.path.exists(mpath):
        m = load_audio(mpath)
        st = int(float(mu.get("start", 0.0)) * SR)
        m = m[st: st + len(mix)]
        if len(m) < len(mix):
            m = np.concatenate([m, np.zeros((len(mix) - len(m), 2), np.float32)])
        env = np.ones(len(m), np.float32)
        fi = int(float(mu.get("fade_in", 0.5)) * SR)
        fo = int(float(mu.get("fade_out", 3.0)) * SR)
        if fi > 0:
            env[:fi] = np.linspace(0, 1, fi)
        # fade out ending at film time "end" (the cue's own last bar), else at the end of the film
        i_end = min(len(env), int(float(mu["end"]) * SR)) if "end" in mu else len(env)
        env[i_end:] = 0.0
        if fo > 0:
            a0 = max(0, i_end - fo)
            env[a0:i_end] = np.minimum(env[a0:i_end], np.linspace(1, 0, i_end - a0))
        # ducks: [[t0, t1, db], ...] with 0.4 s ramps (e.g. under a slow-motion impact)
        rp = int(0.4 * SR)
        for d0, d1, dd in mu.get("duck", []):
            i0, i1 = int(d0 * SR), min(len(env), int(d1 * SR))
            g = np.ones(len(env), np.float32)
            g[i0:i1] = db(dd)
            a = max(0, i0 - rp)
            g[a:i0] = np.linspace(1, db(dd), i0 - a)
            b = min(len(env), i1 + rp)
            g[i1:b] = np.linspace(db(dd), 1, b - i1)
            env *= g
        mix += m * env[:, None] * db(float(mu.get("gain_db", 0.0)))
    else:
        print("no score at", mpath)
    peak = float(np.abs(mix).max()) if len(mix) else 0.0
    if peak > 0.98:
        mix *= 0.98 / peak
    import wave
    for name, data in [("sfx.wav", sfx), ("mix.wav", mix)]:
        pcm = (np.clip(data, -1, 1) * 32767).astype("<i2")
        with wave.open(os.path.join(CUT, name), "wb") as w:
            w.setnchannels(2)
            w.setsampwidth(2)
            w.setframerate(SR)
            w.writeframes(pcm.tobytes())

    # --- contact sheet + EDL -------------------------------------------------------
    stem = os.path.splitext(out)[0]
    shots = [t for t in timeline if "shot" in t]
    cols, tw = 6, 320
    th = tw * 9 // 16
    rows = (len(shots) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * tw, rows * (th + 22)), (12, 12, 12))
    dr = ImageDraw.Draw(sheet)
    try:
        font = ImageFont.truetype(FONT, 13)
    except OSError:
        font = ImageFont.load_default()
    for i, t in enumerate(shots):
        im = Image.open(os.path.join(CUT, "%06d.png" % t["mid"])).convert("RGB").resize((tw, th), Image.LANCZOS)
        x, y = (i % cols) * tw, (i // cols) * (th + 22)
        sheet.paste(im, (x, y))
        dr.text((x + 4, y + th + 3), "%05.1f  %s" % (t["t0"], t["shot"]), fill=(214, 186, 120), font=font)
    sheet.save(stem + "_contact.png")
    with open(stem + "_edl.json", "w", encoding="utf-8") as fh:
        json.dump({"frames": total, "seconds": round(total / FPS, 2), "timeline": timeline}, fh, indent=1)
    print("contact sheet ->", stem + "_contact.png")

    if "--no-encode" in sys.argv:
        return
    # --- encode -------------------------------------------------------------------
    cmd = [FF, "-y", "-v", "warning", "-stats",
           "-framerate", str(FPS), "-i", os.path.join(CUT, "%06d.png"),
           "-i", os.path.join(CUT, "mix.wav"),
           "-map", "0:v", "-map", "1:a",
           "-vf", "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p",
           "-c:v", "libx264", "-preset", "slow", "-crf", "18", "-maxrate", "24M", "-bufsize", "48M", "-tune", "film",
           "-x264-params", "colorprim=bt709:transfer=bt709:colormatrix=bt709",
           "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-color_range", "tv",
           "-af", "loudnorm=I=-14:TP=-1.5:LRA=11",
           "-c:a", "aac", "-b:a", "256k", "-ar", str(SR),
           "-shortest", "-movflags", "+faststart", out]
    r = subprocess.run(cmd)
    if r.returncode != 0:
        print("ENCODE FAILED (%d); the picture is in %s and the sound in mix.wav" % (r.returncode, CUT))
        sys.exit(1)
    print("DONE ->", out)


if __name__ == "__main__":
    main()
