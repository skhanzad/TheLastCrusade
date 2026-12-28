"""Procedural textures for the FX module (blood, scorch, noise, smoke, screen blood).

Run:  python fx/tools/gen_textures.py   (from the project root), then tools/import.sh.
Outputs fx/textures/*.png. Deterministic (fixed seeds).

Channel conventions (the shaders depend on them):
  blood_atlas.png   4x4 cells. R = coverage mask, G = thickness (height), B = fine detail noise,
                    A = 1. Cells 0-3 pools, 4-9 impact spatter, 10-12 smears/streaks, 13-15 drips.
  scorch_atlas.png  2x2 cells. R = mask, G = height (crater rim/bowl, 0.5 = flat), B = char amount.
  noise.png         tileable RGBA: R fbm value noise, G worley (cells), B fbm (other seed), A turbulence.
  smoke_atlas.png   4x4 cells of billowy puffs. R = density, G/B = pseudo normal xy (0.5 neutral), A = density.
  screen_blood.png  1024x576 splatter around the edges + drips. R = mask, G = thickness, B = drip id.
"""
import os
import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "textures")
os.makedirs(OUT, exist_ok=True)


def save(name, arr):
    arr = np.clip(arr, 0.0, 1.0)
    img = Image.fromarray((arr * 255.0 + 0.5).astype(np.uint8), "RGBA" if arr.shape[2] == 4 else "RGB")
    img.save(os.path.join(OUT, name), optimize=True)
    print("wrote", name, arr.shape)


def periodic_noise(n, beta, rng):
    """Tileable fractal noise via spectral synthesis (power ~ 1/f^beta)."""
    f = np.fft.fftfreq(n)
    fx, fy = np.meshgrid(f, f)
    k = np.sqrt(fx * fx + fy * fy)
    k[0, 0] = 1.0
    amp = 1.0 / k ** (beta * 0.5)
    amp[0, 0] = 0.0
    phase = rng.uniform(0, 2 * np.pi, (n, n))
    spec = amp * np.exp(1j * phase)
    img = np.real(np.fft.ifft2(spec))
    img -= img.min()
    img /= img.max()
    return img


def worley(n, cells, rng):
    pts = rng.uniform(0, n, (cells, 2))
    y, x = np.mgrid[0:n, 0:n].astype(np.float32)
    d = np.full((n, n), 1e9, np.float32)
    for px, py in pts:
        dx = np.abs(x - px)
        dy = np.abs(y - py)
        dx = np.minimum(dx, n - dx)
        dy = np.minimum(dy, n - dy)
        d = np.minimum(d, np.sqrt(dx * dx + dy * dy))
    d /= d.max()
    return d


def blur(a, r):
    """Cheap separable box blur (3 passes ~ gaussian)."""
    if r < 1:
        return a
    out = a.copy()
    for _ in range(3):
        for axis in (0, 1):
            c = np.cumsum(np.pad(out, [(r + 1, r) if i == axis else (0, 0) for i in range(2)], mode="edge"), axis=axis)
            if axis == 0:
                out = (c[2 * r + 1:, :] - c[:-2 * r - 1, :]) / (2 * r + 1)
            else:
                out = (c[:, 2 * r + 1:] - c[:, :-2 * r - 1]) / (2 * r + 1)
    return out


def smoothstep(e0, e1, x):
    den = e1 - e0
    den = np.where(np.abs(den) < 1e-6, 1e-6, den)
    t = np.clip((x - e0) / den, 0, 1)
    return t * t * (3 - 2 * t)


# ---------------------------------------------------------------------------
rng = np.random.default_rng(1187)
N = 256

# ---- noise.png -------------------------------------------------------------
n_fbm = periodic_noise(N, 2.2, rng)
n_wor = worley(N, 48, rng)
n_fbm2 = periodic_noise(N, 1.8, rng)
n_turb = np.abs(periodic_noise(N, 2.0, rng) * 2 - 1)
n_turb = 1 - n_turb
save("noise.png", np.dstack([n_fbm, n_wor, n_fbm2, n_turb]))

# ---- blood atlas -----------------------------------------------------------
C = 512  # cell
G = 4
atlas = np.zeros((C * G, C * G, 4), np.float32)
yy, xx = np.mgrid[0:C, 0:C].astype(np.float32)
u = (xx + 0.5) / C * 2 - 1  # -1..1
v = (yy + 0.5) / C * 2 - 1
detail_src = periodic_noise(C, 1.2, rng)


def edge_noise(seed_rng, scale=1.0):
    nn = periodic_noise(C, 2.6, seed_rng)
    return (nn - 0.5) * scale


def metaballs(balls):
    f = np.zeros((C, C), np.float32)
    for (bx, by, br) in balls:
        d2 = (u - bx) ** 2 + (v - by) ** 2
        f += br * br / (d2 + 1e-4)
    return f


def pool_cell(r):
    balls = [(0, 0, 0.42)]
    for _ in range(r.integers(4, 9)):
        a = r.uniform(0, 2 * np.pi)
        d = r.uniform(0.15, 0.45)
        balls.append((np.cos(a) * d, np.sin(a) * d, r.uniform(0.12, 0.26)))
    f = metaballs(balls)
    f = f + edge_noise(r, 1.2)
    # fade near cell border
    rad = np.sqrt(u * u + v * v)
    f *= smoothstep(1.0, 0.8, rad)
    mask = smoothstep(0.95, 1.08, f)
    thick = blur(mask, 18) * mask
    # satellite droplets at the rim
    for _ in range(r.integers(6, 18)):
        a = r.uniform(0, 2 * np.pi)
        d = r.uniform(0.55, 0.85)
        rr = r.uniform(0.008, 0.03)
        dd = np.sqrt((u - np.cos(a) * d) ** 2 + (v - np.sin(a) * d) ** 2)
        drop = smoothstep(rr, rr * 0.6, dd)
        mask = np.maximum(mask, drop)
        thick = np.maximum(thick, drop * 0.5)
    return mask, thick


def spatter_cell(r):
    # central impact blob + radial rays ending in droplets, directional bias
    bias_a = r.uniform(0, 2 * np.pi)
    balls = [(0, 0, r.uniform(0.12, 0.2))]
    for _ in range(r.integers(3, 6)):
        a = r.uniform(0, 2 * np.pi)
        d = r.uniform(0.05, 0.18)
        balls.append((np.cos(a) * d, np.sin(a) * d, r.uniform(0.05, 0.1)))
    f = metaballs(balls) + edge_noise(r, 0.9)
    mask = smoothstep(0.95, 1.1, f)
    thick = blur(mask, 10) * mask
    ang = np.arctan2(v, u)
    rad = np.sqrt(u * u + v * v)
    for _ in range(r.integers(5, 11)):
        a = r.normal(bias_a, 0.7) if r.uniform() < 0.8 else r.uniform(0, 2 * np.pi)
        length = r.uniform(0.2, 0.6)
        width = r.uniform(0.015, 0.04)
        # ray as thin tapered wedge
        da = np.angle(np.exp(1j * (ang - a)))
        dist_perp = np.abs(np.sin(da)) * rad
        along = np.cos(da) * rad
        taper = width * (1.0 - along / length * 0.7)
        ray = smoothstep(taper, taper * 0.4, dist_perp) * (along > 0.05) * (along < length)
        mask = np.maximum(mask, ray * 0.9)
        # droplet at the end (elongated along the ray)
        ex, ey = np.cos(a) * length, np.sin(a) * length
        dr = r.uniform(0.012, 0.04)
        ca, sa = np.cos(a), np.sin(a)
        lx = (u - ex) * ca + (v - ey) * sa
        ly = -(u - ex) * sa + (v - ey) * ca
        dd = np.sqrt((lx / 1.8) ** 2 + ly ** 2)
        drop = smoothstep(dr, dr * 0.5, dd)
        mask = np.maximum(mask, drop)
        thick = np.maximum(thick, drop * 0.6)
    # loose mist droplets
    for _ in range(r.integers(60, 140)):
        a = r.normal(bias_a, 1.0)
        d = r.uniform(0.12, 0.95) ** 0.8
        rr = r.uniform(0.004, 0.022) * (1.0 - d * 0.5)
        dd = np.sqrt((u - np.cos(a) * d) ** 2 + (v - np.sin(a) * d) ** 2)
        drop = smoothstep(rr, rr * 0.4, dd)
        mask = np.maximum(mask, drop)
        thick = np.maximum(thick, drop * 0.35)
    mask *= smoothstep(1.0, 0.9, rad)
    return mask, thick


def smear_cell(r):
    # streak along +u (drag direction), uneven width, with streak lines
    w = 0.12 + 0.07 * np.sin(u * r.uniform(2, 5) + r.uniform(0, 6)) + edge_noise(r, 0.12)
    w *= smoothstep(-1.0, -0.6, u) * smoothstep(1.0, 0.5, u) * 1.2
    w = np.maximum(w, 1e-3)
    vv = v - 0.12 * np.sin(u * r.uniform(1, 2.5) + r.uniform(0, 6))
    mask = smoothstep(w, w * 0.6, np.abs(vv))
    lines = periodic_noise(C, 2.0, r)
    streak = blur(np.repeat(lines[:, :1], C, axis=1), 2)  # constant along u
    streak = np.roll(streak, r.integers(0, C), axis=0)
    breakup = periodic_noise(C, 2.4, r)
    mask *= np.clip(0.35 + 0.45 * smoothstep(0.3, 0.7, streak) + 0.5 * smoothstep(0.35, 0.65, breakup) * smoothstep(-0.2, 0.8, u), 0, 1)
    thick = blur(mask, 8) * mask * 0.7
    # blob at the start
    d = np.sqrt((u + 0.6) ** 2 + (vv * 1.3) ** 2)
    blob = smoothstep(0.25, 0.15, d + edge_noise(r, 0.15))
    mask = np.maximum(mask, blob)
    thick = np.maximum(thick, blob * blur(blob, 10))
    return mask, thick


def drips_cell(r):
    mask = np.zeros((C, C), np.float32)
    thick = np.zeros((C, C), np.float32)
    for _ in range(r.integers(5, 12)):
        cx, cy = r.normal(0, 0.3, 2)
        rr = r.uniform(0.03, 0.12)
        dd = np.sqrt((u - cx) ** 2 + (v - cy) ** 2) + edge_noise(r, 0.06)
        drop = smoothstep(rr, rr * 0.7, dd)
        # tiny crown droplets around
        for _ in range(r.integers(3, 8)):
            a = r.uniform(0, 2 * np.pi)
            d = rr * r.uniform(1.3, 2.4)
            r2 = rr * r.uniform(0.08, 0.2)
            d2 = np.sqrt((u - cx - np.cos(a) * d) ** 2 + (v - cy - np.sin(a) * d) ** 2)
            drop = np.maximum(drop, smoothstep(r2, r2 * 0.5, d2))
        mask = np.maximum(mask, drop)
        thick = np.maximum(thick, drop * blur(drop, 6))
    rad = np.sqrt(u * u + v * v)
    mask *= smoothstep(1.0, 0.9, rad)
    return mask, thick


makers = [pool_cell] * 4 + [spatter_cell] * 6 + [smear_cell] * 3 + [drips_cell] * 3
for i, mk in enumerate(makers):
    r = np.random.default_rng(100 + i)
    m, t = mk(r)
    t = t / max(1e-3, t.max())
    det = np.roll(np.roll(detail_src, i * 37, axis=0), i * 91, axis=1)
    cx, cy = (i % G) * C, (i // G) * C
    atlas[cy:cy + C, cx:cx + C, 0] = m
    atlas[cy:cy + C, cx:cx + C, 1] = t
    atlas[cy:cy + C, cx:cx + C, 2] = det
    atlas[cy:cy + C, cx:cx + C, 3] = 1.0
save("blood_atlas.png", atlas)

# ---- scorch atlas (2x2 of 512) ---------------------------------------------
sc = np.zeros((C * 2, C * 2, 4), np.float32)
for i in range(4):
    r = np.random.default_rng(300 + i)
    rad = np.sqrt(u * u + v * v)
    en = edge_noise(r, 0.35)
    if i < 2:  # burn scorch (naphtha / fire)
        mask = smoothstep(0.95, 0.35, rad + en)
        height = np.full((C, C), 0.5, np.float32)
        char = smoothstep(0.85, 0.2, rad + en * 0.8) * (0.7 + 0.3 * periodic_noise(C, 1.6, r))
    else:  # crater: bowl + raised rim + ejecta
        bowl = 1 - smoothstep(0.0, 0.45, rad + en * 0.3)
        rim = np.exp(-((rad + en * 0.2 - 0.5) / 0.08) ** 2)
        height = 0.5 - bowl * 0.4 + rim * 0.3
        ej = periodic_noise(C, 1.4, r)
        ang = np.arctan2(v, u)
        rays = 0.5 + 0.5 * np.sin(ang * r.integers(9, 15) + en * 6)
        mask = np.maximum(smoothstep(0.7, 0.35, rad + en * 0.5), smoothstep(0.98, 0.5, rad + en) * rays * smoothstep(0.3, 0.7, ej))
        char = bowl * 0.5 + 0.2 * rays * smoothstep(0.9, 0.4, rad)
    cx, cy = (i % 2) * C, (i // 2) * C
    sc[cy:cy + C, cx:cx + C, 0] = mask
    sc[cy:cy + C, cx:cx + C, 1] = height
    sc[cy:cy + C, cx:cx + C, 2] = np.clip(char, 0, 1)
    sc[cy:cy + C, cx:cx + C, 3] = 1.0
save("scorch_atlas.png", sc)

# ---- smoke atlas (4x4 of 256) ----------------------------------------------
S = 256
sm = np.zeros((S * 4, S * 4, 4), np.float32)
sy, sx = np.mgrid[0:S, 0:S].astype(np.float32)
su = (sx + 0.5) / S * 2 - 1
sv = (sy + 0.5) / S * 2 - 1
for i in range(16):
    r = np.random.default_rng(500 + i)
    dens = np.zeros((S, S), np.float32)
    # billows: many soft spheres (projected thickness of spheres), cauliflower edges, on top
    # of a broad soft body so that overlapping puffs merge into a continuous column
    for _ in range(r.integers(22, 34)):
        a = r.uniform(0, 2 * np.pi)
        d = r.uniform(0.0, 0.72) ** 0.8
        br = r.uniform(0.12, 0.3) * (1.2 - d * 0.5)
        bx, by = np.cos(a) * d, np.sin(a) * d * 0.9
        d2 = (su - bx) ** 2 + (sv - by) ** 2
        dens += np.sqrt(np.clip(br * br - d2, 0, None)) / br * r.uniform(0.6, 1.0)
    dens = dens / max(1e-3, np.percentile(dens, 99.0))
    rad = np.sqrt(su * su + sv * sv)
    nz = periodic_noise(S, 1.7, r)
    nz2 = periodic_noise(S, 2.4, r)
    body = np.clip(1.0 - (rad / 0.95) ** 2, 0, 1) ** 1.2
    dens = body * (0.42 + 0.58 * np.clip(dens, 0, 1.3)) * (0.75 + 0.5 * nz)
    dens -= (1.0 - nz2) * 0.18 * smoothstep(0.3, 0.95, rad)
    dens = np.clip(dens, 0, None)
    dens = blur(dens, 1)
    dens *= smoothstep(1.0, 0.85, rad)
    dens = dens / max(1e-3, np.percentile(dens, 99.5))
    dens = np.clip(dens, 0, 1) ** 0.9
    # pseudo normal from the (blurred) density height field
    h = blur(dens, 6)
    gx = np.gradient(h, axis=1) * 14
    gy = np.gradient(h, axis=0) * 14
    nx = np.clip(-gx * 0.5 + 0.5, 0, 1)
    ny = np.clip(gy * 0.5 + 0.5, 0, 1)  # image y down -> uv v down; shader flips
    cx, cy = (i % 4) * S, (i // 4) * S
    sm[cy:cy + S, cx:cx + S, 0] = dens
    sm[cy:cy + S, cx:cx + S, 1] = nx
    sm[cy:cy + S, cx:cx + S, 2] = ny
    sm[cy:cy + S, cx:cx + S, 3] = dens
save("smoke_atlas.png", sm)

# ---- screen blood (1024x576) -----------------------------------------------
W, H = 1024, 576
r = np.random.default_rng(900)
gy, gx = np.mgrid[0:H, 0:W].astype(np.float32)
X = gx / W
Y = gy / H
scr = np.zeros((H, W), np.float32)
thk = np.zeros((H, W), np.float32)
drip = np.zeros((H, W), np.float32)
edge = np.minimum(np.minimum(X, 1 - X) * 1.7, np.minimum(Y, 1 - Y))
for k in range(70):
    # splats concentrated at the edges
    for _ in range(20):
        px, py = r.uniform(0, 1), r.uniform(0, 1)
        e = min(px * 1.7, (1 - px) * 1.7, py, 1 - py)
        if r.uniform() < np.exp(-e * 9):
            break
    rr = r.uniform(0.01, 0.06) * (1.5 if k < 12 else 1.0)
    d = np.sqrt(((X - px) * W / H) ** 2 + (Y - py) ** 2)
    blob = smoothstep(rr, rr * 0.55, d)
    # ring of droplets
    for _ in range(r.integers(3, 12)):
        a = r.uniform(0, 2 * np.pi)
        dist = rr * r.uniform(1.2, 3.0)
        r2 = rr * r.uniform(0.05, 0.25)
        d2 = np.sqrt(((X - px - np.cos(a) * dist * H / W)) ** 2 * (W / H) ** 2 + (Y - py - np.sin(a) * dist) ** 2)
        blob = np.maximum(blob, smoothstep(r2, r2 * 0.4, d2))
    scr = np.maximum(scr, blob)
    thk = np.maximum(thk, blob * r.uniform(0.4, 1.0))
    # drips running down from some splats
    if k < 30 and r.uniform() < 0.6:
        length = r.uniform(0.08, 0.35)
        wdt = rr * r.uniform(0.12, 0.3)
        sel = (Y > py) & (Y < py + length)
        tap = 1 - (Y - py) / length
        # real drips run nearly straight: a slow sideways drift, no wiggle
        wob = px + 0.0022 * np.sin((Y - py) * 7.0 + k) + 0.0008 * np.sin((Y - py) * 19.0 + 2 * k)
        dd = np.abs(X - wob) * W / H
        trail = smoothstep(wdt * np.clip(tap, 0.4, 1), wdt * 0.25, dd) * sel
        tip = smoothstep(wdt * 1.6, wdt * 0.5, np.sqrt((dd) ** 2 + (Y - py - length) ** 2))
        dr = np.maximum(trail, tip)
        scr = np.maximum(scr, dr)
        thk = np.maximum(thk, dr * 0.8)
        drip = np.maximum(drip, dr * ((k % 7) + 1) / 7.0)
scr *= smoothstep(0.55, 0.0, edge) * 0.6 + 0.4 * smoothstep(0.35, 0.0, edge)
save("screen_blood.png", np.dstack([scr, thk, drip, np.ones_like(scr)]))
print("done")
