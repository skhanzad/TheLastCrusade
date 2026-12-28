"""Render every sound bank, normalise, write WAV/OGG and assets/audio/banks.json.

Usage:
  python make_banks.py                 # everything (parallel)
  python make_banks.py sword_clash ... # only these banks (manifest is merged)
  python make_banks.py --sheet         # also render a spectrogram contact sheet per bank
One-shots: 44.1 kHz 16-bit mono WAV, DC-blocked, trimmed, normalised to max momentary loudness
(BS.1770) per category, peak-limited to -1 dBFS. Loops: Vorbis OGG, seamless crossfaded,
normalised by integrated loudness.
"""
import json
import os
import sys
import time
import zlib
from concurrent.futures import ProcessPoolExecutor, as_completed

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import dsp  # noqa: E402

ASSETS = r"d:/myGame/TheLastCrusade/Crusade/assets/audio"
SHEETS = os.path.normpath(os.path.join(HERE, "..", "raw", "sheets"))

#            n  target  vol  pvar  maxc  minint prio unit  maxd   bus
def B(fn, n, target, vol=0.0, pvar=0.08, maxc=6, minint=0.05, prio=50, unit=12.0, maxd=300.0, bus="SFX",
      kind="3d", loop=False, positional=True, stereo=False, layers=False):
    return dict(fn=fn, n=n, target=target, volume_db=vol, pitch_var=pvar, max_concurrent=maxc, min_interval=minint,
                priority=prio, unit_size=unit, max_distance=maxd, bus=bus, kind=kind, loop=loop, positional=positional,
                stereo=stereo, layers=layers)


def registry():
    import banks_combat as c
    import banks_world as w
    L = dict(kind="loop", loop=True)
    return {
        # --- melee ---------------------------------------------------------
        "sword_clash": B(c.b_sword_clash, 12, -12, -2, 0.10, 10, 0.035, 40, 12, 260),
        "parry": B(c.b_parry, 8, -12, -2, 0.10, 6, 0.05, 40, 12, 240),
        "sword_hit": B(c.b_sword_hit, 8, -12, -1, 0.10, 10, 0.03, 45, 12, 240),
        "axe_hit": B(c.b_axe_hit, 6, -12, 0, 0.10, 6, 0.05, 45, 12, 240),
        "spear_stab": B(c.b_spear_stab, 6, -12, -1, 0.10, 6, 0.05, 45, 12, 240),
        "blunt_hit": B(c.b_blunt_hit, 6, -12, 0, 0.10, 6, 0.05, 45, 12, 240),
        "shield_block": B(c.b_shield_block, 8, -12, -1, 0.10, 8, 0.035, 40, 12, 240),
        # --- archery -------------------------------------------------------
        "arrow_loose": B(c.b_arrow_loose, 6, -14, -3, 0.08, 6, 0.05, 30, 8, 200),
        "arrow_volley": B(c.b_arrow_volley, 5, -12, 0, 0.06, 4, 0.25, 60, 30, 700),
        "arrow_whiz": B(c.b_arrow_whiz, 6, -14, -2, 0.12, 4, 0.08, 55, 6, 60),
        "arrow_hit_flesh": B(c.b_arrow_hit_flesh, 10, -13, -2, 0.12, 8, 0.03, 40, 10, 200),
        "arrow_hit_shield": B(c.b_arrow_hit_shield, 6, -13, -3, 0.10, 6, 0.04, 30, 10, 200),
        "arrow_hit_ground": B(c.b_arrow_hit_ground, 6, -14, -6, 0.12, 6, 0.04, 20, 8, 160),
        # --- gore ----------------------------------------------------------
        "bone_crunch": B(c.b_bone_crunch, 6, -13, -2, 0.10, 4, 0.08, 45, 10, 200),
        "gore_splat": B(c.b_gore_splat, 8, -13, -2, 0.10, 6, 0.05, 45, 10, 200),
        "decapitate": B(c.b_decapitate, 5, -12, 0, 0.06, 3, 0.20, 70, 14, 260),
        "body_fall": B(c.b_body_fall, 5, -13, -4, 0.10, 6, 0.06, 25, 10, 200),
        # --- voices --------------------------------------------------------
        "scream_death": B(c.b_scream_death, 12, -14, 0, 0.08, 6, 0.08, 60, 14, 320, bus="Voice"),
        "scream_pain": B(c.b_scream_pain, 12, -14, -2, 0.10, 8, 0.05, 50, 14, 300, bus="Voice"),
        "grunt": B(c.b_grunt, 8, -15, -4, 0.12, 8, 0.04, 30, 8, 150, bus="Voice"),
        "war_cry_crusader": B(c.b_war_cry_crusader, 4, -12, 0, 0.04, 3, 1.0, 85, 40, 900, bus="Voice"),
        "war_cry_sultanate": B(c.b_war_cry_sultanate, 4, -12, 0, 0.04, 3, 1.0, 85, 40, 900, bus="Voice"),
        "crowd_panic": B(c.b_crowd_panic, 3, -13, -2, 0.05, 2, 1.0, 70, 30, 700, bus="Voice"),
        "crowd_cheer": B(c.b_crowd_cheer, 3, -12, 0, 0.04, 2, 2.0, 80, 40, 900, bus="Voice"),
        # --- mounts --------------------------------------------------------
        "horse_gallop": B(c.b_horse_gallop, 5, -14, -4, 0.08, 6, 0.2, 35, 14, 300),
        "horse_neigh": B(c.b_horse_neigh, 5, -14, -3, 0.08, 4, 0.4, 45, 18, 400),
        "horse_scream": B(c.b_horse_scream, 5, -13, -1, 0.08, 4, 0.3, 60, 18, 400),
        "horse_snort": B(c.b_horse_snort, 4, -16, -6, 0.10, 4, 0.3, 20, 8, 120),
        "camel_grunt": B(c.b_camel_grunt, 5, -14, -3, 0.08, 4, 0.4, 45, 16, 350),
        "charge_impact": B(c.b_charge_impact, 5, -11, 0, 0.05, 4, 0.3, 90, 40, 1000),
        "trample": B(c.b_trample, 5, -13, -2, 0.10, 4, 0.1, 50, 12, 250),
        "cavalry_gallop": B(w.b_cavalry_gallop, 3, -20, 0, 0.04, 4, 0.0, 60, 30, 700, **L),
        # --- siege & destruction ---------------------------------------------
        "trebuchet_release": B(w.b_trebuchet_release, 4, -11, 0, 0.04, 4, 0.2, 80, 40, 1100),
        "ballista_fire": B(w.b_ballista_fire, 4, -12, -1, 0.05, 4, 0.15, 70, 25, 800),
        "mangonel_release": B(w.b_mangonel_release, 4, -11, 0, 0.05, 4, 0.2, 75, 30, 900),
        "boulder_impact": B(w.b_boulder_impact, 6, -10, 0, 0.06, 6, 0.08, 85, 45, 1200),
        "boulder_roll": B(w.b_boulder_roll, 4, -14, -3, 0.06, 3, 0.3, 50, 20, 500),
        "wood_crash": B(w.b_wood_crash, 5, -11, 0, 0.06, 4, 0.15, 75, 30, 900),
        "stone_crash": B(w.b_stone_crash, 5, -11, 0, 0.06, 4, 0.15, 75, 30, 900),
        "building_collapse": B(w.b_building_collapse, 4, -10, 0, 0.04, 3, 0.5, 95, 60, 1400),
        "ram_hit": B(w.b_ram_hit, 5, -11, 0, 0.04, 3, 0.3, 80, 35, 1000),
        "gate_break": B(w.b_gate_break, 3, -10, 0, 0.03, 2, 1.0, 95, 60, 1400),
        "fire_loop": B(w.b_fire_loop, 3, -20, 0, 0.0, 12, 0.0, 40, 14, 300, **L),
        "fire_ignite": B(w.b_fire_ignite, 4, -12, -2, 0.06, 4, 0.3, 60, 20, 500),
        "fire_whoosh": B(w.b_fire_whoosh, 4, -13, -3, 0.08, 4, 0.1, 50, 16, 400),
        # --- signals -------------------------------------------------------
        "horn_crusader": B(w.b_horn_crusader, 4, -12, 0, 0.02, 2, 1.5, 90, 80, 2500),
        "horn_sultanate": B(w.b_horn_sultanate, 4, -12, 0, 0.02, 2, 1.5, 90, 80, 2500),
        "drums": B(w.b_drums, 5, -12, -2, 0.02, 2, 2.0, 80, 60, 2000),
        "bell": B(w.b_bell, 3, -13, -2, 0.0, 1, 3.0, 70, 80, 2500),
        # --- UI ------------------------------------------------------------
        "ui_click": B(w.b_ui_click, 4, -18, 0, 0.05, 4, 0.03, 100, bus="UI", kind="ui", positional=False),
        "ui_select": B(w.b_ui_select, 4, -18, 0, 0.05, 4, 0.03, 100, bus="UI", kind="ui", positional=False),
        "ui_build": B(w.b_ui_build, 3, -17, 0, 0.04, 3, 0.05, 100, bus="UI", kind="ui", positional=False),
        "ui_train": B(w.b_ui_train, 3, -16, 0, 0.03, 3, 0.1, 100, bus="UI", kind="ui", positional=False),
        "ui_error": B(w.b_ui_error, 3, -17, 0, 0.03, 2, 0.15, 100, bus="UI", kind="ui", positional=False),
        # --- economy -------------------------------------------------------
        "chop_wood": B(w.b_chop_wood, 5, -15, -4, 0.10, 6, 0.1, 20, 8, 160),
        "mine_stone": B(w.b_mine_stone, 5, -15, -4, 0.10, 6, 0.1, 20, 8, 160),
        "farm_work": B(w.b_farm_work, 4, -16, -6, 0.10, 6, 0.1, 15, 6, 120),
        "build_hammer": B(w.b_build_hammer, 6, -15, -4, 0.12, 8, 0.06, 20, 8, 160),
        "footsteps_march": B(w.b_footsteps_march, 4, -20, -4, 0.04, 6, 0.0, 30, 12, 250, **L),
        # --- ambience ------------------------------------------------------
        "ambient_wind": B(w.b_ambient_wind, 3, -22, 0, 0.0, 3, 0.0, 10, bus="Ambience", positional=False, stereo=True, **L),
        "ambient_birds": B(w.b_ambient_birds, 3, -24, 0, 0.0, 3, 0.0, 10, bus="Ambience", positional=False, stereo=True, **L),
        "ambient_village": B(w.b_ambient_village, 3, -21, 0, 0.0, 4, 0.0, 20, 25, 400, bus="Ambience", **L),
        "ambient_battle": B(w.b_ambient_battle, 3, -18, 0, 0.0, 3, 0.0, 10, bus="Ambience", positional=False, stereo=True, layers=True, **L),
        "melee_din": B(w.b_melee_din, 3, -18, 0, 0.0, 4, 0.0, 60, 30, 900, bus="Ambience", **L),
        "water_river": B(w.b_water_river, 3, -21, 0, 0.0, 4, 0.0, 20, 20, 300, bus="Ambience", **L),
        "vultures": B(w.b_vultures, 5, -15, -4, 0.10, 3, 1.0, 30, 20, 400, bus="Ambience"),
        "sheep_goat": B(w.b_sheep_goat, 6, -16, -6, 0.12, 4, 0.5, 15, 10, 200, bus="Ambience"),
        "splash": B(w.b_splash, 4, -14, -4, 0.10, 4, 0.06, 25, 10, 200),
        "heartbeat": B(c.b_heartbeat, 3, -18, 0, 0.0, 1, 0.0, 100, bus="Voice", positional=False, **L),
    }


def render(bank, i):
    reg = registry()
    m = reg[bank]
    seed = zlib.crc32(bank.encode()) + 7919 * i
    rng = np.random.default_rng(seed)
    t0 = time.time()
    x = m["fn"](rng, i)
    x = np.asarray(x, dtype=np.float64)
    if not np.all(np.isfinite(x)):
        raise RuntimeError(f"{bank}_{i}: non-finite samples")
    x = dsp.dc_block(x)
    if m["loop"]:
        x = dsp.normalize(x, m["target"], "integrated", ceiling_db=-1.0, max_reduction_db=8.0)
        rel = f"loops/{bank}_{i + 1:02d}.ogg"
        dsp.write_ogg(os.path.join(ASSETS, rel), x, quality=0.55)
    else:
        if x.ndim > 1:
            x = x.mean(1)
        x = dsp.trim(x)
        x = dsp.normalize(x, m["target"], "momentary", max_reduction_db=9.0)
        x = dsp.fade(x, 0.0, 0.004)
        rel = f"sfx/{bank}_{i + 1:02d}.wav"
        dsp.write_wav(os.path.join(ASSETS, rel), x)
    info = dict(file=rel, dur=round(len(x) / dsp.SR, 3), peak_db=round(float(dsp.db(np.max(np.abs(x)))), 2),
                lufs_m=round(dsp.lufs_max_momentary(x), 2), lufs_i=round(dsp.lufs_integrated(x), 2),
                secs=round(time.time() - t0, 1))
    return bank, i, info, (x if x.ndim == 1 else x.mean(1))


def sheet(bank, items):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    k = len(items)
    cols = 4
    rows = (k + cols - 1) // cols
    fig, axs = plt.subplots(rows, cols, figsize=(16, 2.2 * rows), squeeze=False)
    for ax in axs.flat:
        ax.axis("off")
    for ax, (i, x) in zip(axs.flat, sorted(items, key=lambda a: a[0])):
        ax.axis("on")
        ax.specgram(x, NFFT=1024, Fs=dsp.SR, noverlap=768, cmap="magma", vmin=-115)
        ax.set_ylim(0, 14000)
        ax.set_title(f"{bank}_{i + 1:02d}", fontsize=8)
        ax.tick_params(labelsize=6)
    plt.tight_layout()
    plt.savefig(os.path.join(SHEETS, f"{bank}.png"), dpi=55)
    plt.close(fig)


def music_entries():
    md = os.path.join(ASSETS, "music")
    out = {}
    if not os.path.isdir(md):
        return out
    for f in sorted(os.listdir(md)):
        if f.endswith(".ogg"):
            state = f.rsplit("_", 1)[0]
            e = out.setdefault(f"music_{state}", dict(files=[], volume_db=0.0, pitch_var=0.0, max_concurrent=1,
                                                       min_interval=0.0, priority=100, kind="music", bus="Music",
                                                       loop=state in ("menu", "peace", "tension", "battle")))
            e["files"].append(f"music/{f}")
    return out


def write_banks_data(manifest):
    """GDScript copy of the manifest (export-safe: .json is not exported by default)."""
    path = r"d:/myGame/TheLastCrusade/Crusade/audio/banks_data.gd"
    slim = {k: {kk: vv for kk, vv in v.items() if kk != "durations"} for k, v in manifest.items()}
    body = json.dumps(slim, indent="\t")
    with open(path + ".tmp", "w", newline="\n") as f:
        f.write("extends RefCounted\n## GENERATED by Workflows/Audio/gen/make_banks.py - do not edit.\n"
                "## Fallback copy of res://assets/audio/banks.json (used when the json is absent, e.g. exports).\n\n"
                "const BANKS := " + body + "\n")
    os.replace(path + ".tmp", path)


def main():
    want = [a for a in sys.argv[1:] if not a.startswith("--")]
    do_sheet = "--sheet" in sys.argv
    reg = registry()
    banks = want or list(reg)
    for d in ("sfx", "loops"):
        os.makedirs(os.path.join(ASSETS, d), exist_ok=True)
    os.makedirs(SHEETS, exist_ok=True)
    man_path = os.path.join(ASSETS, "banks.json")
    manifest = {}
    if os.path.exists(man_path) and want:
        manifest = json.load(open(man_path))
    results = {}
    jobs = [(b, i) for b in banks for i in range(reg[b]["n"])]
    t0 = time.time()
    with ProcessPoolExecutor(max_workers=min(28, os.cpu_count() or 4)) as ex:
        futs = {ex.submit(render, b, i): (b, i) for b, i in jobs}
        for f in as_completed(futs):
            b, i = futs[f]
            try:
                b, i, info, x = f.result()
            except Exception as e:  # noqa: BLE001
                print("FAIL", b, i, repr(e), flush=True)
                continue
            results.setdefault(b, []).append((i, info, x))
            print(f"ok {b}_{i + 1:02d} {info['dur']:.2f}s pk={info['peak_db']} M={info['lufs_m']} ({info['secs']}s)", flush=True)
    qa = {}
    for b in banks:
        m = reg[b]
        items = sorted(results.get(b, []), key=lambda a: a[0])
        if not items:
            continue
        # remove stale variation files beyond n
        for d, ext in (("sfx", ".wav"), ("loops", ".ogg")):
            for k in range(m["n"] + 1, 40):
                p = os.path.join(ASSETS, d, f"{b}_{k:02d}{ext}")
                if os.path.exists(p):
                    os.remove(p)
        entry = {k: m[k] for k in ("volume_db", "pitch_var", "max_concurrent", "min_interval", "priority", "kind",
                                  "bus", "unit_size", "max_distance", "loop", "positional", "layers")}
        entry["files"] = [info["file"] for _, info, _ in items]
        entry["durations"] = [info["dur"] for _, info, _ in items]
        manifest[b] = entry
        qa[b] = [info for _, info, _ in items]
        if do_sheet:
            sheet(b, [(i, x) for i, _, x in items])
    for k, v in music_entries().items():
        manifest[k] = v
    manifest = {k: manifest[k] for k in sorted(manifest)}
    with open(man_path, "w") as f:
        json.dump(manifest, f, indent=1)
    write_banks_data(manifest)
    with open(os.path.join(HERE, "..", "raw", "qa.json"), "w") as f:
        json.dump(qa, f, indent=1)
    print(f"DONE {len(jobs)} renders in {time.time() - t0:.0f}s; manifest {len(manifest)} banks")


if __name__ == "__main__":
    main()
