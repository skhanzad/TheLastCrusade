"""Procedural heraldic crests (exact heraldry, clean alpha) -> ui/crest_crusader.png, ui/crest_sultanate.png (512 RGBA).
Drawn at 2048 with Pillow, shaded with numpy (convex bulge, painted-wood grain, wear, scratches), downsampled.
python crests.py"""
import math
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw
import nimg

WS = Path(__file__).resolve().parent
DST = WS.parent.parent / 'Crusade' / 'assets' / 'generated' / 'ui'
S = 2048
rng = np.random.default_rng(1187)


def mask_from(draw_fn):
    m = Image.new('L', (S, S), 0)
    draw_fn(ImageDraw.Draw(m))
    return np.asarray(m, np.float32) / 255


def heater(d, inset=0):
    # flat top, straight upper sides, curved lower sides to a point
    top, left, right, bottom = 180 + inset, 330 + inset, S - 330 - inset, S - 120 - inset
    pts = [(left, top), (right, top)]
    for i in range(41):
        t = i / 40
        x = right - (right - S / 2) * (t ** 1.6)
        y = top + 0.42 * (bottom - top) + (bottom - top) * 0.58 * math.sin(t * math.pi / 2)
        pts.append((x, y))
    for i in range(41):
        t = 1 - i / 40
        x = left + (S / 2 - left) * (t ** 1.6)
        y = top + 0.42 * (bottom - top) + (bottom - top) * 0.58 * math.sin(t * math.pi / 2)
        pts.append((x, y))
    d.polygon(pts, fill=255)


def noise(scale, octaves=4):
    out = np.zeros((S, S), np.float32)
    amp = 1.0
    for o in range(octaves):
        n = rng.standard_normal((S // 8, S // 8)).astype(np.float32)
        n = nimg.blur(n, scale / 8 / (2 ** o) + 0.5)
        n = nimg.resize(n, S, S)
        out += amp * n / (n.std() + 1e-6)
        amp *= 0.5
    return out / out.std()


def grain(vertical=True):
    # long streaky wood/paint grain
    n = rng.standard_normal((S // 16, S)).astype(np.float32) if vertical else rng.standard_normal((S, S // 16)).astype(np.float32)
    n = nimg.blur(n, 1.5)
    n = nimg.resize(n, S, S)
    return n / (n.std() + 1e-6)


def scratches(count, length=(40, 220), width=3):
    m = Image.new('L', (S, S), 0)
    d = ImageDraw.Draw(m)
    for _ in range(count):
        x, y = rng.uniform(300, S - 300, 2)
        a = rng.uniform(0, math.pi)
        L = rng.uniform(*length)
        d.line([(x, y), (x + math.cos(a) * L, y + math.sin(a) * L)], fill=int(rng.uniform(120, 255)), width=width)
    return nimg.blur(np.asarray(m, np.float32) / 255, 1.0)


def bulge(mask, strength=0.35, light=(-0.45, -0.6)):
    """Convex shading from a distance-like field of the mask (lit from the upper left)."""
    h = nimg.blur(mask, 160) * mask
    gy, gx = np.gradient(h)
    shade = 1 + strength * (-(gx * light[0] + gy * light[1])) * 80
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32) / S
    vign = 1 - 0.18 * np.hypot(xx - 0.42, yy - 0.38) ** 1.5
    return np.clip(shade, 0.6, 1.4) * vign


def compose(layers, alpha):
    rgb = np.zeros((S, S, 3), np.float32)
    for col, m in layers:
        rgb = rgb * (1 - m[..., None]) + np.asarray(col, np.float32)[None, None, :] * m[..., None] if not callable(col) else rgb * (1 - m[..., None]) + col() * m[..., None]
    return rgb, alpha


def finish(rgb, alpha, name):
    a = np.clip(alpha, 0, 1)
    out = np.concatenate([np.clip(rgb, 0, 1), a[..., None]], -1)
    im = Image.fromarray((out * 255 + 0.5).astype(np.uint8), 'RGBA')
    im = im.resize((1024, 1024), Image.LANCZOS).resize((512, 512), Image.LANCZOS)
    DST.mkdir(parents=True, exist_ok=True)
    im.save(DST / name, optimize=True)
    bg = Image.new('RGB', im.size, (60, 50, 40)); bg.paste(im, (0, 0), im)
    bg.save(WS / 'preview' / ('proc_' + name))
    print('crest', name)


def crusader():
    outer = mask_from(lambda d: heater(d))
    inner = mask_from(lambda d: heater(d, 70))
    rim = np.clip(outer - inner, 0, 1)
    # cross: bars reaching the rim, slightly above centre
    cw = 230
    cy = 860
    cross = mask_from(lambda d: (d.rectangle([S / 2 - cw / 2, 0, S / 2 + cw / 2, S], fill=255),
                                 d.rectangle([0, cy - cw / 2, S, cy + cw / 2], fill=255))) * inner
    g = grain(True)
    n = noise(300)
    field = np.array([0.90, 0.87, 0.80])[None, None, :] * (1 + 0.035 * g[..., None] + 0.04 * n[..., None])
    red = np.array([0.62, 0.06, 0.05])[None, None, :] * (1 + 0.06 * g[..., None] + 0.08 * n[..., None])
    steel = np.array([0.55, 0.56, 0.58])[None, None, :] * (1 + 0.12 * noise(60)[..., None])
    rgb = field * inner[..., None]
    rgb = rgb * (1 - cross[..., None]) + red * cross[..., None]
    rgb = rgb * (1 - rim[..., None]) + steel * rim[..., None]
    # wear: paint chipped near edges and scratches
    edge = np.clip(nimg.blur(outer, 40) * -1 + 1, 0, 1) * outer
    wear = np.clip((noise(40) - 1.2) * 0.6 + edge * 1.2, 0, 1) * inner * 0.5
    wood = np.array([0.42, 0.30, 0.19])[None, None, :] * (1 + 0.15 * g[..., None])
    rgb = rgb * (1 - wear[..., None]) + wood * wear[..., None]
    sc = scratches(70) * inner
    rgb = rgb * (1 - 0.35 * sc[..., None])
    # rim rivets
    rv = mask_from(lambda d: [d.ellipse([x - 22, y - 22, x + 22, y + 22], fill=255) for x, y in
                              [(S / 2 + o, 215) for o in (-560, -280, 0, 280, 560)]])
    rgb = rgb * (1 - rv[..., None]) + np.array([0.75, 0.74, 0.70]) * rv[..., None]
    rgb *= bulge(outer)[..., None]
    # thin dark outline
    ol = np.clip(outer - nimg.blur(outer, 4) * 0.0 - mask_from(lambda d: heater(d, 10)), 0, 1)
    rgb = rgb * (1 - 0.7 * ol[..., None])
    finish(rgb, outer, 'crest_crusader.png')


def star8(d, cx, cy, r, fill=255):
    for rot in (0, math.pi / 4):
        pts = [(cx + r * math.cos(rot + k * math.pi / 2 + math.pi / 4), cy + r * math.sin(rot + k * math.pi / 2 + math.pi / 4))
               for k in range(4)]
        d.polygon(pts, fill=fill)


def sultanate():
    c = S / 2
    R = S / 2 - 110
    outer = mask_from(lambda d: d.ellipse([c - R, c - R, c + R, c + R], fill=255))
    inner = mask_from(lambda d: d.ellipse([c - R + 95, c - R + 95, c + R - 95, c + R - 95], fill=255))
    ring2 = mask_from(lambda d: d.ellipse([c - R + 150, c - R + 150, c + R - 150, c + R - 150], fill=255))
    rim = np.clip(outer - inner, 0, 1)
    band = np.clip(inner - ring2, 0, 1)  # thin gold inner band
    star = mask_from(lambda d: star8(d, c, c, 520))
    star_in = mask_from(lambda d: star8(d, c, c, 470))
    boss = mask_from(lambda d: d.ellipse([c - 120, c - 120, c + 120, c + 120], fill=255))
    g = grain(False)
    n = noise(300)
    green = np.array([0.08, 0.36, 0.20])[None, None, :] * (1 + 0.05 * g[..., None] + 0.07 * n[..., None])
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32) / S
    sheen = 1 + 0.22 * np.cos((xx - yy) * 9.0) * np.exp(-((xx + yy - 0.9) ** 2) * 3)
    gold = np.array([0.86, 0.66, 0.24])[None, None, :] * (1 + 0.035 * noise(50)[..., None]) * sheen[..., None]
    gold_dk = np.array([0.62, 0.43, 0.12])[None, None, :]
    rgb = green * outer[..., None]
    rgb = rgb * (1 - band[..., None]) + gold * band[..., None]
    rgb = rgb * (1 - star[..., None]) + gold_dk * star[..., None]
    rgb = rgb * (1 - star_in[..., None]) + gold * star_in[..., None]
    rgb = rgb * (1 - rim[..., None]) + gold * 0.92 * rim[..., None]
    rgb = rgb * (1 - boss[..., None]) + gold * 1.08 * boss[..., None]
    # rivets around the rim
    rv = mask_from(lambda d: [d.ellipse([c + (R - 48) * math.cos(t) - 20, c + (R - 48) * math.sin(t) - 20,
                                         c + (R - 48) * math.cos(t) + 20, c + (R - 48) * math.sin(t) + 20], fill=255)
                              for t in np.linspace(0, 2 * math.pi, 24, endpoint=False)])
    rgb = rgb * (1 - rv[..., None]) + np.array([0.96, 0.84, 0.48]) * rv[..., None]
    edge = np.clip(1 - nimg.blur(outer, 40), 0, 1) * outer
    wear = np.clip((noise(40) - 1.3) * 0.6 + edge, 0, 1) * inner * 0.45
    wood = np.array([0.40, 0.29, 0.18])[None, None, :]
    rgb = rgb * (1 - wear[..., None]) + wood * wear[..., None]
    rgb = rgb * (1 - 0.3 * (scratches(60) * inner)[..., None])
    rgb *= bulge(outer, 0.4)[..., None]
    ol = np.clip(outer - mask_from(lambda d: d.ellipse([c - R + 8, c - R + 8, c + R - 8, c + R - 8], fill=255)), 0, 1)
    rgb = rgb * (1 - 0.6 * ol[..., None])
    finish(rgb, outer, 'crest_sultanate.png')


if __name__ == '__main__':
    crusader()
    sultanate()
