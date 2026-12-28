"""Procedural resource icons (no GPU) -> ui/icon_food.png, icon_wood.png, icon_stone.png, icon_gold.png (128 RGBA).
Painted-look shapes drawn at 1024 with numpy fields, shaded, dark rim + soft drop shadow for legibility on any HUD
background, downsampled 8x. python icons.py [names...]"""
import math
import sys
from pathlib import Path
import numpy as np
from PIL import Image
import nimg

WS = Path(__file__).resolve().parent
DST = WS.parent.parent / 'Crusade' / 'assets' / 'generated' / 'ui'
S = 1024
rng = np.random.default_rng(1191)
YY, XX = np.mgrid[0:S, 0:S].astype(np.float32)
AA = 1.5  # edge softness in px at 1024


def noise(scale, octaves=3):
    out = np.zeros((S, S), np.float32)
    amp = 1.0
    for o in range(octaves):
        n = nimg.blur(rng.standard_normal((S // 4, S // 4)).astype(np.float32), scale / 4 / (2 ** o) + 0.4)
        n = nimg.resize(n, S, S)
        out += amp * n / (n.std() + 1e-6)
        amp *= 0.5
    return out / out.std()


def sd_ellipse(cx, cy, rx, ry, rot=0.0):
    c, s = math.cos(rot), math.sin(rot)
    x, y = XX - cx, YY - cy
    u, v = (x * c + y * s) / rx, (-x * s + y * c) / ry
    r = np.hypot(u, v)
    return (r - 1) * min(rx, ry)  # approx signed distance in px


def sd_poly(pts):
    """Signed distance to a convex polygon given counter/clockwise points (negative inside)."""
    d = np.full((S, S), -1e9, np.float32)
    n = len(pts)
    area = sum(pts[i][0] * pts[(i + 1) % n][1] - pts[(i + 1) % n][0] * pts[i][1] for i in range(n))
    sgn = 1 if area > 0 else -1
    for i in range(n):
        (x0, y0), (x1, y1) = pts[i], pts[(i + 1) % n]
        ex, ey = x1 - x0, y1 - y0
        L = math.hypot(ex, ey)
        nx, ny = sgn * ey / L, -sgn * ex / L  # outward normal
        d = np.maximum(d, (XX - x0) * nx + (YY - y0) * ny)
    return d


def cov(sd):
    return np.clip(0.5 - sd / AA, 0, 1)


class Canvas:
    def __init__(self):
        self.rgb = np.zeros((S, S, 3), np.float32)
        self.a = np.zeros((S, S), np.float32)

    def put(self, m, col):
        col = np.asarray(col, np.float32)
        if col.ndim == 1:
            col = col[None, None, :]
        self.rgb = self.rgb * (1 - m[..., None]) + col * m[..., None]
        self.a = self.a + m * (1 - self.a)

    def finish(self, name, rim=(0.10, 0.07, 0.04)):
        a = np.clip(self.a, 0, 1)
        # dark rim: blurred, thresholded alpha (~10px at 1024 -> ~1.2px at 128)
        ring = np.clip(nimg.blur(a, 5) * 3.0, 0, 1)
        shadow = np.clip(np.roll(np.roll(nimg.blur(a, 14), 14, 0), 8, 1) * 0.55, 0, 1)
        base_a = np.maximum(ring, shadow)
        base_rgb = np.where((ring >= shadow)[..., None], np.asarray(rim, np.float32), 0.0)
        rgb = base_rgb * (1 - a[..., None]) + self.rgb * a[..., None]
        al = a + base_a * (1 - a)
        out = np.concatenate([np.clip(rgb, 0, 1), al[..., None]], -1)
        # premultiplied downsample to avoid dark fringes, then un-premultiply
        pm = out.copy()
        pm[..., :3] *= pm[..., 3:]
        im = Image.fromarray((pm * 255 + 0.5).astype(np.uint8), 'RGBA')
        im = im.resize((256, 256), Image.LANCZOS).resize((128, 128), Image.LANCZOS)
        p = np.asarray(im, np.float32) / 255
        aa = p[..., 3:]
        p[..., :3] = np.where(aa > 1e-3, p[..., :3] / np.maximum(aa, 1e-3), 0)
        im = Image.fromarray((np.clip(p, 0, 1) * 255 + 0.5).astype(np.uint8), 'RGBA')
        DST.mkdir(parents=True, exist_ok=True)
        im.save(DST / f'icon_{name}.png', optimize=True)
        print('icon', name)
        return im


def lit(base, shade):
    return np.clip(np.asarray(base, np.float32)[None, None, :] * shade[..., None], 0, 1)


# ---------------------------------------------------------------- gold: two stacks of coins + a leaning coin
def coin_face(c, cx, cy, rx, ry, rot=0.0):
    sd = sd_ellipse(cx, cy, rx, ry, rot)
    m = cov(sd)
    u = (XX - cx) / rx
    v = (YY - cy) / ry
    r = np.hypot(u, v)
    shade = 1.05 - 0.35 * (u * 0.6 + v * 0.8) * 0.5 + 0.15 * noise(6, 2) * 0.15
    rim = np.clip(1 - np.abs(r - 0.82) * 14, 0, 1)
    ang = np.arctan2(v, u)
    dots = np.clip(1 - np.abs(r - 0.70) * 25, 0, 1) * (np.cos(ang * 24) > 0.55)
    boss = np.clip(1 - r * 3.2, 0, 1)
    shade = shade * (1 - 0.30 * rim) + 0.25 * dots + 0.25 * boss
    spec = np.exp(-((u + 0.35) ** 2 + (v + 0.4) ** 2) * 9) * 0.45
    col = lit((0.93, 0.70, 0.22), shade) + spec[..., None] * np.array([1, 0.95, 0.75], np.float32)
    c.put(m, col)


def coin_stack(c, cx, base_y, rx, ry, n, thick):
    for i in range(n):
        y = base_y - i * thick
        jx = cx + rng.uniform(-10, 10)
        # side band: rectangle between the bottom ellipse and the top ellipse + bottom ellipse
        band = np.minimum(cov(sd_ellipse(jx, y, rx, ry)) + cov(sd_poly([(jx - rx, y - thick), (jx + rx, y - thick), (jx + rx, y), (jx - rx, y)])), 1)
        u = (XX - jx) / rx
        mill = 0.85 + 0.15 * (np.cos(u * 60) > 0)
        side = lit((0.72, 0.50, 0.14), (1.0 - 0.35 * u) * mill)
        c.put(band, side)
        coin_face(c, jx, y - thick, rx, ry)


def gold():
    c = Canvas()
    coin_stack(c, 380, 820, 220, 82, 7, 52)
    coin_stack(c, 660, 860, 220, 82, 4, 52)
    coin_face(c, 650, 520, 200, 200, 0.0)  # a coin standing upright, leaning on the stack
    return c.finish('gold')


# ---------------------------------------------------------------- stone: three dressed ashlar blocks
def block(c, x, y, w, h, d, base, seed_off):
    """Box with front (w x h) at (x, y)=top-left of front face, oblique depth d up-right."""
    dx, dy = d * 0.75, -d * 0.55
    front = [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]
    top = [(x, y), (x + dx, y + dy), (x + w + dx, y + dy), (x + w, y)]
    side = [(x + w, y), (x + w + dx, y + dy), (x + w + dx, y + h + dy), (x + w, y + h)]
    chip = noise(10, 2) * 3  # slightly rough, chipped edges
    tex = 1 + 0.06 * noise(14) + 0.03 * noise(3, 2)
    pits = (noise(2.5, 1) > 2.6) * 0.12
    sds = []
    for pts, k in ((side, 0.58), (top, 1.12), (front, 0.86)):
        sd = sd_poly(pts) + chip
        sds.append(sd)
        m = cov(sd)
        edge = np.clip(1 + sd / 14, 0, 1) * 0.10  # lighter worn arrises
        tool = 1 + 0.035 * np.sin((XX + YY * 0.3) * 0.35 + seed_off)  # chisel tooling marks
        c.put(m, lit(base, (k + edge) * tex * tool - pits))
    # dark joint line around the whole block so stacked blocks read apart at 128 px
    u = np.minimum(np.minimum(sds[0], sds[1]), sds[2])
    c.put(np.clip(1 - np.abs(u + 4) / 4, 0, 1) * 0.85, (0.22, 0.18, 0.14))


def stone():
    c = Canvas()
    block(c, 110, 560, 360, 260, 170, (0.70, 0.62, 0.50), 0)
    block(c, 470, 600, 330, 230, 150, (0.66, 0.60, 0.50), 1)
    block(c, 270, 330, 360, 240, 160, (0.74, 0.66, 0.53), 2)
    return c.finish('stone')


# ---------------------------------------------------------------- wood: stacked logs, end grain facing
def log_end(c, cx, cy, r):
    sd = sd_ellipse(cx, cy, r, r) + noise(8, 2) * 4
    m = cov(sd)
    rr = np.hypot(XX - cx, YY - cy) / r
    bark = np.clip((rr - 0.80) * 12, 0, 1)
    warp = noise(30, 2) * 0.03
    rings = 0.5 + 0.5 * np.sin((rr + warp) * 2 * math.pi * 7)
    ang = np.arctan2(YY - cy, XX - cx)
    crack = np.clip(1 - np.abs(np.sin((ang - 0.7) * 1.0)) * 40, 0, 1) * (rr < 0.75) * (rr > 0.15)
    heart = np.clip(1 - rr * 5, 0, 1)
    wood = lit((0.86, 0.66, 0.40), (0.92 + 0.10 * rings - 0.25 * rr ** 2 - 0.15 * heart) * (1 - 0.6 * crack))
    barkc = lit((0.33, 0.21, 0.12), 0.8 + 0.35 * noise(3, 2))
    col = wood * (1 - bark[..., None]) + barkc * bark[..., None]
    # bark-side shading toward the lower right
    col = col * (1 - 0.22 * np.clip((XX - cx + YY - cy) / (2 * r), 0, 1))[..., None]
    c.put(m, col)


def wood():
    c = Canvas()
    r = 150
    for cx, cy in ((250, 760), (530, 760), (810, 760), (390, 520), (670, 520), (530, 285)):
        log_end(c, cx + rng.uniform(-8, 8), cy + rng.uniform(-6, 6), r + rng.uniform(-10, 6))
    return c.finish('wood')


# ---------------------------------------------------------------- food: round loaf with a wheat ear behind
def wheat_ear(c, x0, y0, x1, y1):
    L = math.hypot(x1 - x0, y1 - y0)
    ux, uy = (x1 - x0) / L, (y1 - y0) / L
    # stalk
    t = np.clip(((XX - x0) * ux + (YY - y0) * uy) / L, 0, 1)
    px, py = x0 + t * (x1 - x0), y0 + t * (y1 - y0)
    stalk = cov(np.hypot(XX - px, YY - py) - 9)
    c.put(stalk, lit((0.80, 0.66, 0.32), 1 - 0.2 * t))
    # grains along the top 45%
    nx, ny = -uy, ux
    for i in range(11):
        tt = 0.55 + i * 0.04
        gx, gy = x0 + (x1 - x0) * tt, y0 + (y1 - y0) * tt
        for side in (-1, 1):
            cx, cy = gx + nx * side * 26, gy + ny * side * 26
            rot = math.atan2(uy, ux) + side * 0.45
            sd = sd_ellipse(cx, cy, 34, 17, rot)
            u = (XX - cx) / 34
            c.put(cov(sd), lit((0.90, 0.72, 0.34), 1.05 - 0.25 * np.clip(u, -1, 1) - 0.25 * np.clip(-sd / 17, 0, 1) * 0 + 0.0))
            # awn
            ax, ay = cx + (ux * 0.9 + nx * side * 0.45) * 120, cy + (uy * 0.9 + ny * side * 0.45) * 120
            tt2 = np.clip(((XX - cx) * (ax - cx) + (YY - cy) * (ay - cy)) / ((ax - cx) ** 2 + (ay - cy) ** 2), 0, 1)
            qx, qy = cx + tt2 * (ax - cx), cy + tt2 * (ay - cy)
            c.put(cov(np.hypot(XX - qx, YY - qy) - 2.5) * 0.8, (0.85, 0.72, 0.40))


def food():
    c = Canvas()
    wheat_ear(c, 300, 760, 690, 140)
    wheat_ear(c, 560, 760, 870, 210)
    # loaf: flattened dome
    cx, cy, rx, ry = 470, 680, 330, 210
    sd = sd_ellipse(cx, cy, rx, ry) + np.maximum(YY - (cy + ry * 0.55), 0) * 0.0
    flat = cov(sd) * cov(YY - (cy + ry * 0.72))
    u, v = (XX - cx) / rx, (YY - cy) / ry
    dome = np.sqrt(np.clip(1 - u ** 2 - v ** 2, 0, 1))
    shade = 0.62 + 0.55 * dome - 0.25 * (u * 0.5 + v * 0.7)
    crust = np.array([0.74, 0.46, 0.20], np.float32)
    # three diagonal scores, opened (pale crumb inside, dark lips)
    score = np.zeros((S, S), np.float32)
    lip = np.zeros((S, S), np.float32)
    for k in (-0.45, 0.0, 0.45):
        d = (u - k) * 0.85 + v * 0.5
        w = 0.032 * np.clip(dome * 1.4, 0, 1)
        score = np.maximum(score, np.clip(1 - np.abs(d) / (w + 1e-3), 0, 1) * (dome > 0.25))
        lip = np.maximum(lip, np.clip(1 - np.abs(d + 0.05) / 0.035, 0, 1) * (dome > 0.25))
    tex = 1 + 0.05 * noise(5, 2)
    col = lit(crust, shade * tex * (1 - 0.35 * lip))
    crumb = lit((0.86, 0.66, 0.40), 0.85 + 0.2 * dome)
    col = col * (1 - score[..., None]) + crumb * score[..., None]
    flour = np.clip(noise(2, 1) - 1.8, 0, 1) * dome * 0.4
    col = col + flour[..., None] * 0.35
    c.put(flat, col)
    return c.finish('food')


ALL = {'food': food, 'wood': wood, 'stone': stone, 'gold': gold}

if __name__ == '__main__':
    ims = [ALL[n]() for n in (sys.argv[1:] or ALL)]
    # preview on a dark and a light HUD background, 2x nearest
    pv = Image.new('RGB', (128 * len(ims) * 2, 256 * 2), (40, 34, 28))
    for i, im in enumerate(ims):
        big = im.resize((256, 256), Image.NEAREST)
        pv.paste(big, (i * 256, 0), big)
        light = Image.new('RGB', (256, 256), (205, 185, 145))
        light.paste(big, (0, 0), big)
        pv.paste(light, (i * 256, 256))
    pv.save(WS / 'preview' / 'proc_icons.png')
