"""UI art (exact names from ARCHITECTURE.md) -> Crusade/assets/generated/ui/.

  python ui.py gen [Name ...]       Z-Image candidates (2 seeds each; key art also gets a 2x latent hires pass)
  python ui.py mask Name:stem ...   BiRefNet mask for an icon/crest candidate (ComfyUI RemoveBackground -> mask PNG)
  python ui.py finish [Name ...]    crop/scale/alpha to the final files using PICK
"""
import json, sys, shutil
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter, ImageEnhance
import comfy, nimg

WS = Path(__file__).resolve().parent
RAW = WS / 'raw'
DST = WS.parent.parent / 'Crusade' / 'assets' / 'generated' / 'ui'

PAINT = (' Epic painterly digital oil painting, cinematic composition, dramatic volumetric light, rich atmospheric '
         'depth, highly detailed brushwork, historically grounded twelfth-century arms and armour. No text, no '
         'letters, no watermark, no logos, no frame.')
ICON = (' Painted game resource icon, single object centered and filling most of the frame, rich hand-painted '
        'illustration with crisp edges and soft shading, three-quarter view, isolated on a plain flat light grey '
        'background, no shadow, no text, no frame.')
CREST = (' Front view, perfectly symmetrical, painted heraldic emblem with crisp clean edges, worn metal rim, subtle '
         'battle scratches, game UI crest, isolated on a plain flat white background, no text, no letters, no frame, '
         'no shadow.')

# name: (prompt, seed, (w, h), final size, kind)
TABLE = {
    'key_art': ('Two armies of horsemen collide head-on at dusk on a dry golden plain below two low rocky hill peaks, the '
                'Horns of Hattin, 1187. From the left gallop crusader knights in chainmail hauberks, flat-topped great helms '
                'and white surcoats with red crosses, couched lances and kite shields, a white banner with a red cross. '
                'From the right charge Ayyubid Saracen cavalry in mail and lamellar armour with spiked helmets wrapped in '
                'turbans, round shields, curved sabres and lances, green and yellow silk banners. Rearing horses, flying '
                'dust, thick smoke from burning dry grass drifting across the field, fallen lances, a blood red and gold '
                'sunset sky, thousands of soldiers in the distance. Twelfth-century mail armour only, no plate armour.'
                + PAINT, 81031, (1280, 720), (2560, 1440), 'hires'),
    'loading_1': ('The siege of Acre: massive pale stone city walls and towers by the sea under assault, huge wooden '
                  'counterweight trebuchets in the foreground hurling stones, crusader soldiers hauling ropes, smoke and '
                  'fires along the battlements, siege towers approaching, ships on the sea, morning haze.' + PAINT,
                  81101, (1920, 1088), (1920, 1080), 'wide'),
    'loading_2': ("Saladin's army encamped at night in the desert: hundreds of round and long tents glowing from within, "
                  'campfires and torches, horses and camels tethered, guards in mail and turbans, green and gold banners, '
                  'a starry night sky with a crescent moon, distant dunes.' + PAINT, 81201, (1920, 1088), (1920, 1080), 'wide'),
    'loading_3': ('The siege of Jerusalem in 1187 seen from a rocky hillside to the east: the walled twelfth-century city '
                  'of pale golden limestone with crenellated walls, square towers and a few domes, surrounded only by bare '
                  'stony hills, terraced olive groves and dirt tracks, no buildings outside the walls. In the valley below, '
                  'the round tents of a besieging Ayyubid army, horsemen in turbans with green banners, smoke rising, soft '
                  'pink and gold dawn light and mist.' + PAINT, 81331, (1920, 1088), (1920, 1080), 'wide'),
    'crest_crusader': ('A white heater shield bearing a bold plain red Christian cross, crusader heraldry, slightly aged '
                       'painted wood and steel rim.' + CREST, 81401, (1024, 1024), (512, 512), 'cutout'),
    'crest_sultanate': ('A round green shield bearing a bold golden eight-pointed star at its centre, Ayyubid style '
                        'ornament, gilded rim, slightly aged painted wood.' + CREST, 81501, (1024, 1024), (512, 512), 'cutout'),
    'icon_food': ('A round loaf of rustic bread with a sheaf of golden wheat ears and a few red apples.' + ICON, 81601,
                  (1024, 1024), (128, 128), 'cutout'),
    'icon_wood': ('A small stack of freshly cut timber logs with visible tree rings and bark.' + ICON, 81701, (1024, 1024),
                  (128, 128), 'cutout'),
    'icon_stone': ('A pile of rough cut pale grey limestone building blocks.' + ICON, 81801, (1024, 1024), (128, 128), 'cutout'),
    'icon_gold': ('A heap of shining medieval gold coins with a small open leather coin pouch.' + ICON, 81901, (1024, 1024),
                  (128, 128), 'cutout'),
    'parchment': ('Seamless tileable texture of aged medieval parchment paper, warm cream and light tan vellum with subtle '
                  'fibres, faint stains and mottling, even flat lighting, no writing, no text, no border, edge to edge.',
                  82001, (1024, 1024), (1024, 1024), 'tile'),
}
# reviewed picks (loading_3 v1 seeds 81301/81312 rejected: modern roads, cars, lamps and houses)
PICK = {'loading_1': 'ui_loading_1_s0_00001_', 'loading_2': 'ui_loading_2_s0_00001_', 'loading_3': 'ui_loading_3_s0_00002_',
        'key_art': 'ui_key_art_s1_00002_', 'parchment': 'ui_parchment_s1_00001_'}
# pre-crop boxes (x0, y0, x1, y1) on the raw pick: the key-art hires pass left a glitched band (pseudo-modern shapes)
# along the right edge and gear-like debris at the bottom, so crop a 16:9 window that excludes both
CROP = {'key_art': (0, 0, 2204, 1240)}


def hires(name, text, seed, w, h, s):
    """Base pass at w x h, then 2x latent upscale + 0.45 denoise (Z-Image), like a classic hires fix."""
    g = comfy.zimage(text, seed, w, h, prefix='ui/' + name)
    g['20'] = {'class_type': 'LatentUpscaleBy', 'inputs': {'samples': ['8', 0], 'upscale_method': 'bislerp', 'scale_by': 2.0}}
    g['21'] = {'class_type': 'KSampler', 'inputs': {'model': ['6', 0], 'positive': ['4', 0], 'negative': ['5', 0],
                                                    'latent_image': ['20', 0], 'seed': seed + 1, 'steps': 9, 'cfg': 1,
                                                    'sampler_name': 'res_multistep', 'scheduler': 'simple', 'denoise': 0.45}}
    g['9']['inputs']['samples'] = ['21', 0]
    g['22'] = {'class_type': 'VAEDecode', 'inputs': {'samples': ['8', 0], 'vae': ['3', 0]}}
    g['23'] = {'class_type': 'SaveImage', 'inputs': {'images': ['22', 0], 'filename_prefix': comfy.PREFIX + 'ui/' + name + '_base'}}
    return comfy.run(g, name, {'kind': 'zimage_hires', 'seed': seed, 'w': w, 'h': h, 'prompt': text})


def gen(names):
    for n in names:
        text, seed, (w, h), size, kind = TABLE[n]
        for j in range(2):
            nm = f'ui_{n}_s{j}'
            if kind == 'hires':
                hires(nm, text, seed + j * 11, w, h, j)
            else:
                comfy.gen_image(nm, text, seed + j * 11, w=w, h=h, tile=(kind == 'tile'), sub='ui')


def mask(n, stem):
    src = RAW / (stem + '.png')
    inp = f'TLC_Gen_{stem}.png'
    shutil.copyfile(src, comfy.INP / inp)
    g = {
        '1': {'class_type': 'LoadImage', 'inputs': {'image': inp}},
        '2': {'class_type': 'LoadBackgroundRemovalModel', 'inputs': {'bg_removal_name': 'birefnet.safetensors'}},
        '3': {'class_type': 'RemoveBackground', 'inputs': {'bg_removal_model': ['2', 0], 'image': ['1', 0]}},
        '4': {'class_type': 'MaskToImage', 'inputs': {'mask': ['3', 0]}},
        '5': {'class_type': 'SaveImage', 'inputs': {'images': ['4', 0], 'filename_prefix': comfy.PREFIX + 'ui/mask_' + stem}},
    }
    return comfy.run(g, 'mask_' + stem, {'kind': 'birefnet', 'src': stem})


def cutout(stem, size):
    rgb = Image.open(RAW / (stem + '.png')).convert('RGB')
    m = sorted(RAW.glob(f'mask_{stem}_*.png'))[-1]
    a = Image.open(m).convert('L').resize(rgb.size, Image.BILINEAR)
    an = np.asarray(a, np.float32) / 255
    an = np.clip((an - 0.04) / 0.92, 0, 1)
    ys, xs = np.nonzero(an > 0.5)
    x0, x1, y0, y1 = xs.min(), xs.max(), ys.min(), ys.max()
    half = max(x1 - x0, y1 - y0) / 2 * 1.04 + 2
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    box = (int(cx - half), int(cy - half), int(cx + half), int(cy + half))
    # bleed colour under transparent pixels (no grey fringe after downscaling)
    col = np.asarray(rgb, np.float32) / 255
    wgt = (an > 0.6).astype(np.float32)
    fill = nimg.blur(col * wgt[..., None], 6) / np.maximum(nimg.blur(wgt, 6), 1e-4)[..., None]
    t = np.clip(an / 0.6, 0, 1)[..., None]
    col = col * t + fill * (1 - t)
    rgba = Image.fromarray((np.concatenate([col, an[..., None]], -1) * 255 + 0.5).astype(np.uint8), 'RGBA')
    rgba = rgba.crop(box)
    # premultiplied-safe downscale in two steps
    rgba = rgba.resize((size * 2, size * 2), Image.LANCZOS).resize((size, size), Image.LANCZOS)
    if size <= 128:
        rgb2 = rgba.convert('RGB').filter(ImageFilter.UnsharpMask(1.0, 60, 2))
        rgba = Image.merge('RGBA', (*rgb2.split(), rgba.split()[3]))
    return rgba


def finish(names):
    DST.mkdir(parents=True, exist_ok=True)
    for n in names:
        text, seed, (w, h), (fw, fh), kind = TABLE[n]
        stem = PICK.get(n, f'ui_{n}_s0_00001_')
        if kind == 'cutout':
            im = cutout(stem, fw)
        else:
            im = Image.open(RAW / (stem + '.png')).convert('RGB')
            if n in CROP:
                im = im.crop(CROP[n])
            if im.size != (fw, fh):
                # centre-crop to the target aspect, then Lanczos + gentle unsharp
                ar = fw / fh
                W, H = im.size
                if W / H > ar:
                    nw = int(H * ar); im = im.crop(((W - nw) // 2, 0, (W - nw) // 2 + nw, H))
                else:
                    nh = int(W / ar); im = im.crop((0, (H - nh) // 2, W, (H - nh) // 2 + nh))
                if im.size != (fw, fh):
                    im = im.resize((fw, fh), Image.LANCZOS).filter(ImageFilter.UnsharpMask(1.2, 40, 2))
        im.save(DST / f'{n}.png', optimize=True)
        print('ui', n, im.size, im.mode, 'from', stem)


if __name__ == '__main__':
    mode, names = sys.argv[1], sys.argv[2:]
    if mode == 'gen':
        gen(names or list(TABLE))
    elif mode == 'mask':
        for a in names:
            n, _, stem = a.partition(':')
            mask(n, stem)
    else:
        finish(names or list(TABLE))
