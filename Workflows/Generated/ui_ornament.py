"""Procedural faction ornament for the UI (exact geometry, no ML) -> Crusade/assets/generated/ui/.

Everything is drawn at 2x the UI's authored size (ui/ornate_box.gd draws nine-patches at half
scale, so frames stay crisp up to 2560x1440 and with the UI-scale setting). Shapes are rasterised
with Pillow at 4x supersampling; metal is lit from a bevel height field with numpy.

Latin (crusader) side: Gothic illuminated-manuscript frame (gold leaf, lapis, vermilion), diaper
pattern, Jerusalem cross (cross potent between four crosslets), Templar cross pattee, rose-window
minimap ring, lancet-arch niche with tracery, wax seal, crest = Argent, a cross potent between four
crosslets Or (the arms of the Kingdom of Jerusalem).
Islamic (sultanate) side: inlaid brass frame (Mosul-style silver wire, turquoise tile band), an
8-fold star-and-cross girih (Hankin's polygons-in-contact on the 4.8.8 tiling, contact angle 67.5),
khatam star, astrolabe minimap ring, horseshoe-arch niche in an alfiz with girih spandrels, brass
medallion, crest = round shield, Ayyubid yellow, with the eagle of Saladin (silhouette traced from a
Z-Image candidate, see ui_art2.py) or a procedural fallback eagle.

python ui_ornament.py [name ...]      (default: everything)
"""
import math, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
import nimg

WS = Path(__file__).resolve().parent
DST = WS.parent.parent / 'Crusade' / 'assets' / 'generated' / 'ui'
PREVIEW = WS / 'preview'
SS = 4
rng = np.random.default_rng(583)

# ------------------------------------------------------------------ palette (linear-ish sRGB 0..1)
INK = (0.025, 0.018, 0.014)
GOLD = [(0.0, (0.30, 0.17, 0.05)), (0.45, (0.72, 0.52, 0.20)), (0.75, (0.93, 0.76, 0.40)), (1.0, (1.0, 0.95, 0.72))]
BRASS = [(0.0, (0.24, 0.18, 0.08)), (0.45, (0.66, 0.54, 0.27)), (0.75, (0.86, 0.75, 0.45)), (1.0, (0.99, 0.95, 0.76))]
SILVER = [(0.0, (0.30, 0.32, 0.35)), (0.5, (0.70, 0.72, 0.75)), (1.0, (0.98, 0.98, 1.0))]
LAPIS = (0.11, 0.19, 0.52)
LAPIS_DEEP = (0.05, 0.08, 0.24)
VERMILION = (0.74, 0.15, 0.09)
RUBY = (0.52, 0.05, 0.07)
EMERALD = (0.07, 0.38, 0.26)
TURQ = (0.10, 0.56, 0.58)
TURQ_HI = (0.42, 0.84, 0.80)
CRUS_BG = (0.072, 0.050, 0.048)
SULT_BG = (0.030, 0.047, 0.090)
WAX = (0.50, 0.05, 0.04)
SAFFRON = (0.93, 0.70, 0.16)


# ------------------------------------------------------------------ raster helpers
def new(w, h):
    return np.zeros((h, w, 4), np.float32)


def over(img, rgb, a):
    """Composite a colour (rgb tuple or HxWx3) with coverage a (HxW) over straight-alpha img."""
    a = np.clip(a, 0, 1)[..., None]
    rgb = np.asarray(rgb, np.float32)
    if rgb.ndim == 1:
        rgb = rgb[None, None, :]
    da = img[..., 3:4]
    oa = a + da * (1 - a)
    orgb = (rgb * a + img[..., :3] * da * (1 - a)) / np.maximum(oa, 1e-6)
    img[..., :3] = orgb
    img[..., 3:4] = oa
    return img


def mask(w, h, fn):
    """fn(draw, s) draws white shapes at supersample scale s; returns HxW coverage."""
    m = Image.new('L', (w * SS, h * SS), 0)
    fn(ImageDraw.Draw(m), SS)
    m = m.resize((w, h), Image.BOX)
    return np.asarray(m, np.float32) / 255


def poly(pts, s):
    return [(x * s, y * s) for x, y in pts]


def save(img, name, size=None):
    out = np.clip(img, 0, 1)
    im = Image.fromarray((out * 255 + 0.5).astype(np.uint8), 'RGBA')
    if size:
        im = im.resize(size, Image.LANCZOS)
    DST.mkdir(parents=True, exist_ok=True)
    im.save(DST / f'{name}.png', optimize=True)
    print('ornament', name, im.size)
    return im


def ramp(t, stops):
    t = np.clip(t, 0, 1)
    out = np.zeros(t.shape + (3,), np.float32)
    for i in range(len(stops) - 1):
        p0, c0 = stops[i]
        p1, c1 = stops[i + 1]
        k = np.clip((t - p0) / (p1 - p0), 0, 1)[..., None]
        sel = ((t >= p0) & (t <= p1))[..., None] if i else (t <= p1)[..., None]
        seg = np.asarray(c0, np.float32) * (1 - k) + np.asarray(c1, np.float32) * k
        out = np.where(sel, seg, out)
    return out


def lit(height, strength=1.0, light=(-0.55, -0.75, 0.62)):
    """Lambert + Blinn spec from a height field (pixels). Returns ~0..1.2 shade."""
    gy, gx = np.gradient(height)
    n = np.stack([-gx * strength, -gy * strength, np.ones_like(height)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    L = np.asarray(light, np.float32)
    L /= np.linalg.norm(L)
    Hv = L + np.asarray([0, 0, 1.0], np.float32)
    Hv /= np.linalg.norm(Hv)
    d = np.clip((n * L).sum(-1), 0, 1)
    spec = np.clip((n * Hv).sum(-1), 0, 1) ** 24
    return np.clip(d * 0.85 + spec * 0.6, 0, 1.2)


def metal(m, stops, bevel=3.0, strength=2.5, base=0.0, grain=0.04):
    """Colour for a metal shape with coverage m: bevelled by blurring the mask into a height field."""
    hgt = nimg.blur(m, bevel) * 10.0
    sh = lit(hgt, strength)
    n = noise(m.shape, 6) * grain
    t = np.clip(0.18 + sh * 0.78 + base + n, 0, 1)
    return ramp(t, stops)


def noise(shape, sigma, wrap=False):
    n = rng.standard_normal(shape).astype(np.float32)
    n = nimg.blur(n, sigma, wrap=wrap)
    return n / (n.std() + 1e-6)


def edge_dist(w, h):
    y, x = np.mgrid[0:h, 0:w].astype(np.float32) + 0.5
    return np.minimum(np.minimum(x, y), np.minimum(w - x, h - y))


def band(d, a, b, soft=0.7):
    """Coverage of a <= d < b with AA."""
    return np.clip(np.minimum(d - a, b - d) / soft + 0.5, 0, 1)


def stroke_lines(w, h, segs, width, wrap=None):
    """Lines (x0,y0,x1,y1) in pixels; wrap=(P) draws all 3x3 periodic copies."""
    def fn(d, s):
        offs = [(0, 0)] if not wrap else [(i * wrap, j * wrap) for i in (-1, 0, 1) for j in (-1, 0, 1)]
        for ox, oy in offs:
            for x0, y0, x1, y1 in segs:
                d.line([((x0 + ox) * s, (y0 + oy) * s), ((x1 + ox) * s, (y1 + oy) * s)], fill=255, width=max(1, int(round(width * s))))
                r = width * s / 2
                for px, py in ((x0 + ox, y0 + oy), (x1 + ox, y1 + oy)):
                    d.ellipse([px * s - r, py * s - r, px * s + r, py * s + r], fill=255)
    return mask(w, h, fn)


# ------------------------------------------------------------------ geometry: crosses, stars, girih
def rects_mask(w, h, rects):
    """rects in pixel coords (x0,y0,x1,y1)."""
    def fn(d, s):
        for x0, y0, x1, y1 in rects:
            d.rectangle([x0 * s, y0 * s, x1 * s - 1, y1 * s - 1], fill=255)
    return mask(w, h, fn)


def cross_potent_rects(cx, cy, size):
    """Jerusalem cross: a cross potent (T-ended arms) between four crosslets. size = overall span."""
    S = size
    aw = S * 0.13          # arm width
    span = S * 0.42        # half span of the main cross to the bar centre
    bar_l = S * 0.30       # potent bar length
    bar_w = S * 0.10
    r = [(cx - aw / 2, cy - span, cx + aw / 2, cy + span), (cx - span, cy - aw / 2, cx + span, cy + aw / 2)]
    for sx, sy in ((0, -1), (0, 1)):
        y = cy + sy * (span - bar_w / 2)
        r.append((cx - bar_l / 2, y - bar_w / 2, cx + bar_l / 2, y + bar_w / 2))
    for sx in (-1, 1):
        x = cx + sx * (span - bar_w / 2)
        r.append((x - bar_w / 2, cy - bar_l / 2, x + bar_w / 2, cy + bar_l / 2))
    cl = S * 0.17          # crosslet span
    cw = S * 0.055
    off = S * 0.24
    for qx in (-1, 1):
        for qy in (-1, 1):
            x, y = cx + qx * off, cy + qy * off
            r.append((x - cw / 2, y - cl / 2, x + cw / 2, y + cl / 2))
            r.append((x - cl / 2, y - cw / 2, x + cl / 2, y + cw / 2))
    return r


def pattee_pts(cx, cy, R, w0, w1, concave=0.0):
    """Cross pattee: four arms narrow at the centre, flaring to the ends. Returns 4 polygons."""
    out = []
    for k in range(4):
        a = k * math.pi / 2
        ux, uy = math.cos(a), math.sin(a)
        vx, vy = -uy, ux
        pts = [(cx + vx * w0, cy + vy * w0), (cx + ux * R + vx * w1, cy + uy * R + vy * w1)]
        if concave:
            for i in range(1, 8):
                t = i / 8
                s = (1 - 2 * t)
                dep = concave * math.sin(t * math.pi)
                pts.append((cx + ux * (R - dep) + vx * w1 * s, cy + uy * (R - dep) + vy * w1 * s))
        pts += [(cx + ux * R - vx * w1, cy + uy * R - vy * w1), (cx - vx * w0, cy - vy * w0)]
        out.append(pts)
    return out


def star8_pts(cx, cy, R, rot=0.0):
    """Khatam: union of two squares (as one 16-gon outline). R = circumradius."""
    pts = []
    ri = R * math.cos(math.pi / 4) / math.cos(math.pi / 8)  # inner vertex radius of two overlapping squares
    for i in range(16):
        a = rot + i * math.pi / 8 - math.pi / 2
        r = R if i % 2 == 0 else ri
        pts.append((cx + math.cos(a) * r, cy + math.sin(a) * r))
    return pts


def girih_segments(P):
    """Star-and-cross (the Kashan tile pattern): khatam stars (two overlapping squares) on a checkerboard
    lattice, circumradius P/(2*sqrt 2) so diagonal neighbours meet tip to tip and their square edges run on
    as straight lines; the crosses are the space between. An inner star rotated by 22.5 deg sits in each.
    Returns segments covering one period [0,P)^2 (drawn with wrap)."""
    R = P / (2 * math.sqrt(2))
    segs = []
    for cx, cy in ((0, 0), (P, 0), (0, P), (P, P), (P / 2, P / 2)):
        for rr, rot in ((R, 0.0), (R * 0.46, math.pi / 8)):
            pts = star8_pts(cx, cy, rr, rot)
            for i in range(16):
                x0, y0 = pts[i]
                x1, y1 = pts[(i + 1) % 16]
                segs.append((x0, y0, x1, y1))
    return segs


def girih_tile(P, width, fill_stars=False):
    """Seamless girih line tile (coverage) of period P pixels."""
    segs = girih_segments(P)
    return stroke_lines(P, P, segs, width, wrap=P)


# ------------------------------------------------------------------ assets
def frame_crusader():
    W = 256
    d = edge_dist(W, W)
    img = new(W, W)
    # interior: dark oxblood ink, gentle inner shadow, faint gold diaper (period 40)
    bg = np.ones((W, W, 3), np.float32) * np.asarray(CRUS_BG, np.float32)
    shade = np.clip((d - 22) / 26, 0, 1) * 0.35 + 0.65
    bg *= shade[..., None]
    img = over(img, bg, (d >= 22).astype(np.float32))
    y, x = np.mgrid[0:W, 0:W].astype(np.float32) + 0.5
    P = 40.0
    u = (x + y) % P
    v = (x - y) % P
    lat = np.minimum(np.minimum(u, P - u), np.minimum(v, P - v))
    lat_a = np.clip(1.1 - lat, 0, 1) * 0.10
    # little crosslets in the lozenge centres
    cxm = (x % P) - P / 2
    cym = (y % P) - P / 2
    cross = (np.minimum(np.abs(cxm), np.abs(cym)) < 0.9) & (np.maximum(np.abs(cxm), np.abs(cym)) < 4.2)
    dots = ((((x + P / 2) % P) - P / 2) ** 2 + (((y + P / 2) % P) - P / 2) ** 2) < 2.2
    pat = np.clip(lat_a + cross * 0.13 + dots * 0.10, 0, 1) * (d >= 24)
    img = over(img, (0.95, 0.75, 0.38), pat)
    # bands from the outer edge
    img = over(img, INK, band(d, 0, 2.2))
    rail = band(d, 2, 10)
    prof = np.sin(np.clip((d - 2) / 8, 0, 1) * math.pi)
    gl = ramp(np.clip(0.25 + prof * 0.7 + noise((W, W), 1.2) * 0.04 - ((d - 2) / 8) * 0.12, 0, 1), GOLD)
    img = over(img, gl, rail)
    # punched dots in the gold (period 10 along both axes, centred in the rail)
    along = np.where(np.minimum(x, W - x) < np.minimum(y, W - y), y, x)
    pd = ((along % 10) - 5) ** 2 + (d - 6) ** 2
    img = over(img, (0.45, 0.28, 0.08), np.clip(1.6 - np.sqrt(pd), 0, 1) * 0.6 * rail)
    img = over(img, INK, band(d, 10, 12))
    lap = band(d, 12, 19)
    lprof = np.sin(np.clip((d - 12) / 7, 0, 1) * math.pi)
    img = over(img, np.asarray(LAPIS, np.float32) * (0.75 + 0.35 * lprof)[..., None], lap)
    # white penwork filigree on the lapis: tiny dashes every 8 px
    fil = ((along % 8) < 3.5) & (np.abs(d - 15.5) < 0.6)
    img = over(img, (0.92, 0.92, 0.98), fil * 0.55 * lap)
    img = over(img, INK, band(d, 19, 21))
    img = over(img, VERMILION, band(d, 21, 23))
    img = over(img, (0.02, 0.01, 0.01), band(d, 23, 24) * 0.6)
    # corner bosses: gold quatrefoil, lapis field, vermilion cross
    for cx, cy in ((22, 22), (W - 22, 22), (22, W - 22), (W - 22, W - 22)):
        qm = mask(W, W, lambda dr, s, cx=cx, cy=cy: [dr.ellipse([(cx + ox - 9.5) * s, (cy + oy - 9.5) * s, (cx + ox + 9.5) * s, (cy + oy + 9.5) * s], fill=255)
                                                     for ox, oy in ((-7.5, 0), (7.5, 0), (0, -7.5), (0, 7.5))] + [dr.rectangle([(cx - 8) * s, (cy - 8) * s, (cx + 8) * s, (cy + 8) * s], fill=255)])
        sh = nimg.blur(qm, 2.0)
        img = over(img, (0, 0, 0), np.clip(sh * 1.4 - qm, 0, 1) * 0.7)
        img = over(img, INK, np.clip(nimg.blur(qm, 0.8) * 1.6, 0, 1))
        img = over(img, metal(qm, GOLD, 2.2, 3.0), qm)
        inner = mask(W, W, lambda dr, s, cx=cx, cy=cy: [dr.ellipse([(cx + ox - 6.3) * s, (cy + oy - 6.3) * s, (cx + ox + 6.3) * s, (cy + oy + 6.3) * s], fill=255)
                                                        for ox, oy in ((-7.5, 0), (7.5, 0), (0, -7.5), (0, 7.5))] + [dr.rectangle([(cx - 6) * s, (cy - 6) * s, (cx + 6) * s, (cy + 6) * s], fill=255)])
        img = over(img, np.asarray(LAPIS_DEEP, np.float32) + 0.05, inner)
        cm = mask(W, W, lambda dr, s, cx=cx, cy=cy: [dr.polygon(poly(p, s), fill=255) for p in pattee_pts(cx, cy, 9.0, 1.2, 4.2)])
        img = over(img, metal(cm, GOLD, 1.0, 2.0, 0.1), cm)
    save(img, 'frame_crusader')


def frame_sultanate():
    W = 256
    d = edge_dist(W, W)
    img = new(W, W)
    bg = np.ones((W, W, 3), np.float32) * np.asarray(SULT_BG, np.float32)
    shade = np.clip((d - 22) / 26, 0, 1) * 0.35 + 0.65
    bg *= shade[..., None]
    img = over(img, bg, (d >= 21).astype(np.float32))
    # faint girih (period 80 = two tiles across the 160 px centre)
    g = girih_tile(80, 1.3)
    gt = np.tile(g, (4, 4))[:W, :W]
    # align the tile phase so the nine-patch centre (48..208) holds whole periods
    gt = np.roll(gt, (48 % 80, 48 % 80), (0, 1))
    img = over(img, (0.86, 0.72, 0.42), gt * 0.11 * (d >= 23))
    y, x = np.mgrid[0:W, 0:W].astype(np.float32) + 0.5
    along = np.where(np.minimum(x, W - x) < np.minimum(y, W - y), y, x)
    img = over(img, INK, band(d, 0, 2.2))
    rail = band(d, 2, 11)
    prof = np.sin(np.clip((d - 2) / 9, 0, 1) * math.pi)
    br = ramp(np.clip(0.22 + prof * 0.72 + noise((W, W), 1.0) * 0.05, 0, 1), BRASS)
    img = over(img, br, rail)
    # Mosul silver wire inlay: a dark channel with a bright wire, and a small chevron rhythm
    img = over(img, (0.10, 0.08, 0.05), band(d, 5.6, 7.6) * 0.9)
    img = over(img, ramp(np.clip(0.55 + 0.4 * np.sin(along * 0.7), 0, 1), SILVER), band(d, 6.0, 7.2))
    img = over(img, INK, band(d, 11, 13))
    tb = band(d, 13, 19)
    tprof = np.sin(np.clip((d - 13) / 6, 0, 1) * math.pi)
    img = over(img, np.asarray(TURQ, np.float32) * (0.7 + 0.45 * tprof)[..., None], tb)
    # tile joints and cobalt dots on the turquoise band
    joint = (np.abs((along % 12) - 6) > 5.4)
    img = over(img, (0.05, 0.12, 0.14), joint * tb * 0.8)
    dot = ((along % 12) - 6) ** 2 + (d - 16) ** 2 < 2.0
    img = over(img, (0.10, 0.16, 0.48), dot * tb)
    img = over(img, INK, band(d, 19, 20.5))
    img = over(img, ramp(np.full((W, W), 0.6, np.float32), BRASS), band(d, 20.5, 22))
    img = over(img, (0.0, 0.0, 0.0), band(d, 22, 23) * 0.5)
    for cx, cy in ((21, 21), (W - 21, 21), (21, W - 21), (W - 21, W - 21)):
        sm = mask(W, W, lambda dr, s, cx=cx, cy=cy: dr.polygon(poly(star8_pts(cx, cy, 19.5), s), fill=255))
        img = over(img, (0, 0, 0), np.clip(nimg.blur(sm, 2.2) * 1.5 - sm, 0, 1) * 0.7)
        img = over(img, INK, np.clip(nimg.blur(sm, 0.8) * 1.6, 0, 1))
        img = over(img, metal(sm, BRASS, 2.0, 3.0), sm)
        im2 = mask(W, W, lambda dr, s, cx=cx, cy=cy: dr.polygon(poly(star8_pts(cx, cy, 13.5), s), fill=255))
        img = over(img, np.asarray(TURQ, np.float32) * 0.95, im2)
        img = over(img, (0.03, 0.06, 0.10), np.clip(im2 - mask(W, W, lambda dr, s, cx=cx, cy=cy: dr.polygon(poly(star8_pts(cx, cy, 12.0), s), fill=255)), 0, 1))
        dm = mask(W, W, lambda dr, s, cx=cx, cy=cy: dr.ellipse([(cx - 4.2) * s, (cy - 4.2) * s, (cx + 4.2) * s, (cy + 4.2) * s], fill=255))
        img = over(img, metal(dm, SILVER, 1.0, 2.0), dm)
    save(img, 'frame_sultanate')


def pattern_girih():
    """512 px seamless girih tile (white strapwork with dark edges) for tinted overlays."""
    P = 256
    core = girih_tile(P, 3.2)
    edge = girih_tile(P, 6.0)
    img = new(P, P)
    img = over(img, (0, 0, 0), edge * 0.85)
    img = over(img, (1, 1, 1), core)
    im = save(img, 'pattern_girih')
    big = Image.new('RGBA', (512, 512))
    for i in range(2):
        for j in range(2):
            big.paste(im, (i * 256, j * 256))
    big.save(DST / 'pattern_girih.png', optimize=True)


def pattern_diaper():
    """256 px seamless Gothic diaper (lozenge lattice, quatrefoils, crosslets), white on clear."""
    P = 256
    y, x = np.mgrid[0:P, 0:P].astype(np.float32) + 0.5
    Q = 64.0
    u = (x + y) % Q
    v = (x - y) % Q
    lat = np.minimum(np.minimum(u, Q - u), np.minimum(v, Q - v))
    img = new(P, P)
    img = over(img, (0, 0, 0), np.clip(3.4 - lat, 0, 1) * 0.8)
    img = over(img, (1, 1, 1), np.clip(1.6 - lat, 0, 1))
    def qf(dr, s):
        for i in range(-1, 6):
            for j in range(-1, 6):
                cx, cy = i * Q / 2 * 2 + Q / 2, j * Q + Q / 2
                for (ox, oy) in ((0, 0), (Q / 2, Q / 2)):
                    px, py = (cx + ox) % (P + Q) - Q / 2, (cy + oy) % (P + Q) - Q / 2
                    for dx, dy in ((-4.5, 0), (4.5, 0), (0, -4.5), (0, 4.5)):
                        r = 5.0
                        dr.ellipse([(px + dx - r) * s, (py + dy - r) * s, (px + dx + r) * s, (py + dy + r) * s], outline=255, width=int(1.6 * s))
    m = mask(P, P, qf)
    img = over(img, (1, 1, 1), m * 0.9)
    dots = ((((x) % Q) - 0) ** 2 + ((y % Q) - 0) ** 2) < 6
    img = over(img, (1, 1, 1), dots.astype(np.float32))
    save(img, 'pattern_diaper')


def emblem_jerusalem(name='cross_jerusalem', S=256, outline=True):
    img = new(S, S)
    rs = cross_potent_rects(S / 2, S / 2, S * 0.96)
    m = rects_mask(S, S, rs)
    if outline:
        o = np.clip(nimg.blur(m, S / 128) * 3.0, 0, 1)
        o = np.maximum(o, nimg.maxf(m, int(S / 40) | 1) if hasattr(nimg, 'maxf') else o)
        img = over(img, (0.10, 0.05, 0.02), o)
    img = over(img, metal(m, GOLD, S / 110, 2.6, 0.05), m)
    return save(img, name), m


def emblem_pattee(name='cross_pattee', S=128):
    img = new(S, S)
    polys = pattee_pts(S / 2, S / 2, S * 0.46, S * 0.07, S * 0.23, concave=S * 0.04)
    m = mask(S, S, lambda dr, s: [dr.polygon(poly(p, s), fill=255) for p in polys])
    o = np.clip(nimg.maxf(m, max(2, S // 40) | 1) if hasattr(nimg, 'maxf') else m, 0, 1)
    img = over(img, (0.95, 0.85, 0.55), o)
    img = over(img, (0.18, 0.08, 0.03), np.clip(o - nimg.maxf(m, max(1, S // 80) | 1), 0, 1) * 0.6)
    sh = lit(nimg.blur(m, S / 60) * 8, 2.0)
    col = np.asarray((0.62, 0.05, 0.05), np.float32) * (0.65 + 0.55 * sh)[..., None]
    img = over(img, col, m)
    save(img, name)


def emblem_star8(name='star8', S=256):
    img = new(S, S)
    c = S / 2
    m = mask(S, S, lambda dr, s: dr.polygon(poly(star8_pts(c, c, S * 0.47), s), fill=255))
    img = over(img, INK, np.clip(nimg.blur(m, S / 120) * 2.5, 0, 1))
    img = over(img, metal(m, BRASS, S / 70, 2.8), m)
    # silver wire outline inside
    m2 = mask(S, S, lambda dr, s: dr.polygon(poly(star8_pts(c, c, S * 0.39), s), fill=255))
    m3 = mask(S, S, lambda dr, s: dr.polygon(poly(star8_pts(c, c, S * 0.36), s), fill=255))
    img = over(img, ramp(np.full((S, S), 0.8, np.float32), SILVER), np.clip(m2 - m3, 0, 1))
    img = over(img, np.asarray(TURQ, np.float32), m3)
    # inner rosette: smaller khatam in deep lapis and a silver boss
    m4 = mask(S, S, lambda dr, s: dr.polygon(poly(star8_pts(c, c, S * 0.22, math.pi / 8), s), fill=255))
    img = over(img, (0.06, 0.10, 0.30), m4)
    m5 = mask(S, S, lambda dr, s: dr.ellipse([c - S * 0.07 * 1, c - S * 0.07, c + S * 0.07, c + S * 0.07] if False else [(c - S * 0.07) * s, (c - S * 0.07) * s, (c + S * 0.07) * s, (c + S * 0.07) * s], fill=255))
    img = over(img, metal(m5, SILVER, S / 120, 2.0), m5)
    save(img, name)


# ---------------------------------------------------------------- eagle
def eagle_mask(S):
    """Eagle of Saladin silhouette. Prefers a traced Z-Image candidate (raw/ui2_eagle_pick.png, black on
    white); falls back to a procedural heraldic eagle displayed."""
    src = WS / 'raw' / 'ui2_eagle_pick.png'
    if src.exists():
        im = Image.open(src).convert('L')
        a = 1.0 - np.asarray(im, np.float32) / 255
        a = np.clip((a - 0.35) / 0.3, 0, 1)
        ys, xs = np.nonzero(a > 0.5)
        x0, x1, y0, y1 = xs.min(), xs.max(), ys.min(), ys.max()
        half = max(x1 - x0, y1 - y0) / 2 * 1.04
        cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
        crop = Image.fromarray((a * 255).astype(np.uint8)).crop((int(cx - half), int(cy - half), int(cx + half), int(cy + half)))
        return np.asarray(crop.resize((S, S), Image.LANCZOS), np.float32) / 255
    return eagle_proc(S)


def eagle_proc(S):
    def fn(d, s):
        k = S * s
        P = lambda pts: [(x * k, y * k) for x, y in pts]
        # body and neck
        d.ellipse(P([(0.40, 0.30), (0.60, 0.68)]), fill=255)
        d.polygon(P([(0.44, 0.33), (0.56, 0.33), (0.55, 0.24), (0.45, 0.24)]), fill=255)
        # head in profile (facing left) with hooked beak
        d.ellipse(P([(0.40, 0.12), (0.56, 0.27)]), fill=255)
        d.polygon(P([(0.42, 0.16), (0.31, 0.19), (0.30, 0.225), (0.335, 0.215), (0.43, 0.23)]), fill=255)
        # wings: raised, five long separated feathers each
        for side in (-1, 1):
            cxp = 0.5 + side * 0.07
            for i in range(6):
                a0 = math.radians(-78 + i * 21)  # from almost up to slightly down
                L = 0.40 - abs(i - 1.5) * 0.025
                bx, by = cxp, 0.38 + i * 0.03
                ex = bx + side * math.cos(a0) * L
                ey = by + math.sin(a0) * L
                wv = 0.036 - i * 0.002
                nx, ny = -math.sin(a0) * side, math.cos(a0)
                d.polygon(P([(bx - nx * wv, by - ny * wv * 0.4), (ex - nx * wv * 0.5, ey - ny * wv * 0.5), (ex + side * 0.012, ey + 0.004),
                             (ex + nx * wv * 0.6, ey + ny * wv * 0.6), (bx + nx * wv, by + ny * wv)]), fill=255)
            # wing shoulder mass
            d.polygon(P([(0.5, 0.33), (0.5 + side * 0.30, 0.16), (0.5 + side * 0.36, 0.30), (0.5 + side * 0.20, 0.50), (0.5, 0.52)]), fill=255)
        # tail fan
        for i in range(5):
            a = math.radians(90 + (i - 2) * 13)
            d.polygon(P([(0.5 - 0.025, 0.62), (0.5 + 0.025, 0.62), (0.5 + math.cos(a) * 0.26 + 0.022, 0.62 + math.sin(a) * 0.26),
                         (0.5 + math.cos(a) * 0.27, 0.62 + math.sin(a) * 0.28), (0.5 + math.cos(a) * 0.26 - 0.022, 0.62 + math.sin(a) * 0.26)]), fill=255)
        # legs and talons
        for side in (-1, 1):
            d.polygon(P([(0.5 + side * 0.03, 0.60), (0.5 + side * 0.07, 0.60), (0.5 + side * 0.17, 0.75), (0.5 + side * 0.14, 0.77)]), fill=255)
            for t in range(3):
                a = math.radians(70 + side * (t - 1) * 30 + (0 if side > 0 else 40))
                bx, by = 0.5 + side * 0.155, 0.76
                d.line(P([(bx, by), (bx + side * 0.05 * math.cos(math.radians(t * 35 - 20)), by + 0.05 * math.sin(math.radians(t * 35 + 10)))]), fill=255, width=int(0.016 * k))
    return mask(S, S, fn)


def emblem_eagle(name='eagle', S=512):
    m = eagle_mask(S)
    img = new(S, S)
    img = over(img, INK, np.clip(nimg.blur(m, S / 200) * 3, 0, 1))
    img = over(img, metal(m, GOLD, S / 160, 2.4, 0.02), m)
    save(img, name)
    return m


# ---------------------------------------------------------------- crests
def heater_pts(S, inset=0.0):
    top, left, right, bottom = S * 0.06 + inset, S * 0.13 + inset, S * 0.87 - inset, S * 0.96 - inset
    pts = [(left, top), (right, top)]
    for i in range(41):
        t = i / 40
        x = right - (right - S / 2) * (t ** 1.6)
        y = top + 0.40 * (bottom - top) + (bottom - top) * 0.60 * math.sin(t * math.pi / 2)
        pts.append((x, y))
    for i in range(41):
        t = 1 - i / 40
        x = left + (S / 2 - left) * (t ** 1.6)
        y = top + 0.40 * (bottom - top) + (bottom - top) * 0.60 * math.sin(t * math.pi / 2)
        pts.append((x, y))
    return pts


def crest_crusader(S=512):
    """Argent, a cross potent between four crosslets Or (Kingdom of Jerusalem), on a heater shield."""
    img = new(S, S)
    outer = mask(S, S, lambda d, s: d.polygon(poly(heater_pts(S), s), fill=255))
    inner = mask(S, S, lambda d, s: d.polygon(poly(heater_pts(S, S * 0.035), s), fill=255))
    img = over(img, (0, 0, 0), np.clip(nimg.blur(outer, S / 60) * 1.2, 0, 1) * 0.5)
    img = over(img, metal(outer, GOLD, S / 90, 2.6, -0.05), outer)
    y, x = np.mgrid[0:S, 0:S].astype(np.float32) / S
    bulge = 1.0 - ((x - 0.5) ** 2 * 2.2 + (y - 0.42) ** 2 * 1.2)
    tex = noise((S, S), 3) * 0.015 + noise((S, S), 14) * 0.02
    field = np.stack([0.86 + bulge * 0.10, 0.87 + bulge * 0.10, 0.90 + bulge * 0.09], -1) + tex[..., None]
    field *= (0.78 + 0.22 * np.clip(1.15 - y, 0, 1))[..., None]
    img = over(img, field, inner)
    img = over(img, (0, 0, 0), np.clip(inner - nimg.blur(inner, S / 50), 0, 1) * 0.5)
    rs = cross_potent_rects(S / 2, S * 0.44, S * 0.66)
    m = rects_mask(S, S, rs)
    img = over(img, (0.20, 0.10, 0.03), np.clip(nimg.maxf(m, 5) if hasattr(nimg, 'maxf') else m, 0, 1) * inner)
    img = over(img, metal(m, GOLD, S / 220, 2.8, 0.08), m)
    save(img, 'crest_crusader')


def crest_sultanate(S=512, eagle=None):
    """Round shield (turs): inlaid brass rim, Ayyubid yellow field, the eagle of Saladin."""
    img = new(S, S)
    c = S / 2
    def disc(r):
        return mask(S, S, lambda d, s: d.ellipse([(c - r) * s, (c - r) * s, (c + r) * s, (c + r) * s], fill=255))
    outer = disc(S * 0.48)
    img = over(img, (0, 0, 0), np.clip(nimg.blur(outer, S / 60) * 1.2, 0, 1) * 0.5)
    img = over(img, metal(outer, BRASS, S / 90, 2.6), outer)
    y, x = np.mgrid[0:S, 0:S].astype(np.float32) + 0.5
    r = np.sqrt((x - c) ** 2 + (y - c) ** 2)
    ang = np.arctan2(y - c, x - c)
    img = over(img, (0.10, 0.07, 0.03), band(r, S * 0.405, S * 0.425) * 0.9)
    img = over(img, ramp(np.clip(0.6 + 0.3 * np.sin(ang * 48), 0, 1), SILVER), band(r, S * 0.409, S * 0.421))
    studs = (np.abs(((ang / (2 * math.pi) * 16) % 1) - 0.5) * 2 * math.pi * S * 0.445 / 16) ** 2 + (r - S * 0.445) ** 2 < (S * 0.014) ** 2
    img = over(img, ramp(np.full((S, S), 0.92, np.float32), BRASS), studs.astype(np.float32))
    band_y = disc(S * 0.395)
    tex = noise((S, S), 2) * 0.012 + noise((S, S), 18) * 0.03
    ycol = np.stack([0.86 + tex * 2, 0.64 + tex * 2, 0.14 + tex], -1)
    img = over(img, ycol, band_y)
    img = over(img, (0.30, 0.15, 0.0), band(r, S * 0.385, S * 0.395) * 0.5)
    field = disc(S * 0.345)
    img = over(img, (0.10, 0.07, 0.02), np.clip(disc(S * 0.353) - field, 0, 1))
    sh = np.clip(1.0 - ((x - c * 0.9) ** 2 + (y - c * 0.85) ** 2) / (S * 0.42) ** 2, 0, 1)
    col = np.stack([0.04 + sh * 0.05, 0.07 + sh * 0.08, 0.20 + sh * 0.20], -1) + tex[..., None] * 0.5
    img = over(img, col, field)
    if eagle is None:
        eagle = eagle_mask(S)
    E = Image.fromarray((eagle * 255).astype(np.uint8)).resize((int(S * 0.56), int(S * 0.56)), Image.LANCZOS)
    em = np.zeros((S, S), np.float32)
    off = (S - E.size[0]) // 2
    em[off:off + E.size[1], off:off + E.size[0]] = np.asarray(E, np.float32) / 255
    em *= field
    img = over(img, (0.0, 0.0, 0.0), np.clip(nimg.blur(em, 2.0) * 2.0, 0, 1) * 0.8)
    img = over(img, metal(em, GOLD, S / 300, 2.2, 0.06), em)
    save(img, 'crest_sultanate')


# ---------------------------------------------------------------- minimap rings (600 px = 2x of 300)
def ring_crusader():
    S, c = 600, 300.0
    R0, R1 = 268.0, 297.0
    y, x = np.mgrid[0:S, 0:S].astype(np.float32) + 0.5
    r = np.sqrt((x - c) ** 2 + (y - c) ** 2)
    ang = np.arctan2(y - c, x - c)
    img = new(S, S)
    img = over(img, (0, 0, 0), band(r, R0 - 3, R1 + 3, 2.5) * 0.6)
    # gold inner and outer rails
    for a, b in ((R0, R0 + 8), (R1 - 8, R1)):
        prof = np.sin(np.clip((r - a) / (b - a), 0, 1) * math.pi)
        img = over(img, ramp(np.clip(0.25 + prof * 0.72 + noise((S, S), 1.0) * 0.04, 0, 1), GOLD), band(r, a, b))
    # stained glass: 32 lights between lead cames, jewel colours, mottled
    seg = 32
    k = (ang / (2 * math.pi) * seg) % seg
    idx = np.floor(k).astype(int)
    pal = np.asarray([LAPIS, RUBY, (0.16, 0.30, 0.66), EMERALD, LAPIS, RUBY, (0.16, 0.30, 0.66), (0.62, 0.42, 0.08)], np.float32)
    col = pal[idx % len(pal)]
    mott = noise((S, S), 2.5) * 0.10 + noise((S, S), 9) * 0.08
    glow = np.sin(np.clip((r - (R0 + 8)) / (R1 - R0 - 16), 0, 1) * math.pi)
    col = col * (0.75 + 0.55 * glow + mott)[..., None]
    gb = band(r, R0 + 8, R1 - 8)
    img = over(img, col, gb)
    # lead cames between lights and along the rails
    fr = np.abs((k % 1) - 0.5) * 2  # 1 at the borders
    came = np.clip((fr - 0.86) / 0.06, 0, 1)
    img = over(img, (0.05, 0.04, 0.03), came * gb)
    img = over(img, (0.05, 0.04, 0.03), band(r, R0 + 7.5, R0 + 10) + band(r, R1 - 10, R1 - 7.5))
    # a gold bead in each light
    bead = ((np.abs((k % 1) - 0.5) * 2 * math.pi * (R0 + 14.5) / seg) ** 2 + (r - (R0 + 14.5)) ** 2) < 5.0
    img = over(img, (1.0, 0.84, 0.45), bead.astype(np.float32) * 0.85)
    # quatrefoil bosses at the diagonals and small cross bosses at the cardinals
    for i in range(8):
        a = math.pi / 4 * i + math.pi / 4
        bx, by = c + math.cos(a) * (R0 + 14.5), c + math.sin(a) * (R0 + 14.5)
        big = i % 2 == 0
        rr = 9.0 if big else 6.5
        off = 7.5 if big else 5.0
        qm = mask(S, S, lambda d, s, bx=bx, by=by, rr=rr, off=off: [d.ellipse([(bx + ox - rr) * s, (by + oy - rr) * s, (bx + ox + rr) * s, (by + oy + rr) * s], fill=255)
                                                                     for ox, oy in ((-off, 0), (off, 0), (0, -off), (0, off))])
        img = over(img, (0, 0, 0), np.clip(nimg.blur(qm, 2) * 1.5 - qm, 0, 1) * 0.8)
        img = over(img, metal(qm, GOLD, 2.0, 3.0), qm)
        cm = mask(S, S, lambda d, s, bx=bx, by=by, rr=rr: [d.polygon(poly(p, s), fill=255) for p in pattee_pts(bx, by, rr * 1.15, 1.2, rr * 0.45)])
        img = over(img, (0.55, 0.06, 0.05), cm)
    save(img, 'minimap_crusader')


def ring_sultanate():
    S, c = 600, 300.0
    R0, R1 = 268.0, 297.0
    y, x = np.mgrid[0:S, 0:S].astype(np.float32) + 0.5
    r = np.sqrt((x - c) ** 2 + (y - c) ** 2)
    ang = np.arctan2(y - c, x - c)
    img = new(S, S)
    img = over(img, (0, 0, 0), band(r, R0 - 3, R1 + 3, 2.5) * 0.6)
    # limb (degree scale plate)
    plate = band(r, R0, R1)
    base = ramp(np.clip(0.42 + noise((S, S), 1.2) * 0.03 + 0.08 * np.cos(ang + 2.3), 0, 1), BRASS)
    img = over(img, base, plate)
    # inner rail with silver wire
    prof = np.sin(np.clip((r - R0) / 7, 0, 1) * math.pi)
    img = over(img, ramp(np.clip(0.3 + prof * 0.7, 0, 1), BRASS), band(r, R0, R0 + 7))
    img = over(img, ramp(np.full((S, S), 0.85, np.float32), SILVER), band(r, R0 + 2.8, R0 + 4.2))
    # outer rounded rim
    prof2 = np.sin(np.clip((r - (R1 - 9)) / 9, 0, 1) * math.pi)
    img = over(img, ramp(np.clip(0.28 + prof2 * 0.72, 0, 1), BRASS), band(r, R1 - 9, R1))
    img = over(img, INK, band(r, R1 - 9.5, R1 - 8.5) * 0.8 + band(r, R0 + 7, R0 + 8) * 0.8)
    # engraved degree scale: every 5 deg, longer at 15 and 30
    deg = (np.degrees(ang) + 360) % 360
    for step, r_in, w in ((5, R1 - 15, 1.0), (15, R1 - 19, 1.3), (30, R0 + 9, 1.6)):
        dd = np.abs(((deg + step / 2) % step) - step / 2) * math.pi / 180 * r
        tick = np.clip(w - dd, 0, 1) * band(r, r_in, R1 - 9)
        img = over(img, (0.12, 0.08, 0.03), tick * 0.85)
    # turquoise inlay dots between the 30-degree marks
    dd = (np.abs(((deg) % 30) - 15) * math.pi / 180 * (R0 + 13)) ** 2 + (r - (R0 + 13)) ** 2
    img = over(img, TURQ_HI, (dd < 7).astype(np.float32))
    img = over(img, (0.05, 0.15, 0.16), np.clip(np.sqrt(dd) - 2.6, 0, 1) * (dd < 11))
    for i in range(4):
        a = math.pi / 4 + i * math.pi / 2
        bx, by = c + math.cos(a) * (R0 + 14.5), c + math.sin(a) * (R0 + 14.5)
        sm = mask(S, S, lambda d, s, bx=bx, by=by, a=a: d.polygon(poly(star8_pts(bx, by, 16, a), s), fill=255))
        img = over(img, (0, 0, 0), np.clip(nimg.blur(sm, 2) * 1.5 - sm, 0, 1) * 0.8)
        img = over(img, metal(sm, BRASS, 1.8, 3.0), sm)
        im2 = mask(S, S, lambda d, s, bx=bx, by=by, a=a: d.polygon(poly(star8_pts(bx, by, 10, a), s), fill=255))
        img = over(img, TURQ, im2)
        dm = mask(S, S, lambda d, s, bx=bx, by=by: d.ellipse([(bx - 3.4) * s, (by - 3.4) * s, (bx + 3.4) * s, (by + 3.4) * s], fill=255))
        img = over(img, metal(dm, SILVER, 1.0, 2.0), dm)
    save(img, 'minimap_sultanate')


# ---------------------------------------------------------------- divider ornaments (centre pieces)
def orn_crusader():
    W, H = 200, 48
    img = new(W, H)
    c, cy = W / 2, H / 2
    # fleuron arms: tapering gold rods ending in trefoils
    def fn(d, s):
        for side in (-1, 1):
            d.polygon(poly([(c + side * 16, cy - 2.2), (c + side * 78, cy - 0.8), (c + side * 78, cy + 0.8), (c + side * 16, cy + 2.2)], s), fill=255)
            for ox, oy, rr in ((86, 0, 4.2), (81, -4.5, 3.4), (81, 4.5, 3.4)):
                x0 = c + side * ox
                d.ellipse([(x0 - rr) * s, (cy + oy - rr) * s, (x0 + rr) * s, (cy + oy + rr) * s], fill=255)
            for k in (34, 52):
                x0 = c + side * k
                d.polygon(poly([(x0, cy - 5), (x0 + 3, cy), (x0, cy + 5), (x0 - 3, cy)], s), fill=255)
        for ox, oy in ((-9, 0), (9, 0), (0, -9), (0, 9)):
            d.ellipse([(c + ox - 10.5) * s, (cy + oy - 10.5) * s, (c + ox + 10.5) * s, (cy + oy + 10.5) * s], fill=255)
    m = mask(W, H, fn)
    img = over(img, (0, 0, 0), np.clip(nimg.blur(m, 1.6) * 2.2, 0, 1) * 0.8)
    img = over(img, metal(m, GOLD, 1.6, 3.0), m)
    inner = mask(W, H, lambda d, s: [d.ellipse([(c + ox - 7.6) * s, (cy + oy - 7.6) * s, (c + ox + 7.6) * s, (cy + oy + 7.6) * s], fill=255)
                                     for ox, oy in ((-9, 0), (9, 0), (0, -9), (0, 9))])
    img = over(img, np.asarray(LAPIS, np.float32) * 0.8, inner)
    rs = cross_potent_rects(c, cy, 21)
    cm = rects_mask(W, H, rs)
    img = over(img, (0.10, 0.05, 0.02), np.clip(nimg.blur(cm, 0.6) * 2, 0, 1))
    img = over(img, metal(cm, GOLD, 0.6, 2.0, 0.15), cm)
    save(img, 'orn_crusader')


def orn_sultanate():
    W, H = 200, 48
    img = new(W, H)
    c, cy = W / 2, H / 2
    def scroll(d, s, side):
        # arabesque: a stem that rolls into a spiral, with split-palmette leaves
        pts = []
        for i in range(60):
            t = i / 59
            x = c + side * (16 + t * 62)
            y = cy + math.sin(t * math.pi * 2.0) * 5.5 * (1 - t * 0.3)
            pts.append((x, y))
        for i in range(len(pts) - 1):
            w = 2.6 - i / 60 * 1.6
            d.line(poly([pts[i], pts[i + 1]], s), fill=255, width=max(1, int(w * s)))
        ex, ey = pts[-1]
        for i in range(30):
            a = i / 29 * math.pi * 1.6
            rr = 6.0 * (1 - i / 34)
            px, py = ex + side * math.sin(a) * rr, ey - 6 + math.cos(a) * rr
            d.ellipse([(px - 1.1) * s, (py - 1.1) * s, (px + 1.1) * s, (py + 1.1) * s], fill=255)
        for t, up in ((0.22, -1), (0.48, 1), (0.74, -1)):
            i = int(t * 59)
            x, y = pts[i]
            lx, ly = x + side * 6, y + up * 6.5
            d.polygon(poly([(x, y), (lx - side * 2.5, ly + up * 1), (lx + side * 4.5, ly - up * 0.5), (lx, ly - up * 3.0)], s), fill=255)
    def fn(d, s):
        for side in (-1, 1):
            scroll(d, s, side)
        d.polygon(poly(star8_pts(c, cy, 15.5), s), fill=255)
    m = mask(W, H, fn)
    img = over(img, (0, 0, 0), np.clip(nimg.blur(m, 1.6) * 2.2, 0, 1) * 0.8)
    img = over(img, metal(m, BRASS, 1.4, 3.0), m)
    m2 = mask(W, H, lambda d, s: d.polygon(poly(star8_pts(c, cy, 10.5), s), fill=255))
    img = over(img, TURQ, m2)
    m3 = mask(W, H, lambda d, s: d.ellipse([(c - 3.2) * s, (cy - 3.2) * s, (c + 3.2) * s, (cy + 3.2) * s], fill=255))
    img = over(img, metal(m3, SILVER, 0.8, 2.0), m3)
    save(img, 'orn_sultanate')


# ---------------------------------------------------------------- seals / medallions
def seal_crusader(S=256):
    img = new(S, S)
    c = S / 2
    y, x = np.mgrid[0:S, 0:S].astype(np.float32) + 0.5
    ang = np.arctan2(y - c, x - c)
    r = np.sqrt((x - c) ** 2 + (y - c) ** 2)
    wob = 1 + 0.035 * np.sin(ang * 5 + 1.3) + 0.02 * np.sin(ang * 11 + 0.4) + 0.012 * np.sin(ang * 23)
    blob = np.clip((S * 0.45 * wob - r) / 1.2 + 0.5, 0, 1)
    hgt = nimg.blur(blob, S / 25) * 10
    ring = band(r, S * 0.30, S * 0.335, 1.0)
    hgt += ring * 1.6
    rs = cross_potent_rects(c, c, S * 0.44)
    cm = rects_mask(S, S, rs)
    hgt += nimg.blur(cm, 1.2) * 2.4
    # legend rim of tiny beads (no letters)
    bead = (np.abs(((ang / (2 * math.pi) * 40) % 1) - 0.5) * 2 * math.pi * S * 0.37 / 40) ** 2 + (r - S * 0.37) ** 2 < (S * 0.012) ** 2
    hgt += nimg.blur(bead.astype(np.float32), 0.8) * 1.4
    sh = lit(hgt, 1.4)
    col = np.asarray(WAX, np.float32) * (0.45 + 0.9 * sh)[..., None] + (sh ** 6)[..., None] * 0.25
    img = over(img, (0, 0, 0), np.clip(nimg.blur(blob, 4) * 1.2, 0, 1) * 0.45)
    img = over(img, col, blob)
    save(img, 'seal_crusader')


def seal_sultanate(S=256):
    img = new(S, S)
    c = S / 2
    y, x = np.mgrid[0:S, 0:S].astype(np.float32) + 0.5
    r = np.sqrt((x - c) ** 2 + (y - c) ** 2)
    disc = np.clip((S * 0.46 - r) / 1.0 + 0.5, 0, 1)
    img = over(img, (0, 0, 0), np.clip(nimg.blur(disc, 4) * 1.2, 0, 1) * 0.45)
    img = over(img, metal(disc, BRASS, S / 40, 2.0), disc)
    # engraved girih rosette (8-fold) clipped to a circle, silver inlaid
    g = girih_tile(int(S * 0.5), 2.2)
    big = np.tile(g, (3, 3))
    off = int(S * 0.5) * 3 // 2 - S // 2
    big = big[off:off + S, off:off + S]
    inner = band(r, 0, S * 0.34)
    img = over(img, (0.12, 0.08, 0.03), np.clip(nimg.blur(big, 1.0) * 1.8, 0, 1) * inner * 0.9)
    img = over(img, ramp(np.full((S, S), 0.85, np.float32), SILVER), big * inner)
    img = over(img, (0.10, 0.07, 0.03), band(r, S * 0.34, S * 0.355) + band(r, S * 0.42, S * 0.435))
    ang = np.arctan2(y - c, x - c)
    dd = (np.abs(((ang / (2 * math.pi) * 24) % 1) - 0.5) * 2 * math.pi * S * 0.387 / 24) ** 2 + (r - S * 0.387) ** 2
    img = over(img, TURQ_HI, (dd < (S * 0.016) ** 2).astype(np.float32))
    sm = mask(S, S, lambda d, s: d.polygon(poly(star8_pts(c, c, S * 0.13), s), fill=255))
    img = over(img, TURQ, sm)
    save(img, 'seal_sultanate')


# ---------------------------------------------------------------- niches (side-choice cards), 2x 240x320
def niche_crusader():
    W, H = 240, 320
    img = new(W, H)
    c = W / 2
    spring = 140.0
    half = 92.0

    def lancet(inset):
        # equilateral pointed arch: two arcs of radius 2*half centred on the springing line
        hw = half - inset
        R = 2 * hw
        pts = [(c - hw, H - 18 + 0 - inset * 0), (c - hw, spring)]
        for i in range(31):
            t = i / 30
            a = math.pi - t * math.radians(60)
            pts.append((c + hw + math.cos(a) * R, spring - math.sin(a) * R))
        for i in range(31):
            t = 1 - i / 30
            a = t * math.radians(60)
            pts.append((c - hw + math.cos(a) * R, spring - math.sin(a) * R))
        pts += [(c + hw, spring), (c + hw, H - 18)]
        return pts

    outer = mask(W, H, lambda d, s: d.polygon(poly(lancet(-10), s), fill=255))
    frame = mask(W, H, lambda d, s: d.polygon(poly(lancet(0), s), fill=255))
    # spandrel field: dark with blind tracery circles
    img = over(img, (0, 0, 0), np.clip(nimg.blur(outer, 4) * 1.4, 0, 1) * 0.6)
    img = over(img, metal(outer, GOLD, 2.6, 2.6, -0.05), outer)
    img = over(img, INK, np.clip(frame - mask(W, H, lambda d, s: d.polygon(poly(lancet(2.5), s), fill=255)), 0, 1))
    win = mask(W, H, lambda d, s: d.polygon(poly(lancet(3), s), fill=255))
    y, x = np.mgrid[0:H, 0:W].astype(np.float32) + 0.5
    g = np.clip(1.0 - np.sqrt(((x - c) / 130) ** 2 + ((y - 120) / 220) ** 2), 0, 1)
    col = np.asarray(LAPIS_DEEP, np.float32)[None, None] * (0.6 + g[..., None] * 1.1) + np.asarray((0.10, 0.0, 0.02), np.float32) * (1 - g[..., None])
    img = over(img, col, win)
    # cusped trefoil inside the head of the arch, and a rose (oculus) at the apex
    def tre(d, s):
        cx, cy = c, spring - 58
        for ox, oy in ((-21, 10), (21, 10), (0, -24)):
            rr = 20
            d.ellipse([(cx + ox - rr) * s, (cy + oy - rr) * s, (cx + ox + rr) * s, (cy + oy + rr) * s], outline=255, width=int(3.2 * s))
    tm = mask(W, H, tre) * win
    img = over(img, (0, 0, 0), np.clip(nimg.blur(tm, 1.2) * 2, 0, 1) * 0.7)
    img = over(img, metal(tm, GOLD, 1.0, 2.5), tm)
    # mullion shafts down the sides (thin gold columns) and a sill
    for xx in (c - half + 12, c + half - 12):
        sm = rects_mask(W, H, [(xx - 2.2, spring - 6, xx + 2.2, H - 30)])
        img = over(img, metal(sm, GOLD, 0.8, 2.0), sm * 0.8)
    sill = rects_mask(W, H, [(c - half - 10, H - 26, c + half + 10, H - 12)])
    img = over(img, (0, 0, 0), np.clip(nimg.blur(sill, 2) * 1.4, 0, 1) * 0.6)
    img = over(img, metal(sill, GOLD, 1.6, 3.0), sill)
    save(img, 'niche_crusader')


def niche_sultanate():
    W, H = 240, 320
    img = new(W, H)
    c = W / 2
    spring = 150.0
    half = 84.0

    def horseshoe(inset):
        hw = half - inset
        # pointed horseshoe: arcs centred inside, continuing below the springing to narrow the opening
        R = hw * 1.18
        off = R - hw * 1.0
        pts = []
        ext = math.radians(16)
        for i in range(41):
            t = i / 40
            a = math.pi + ext - t * (math.pi / 2 + ext + math.radians(9))
            pts.append((c + off + math.cos(a) * R * 1.0, spring - math.sin(a) * R))
        for i in range(41):
            t = 1 - i / 40
            a = -ext + t * (math.pi / 2 + ext + math.radians(9))
            pts.append((c - off + math.cos(a) * R, spring - math.sin(a) * R))
        lx = pts[0][0]
        rx = pts[-1][0]
        y0 = pts[0][1]
        return [(lx + 2, H - 18)] + pts + [(rx - 2, H - 18)], y0

    alfiz = rects_mask(W, H, [(6, 8, W - 6, H - 10)])
    alfiz_in = rects_mask(W, H, [(14, 16, W - 14, H - 18)])
    img = over(img, (0, 0, 0), np.clip(nimg.blur(alfiz, 4) * 1.4, 0, 1) * 0.6)
    img = over(img, metal(alfiz, BRASS, 2.2, 2.4), alfiz)
    img = over(img, ramp(np.full((H, W), 0.85, np.float32), SILVER), np.clip(rects_mask(W, H, [(9.5, 11.5, W - 9.5, H - 13.5)]) - rects_mask(W, H, [(11, 13, W - 11, H - 15)]), 0, 1))
    # spandrels: turquoise girih on lapis
    sp = alfiz_in
    img = over(img, np.asarray(SULT_BG, np.float32) * 1.5, sp)
    g = np.tile(girih_tile(64, 1.8), (6, 6))[:H, :W]
    img = over(img, TURQ, g * sp * 0.9)
    archo, _ = horseshoe(-9)
    archi, y0 = horseshoe(0)
    om = mask(W, H, lambda d, s: d.polygon(poly(archo, s), fill=255))
    img = over(img, (0, 0, 0), np.clip(nimg.blur(om, 3) * 1.4, 0, 1) * 0.7)
    img = over(img, metal(om, BRASS, 2.0, 2.6), om)
    # voussoirs: alternating light/turquoise wedges on the arch band (as at Cordoba/Damascus)
    y, x = np.mgrid[0:H, 0:W].astype(np.float32) + 0.5
    ang = np.arctan2(spring - y, x - c)
    vs = (np.floor((ang + math.pi) / (math.pi / 14)) % 2) == 0
    wm = mask(W, H, lambda d, s: d.polygon(poly(archi, s), fill=255))
    band_m = np.clip(om - wm, 0, 1) * (y < spring + 30)
    img = over(img, TURQ, band_m * vs * 0.55)
    win = mask(W, H, lambda d, s: d.polygon(poly(horseshoe(3)[0], s), fill=255))
    img = over(img, INK, np.clip(wm - win, 0, 1))
    gg = np.clip(1.0 - np.sqrt(((x - c) / 130) ** 2 + ((y - 120) / 220) ** 2), 0, 1)
    col = np.asarray((0.03, 0.05, 0.14), np.float32)[None, None] * (0.6 + gg[..., None] * 1.3)
    img = over(img, col, win)
    # muqarnas hint: small cusps (polylobes) along the intrados
    def lobes(d, s):
        n = 9
        for i in range(n):
            t = (i + 0.5) / n
            k = int(t * (len(archi) - 3)) + 1
            px, py = archi[k]
            d.ellipse([(px - 6) * s, (py - 6) * s, (px + 6) * s, (py + 6) * s], fill=255)
    lm = mask(W, H, lobes) * (y < spring + 20)
    img = over(img, metal(lm, BRASS, 1.0, 2.0), np.clip(lm * win, 0, 1) * 0.0 + np.clip(lm - np.clip(lm * win - 0.0, 0, 1) * 0, 0, 1) * win * 0.9)
    sill = rects_mask(W, H, [(c - half - 8, H - 26, c + half + 8, H - 12)])
    img = over(img, metal(sill, BRASS, 1.6, 3.0), sill)
    save(img, 'niche_sultanate')


# ---------------------------------------------------------------- preview sheet
def preview():
    names = ['frame_crusader', 'frame_sultanate', 'cross_jerusalem', 'cross_pattee', 'star8', 'eagle', 'crest_crusader',
             'crest_sultanate', 'minimap_crusader', 'minimap_sultanate', 'orn_crusader', 'orn_sultanate', 'seal_crusader',
             'seal_sultanate', 'niche_crusader', 'niche_sultanate', 'pattern_girih', 'pattern_diaper']
    T = 300
    cols = 6
    rows = (len(names) + cols - 1) // cols
    sheet = Image.new('RGB', (T * cols, T * rows), (70, 66, 60))
    for i, n in enumerate(names):
        p = DST / f'{n}.png'
        if not p.exists():
            continue
        im = Image.open(p).convert('RGBA')
        im.thumbnail((T - 10, T - 10))
        bg = Image.new('RGBA', im.size, (70, 66, 60, 255) if 'pattern' not in n else (20, 30, 40, 255))
        bg.alpha_composite(im)
        sheet.paste(bg.convert('RGB'), ((i % cols) * T + 5, (i // cols) * T + 5))
    PREVIEW.mkdir(exist_ok=True)
    sheet.save(PREVIEW / 'ui_ornament_sheet.png')
    print('preview', PREVIEW / 'ui_ornament_sheet.png')


ALL = {
    'frame_crusader': frame_crusader, 'frame_sultanate': frame_sultanate, 'pattern_girih': pattern_girih,
    'pattern_diaper': pattern_diaper, 'cross_jerusalem': emblem_jerusalem, 'cross_pattee': emblem_pattee,
    'star8': emblem_star8, 'eagle': emblem_eagle, 'crest_crusader': crest_crusader, 'crest_sultanate': crest_sultanate,
    'minimap_crusader': ring_crusader, 'minimap_sultanate': ring_sultanate, 'orn_crusader': orn_crusader,
    'orn_sultanate': orn_sultanate, 'seal_crusader': seal_crusader, 'seal_sultanate': seal_sultanate,
    'niche_crusader': niche_crusader, 'niche_sultanate': niche_sultanate,
}

if __name__ == '__main__':
    names = sys.argv[1:] or list(ALL)
    for n in names:
        if n == 'preview':
            continue
        ALL[n]()
    preview()
