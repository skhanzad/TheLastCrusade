"""CPU-side UI set used while ComfyUI was unavailable (GPU stalled). Regenerate with ui.py gen/finish when it is back.
- parchment.png   <- raw/proc_parchment.png (parchment.py, tileable 1024)
- key_art.png     <- raw/ui_key_art_s1_00001_.png (Z-Image Turbo, seed in jobs.jsonl; 2560x1440)
- loading_1.png   <- crop of raw/ui_key_art_s0_00001_.png (cavalry charge through smoke), 1920x1080
- loading_2.png   <- crop of raw/ui_key_art_s1_00001_.png (right flank), 1920x1080
- loading_3.png   <- both crests on parchment with a vignette (no text), 1920x1080
python ui_fallback.py [crop args are fixed below; preview/ui_fallback.jpg is a contact sheet]"""
import shutil
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter

WS = Path(__file__).resolve().parent
DST = WS.parent.parent / 'Crusade' / 'assets' / 'generated' / 'ui'
W, H = 1920, 1080


def crop_to(src, box):
    im = Image.open(src).convert('RGB').crop(box)
    return im.resize((W, H), Image.LANCZOS).filter(ImageFilter.UnsharpMask(radius=1.2, percent=40, threshold=2))


def vignette(im, k=0.35):
    a = np.asarray(im, np.float32) / 255
    yy, xx = np.mgrid[0:im.height, 0:im.width].astype(np.float32)
    r = np.hypot((xx / im.width - 0.5) * 1.6, (yy / im.height - 0.5) * 1.6)
    a = a * (1 - k * np.clip(r - 0.35, 0, 1) ** 1.4)[..., None]
    return Image.fromarray((np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8))


def crest_card():
    p = Image.open(WS / 'raw' / 'proc_parchment.png').convert('RGB')
    bg = Image.new('RGB', (W, H))
    for x in range(0, W, p.width):
        for y in range(0, H, p.height):
            bg.paste(p, (x, y))
    bg = vignette(bg, 0.55)
    # faint double rule border (ink), no text
    a = np.asarray(bg, np.float32)
    ink = np.array([70, 52, 34], np.float32)
    for inset, wdt, op in ((48, 3, 0.55), (60, 1, 0.45)):
        m = np.zeros((H, W), np.float32)
        m[inset:inset + wdt, inset:W - inset] = 1
        m[H - inset - wdt:H - inset, inset:W - inset] = 1
        m[inset:H - inset, inset:inset + wdt] = 1
        m[inset:H - inset, W - inset - wdt:W - inset] = 1
        a = a * (1 - op * m[..., None]) + ink * op * m[..., None]
    bg = Image.fromarray(a.astype(np.uint8))
    size = 600
    for name, cx in (('crest_crusader.png', W * 0.32), ('crest_sultanate.png', W * 0.68)):
        c = Image.open(DST / name).convert('RGBA').resize((size, size), Image.LANCZOS)
        sh = Image.new('RGBA', c.size, (40, 28, 16, 0))
        sh.putalpha(c.getchannel('A').point(lambda v: int(v * 0.45)).filter(ImageFilter.GaussianBlur(14)))
        x, y = int(cx - size / 2), int(H / 2 - size / 2)
        bg.paste(sh, (x + 14, y + 18), sh)
        bg.paste(c, (x, y), c)
    return bg


def main():
    DST.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(WS / 'raw' / 'proc_parchment.png', DST / 'parchment.png')
    ka = Image.open(WS / 'raw' / 'ui_key_art_s1_00001_.png').convert('RGB')
    assert ka.size == (2560, 1440)
    ka.save(DST / 'key_art.png', optimize=True)
    out = {
        'loading_1': crop_to(WS / 'raw' / 'ui_key_art_s0_00001_.png', (420, 520, 420 + 1546, 520 + 870)),
        'loading_2': crop_to(WS / 'raw' / 'ui_key_art_s1_00001_.png', (996, 560, 996 + 1564, 560 + 880)),
        'loading_3': crest_card(),
    }
    for n, im in out.items():
        im.save(DST / f'{n}.png', optimize=True)
        print('ui', n, im.size)
    sheet = Image.new('RGB', (960 * 2, 540 * 2), (20, 20, 20))
    for i, im in enumerate([ka.resize((W, H))] + list(out.values())):
        sheet.paste(im.resize((960, 540), Image.LANCZOS), ((i % 2) * 960, (i // 2) * 540))
    sheet.save(WS / 'preview' / 'ui_fallback.jpg', quality=85)


if __name__ == '__main__':
    main()
