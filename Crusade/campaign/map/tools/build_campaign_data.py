#!/usr/bin/env python3
"""Campaign map data builder for The Last Crusade (Levant, 1187).

Source elevation: NOAA NCEI ETOPO 2022, 15 arc-second surface elevation, tiles
ETOPO_2022_v1_15s_N45E030_surface.tif and ETOPO_2022_v1_15s_N30E030_surface.tif
(https://www.ngdc.noaa.gov/mgg/global/relief/ETOPO2022/, public domain, U.S. Government work).

Run (the tiles are untrusted downloads: keep them in their own folder, run Python isolated):
    python -I campaign/map/tools/build_campaign_data.py <etopo tile dir> <raw out dir>
    tools/godot.sh --headless --script res://campaign/map/tools/bake_res.gd -- <raw out dir>
The second step converts the raw arrays into res://assets/campaign/*.res and copies geo.json.

Everything here is geography (static): heights with historical water bodies (1187 Dead Sea level,
Lake Hula, the Lake of Antioch, Lake Homs, lagoons), rivers routed along the real valley floors,
marshes, a rainfall model (orographic, rain shadow), forests and geology masks, terrain classes,
the 2 km travel grid, the historical road network and the flora instances.
"""
import sys, os, json, math
import numpy as np
from PIL import Image
from scipy import ndimage as ndi
from scipy.sparse import csr_matrix
from scipy.sparse.csgraph import dijkstra

# ---------------------------------------------------------------------------- window (== CampaignMapApi)
LAT_MAX, LAT_MIN, LON_MIN, LON_MAX = 37.4, 29.6, 31.6, 39.4
KM_LAT, KM_LON = 110.6, 93.3
CELL = 0.5                      # km: heights, classes, climate
CCELL = 2.0                     # km: travel grid
SX = (LON_MAX - LON_MIN) * KM_LON
SY = (LAT_MAX - LAT_MIN) * KM_LAT
W = int(math.ceil(SX / CELL)) + 1
H = int(math.ceil(SY / CELL)) + 1
CW = int(math.ceil(SX / CCELL))
CH = int(math.ceil(SY / CCELL))
BLOCK_KM = 32.0                 # flora block size

SEA, LAKE, PLAIN, HILLS, MOUNTAIN, DESERT, FOREST, MARSH, RIVER, COAST, ROAD, FORD = range(12)
CLASS_NAMES = ["sea", "lake", "plain", "hills", "mountain", "desert", "forest", "marsh", "river", "coast", "road", "ford"]
SPEED = {SEA: 0.0, LAKE: 0.0, PLAIN: 1.0, HILLS: 0.78, MOUNTAIN: 0.45, DESERT: 0.72, FOREST: 0.7,
         MARSH: 0.4, RIVER: 0.35, COAST: 1.0, ROAD: 1.3, FORD: 0.85}

RNG = np.random.default_rng(1187)
YY, XX = np.mgrid[0:H, 0:W].astype(np.float32)
LAT = (LAT_MAX - YY * CELL / KM_LAT).astype(np.float32)
LON = (LON_MIN + XX * CELL / KM_LON).astype(np.float32)


def g2m(lat, lon):
    return ((lon - LON_MIN) * KM_LON, (LAT_MAX - lat) * KM_LAT)


def g2c(lat, lon):
    x, y = g2m(lat, lon)
    return (int(round(y / CELL)), int(round(x / CELL)))


def log(*a):
    print(*a, flush=True)


# ---------------------------------------------------------------------------- noise helpers
def fbm(scale_km, octaves=4, seed=0):
    """Smooth value-noise fBm on the fine grid, roughly in [0,1]."""
    rng = np.random.default_rng(seed)
    out = np.zeros((H, W), np.float32)
    amp, tot = 1.0, 0.0
    s = scale_km
    for _ in range(octaves):
        gh = max(2, int(SY / s) + 3)
        gw = max(2, int(SX / s) + 3)
        g = rng.random((gh, gw)).astype(np.float32)
        z = ndi.zoom(g, (H / gh * 1.0001, W / gw * 1.0001), order=3)[:H, :W]
        out += amp * z
        tot += amp
        amp *= 0.5
        s *= 0.5
    return np.clip(out / tot, 0.0, 1.0)


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def ellipse(lat0, lon0, rlat, rlon, soft=0.25, warp=None):
    d = np.sqrt(((LAT - lat0) / rlat) ** 2 + ((LON - lon0) / rlon) ** 2)
    if warp is not None:
        d = d + (warp - 0.5) * 0.6
    return 1.0 - smoothstep(1.0 - soft, 1.0 + soft, d)


def box(lat_a, lat_b, lon_a, lon_b, soft_deg=0.02, warp=None):
    m = (smoothstep(lat_a - soft_deg, lat_a + soft_deg, LAT) * (1 - smoothstep(lat_b - soft_deg, lat_b + soft_deg, LAT)) *
         smoothstep(lon_a - soft_deg, lon_a + soft_deg, LON) * (1 - smoothstep(lon_b - soft_deg, lon_b + soft_deg, LON)))
    return m


def poly_raster(pts):
    """Boolean mask of a (lat, lon) polygon (even-odd rule)."""
    py = np.array([p[0] for p in pts]); px = np.array([p[1] for p in pts])
    inside = np.zeros((H, W), bool)
    j = len(pts) - 1
    for i in range(len(pts)):
        yi, yj, xi, xj = py[i], py[j], px[i], px[j]
        cond = ((yi > LAT) != (yj > LAT)) & (LON < (xj - xi) * (LAT - yi) / (yj - yi + 1e-12) + xi)
        inside ^= cond
        j = i
    return inside


def poly(pts, soft_km=0.8, amp_km=1.2, warp=None):
    """Soft polygon mask with a noisy, organic edge."""
    r = poly_raster(pts)
    sd = (ndi.distance_transform_edt(r) - ndi.distance_transform_edt(~r)) * CELL
    if warp is not None:
        sd = sd + (warp - 0.5) * 2.0 * amp_km
    return smoothstep(-soft_km, soft_km, sd)


# ---------------------------------------------------------------------------- elevation
def load_elevation(tile_dir):
    a = np.array(Image.open(os.path.join(tile_dir, "ETOPO_2022_v1_15s_N45E030_surface.tif")), dtype=np.float32)
    b = np.array(Image.open(os.path.join(tile_dir, "ETOPO_2022_v1_15s_N30E030_surface.tif")), dtype=np.float32)
    assert a.shape == (3600, 3600) and b.shape == (3600, 3600)
    src = np.vstack([a, b])                                   # row r: lat 45 - (r + 0.5) / 240
    src[src < -12000] = 0.0
    r0, r1 = int((45 - LAT_MAX) * 240) - 40, int((45 - LAT_MIN) * 240) + 40
    c0, c1 = int((LON_MIN - 30) * 240) - 40, int((LON_MAX - 30) * 240) + 40
    sub = ndi.gaussian_filter(src[r0:r1, c0:c1], 0.55)
    rr = (45 - LAT) * 240 - 0.5 - r0
    cc = (LON - 30) * 240 - 0.5 - c0
    h = ndi.map_coordinates(sub, [rr, cc], order=3, mode="nearest").astype(np.float32)
    return h


# ---------------------------------------------------------------------------- least-cost routing
def route(cost, a, b, margin=40):
    """Dijkstra on an 8-connected window around cells a=(r,c) and b. Returns list of (r,c)."""
    r0 = max(0, min(a[0], b[0]) - margin); r1 = min(H, max(a[0], b[0]) + margin + 1)
    c0 = max(0, min(a[1], b[1]) - margin); c1 = min(W, max(a[1], b[1]) + margin + 1)
    C = cost[r0:r1, c0:c1].astype(np.float64)
    h, w = C.shape
    idx = np.arange(h * w).reshape(h, w)
    rows, cols, wts = [], [], []
    for dr, dc in ((0, 1), (1, 0), (1, 1), (1, -1)):
        ra = slice(0, h - dr); rb = slice(dr, h)
        if dc >= 0:
            ca = slice(0, w - dc); cb = slice(dc, w)
        else:
            ca = slice(-dc, w); cb = slice(0, w + dc)
        A = idx[ra, ca].ravel(); B = idx[rb, cb].ravel()
        wt = (C[ra, ca].ravel() + C[rb, cb].ravel()) * 0.5 * math.hypot(dr, dc)
        ok = np.isfinite(wt)
        rows += [A[ok], B[ok]]; cols += [B[ok], A[ok]]; wts += [wt[ok], wt[ok]]
    G = csr_matrix((np.concatenate(wts), (np.concatenate(rows), np.concatenate(cols))), shape=(h * w, h * w))
    s = idx[a[0] - r0, a[1] - c0]; t = idx[b[0] - r0, b[1] - c0]
    dist, pred = dijkstra(G, directed=True, indices=s, return_predecessors=True)
    if not np.isfinite(dist[t]):
        return None
    path = []
    n = t
    while n != s and n >= 0:
        path.append((n // w + r0, n % w + c0))
        n = pred[n]
    path.append((a[0], a[1]))
    path.reverse()
    return path


def chaikin(pts, it=2):
    p = np.asarray(pts, np.float64)
    for _ in range(it):
        if len(p) < 3:
            break
        q = 0.75 * p[:-1] + 0.25 * p[1:]
        r = 0.25 * p[:-1] + 0.75 * p[1:]
        mid = np.empty((len(q) * 2, p.shape[1]))
        mid[0::2] = q; mid[1::2] = r
        p = np.vstack([p[:1], mid, p[-1:]])
    return p


def rdp(p, eps):
    p = np.asarray(p)
    if len(p) < 3:
        return p
    a, b = p[0, :2], p[-1, :2]
    ab = b - a
    L = np.hypot(*ab)
    if L < 1e-9:
        d = np.hypot(*(p[:, :2] - a).T)
    else:
        d = np.abs(ab[0] * (p[:, 1] - a[1]) - ab[1] * (p[:, 0] - a[0])) / L
    i = int(np.argmax(d))
    if d[i] > eps:
        return np.vstack([rdp(p[:i + 1], eps)[:-1], rdp(p[i:], eps)])
    return np.vstack([p[0], p[-1]])


def resample(p, step):
    p = np.asarray(p, np.float64)
    seg = np.hypot(*(np.diff(p[:, :2], axis=0).T))
    s = np.concatenate([[0], np.cumsum(seg)])
    n = max(2, int(s[-1] / step) + 1)
    t = np.linspace(0, s[-1], n)
    return np.stack([np.interp(t, s, p[:, k]) for k in range(p.shape[1])], axis=1)


def sample(arr, x_km, y_km, order=1):
    return ndi.map_coordinates(arr, [np.asarray(y_km) / CELL, np.asarray(x_km) / CELL], order=order, mode="nearest")


# ---------------------------------------------------------------------------- hydrography (1187)
LAKES = [  # name, kind, level m, shape
    ("Dead Sea", "seed", -400.0, (31.55, 35.50, -388.0, None)),
    ("Sea of Galilee", "seed", -211.0, (32.82, 35.59, -204.0, 12)),
    ("Lake Hula", "ellipse", 66.0, (33.095, 35.607, 0.022, 0.022)),
    ("Lake of Antioch", "ellipse", 80.0, (36.33, 36.36, 0.040, 0.050)),
    ("Lake Homs", "ellipse", 499.0, (34.66, 36.575, 0.040, 0.022)),
    ("Lake Jabbul", "ellipse", 0.0, (36.06, 37.52, 0.050, 0.080)),          # level from terrain
    ("Bahrat al-Utaybah", "ellipse", 0.0, (33.495, 36.625, 0.014, 0.020)),
]
LAGOONS = ["Lake Manzala", "Lake Bardawil"]

RIVERS = [  # name, half width km (render), carve km, meander amplitude km, waypoints (lat, lon)
    ("Jordan", 0.16, 0.8, 0.22, [(33.25, 35.652), (33.18, 35.625), (33.13, 35.61), (33.06, 35.618), (33.003, 35.628),
                                  (32.93, 35.62), (32.895, 35.622)]),
    ("Jordan", 0.20, 1.0, 0.30, [(32.712, 35.572), (32.645, 35.572), (32.50, 35.56), (32.32, 35.552), (32.10, 35.545),
                                  (31.92, 35.535), (31.83, 35.545), (31.78, 35.56)]),
    ("Yarmouk", 0.12, 0.7, 0.12, [(32.73, 36.03), (32.71, 35.95), (32.70, 35.83), (32.68, 35.68), (32.645, 35.577)]),
    ("Zarqa", 0.08, 0.5, 0.08, [(32.06, 36.09), (32.17, 35.95), (32.19, 35.80), (32.12, 35.62), (32.10, 35.548)]),
    ("Litani", 0.12, 0.7, 0.10, [(34.02, 36.20), (33.80, 35.93), (33.55, 35.72), (33.40, 35.60), (33.33, 35.535),
                                  (33.33, 35.40), (33.338, 35.245)]),
    ("Orontes", 0.16, 0.8, 0.22, [(34.37, 36.40), (34.55, 36.52), (34.625, 36.565)]),
    ("Orontes", 0.18, 0.9, 0.25, [(34.70, 36.60), (34.73, 36.70), (34.92, 36.73), (35.13, 36.75), (35.27, 36.57),
                                   (35.40, 36.38), (35.60, 36.33), (35.81, 36.32), (36.00, 36.38), (36.17, 36.40),
                                   (36.24, 36.36), (36.20, 36.16), (36.10, 36.02), (36.045, 35.95)]),
    ("Barada", 0.08, 0.5, 0.08, [(33.70, 36.08), (33.60, 36.18), (33.51, 36.29), (33.49, 36.45), (33.495, 36.60)]),
    ("Euphrates", 0.40, 1.6, 0.45, [(37.40, 37.83), (37.26, 37.86), (37.03, 37.98), (36.83, 38.01), (36.55, 38.24),
                                     (36.25, 38.20), (36.00, 38.10), (35.88, 38.35), (35.84, 38.55), (35.93, 38.80),
                                     (35.95, 39.02), (35.86, 39.40)]),
    ("Balikh", 0.07, 0.5, 0.08, [(36.85, 38.95), (36.40, 39.05), (35.96, 39.03)]),
    ("Quwayq", 0.06, 0.4, 0.06, [(36.55, 37.30), (36.20, 37.15), (35.95, 37.05), (35.86, 37.00)]),
    ("Afrin", 0.08, 0.5, 0.08, [(36.75, 36.75), (36.51, 36.87), (36.35, 36.55), (36.34, 36.41)]),
    ("Kara Su", 0.07, 0.5, 0.06, [(36.75, 36.47), (36.40, 36.39), (36.36, 36.37)]),
    ("Yarkon", 0.06, 0.4, 0.06, [(32.10, 34.93), (32.10, 34.85), (32.098, 34.79)]),
    ("Kishon", 0.06, 0.4, 0.06, [(32.58, 35.32), (32.67, 35.15), (32.81, 35.04)]),
    ("Na'aman", 0.05, 0.3, 0.05, [(32.865, 35.135), (32.91, 35.09), (32.92, 35.073)]),
    ("Crocodile River", 0.05, 0.3, 0.05, [(32.55, 35.00), (32.545, 34.905)]),
    ("Nahr al-Kabir", 0.07, 0.4, 0.07, [(34.66, 36.30), (34.64, 36.10), (34.635, 35.97)]),
    ("Nile (Damietta branch)", 0.35, 1.2, 0.3, [(31.22, 31.58), (31.33, 31.72), (31.42, 31.81), (31.52, 31.85)]),
]

FORDS = [  # natural fords / historic bridges (lat, lon)
    ("Jacob's Ford", 33.003, 35.628), ("Sinnabra", 32.705, 35.573), ("Jisr el-Majami", 32.62, 35.567),
    ("Damiya", 32.103, 35.545), ("Jericho ford", 31.837, 35.540), ("Jisr al-Shughur", 35.81, 36.32),
    ("Iron Bridge", 36.245, 36.37), ("Shaizar", 35.27, 36.57), ("Rastan", 34.92, 36.73), ("Qasmiyeh", 33.333, 35.255),
    ("Khardali", 33.33, 35.565), ("Birecik", 37.03, 37.98), ("Qal'at Najm", 36.55, 38.24), ("Balis", 36.0, 38.1),
    ("Raqqa", 35.95, 39.02),
]

MANZALA = [(31.42, 31.84), (31.36, 31.98), (31.31, 32.12), (31.26, 32.24), (31.12, 32.24), (31.03, 32.14),
           (31.02, 32.00), (31.10, 31.88), (31.25, 31.83)]
BARDAWIL = [(31.205, 32.70), (31.20, 32.90), (31.185, 33.10), (31.165, 33.32), (31.13, 33.50), (31.075, 33.46),
            (31.055, 33.22), (31.06, 32.98), (31.09, 32.78), (31.15, 32.69)]
MARSHES = [  # name, mask builder (organic polygons / ellipses), gated by flat ground below hmax
    ("Hula swamp", lambda w: poly([(33.178, 35.600), (33.172, 35.636), (33.122, 35.642), (33.074, 35.634), (33.063, 35.602),
                                   (33.098, 35.584), (33.150, 35.588)], 0.5, 0.8, w), 82.0),
    ("Ghab", lambda w: poly([(35.81, 36.305), (35.70, 36.345), (35.55, 36.375), (35.40, 36.395), (35.29, 36.39),
                             (35.29, 36.355), (35.45, 36.325), (35.60, 36.295), (35.76, 36.268)], 0.6, 1.0, w), 205.0),
    ("Amuq", lambda w: ellipse(36.33, 36.37, 0.085, 0.11, 0.3, w), 95.0),
    ("Kabbara", lambda w: poly([(32.60, 34.912), (32.585, 34.952), (32.52, 34.948), (32.498, 34.915), (32.55, 34.898)], 0.3, 0.5, w), 14.0),
    ("Na'aman", lambda w: poly([(32.937, 35.082), (32.926, 35.112), (32.884, 35.114), (32.874, 35.092), (32.90, 35.074)], 0.3, 0.4, w), 15.0),
    ("Utaybah", lambda w: ellipse(33.49, 36.62, 0.05, 0.08, 0.3, w), 615.0),
    ("Matkh", lambda w: ellipse(35.86, 37.00, 0.05, 0.06, 0.3, w), 320.0),
    ("Manzala reeds", lambda w: poly(MANZALA, 1.0, 2.0, w) * 0.9, 4.0),
    ("Pelusium marsh", lambda w: ellipse(31.05, 32.50, 0.07, 0.12, 0.3, w), 4.0),
]

FORESTS = [  # named woods of the period: (lat, lon, rlat, rlon, strength, conifer share)
    (32.30, 34.90, 0.14, 0.055, 0.85, 0.1),    # Forest of Arsuf / Sharon oaks
    (32.68, 35.03, 0.08, 0.07, 0.8, 0.5),      # Mount Carmel
    (32.30, 35.75, 0.20, 0.12, 0.8, 0.35),     # Ajloun / Gilead
    (32.98, 35.35, 0.12, 0.15, 0.6, 0.2),      # Upper Galilee
    (33.10, 35.78, 0.15, 0.10, 0.45, 0.0),     # Golan oak park
    (33.45, 35.82, 0.14, 0.12, 0.55, 0.3),     # Hermon slopes
    (34.00, 35.85, 0.55, 0.20, 0.85, 0.6),     # Mount Lebanon
    (35.20, 36.15, 0.45, 0.12, 0.85, 0.55),    # Jebel Ansariya
    (36.60, 36.30, 0.40, 0.18, 0.9, 0.55),     # Amanus (Nur mountains)
    (35.85, 36.20, 0.15, 0.20, 0.7, 0.6),      # Jebel Aqra / Baer-Bassit
    (31.70, 35.05, 0.15, 0.12, 0.25, 0.2),     # Judean hill maquis
]

BASALT = [(32.70, 36.55, 0.42, 0.40), (33.08, 36.48, 0.15, 0.22), (32.95, 35.78, 0.30, 0.15),
          (32.35, 37.40, 0.65, 0.75), (34.80, 36.55, 0.25, 0.30), (35.70, 37.10, 0.35, 0.30)]
REDROCK = [(30.10, 35.40, 0.55, 0.22), (29.85, 35.10, 0.30, 0.35), (30.35, 35.45, 0.12, 0.10), (29.75, 34.70, 0.2, 0.3)]
DUNES = [(31.05, 33.40, 0.17, 0.95), (30.95, 34.45, 0.18, 0.22), (30.70, 32.70, 0.40, 0.45), (30.45, 33.70, 0.20, 0.50),
         (31.30, 34.35, 0.10, 0.10), (30.20, 35.15, 0.30, 0.10), (32.35, 34.86, 0.25, 0.025)]
SALT = [(31.08, 35.45, 0.10, 0.08), (36.06, 37.52, 0.07, 0.10), (31.12, 33.05, 0.08, 0.40), (30.40, 32.38, 0.15, 0.06)]
OASES = [  # irrigated green spots (lat, lon, radius km)
    (31.857, 35.444, 5.0), (31.46, 35.39, 2.0), (31.05, 35.50, 4.0), (34.55, 38.27, 6.0), (33.51, 36.31, 13.0),
    (31.88, 36.82, 4.0), (31.42, 31.81, 10.0), (36.20, 37.16, 6.0), (35.13, 36.75, 5.0), (34.73, 36.72, 6.0),
    (32.50, 35.50, 5.0), (31.50, 34.47, 6.0), (31.13, 33.80, 4.0), (30.55, 35.56, 3.0), (32.80, 35.53, 4.0),
    (35.95, 39.02, 6.0), (36.86, 39.03, 4.0), (37.16, 38.79, 6.0), (34.006, 36.204, 5.0),
]

# Towns used to lay out the historical road network (the sim's settlements connect to it with tracks).
TOWNS = {
    "Jerusalem": (31.778, 35.235), "Jaffa": (32.054, 34.752), "Ramla": (31.929, 34.872), "Ascalon": (31.664, 34.546),
    "Gaza": (31.505, 34.464), "Darum": (31.418, 34.350), "Hebron": (31.532, 35.095), "Bethlehem": (31.705, 35.200),
    "Jericho": (31.857, 35.444), "Nablus": (32.221, 35.254), "Caesarea": (32.500, 34.892), "Arsuf": (32.196, 34.807),
    "Haifa": (32.815, 34.990), "Acre": (32.927, 35.082), "Nazareth": (32.700, 35.297), "Sepphoris": (32.752, 35.279),
    "Tiberias": (32.794, 35.531), "Safed": (32.965, 35.497), "Banias": (33.248, 35.694), "Toron": (33.195, 35.410),
    "Tyre": (33.273, 35.194), "Sidon": (33.563, 35.371), "Beaufort": (33.326, 35.531), "Beirut": (33.894, 35.503),
    "Jubail": (34.123, 35.648), "Tripoli": (34.437, 35.833), "Krak des Chevaliers": (34.757, 36.294),
    "Tortosa": (34.889, 35.887), "Marqab": (35.151, 35.949), "Jabala": (35.361, 35.925), "Latakia": (35.523, 35.791),
    "Saone": (35.596, 36.058), "Antioch": (36.202, 36.160), "Harim": (36.208, 36.519), "Aleppo": (36.199, 37.163),
    "Maarrat": (35.648, 36.674), "Apamea": (35.418, 36.398), "Shaizar": (35.268, 36.566), "Hama": (35.132, 36.750),
    "Homs": (34.733, 36.717), "Baalbek": (34.006, 36.204), "Damascus": (33.513, 36.292), "Bosra": (32.518, 36.481),
    "Daraa": (32.618, 36.102), "Ajloun": (32.326, 35.727), "Amman": (31.954, 35.934), "Kerak": (31.181, 35.701),
    "Montreal": (30.531, 35.560), "Petra": (30.330, 35.450), "Tafila": (30.84, 35.60), "Maan": (30.19, 35.73),
    "Al-Arish": (31.13, 33.80), "Farama": (31.04, 32.55), "Damietta": (31.417, 31.814), "Qulzum": (29.97, 32.55),
    "Edessa": (37.159, 38.791), "Harran": (36.862, 39.031), "Manbij": (36.528, 37.955), "Raqqa": (35.952, 39.016),
    "Jabar": (35.90, 38.48), "Bira": (37.03, 37.98), "Azaz": (36.586, 37.045), "Turbessel": (36.80, 37.58),
    "Aintab": (37.066, 37.383), "Palmyra": (34.55, 38.27), "Salamiyah": (35.01, 37.05), "Montferrand": (34.97, 36.33),
    "Chastellet": (33.003, 35.628), "Belvoir": (32.596, 35.521), "Beisan": (32.50, 35.50), "Jenin": (32.46, 35.30),
    "Beersheba": (31.25, 34.79), "Zoar": (31.05, 35.50), "Azraq": (31.88, 36.82), "Salkhad": (32.49, 36.71),
    "Suwayda": (32.71, 36.57), "Sebastea": (32.276, 35.190), "Hattin": (32.80, 35.45), "Lydda": (31.951, 34.888),
}
ROADS = [  # (kind, [towns])  kind: highway | road
    ("highway", ["Farama", "Al-Arish", "Darum", "Gaza", "Ascalon", "Jaffa", "Arsuf", "Caesarea", "Haifa", "Acre", "Tyre",
                 "Sidon", "Beirut", "Jubail", "Tripoli", "Tortosa", "Marqab", "Jabala", "Latakia", "Antioch"]),
    ("highway", ["Damietta", "Farama"]),
    ("road", ["Farama", "Qulzum"]),
    ("highway", ["Jaffa", "Lydda", "Ramla", "Jerusalem"]),
    ("highway", ["Hebron", "Bethlehem", "Jerusalem", "Nablus", "Jenin", "Nazareth", "Sepphoris", "Acre"]),
    ("road", ["Gaza", "Beersheba", "Hebron"]), ("road", ["Ascalon", "Ramla"]), ("road", ["Jerusalem", "Jericho"]),
    ("road", ["Nablus", "Sebastea", "Caesarea"]),
    ("highway", ["Sepphoris", "Hattin", "Tiberias"]),
    ("road", ["Tiberias", "Belvoir", "Beisan", "Jenin"]),
    ("highway", ["Acre", "Safed", "Chastellet", "Damascus"]),
    ("road", ["Tiberias", "Chastellet"]),
    ("road", ["Tyre", "Toron", "Banias", "Damascus"]),
    ("road", ["Sidon", "Beaufort", "Banias"]),
    ("highway", ["Beirut", "Damascus"]),
    ("road", ["Baalbek", "Damascus"]), ("road", ["Baalbek", "Homs"]), ("road", ["Beirut", "Baalbek"]),
    ("highway", ["Tripoli", "Krak des Chevaliers", "Homs"]),
    ("road", ["Tortosa", "Montferrand", "Hama"]),
    ("highway", ["Damascus", "Homs", "Hama", "Maarrat", "Aleppo"]),
    ("road", ["Hama", "Shaizar", "Apamea", "Antioch"]), ("road", ["Latakia", "Saone", "Apamea"]),
    ("highway", ["Antioch", "Harim", "Aleppo"]),
    ("road", ["Aleppo", "Azaz", "Aintab"]), ("road", ["Azaz", "Turbessel", "Bira", "Edessa"]),
    ("road", ["Aleppo", "Manbij", "Bira"]), ("road", ["Edessa", "Harran", "Raqqa"]),
    ("road", ["Manbij", "Jabar", "Raqqa"]), ("road", ["Aintab", "Turbessel"]),
    ("road", ["Homs", "Palmyra", "Raqqa"]), ("road", ["Hama", "Salamiyah", "Palmyra"]),
    ("highway", ["Damascus", "Daraa", "Ajloun", "Amman", "Kerak", "Tafila", "Montreal", "Maan"]),
    ("road", ["Daraa", "Bosra", "Salkhad"]), ("road", ["Bosra", "Suwayda", "Damascus"]),
    ("road", ["Amman", "Jericho"]), ("road", ["Amman", "Azraq"]), ("road", ["Kerak", "Zoar", "Hebron"]),
    ("road", ["Montreal", "Petra"]), ("road", ["Tiberias", "Daraa"]), ("road", ["Beisan", "Ajloun"]),
]


def carve_shores(h, water_d):
    """Rendered shores. The 0.5 km grid makes a staircase wherever the ground jumps from lake
    or sea bed to dry land, so heights within ~0.7 km of the water are rebuilt from a signed
    distance (km) to a smoothed, noise-frayed shoreline: land rises from the water level, beds
    fall below it. The piecewise-linear terrain then crosses the water level along a smooth
    curve (sub-cell), beaches and shelves get gentle gradients, and shallow lakes (Hula,
    Manzala) never z-fight with their water planes. Idempotent enough to re-run."""
    lv = water_d[..., 0]
    wet = water_d[..., 1] > 0.5
    near = lv > -9000
    soft = ndi.gaussian_filter(wet.astype(np.float32), 1.1)
    soft += (fbm(3.0, 3, 9) - 0.5) * 0.35
    w2 = (soft > 0.5) & near
    # sub-cell signed distance (km, + on land): linearised from the smooth field near the
    # shoreline, cell distances further out
    gy, gx = np.gradient(soft)
    g = np.sqrt(gx * gx + gy * gy)
    sd_lin = (0.5 - soft) / np.maximum(g, 0.08) * CELL
    sd_edt = (ndi.distance_transform_edt(~w2) - ndi.distance_transform_edt(w2)) * CELL
    sd = np.where(np.abs(sd_edt) <= 1.0, np.clip(sd_lin, -1.0, 1.0), sd_edt)
    out = h.copy()
    band = near & (np.abs(sd) < 0.75)
    land = band & (sd > 0)
    rise = np.maximum(h - lv, 0.0)
    out[land] = (lv + 0.6 + sd * 7.0 + rise * np.clip(sd / 0.6, 0.0, 1.0) ** 2)[land]
    water = band & (sd <= 0)
    out[water] = np.minimum(h, lv - 0.8 + sd * 14.0)[water]
    deep = wet & near & ~band
    out[deep] = np.minimum(out, lv - 6.0)[deep]
    return out


def carve_only(raw_dir):
    h = np.fromfile(os.path.join(raw_dir, "height.f32"), np.float32).reshape(H, W)
    water_d = np.fromfile(os.path.join(raw_dir, "water.f32"), np.float32).reshape(H, W, 2)
    out = carve_shores(h, water_d)
    log("carved %d cells" % int((out != h).sum()))
    out.astype(np.float32).tofile(os.path.join(raw_dir, "height.f32"))


# ---------------------------------------------------------------------------- the world beyond the map
# A cheap 2 km backdrop of the real lands around the window (Anatolia, the Jazira, Iraq, Arabia,
# Sinai, Egypt) so the map never ends in a void: the Nile, Euphrates and Tigris with their
# irrigated strips, a rainfall proxy for colour. Rendered by campaign/map/beyond_view.gd.
BEY_LON0, BEY_LON1, BEY_LAT0, BEY_LAT1, BCELL = 30.0, 45.0, 25.0, 42.5, 2.0
BEY_RIVERS = [  # (lat, lon) polylines, outside the window only (the window draws its own)
    [(31.46, 30.37), (31.2, 30.45), (30.9, 30.65), (30.5, 30.95), (30.2, 31.18), (30.04, 31.23), (29.5, 31.2),
     (29.07, 31.10), (28.5, 30.82), (28.10, 30.75), (27.65, 30.85), (27.18, 31.18), (26.56, 31.69), (26.33, 31.89),
     (26.05, 32.24), (26.16, 32.72), (25.70, 32.64), (25.29, 32.55), (24.95, 32.88)],                 # Nile, Rosetta
    [(30.2, 31.18), (30.47, 31.18), (30.8, 31.25), (31.04, 31.38), (31.22, 31.58)],                    # Damietta
    [(39.1, 39.1), (38.75, 38.75), (38.3, 38.55), (37.85, 38.6), (37.58, 38.45), (37.40, 37.83)],      # Euphrates N
    [(35.86, 39.40), (35.75, 39.7), (35.33, 40.14), (35.02, 40.45), (34.45, 40.92), (34.40, 41.4),
     (34.37, 41.98), (34.13, 42.38), (33.64, 42.83), (33.42, 43.30), (33.35, 43.78), (32.95, 44.2),
     (32.48, 44.42), (32.03, 44.40), (31.6, 44.7), (31.31, 45.1)],                                     # Euphrates S
    [(38.3, 39.6), (37.91, 40.24), (37.80, 40.9), (37.71, 41.41), (37.33, 42.19), (36.85, 42.75), (36.34, 43.13),
     (35.9, 43.3), (35.45, 43.27), (34.6, 43.68), (34.2, 43.87), (33.75, 44.2), (33.31, 44.36), (33.0, 44.6),
     (32.8, 45.1)],                                                                                    # Tigris
]
BEY_GREEN = [(29.30, 30.80, 28.0), (31.0, 30.7, 60.0), (30.6, 31.0, 40.0), (33.0, 44.3, 45.0)]  # Faiyum, delta, Sawad


def build_beyond(tile_dir, out_dir):
    a = np.array(Image.open(os.path.join(tile_dir, "ETOPO_2022_v1_15s_N45E030_surface.tif")), dtype=np.float32)
    b = np.array(Image.open(os.path.join(tile_dir, "ETOPO_2022_v1_15s_N30E030_surface.tif")), dtype=np.float32)
    src = np.vstack([a, b])
    del a, b
    src[src < -12000] = 0.0
    src = src.reshape(1800, 4, 900, 4).mean(axis=(1, 3))          # 1 arc-minute, row r: lat 45 - (r + 0.5) / 60
    x0, y0 = (BEY_LON0 - LON_MIN) * KM_LON, (LAT_MAX - BEY_LAT1) * KM_LAT
    bw = int((BEY_LON1 - BEY_LON0) * KM_LON / BCELL)
    bh = int((BEY_LAT1 - BEY_LAT0) * KM_LAT / BCELL)
    yy, xx = np.mgrid[0:bh, 0:bw].astype(np.float32)
    lat = LAT_MAX - (y0 + (yy + 0.5) * BCELL) / KM_LAT
    lon = LON_MIN + (x0 + (xx + 0.5) * BCELL) / KM_LON
    h = ndi.map_coordinates(ndi.gaussian_filter(src, 0.6), [(45 - lat) * 60 - 0.5, (lon - 30) * 60 - 0.5],
                            order=1, mode="nearest").astype(np.float32)
    sea = h < 0.0
    lab, _ = ndi.label(sea)
    # Mediterranean / Black Sea moisture (not the Red Sea or the Gulf)
    wet_seas = set(np.unique(lab[sea & (((lat > 31.0) & (lon < 36.2)) | (lat > 40.8))])) - {0}
    med = np.isin(lab, list(wet_seas))
    dmed = ndi.distance_transform_edt(~med) * BCELL
    hp = np.maximum(h, 0.0)
    rain = (np.exp(-dmed / 110.0) * 0.95
            + np.clip((hp - 700.0) / 1500.0, 0, 1) * np.clip((lat - 33.5) / 2.0, 0, 1) * 0.55
            + np.clip((lat - 37.0) / 3.0, 0, 1) * 0.3)
    rain *= 0.85 + 0.3 * ndi.zoom(np.random.default_rng(42).random((bh // 24 + 2, bw // 24 + 2)), 24, order=1)[:bh, :bw]
    # rivers and irrigated land: exact distance (km) to the river polylines
    px, py = (xx + 0.5) * BCELL, (yy + 0.5) * BCELL
    drv = np.full((bh, bw), 1e9, np.float32)
    for pl in BEY_RIVERS:
        pts = [((lo - LON_MIN) * KM_LON - x0, (LAT_MAX - la) * KM_LAT - y0) for la, lo in pl]
        for (ax, ay), (bx_, by_) in zip(pts[:-1], pts[1:]):
            dx, dy = bx_ - ax, by_ - ay
            t = np.clip(((px - ax) * dx + (py - ay) * dy) / max(dx * dx + dy * dy, 1e-6), 0.0, 1.0)
            drv = np.minimum(drv, np.hypot(px - (ax + t * dx), py - (ay + t * dy)))
    irr = np.clip(1.0 - (drv - 1.5) / 5.0, 0, 1) * (h > -1.0)
    for la, lo, rad in BEY_GREEN:
        x, y = (lo - LON_MIN) * KM_LON - x0, (LAT_MAX - la) * KM_LAT - y0
        d = np.hypot((xx + 0.5) * BCELL - x, (yy + 0.5) * BCELL - y)
        irr = np.maximum(irr, np.clip(1.2 - d / rad, 0, 1) * (h > -1.0))
    cov = np.zeros((bh, bw, 4), np.uint8)
    cov[..., 0] = np.clip(rain * 255, 0, 255)
    cov[..., 1] = np.clip(irr * 255, 0, 255)
    cov[..., 2] = np.clip((1.0 - drv / 8.0) * 255, 0, 255)          # river distance, 0..8 km
    cov[..., 3] = np.where(sea, 255, 0)
    h.astype(np.float32).tofile(os.path.join(out_dir, "beyond.f32"))
    cov.tofile(os.path.join(out_dir, "beyond_cov.u8"))
    with open(os.path.join(out_dir, "beyond.json"), "w") as f:
        json.dump({"x0": round(x0, 3), "y0": round(y0, 3), "cell": BCELL, "w": bw, "h": bh}, f)
    log("beyond %dx%d origin (%.1f, %.1f) km, h %.0f..%.0f" % (bw, bh, x0, y0, float(h.min()), float(h.max())))


def main(tile_dir, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    log("grid", W, H, "coarse", CW, CH)
    h = load_elevation(tile_dir)
    log("elevation", float(h.min()), float(h.max()))
    warp = fbm(6.0, 3, seed=11)

    # ---- the Suez isthmus was dry in 1187 (no canal; the Bitter Lakes were salt flats)
    isth = (LON > 32.25) & (LON < 32.68) & (LAT > 29.93) & (LAT < 31.0)
    h[isth] = np.maximum(h[isth], 2.0 + 6.0 * warp[isth])
    canal = (LON > 32.27) & (LON < 32.37) & (LAT >= 31.0) & (LAT < 31.24)
    h[canal] = np.maximum(h[canal], 1.5)

    # ---- lagoons: Lake Manzala (Tinnis stood in it) and Lake Bardawil, each behind a sand bar
    manz = poly_raster(MANZALA)
    bard = poly_raster(BARDAWIL)
    lag = manz | bard
    reed_isl = (fbm(3.0, 3, seed=5) > 0.6) & manz
    bar = ndi.binary_dilation(lag, iterations=3) & ~lag
    h[bar] = np.maximum(h[bar], 1.2 + 2.0 * warp[bar])
    h[lag] = np.where(reed_isl[lag], np.maximum(h[lag], 0.6), np.minimum(h[lag], -1.2 - 2.0 * warp[lag]))

    # ---- sea = below-zero regions touching the map border
    neg = h < 0.0
    lab, n = ndi.label(neg, structure=np.ones((3, 3)))
    edge = set(np.unique(np.concatenate([lab[0], lab[-1], lab[:, 0], lab[:, -1]]))) - {0}
    sea = np.isin(lab, list(edge)) & ~lag
    med = sea & ~((LAT < 30.3) & (LON > 32.3))           # Gulf of Suez does not water the Levant
    log("sea cells", int(sea.sum()))

    # ---- lakes (historical levels) with carved basins
    water = np.full((H, W), -9999.0, np.float32)
    water[sea] = 0.0
    lake = np.zeros((H, W), bool)
    lake_info = []
    lakes_all = list(LAKES) + [("Lake Manzala", "mask", 0.0, lag & manz & ~reed_isl), ("Lake Bardawil", "mask", 0.0, lag & bard)]
    for name, kind, level, sh in lakes_all:
        if kind == "mask":
            m = sh & ~sea
        elif kind == "seed":
            lat0, lon0, thr, rad = sh
            r, c = g2c(lat0, lon0)
            lab2, _ = ndi.label(h < thr)
            m = lab2 == lab2[r, c]
            if rad:
                m &= ellipse(lat0, lon0, rad / KM_LAT, rad / KM_LON, 0.01) > 0.5
        else:
            lat0, lon0, rl, rn = sh
            m = ellipse(lat0, lon0, rl, rn, 0.2, warp) > 0.5
            if level == 0.0:
                level = float(np.percentile(h[m], 20)) + 1.0
        if name in LAGOONS:
            level = 0.0
        dist = ndi.distance_transform_edt(m) * CELL
        depth = np.minimum(np.where(name == "Dead Sea", 300.0, 30.0), dist * np.where(name == "Dead Sea", 30.0, 6.0) + 2.0)
        if name in ("Lake Jabbul", "Bahrat al-Utaybah") or name in LAGOONS:
            depth = np.minimum(depth, 3.0)
        h[m] = np.minimum(h[m], level - depth[m])
        water[m] = level
        lake |= m
        ys, xs = np.nonzero(m)
        lake_info.append({"name": name, "level": level, "cells": int(m.sum()),
                          "box": [float(xs.min() * CELL), float(ys.min() * CELL), float(xs.max() * CELL), float(ys.max() * CELL)]})
        log("lake", name, level, int(m.sum()))
    wet = sea | lake

    # ---- rivers along the real valley floors
    hs = ndi.gaussian_filter(h, 1.0)
    hmin = ndi.minimum_filter(hs, size=11)
    vcost = 1.0 + ((hs - hmin) / 12.0) ** 2
    vcost[wet] = 1.0
    river_mask = np.zeros((H, W), bool)
    river_lvl = np.full((H, W), np.nan, np.float32)
    river_w = np.zeros((H, W), np.float32)
    rivers_out = []
    for ri, (name, hw, carve, amp, wps) in enumerate(RIVERS):
        cells = []
        for a, b in zip(wps[:-1], wps[1:]):
            seg = route(vcost, g2c(*a), g2c(*b), margin=30)
            if seg is None:
                log("river route failed", name, a, b)
                continue
            cells += seg if not cells else seg[1:]
        cells = np.array(cells)
        prof = h[cells[:, 0], cells[:, 1]].astype(np.float64)
        prof = np.minimum.accumulate(prof)                    # never flows uphill
        prof = ndi.uniform_filter1d(prof, 5, mode="nearest")
        prof = np.minimum.accumulate(prof)
        for (r, c), lv in zip(cells, prof):
            if not wet[r, c]:
                river_mask[r, c] = True
                river_lvl[r, c] = lv
                river_w[r, c] = carve
        # rendered polyline: smooth, meander, cut where it runs inside lakes/sea
        xy = np.stack([cells[:, 1] * CELL, cells[:, 0] * CELL, prof], axis=1)
        sm = chaikin(rdp(xy, 0.18), 3)
        sm = resample(sm, 0.12)
        seg = np.hypot(*(np.diff(sm[:, :2], axis=0).T)); s = np.concatenate([[0], np.cumsum(seg)])
        tang = np.gradient(sm[:, :2], axis=0); tang /= np.maximum(np.hypot(*tang.T), 1e-6)[:, None]
        nrm = np.stack([-tang[:, 1], tang[:, 0]], axis=1)
        ph = RNG.random() * 6.28
        wl = 2.2 + 1.5 * RNG.random()
        mo = amp * (np.sin(s / wl * 6.283 + ph) * 0.7 + np.sin(s / (wl * 0.43) * 6.283 + ph * 1.7) * 0.3)
        mo *= np.clip(s / 1.5, 0, 1) * np.clip((s[-1] - s) / 1.5, 0, 1)
        sm[:, :2] += nrm * mo[:, None]
        inside = sample(wet.astype(np.float32), sm[:, 0], sm[:, 1]) > 0.5
        parts, cur, prev_in = [], [], None
        for p, ins in zip(sm, inside):
            if ins:
                if len(cur) >= 2:
                    cur.append(list(p))          # run one point into the lake
                    parts.append(cur)
                cur = []
                prev_in = list(p)
            else:
                if not cur and prev_in is not None:
                    cur.append(prev_in)
                cur.append(list(p))
        if len(cur) >= 2:
            parts.append(cur)
        for part in parts:
            pa = np.array(part)
            rivers_out.append({"name": name, "w": hw, "pts": [[round(float(a), 3), round(float(b), 3), round(float(c), 1)] for a, b, c in pa]})
        log("river", name, len(cells), "cells", len(parts), "parts")

    # carve channels + floodplains
    has = river_mask.copy()
    dist, (iy, ix) = ndi.distance_transform_edt(~has, return_indices=True)
    dkm = dist * CELL
    lvl_n = river_lvl[iy, ix]
    w_n = river_w[iy, ix]
    near = np.isfinite(lvl_n) & (dkm < w_n * 3.0) & ~wet
    bed = lvl_n - 6.0
    flood = lvl_n + 3.0 + np.maximum(0.0, dkm - w_n) * 22.0
    newh = np.where(dkm < w_n * 0.6, np.minimum(h, bed), np.minimum(h, flood))
    h = np.where(near, newh, h)
    river_dist = dkm
    log("rivers carved")

    # ---- marshes (flat low ground inside the historical extents)
    slope = np.hypot(*np.gradient(ndi.gaussian_filter(h, 0.8), CELL * 1000.0))
    marsh = np.zeros((H, W), np.float32)
    mwarp = fbm(2.0, 3, seed=21)
    for name, fn, hmax in MARSHES:
        m = fn(warp)
        m = m * (1 - smoothstep(hmax - 8.0, hmax + 4.0, h)) * (1 - smoothstep(0.012, 0.03, slope))
        marsh = np.maximum(marsh, m)
    # Jordan-bottom oxbows and zor thickets
    zor = (river_dist < 0.9) & (LAT < 32.72) & (LAT > 31.78) & (LON > 35.45) & (LON < 35.65)
    marsh = np.maximum(marsh, zor * (mwarp > 0.55) * 0.9)
    marsh[wet] = 0.0
    marsh = np.clip(marsh * (0.75 + 0.5 * mwarp), 0, 1)
    # marsh lowers the ground to the water table and gets pools
    mm = marsh > 0.5
    log("marsh cells", int(mm.sum()))

    # ---- rainfall model: westerly moisture, orographic lift, rain shadow
    hs4 = ndi.gaussian_filter(np.maximum(h, 0), 4.0)
    dmed = ndi.distance_transform_edt(~med) * CELL
    latf = np.interp(LAT, [29.5, 30.3, 30.6, 31.1, 31.5, 31.8, 32.8, 33.9, 35.5, 36.5, 37.5],
                     [0.08, 0.09, 0.14, 0.17, 0.45, 0.64, 0.80, 1.0, 0.95, 1.05, 1.0])
    kor = np.interp(LAT, [30.0, 31.5, 32.5, 34.0], [2.6, 2.3, 1.5, 1.2])
    dist_f = 0.15 + 0.85 * np.exp(-dmed / 70.0)
    oro = 1.0 + kor * (1.0 - np.exp(-hs4 / 900.0))
    ridge = ndi.maximum_filter1d(hs4, size=200, axis=1, origin=99)        # highest ground 100 km upwind (west)
    shadow = 0.35 + 0.65 * np.exp(-np.maximum(ridge - hs4, 0.0) / 1000.0)
    P = (850.0 * latf * dist_f * oro * shadow).astype(np.float32)
    P = ndi.gaussian_filter(P, 3.0)
    P[sea] = np.maximum(P[sea], 300)
    refs = [("Gaza", 31.505, 34.464, 380), ("Haifa", 32.815, 34.99, 600), ("Beirut", 33.894, 35.503, 850),
            ("Latakia", 35.52, 35.79, 800), ("Antioch", 36.2, 36.16, 1100), ("Jerusalem", 31.778, 35.235, 550),
            ("Hebron", 31.53, 35.095, 500), ("Safed", 32.965, 35.497, 700), ("Lebanon 1800m", 34.1, 35.95, 1300),
            ("Zahle", 33.85, 35.9, 600), ("Baalbek", 34.0, 36.2, 450), ("Damascus", 33.51, 36.29, 200),
            ("Daraa", 32.62, 36.10, 280), ("Amman", 31.95, 35.93, 400), ("Kerak", 31.18, 35.70, 350),
            ("Jericho", 31.857, 35.444, 150), ("Aleppo", 36.2, 37.16, 330), ("Hama", 35.13, 36.75, 350),
            ("Homs", 34.73, 36.72, 450), ("Palmyra", 34.55, 38.27, 120), ("Raqqa", 35.95, 39.02, 200),
            ("Edessa", 37.16, 38.79, 450), ("Beersheba", 31.25, 34.79, 200), ("Al-Arish", 31.13, 33.8, 100),
            ("Sinai", 30.3, 33.5, 40), ("Maan", 30.19, 35.73, 50)]
    for nm, la, lo, want in refs:
        r, c = g2c(la, lo)
        log("  rain %-14s model %5.0f  real ~%d" % (nm, P[r, c], want))

    # irrigation / riparian green belts
    irr = np.exp(-np.maximum(river_dist - 0.5, 0) / 2.5).astype(np.float32)
    big = np.zeros((H, W), bool)
    for la, lo, rad in OASES:
        irr = np.maximum(irr, ellipse(la, lo, rad / KM_LAT, rad / KM_LON, 0.5, warp))
    irr = np.maximum(irr, marsh * 0.8)
    near_wet = ndi.distance_transform_edt(~lake) * CELL
    irr = np.maximum(irr, np.exp(-near_wet / 2.0) * (~sea))
    irr = np.clip(irr, 0, 1)

    # ---- geology masks
    def regions(lst, soft=0.35):
        m = np.zeros((H, W), np.float32)
        for la, lo, rl, rn in lst:
            m = np.maximum(m, ellipse(la, lo, rl, rn, soft, warp))
        return m
    basalt = regions(BASALT)
    redrock = regions(REDROCK)
    dunes = regions(DUNES) * (1 - smoothstep(150, 400, P)) * (1 - smoothstep(0.03, 0.08, slope))
    coast_d = ndi.distance_transform_edt(~sea) * CELL
    dunes = np.maximum(dunes, (coast_d < 1.2) * (h < 15) * (1 - smoothstep(0.01, 0.04, slope)) * 0.7 * smoothstep(32.75, 32.55, LAT))
    salt = regions(SALT, 0.4)
    salt = np.maximum(salt, (marsh < 0.2) * (h < -380) * (LAT < 31.3) * 1.0)

    # ---- forests (1187: Lebanon, Ansariya and Amanus wooded; Sharon oaks; Carmel; Gilead; Galilee)
    fn = fbm(9.0, 4, seed=3)
    fn2 = fbm(2.5, 3, seed=4)
    elev_ok = smoothstep(-50, 150, h) * (1 - smoothstep(1900, 2300, h))
    forest = smoothstep(480, 900, P) * elev_ok * (0.35 + 0.65 * smoothstep(0.02, 0.12, slope)) * smoothstep(0.35, 0.65, fn)
    conifer = np.zeros((H, W), np.float32)
    for la, lo, rl, rn, st, con in FORESTS:
        e = ellipse(la, lo, rl, rn, 0.5, warp)
        forest = np.maximum(forest, e * st * elev_ok * smoothstep(0.30, 0.55, fn * 0.6 + fn2 * 0.5))
        conifer = np.maximum(conifer, e * con)
    conifer = np.maximum(conifer, smoothstep(1100, 1600, h) * (forest > 0.1))
    forest *= (1 - marsh) * (~wet) * (1 - smoothstep(0.3, 0.8, dunes))
    forest = np.clip(forest, 0, 1).astype(np.float32)

    # ---- classes
    cls = np.full((H, W), PLAIN, np.uint8)
    hmx = ndi.maximum_filter(hs, size=7); hmn = ndi.minimum_filter(hs, size=7)
    relief = hmx - hmn
    cls[(slope > 0.045) | (relief > 140)] = HILLS
    cls[(h > 1650) | ((slope > 0.16) & (h > 700)) | (relief > 520)] = MOUNTAIN
    desert = (P < 235) & (irr < 0.35)
    cls[desert & (cls != MOUNTAIN)] = DESERT
    cls[(forest > 0.5) & (cls != MOUNTAIN)] = FOREST
    cls[(forest > 0.75) & (cls == MOUNTAIN) & (h < 1900)] = FOREST
    cls[(coast_d < 1.6) & (h < 40) & ~sea] = COAST
    cls[mm] = MARSH
    cls[river_mask] = RIVER
    cls[lake] = LAKE
    cls[sea] = SEA
    for nm, la, lo in FORDS:
        r, c = g2c(la, lo)
        rr, cc = np.nonzero(river_mask[r - 3:r + 4, c - 3:c + 4])
        for a, b in zip(rr, cc):
            cls[r - 3 + a, c - 3 + b] = FORD

    # ---- roads: least-cost between historical towns, later links reuse earlier ones
    rcost = (1.0 + (slope / 0.035) ** 2 * 1.5 + np.where(forest > 0.5, 0.6, 0.0) + np.where(cls == DESERT, 0.25, 0.0)).astype(np.float64)
    rcost[cls == MOUNTAIN] += 2.5
    rcost[marsh > 0.35] += 25.0
    rcost[river_mask] += 30.0
    rcost[cls == FORD] = 1.0
    rcost[wet] = np.inf
    road_cells = np.zeros((H, W), np.uint8)       # 0 none, 1 road, 2 highway
    roads_out = []
    _, (ly, lx) = ndi.distance_transform_edt(wet | river_mask, return_indices=True)
    def land_cell(name):
        r, c = g2c(*TOWNS[name])
        return (int(ly[r, c]), int(lx[r, c]))
    for kind, towns in sorted(ROADS, key=lambda r: 0 if r[0] == "highway" else 1):
        for a, b in zip(towns[:-1], towns[1:]):
            ca, cb = land_cell(a), land_cell(b)
            cst = rcost.copy()
            cst[road_cells > 0] = 0.55
            path = route(cst, ca, cb, margin=50)
            if path is None:
                log("road failed", a, b)
                continue
            pa = np.array(path)
            road_cells[pa[:, 0], pa[:, 1]] = np.maximum(road_cells[pa[:, 0], pa[:, 1]], 2 if kind == "highway" else 1)
            xy = np.stack([pa[:, 1] * CELL, pa[:, 0] * CELL], axis=1).astype(np.float64)
            sm = chaikin(rdp(xy, 0.15), 3)
            sm = resample(sm, 0.35)
            roads_out.append({"kind": kind, "from": a, "to": b, "pts": [[round(float(p[0]), 3), round(float(p[1]), 3)] for p in sm]})
    log("roads", len(roads_out))
    crossing = (road_cells > 0) & river_mask
    cls[crossing] = FORD
    fords_out = []
    lab3, n3 = ndi.label(cls == FORD)
    for i, sl in enumerate(ndi.find_objects(lab3)):
        if sl is None:
            continue
        ys, xs = np.nonzero(lab3[sl] == i + 1)
        fords_out.append([round(float((xs.mean() + sl[1].start) * CELL), 2), round(float((ys.mean() + sl[0].start) * CELL), 2)])
    cls[(road_cells > 0) & (cls != FORD) & ~wet] = ROAD

    # ---- travel grid (2 km): weight x10 as u8, 0 = blocked; rivers rasterised 4-connected
    pad_h, pad_w = CH * 4, CW * 4
    def padded(a, fill):
        out = np.full((pad_h, pad_w), fill, a.dtype)
        hh, ww = min(H, pad_h), min(W, pad_w)
        out[:hh, :ww] = a[:hh, :ww]
        return out
    speed = np.vectorize(lambda c: SPEED[int(c)], otypes=[np.float32])(np.arange(12))[padded(cls, np.uint8(SEA))]
    blk = lambda a: a.reshape(CH, 4, CW, 4)
    sp = blk(speed)
    wet4 = blk(padded(wet, True)).mean(axis=(1, 3))
    road4 = blk(padded(road_cells > 0, False)).any(axis=(1, 3))
    ford4 = blk(padded(cls == FORD, False)).any(axis=(1, 3))
    river4 = blk(padded(river_mask, False)).any(axis=(1, 3))
    marsh4 = blk(padded(mm, False)).mean(axis=(1, 3))
    land_sp = np.where(sp > 0, sp, np.nan)
    with np.errstate(all="ignore"):
        msp = np.nanmedian(land_sp.transpose(0, 2, 1, 3).reshape(CH, CW, 16), axis=2)
    msp = np.nan_to_num(msp, nan=0.0)
    wgt = np.where(msp > 0, 1.3 / np.maximum(msp, 0.05), 0.0)
    # rivers: make the crossing line 4-connected
    rv = river4 & ~ford4 & ~road4
    diag = np.zeros_like(rv)
    diag[:-1, :-1] |= rv[:-1, :-1] & rv[1:, 1:] & ~rv[:-1, 1:] & ~rv[1:, :-1]
    diag[:-1, 1:] |= rv[:-1, 1:] & rv[1:, :-1] & ~rv[:-1, :-1] & ~rv[1:, 1:]
    rv |= diag
    wgt = np.where(rv, np.maximum(wgt, 4.0), wgt)
    wgt = np.where(ford4 & ~road4, np.minimum(np.maximum(wgt, 1.4), 1.6), wgt)
    wgt = np.where(road4, 1.0, wgt)
    blocked = ((wet4 > 0.5) | (marsh4 > 0.45)) & ~road4
    wgt = np.where(blocked, 0.0, wgt)
    travel = np.clip(np.round(wgt * 10), 0, 255).astype(np.uint8)
    log("travel blocked", int((travel == 0).sum()), "of", travel.size)
    # mainland: the largest 4-connected set of open cells (A* moves diagonally only past open
    # corners, so this is exactly what it can reach); islands and enclaves are snapped away from
    lab, nlab = ndi.label(travel > 0)
    sizes = np.bincount(lab.ravel())
    sizes[0] = 0
    order = np.argsort(sizes)[::-1]
    log("travel components", nlab, "largest", [int(sizes[k]) for k in order[:5]])
    reach = np.where(lab == order[0], 255, 0).astype(np.uint8)

    # road anchors: a point on the drawn road per coarse road cell (NaN elsewhere)
    anchor = np.full((CH, CW, 2), np.nan, np.float32)
    for rd in roads_out:
        for x, y in rd["pts"]:
            i, j = int(y // CCELL), int(x // CCELL)
            if 0 <= i < CH and 0 <= j < CW and np.isnan(anchor[i, j, 0]):
                anchor[i, j] = (x, y)

    # ---- flora instances: species, position, scale, seed
    SPEC = ["oak", "pine", "cedar", "olive", "palm", "riparian", "shrub", "reed", "deadtree", "acacia", "rock", "cypress"]
    inst = []
    def scatter(density, sp_id, smin, smax, jitter_seed):
        """density = expected instances per fine cell."""
        rng = np.random.default_rng(jitter_seed)
        cnt = rng.poisson(np.clip(density, 0, 8)).astype(np.int32)
        ys, xs = np.nonzero(cnt)
        reps = cnt[ys, xs]
        ys = np.repeat(ys, reps).astype(np.float32); xs = np.repeat(xs, reps).astype(np.float32)
        x = (xs + rng.random(len(xs)) - 0.5) * CELL
        y = (ys + rng.random(len(ys)) - 0.5) * CELL
        s = smin + (smax - smin) * rng.random(len(xs)) ** 1.5
        sid = np.full(len(xs), sp_id, np.float32)
        inst.append(np.stack([x, y, sid, s, rng.random(len(xs))], axis=1).astype(np.float32))
        log("  flora", SPEC[sp_id], len(xs))
    land = (~wet) & (cls != RIVER)
    fden = forest * land
    scatter(fden * (1 - conifer) * 2.6, 0, 0.8, 1.3, 1)                          # oaks
    scatter(fden * conifer * (1 - smoothstep(1300, 1600, h)) * 2.4, 1, 0.8, 1.3, 2)  # pines
    scatter(fden * smoothstep(1250, 1600, h) * 2.4, 2, 0.9, 1.4, 3)             # cedars
    olive_zone = smoothstep(300, 520, P) * (1 - smoothstep(900, 1300, h)) * smoothstep(0.01, 0.06, slope) * (1 - forest) * land
    scatter(olive_zone * smoothstep(0.45, 0.7, fbm(5.0, 3, seed=6)) * 1.4, 3, 0.7, 1.1, 5)
    palm_zone = (irr > 0.35) * ((P < 330) | (LAT < 31.6)) * land * (h < 600) * (marsh < 0.3)
    scatter(palm_zone * irr * 1.2, 4, 0.8, 1.25, 7)
    rip = np.exp(-np.maximum(river_dist - 0.3, 0) / 0.6) * land * (marsh < 0.5)
    scatter(rip * 1.3, 5, 0.7, 1.15, 8)
    shrub_zone = smoothstep(180, 420, P) * (1 - forest * 0.8) * land * (0.4 + smoothstep(0.02, 0.1, slope)) * (h < 2000)
    scatter(shrub_zone * smoothstep(0.45, 0.8, fn2) * 0.55, 6, 0.6, 1.1, 9)
    scatter(marsh * land * 3.0, 7, 0.7, 1.3, 10)
    scatter(marsh * land * smoothstep(0.6, 0.9, mwarp) * 0.35, 8, 0.7, 1.1, 11)
    acacia_zone = (P < 220) * (irr > 0.12) * land * (h < 900)
    scatter(acacia_zone * 0.25 + (P < 160) * land * smoothstep(0.75, 0.9, fn2) * 0.08, 9, 0.7, 1.2, 12)
    rock_zone = (smoothstep(0.08, 0.22, slope) * 0.35 + (P < 250) * smoothstep(0.03, 0.12, slope) * 0.25 + basalt * 0.15) * land
    scatter(rock_zone * (h > 50) * 0.7, 10, 0.6, 1.4, 13)
    flora = np.concatenate(inst)
    # sort into 32 km blocks
    bx = (flora[:, 0] // BLOCK_KM).astype(np.int32); by = (flora[:, 1] // BLOCK_KM).astype(np.int32)
    nbx = int(math.ceil(SX / BLOCK_KM))
    key = (by * nbx + bx) * 16 + flora[:, 2].astype(np.int32)
    order = np.argsort(key, kind="stable")
    flora = flora[order]; key = key[order]
    hz = sample(h, flora[:, 0], flora[:, 1])
    blocks = []
    uk, starts, counts = np.unique(key, return_index=True, return_counts=True)
    for k, st, ct in zip(uk, starts, counts):
        sp_id = int(k % 16); b = int(k // 16)
        seg_h = hz[st:st + ct]
        blocks.append([int(b % nbx), int(b // nbx), sp_id, int(st), int(ct), round(float(seg_h.min()), 1), round(float(seg_h.max()), 1)])
    log("flora total", len(flora), "blocks", len(blocks))
    fl4 = np.zeros((len(flora), 4), np.float32)
    fl4[:, 0] = flora[:, 0]; fl4[:, 1] = flora[:, 1]
    fl4[:, 2] = flora[:, 2] + np.clip(flora[:, 4], 0, 0.999)     # species + seed fraction
    fl4[:, 3] = flora[:, 3]

    # ---- climate / aux textures
    climate = np.zeros((H, W, 4), np.uint8)
    climate[..., 0] = np.clip(P / 1400.0 * 255, 0, 255)
    climate[..., 1] = np.clip(forest * 255, 0, 255)
    climate[..., 2] = np.clip(basalt * 255, 0, 255)
    climate[..., 3] = np.clip(redrock * 255, 0, 255)
    aux = np.zeros((H, W, 4), np.uint8)
    aux[..., 0] = np.clip(marsh * 255, 0, 255)
    aux[..., 1] = np.clip(dunes * 255, 0, 255)
    aux[..., 2] = np.clip(irr * 255, 0, 255)
    aux[..., 3] = np.clip(salt * 255, 0, 255)
    # water mask for the water shader: 1 water, soft edge; dilate so the plane tucks under the shore
    wm = ndi.binary_dilation(wet, iterations=2)
    water_d = water.copy()
    # spread lake/sea levels into the dilated rim (nearest water level)
    _, (wy, wx) = ndi.distance_transform_edt(~wet, return_indices=True)
    water_d = np.where(wm, water[wy, wx], -9999.0).astype(np.float32)
    water_d = np.stack([water_d, wet.astype(np.float32)], axis=-1)

    # ---- write
    h = carve_shores(h, water_d)
    h.astype(np.float32).tofile(os.path.join(out_dir, "height.f32"))
    water_d.astype(np.float32).tofile(os.path.join(out_dir, "water.f32"))
    cls.tofile(os.path.join(out_dir, "class.u8"))
    climate.tofile(os.path.join(out_dir, "climate.u8"))
    aux.tofile(os.path.join(out_dir, "cover.u8"))
    travel.tofile(os.path.join(out_dir, "travel.u8"))
    reach.tofile(os.path.join(out_dir, "reach.u8"))
    np.nan_to_num(anchor, nan=-1.0).astype(np.float32).tofile(os.path.join(out_dir, "anchor.f32"))
    fl4.astype(np.float32).tofile(os.path.join(out_dir, "flora.f32"))
    towns_out = {k: [round(g2m(*v)[0], 2), round(g2m(*v)[1], 2)] for k, v in TOWNS.items()}
    CHK = 64
    nchx, nchy = int(math.ceil((W - 1) / CHK)), int(math.ceil((H - 1) / CHK))
    top = np.maximum(h, np.where(water_d[..., 0] > -9000, water_d[..., 0], -99999))
    ch_min, ch_max = [], []
    for j in range(nchy):
        for i in range(nchx):
            blk_ = top[j * CHK:min(H, (j + 1) * CHK + 1), i * CHK:min(W, (i + 1) * CHK + 1)]
            ch_min.append(round(float(h[j * CHK:min(H, (j + 1) * CHK + 1), i * CHK:min(W, (i + 1) * CHK + 1)].min()), 1))
            ch_max.append(round(float(blk_.max()), 1))
    meta = {
        "version": 3, "source": "NOAA NCEI ETOPO 2022 15 arc-second surface elevation (public domain)",
        "window": {"lat_max": LAT_MAX, "lat_min": LAT_MIN, "lon_min": LON_MIN, "lon_max": LON_MAX,
                   "km_per_lat": KM_LAT, "km_per_lon": KM_LON},
        "size_km": [SX, SY], "cell": CELL, "w": W, "h": H, "ccell": CCELL, "cw": CW, "ch": CH,
        "classes": CLASS_NAMES, "speed": [SPEED[i] for i in range(12)], "species": SPEC, "block_km": BLOCK_KM,
        "flora_blocks": blocks, "rivers": rivers_out, "roads": roads_out, "lakes": lake_info,
        "fords": fords_out, "towns": towns_out,
        "marshes": [m[0] for m in MARSHES],
        "chunks": {"size": CHK, "nx": nchx, "ny": nchy, "min": ch_min, "max": ch_max},
    }
    with open(os.path.join(out_dir, "geo.json"), "w") as f:
        json.dump(meta, f, separators=(",", ":"))

    # ---- preview
    shade = ndi.gaussian_filter(h, 1.0)
    gy, gx = np.gradient(shade, CELL * 1000 / 4)
    hill = np.clip(0.75 + (-gx * 0.7 - gy * 0.7) * 0.9, 0.25, 1.3)
    pal = np.array([[30, 70, 140], [50, 100, 170], [120, 160, 70], [150, 150, 90], [140, 130, 120], [215, 190, 140],
                    [40, 100, 40], [70, 100, 80], [70, 140, 220], [220, 210, 160], [120, 60, 40], [255, 80, 80]], np.float32)
    img = pal[cls] * hill[..., None]
    img[road_cells > 0] = [110, 50, 30]
    Image.fromarray(np.clip(img, 0, 255).astype(np.uint8)).save(os.path.join(out_dir, "preview.png"))
    Image.fromarray(np.clip(P / 1200 * 255, 0, 255).astype(np.uint8)).save(os.path.join(out_dir, "rain.png"))
    log("done")


if __name__ == "__main__":
    if sys.argv[1] == "--carve":
        carve_only(sys.argv[2])
    elif sys.argv[1] == "--beyond":
        build_beyond(sys.argv[2], sys.argv[3])
    else:
        main(sys.argv[1], sys.argv[2])
        build_beyond(sys.argv[1], sys.argv[2])
