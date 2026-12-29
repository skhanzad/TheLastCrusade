"""Find staging sites in a cinema terrain dump: field (valley host + ridge host) and citadel (flat hilltop + approach)."""
import json, sys, math
import numpy as np

stem = sys.argv[1]
meta = json.load(open(stem + ".json"))
n, cell, half = meta["n"], meta["cell"], meta["half"]
h = np.fromfile(stem + ".f32", dtype=np.float32).reshape(n, n)
w = np.fromfile(stem + "_w.f32", dtype=np.float32).reshape(n, n)

def H(x, z):
    i = int(np.clip((x + half) / cell, 0, n - 1)); j = int(np.clip((z + half) / cell, 0, n - 1))
    return float(h[j, i])

def W(x, z):
    i = int(np.clip((x + half) / cell, 0, n - 1)); j = int(np.clip((z + half) / cell, 0, n - 1))
    return float(w[j, i])

def disc(x, z, r, step=8.0):
    out = []
    for dx in np.arange(-r, r + 0.1, step):
        for dz in np.arange(-r, r + 0.1, step):
            if dx * dx + dz * dz <= r * r:
                out.append((x + dx, z + dz))
    return out

def flat_score(x, z, r):
    pts = disc(x, z, r, 12.0)
    hs = np.array([H(a, b) for a, b in pts])
    wet = sum(1 for a, b in pts if W(a, b) > 0.02)
    return hs.max() - hs.min(), wet

slots = meta["slots"]
def near_slot(x, z, d=260):
    return any(math.hypot(x - a, z - b) < d for a, b in slots)

lim = half - 140
res_f = []
for x in np.arange(-lim, lim, 32.0):
    for z in np.arange(-lim, lim, 32.0):
        if near_slot(x, z):
            continue
        rng_a, wet_a = flat_score(x, z, 60)
        if rng_a > 4.0 or wet_a:
            continue
        ha = H(x, z)
        for ang in range(0, 360, 15):
            a = math.radians(ang)
            for d in (260, 300, 340):
                bx, bz = x + math.sin(a) * d, z + math.cos(a) * d
                if abs(bx) > lim or abs(bz) > lim or near_slot(bx, bz):
                    continue
                hb = H(bx, bz)
                rise = hb - ha
                if rise < 12 or rise > 40:
                    continue
                behind = H(bx + math.sin(a) * 60, bz + math.cos(a) * 60)
                if behind > hb + 4:
                    continue
                # crest width along the ridge (perpendicular) should be fairly level
                px, pz = math.cos(a), -math.sin(a)
                side = [H(bx + px * s, bz + pz * s) for s in (-90, -45, 45, 90)]
                if max(abs(v - hb) for v in side) > 8:
                    continue
                path = [(x + math.sin(a) * t, z + math.cos(a) * t) for t in np.arange(0, d, 12)]
                if any(W(p, q) > 0.02 for p, q in path):
                    continue
                # clash ground: first 55 % of the path gentle
                prof = [H(p, q) for p, q in path[: int(len(path) * 0.55)]]
                gentle = max(prof) - min(prof)
                sc = -rng_a * 2 - gentle * 1.5 - abs(rise - 22) * 0.6 - max(0, behind - hb) * 2
                res_f.append((sc, round(x), round(z), ang, d, round(rise, 1), round(gentle, 1), round(rng_a, 1)))
res_f.sort(reverse=True)
print("FIELD (score, ax, az, ang, dist, rise, clash_relief, flat):")
seen = []
for r in res_f:
    if any(math.hypot(r[1] - s[1], r[2] - s[2]) < 150 for s in seen):
        continue
    seen.append(r)
    print("  ", r)
    if len(seen) >= 8:
        break

res_c = []
for x in np.arange(-lim, lim, 24.0):
    for z in np.arange(-lim, lim, 24.0):
        if near_slot(x, z, 300):
            continue
        rng_c, wet_c = flat_score(x, z, 58)
        if rng_c > 7.0 or wet_c:
            continue
        hc = H(x, z)
        for ang in range(0, 360, 30):
            a = math.radians(ang)
            ax, az = x + math.sin(a) * 220, z + math.cos(a) * 220
            if abs(ax) > lim or abs(az) > lim:
                continue
            rng_ap, wet_ap = flat_score(ax, az, 70)
            if wet_ap or rng_ap > 9:
                continue
            ring = [H(x + math.sin(a + o) * 130, z + math.cos(a + o) * 130) for o in (-0.5, 0, 0.5)]
            lift = hc - np.mean(ring)
            if lift < 5:
                continue
            sc = lift * 1.2 - rng_c * 1.5 - rng_ap * 0.8
            res_c.append((round(sc, 1), round(x), round(z), ang, round(lift, 1), round(rng_c, 1), round(rng_ap, 1)))
res_c.sort(reverse=True)
print("CITADEL (score, cx, cz, approach_ang, lift, flat_top, flat_approach):")
seen = []
for r in res_c:
    if any(math.hypot(r[1] - s[1], r[2] - s[2]) < 150 for s in seen):
        continue
    seen.append(r)
    print("  ", r)
    if len(seen) >= 8:
        break
