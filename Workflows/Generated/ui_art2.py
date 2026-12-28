"""Faction UI art, pass 2 (grim/gothic mood) -> Crusade/assets/generated/ui/.

  python ui_art2.py gen [name ...]     Z-Image Turbo candidates into raw/ (local ComfyUI only, seeds below)
  python ui_art2.py mask name:stem     BiRefNet mask for an emblem candidate
  python ui_art2.py finish [name ...]  crop/grade the PICKed candidate into the final file

Painted art only: loading screens per faction and the darker menu key art, plus the Saladin
eagle silhouette (traced to a flat mask and recoloured by ui_ornament.py). Everything crisp and
geometric (frames, girih, crosses, rings) is procedural in ui_ornament.py.
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter, ImageEnhance
import comfy, nimg

WS = Path(__file__).resolve().parent
RAW = WS / 'raw'
DST = WS.parent.parent / 'Crusade' / 'assets' / 'generated' / 'ui'

DARK = (' Grim dark epic painterly digital oil painting, cinematic composition, dramatic chiaroscuro, heavy storm '
        'clouds, volumetric god rays through smoke and mist, desaturated earthy palette with deep shadows and a few '
        'rich jewel-tone accents, historically grounded twelfth-century arms and armour, mail hauberks and nasal or '
        'flat-topped helms, no plate armour. No text, no letters, no writing, no watermark, no logos, no frame.')
EMBLEM = (' Flat vector emblem, solid single-colour silhouette, crisp clean edges, perfectly centred, front view, '
          'isolated on a plain flat white background, no text, no letters, no shield, no frame, no shadow.')

TABLE = {
    'loading_crusader_1': ('A host of crusader knights of the Kingdom of Jerusalem rides out through the tall pointed '
                           'arch of a great gothic gatehouse at dawn under a black storm sky. Mounted knights in mail '
                           'hauberks, white surcoats with red crosses, kite shields and lances, a tall white banner '
                           'with a golden cross, burning torches, rain-wet stone, low mist, shafts of pale light.'
                           + DARK, 92101, (1920, 1088), (1920, 1080), 'wide'),
    'loading_crusader_2': ('Templar knights in white mantles with red crosses and Hospitaller knights in black mantles '
                           'stand in close ranks on a rocky ridge before battle, kite shields and lances, behind them '
                           'the ruined walls of a gothic church with broken pointed-arch windows and tracery, dark '
                           'storm clouds split by god rays, smoke over the plain below, dusk.'
                           + DARK, 92201, (1920, 1088), (1920, 1080), 'wide'),
    'loading_sultanate_1': ('The Ayyubid army of Saladin musters at night before a desert fortress of pale stone. '
                            'Mamluk horsemen in lamellar armour and mail with spiked helmets wrapped in turbans, round '
                            'shields and lances, tall plain yellow silk banners without any symbols, torches and '
                            'campfires, a deep lapis-blue night sky with heavy clouds lit by the moon, drifting smoke.'
                            + DARK, 92301, (1920, 1088), (1920, 1080), 'wide'),
    'loading_sultanate_2': ('Ayyubid cavalry gallops across a burning plain below two rocky hill peaks, the Horns of '
                            'Hattin, 1187, under a dark storm sky. Turkoman horse archers draw composite bows at the '
                            'gallop, mamluks in lamellar armour with lances, plain yellow silk banners streaming, thick '
                            'smoke from burning dry scrub lit orange from below, god rays through the smoke.'
                            + DARK, 92401, (1920, 1088), (1920, 1080), 'wide'),
    'key_art': ('Two armies collide under a black storm sky on a smoking plain below two rocky peaks, the Horns of '
                'Hattin, 1187. From the left charge crusader knights in mail with white surcoats and red crosses, '
                'couched lances and kite shields; from the right charge Ayyubid mamluk cavalry in lamellar armour with '
                'turbaned helmets, round shields and plain yellow silk banners. Shattering lances, rearing horses, '
                'fires in the dry grass, smoke, god rays breaking through dark clouds, thousands of soldiers beyond.'
                + DARK, 92501, (1280, 720), (2560, 1440), 'hires'),
    'eagle': ('The eagle of Saladin: a stylised heraldic eagle displayed, wings spread wide and raised with long '
              'separated feathers, head turned to the left in profile with a hooked beak, fanned tail, two legs with '
              'talons spread, medieval Mamluk metalwork style, solid black silhouette.' + EMBLEM,
              92601, (1024, 1024), (1024, 1024), 'mask'),
}
PICK = {'key_art': 'ui2_key_art_s0_00001_', 'loading_crusader_1': 'ui2_loading_crusader_1_s1_00001_',
        'loading_crusader_2': 'ui2_loading_crusader_2_s1_00001_', 'loading_sultanate_1': 'ui2_loading_sultanate_1_s0_00001_',
        'loading_sultanate_2': 'ui2_loading_sultanate_2_s1_00001_'}
# eagle: s1 (drooping wing feathers, closest to the Cairo citadel eagle), mirrored so the head faces left;
# traced to a mask by ui_ornament.py (raw/ui2_eagle_pick.png) and rendered in gold, never black-on-gold
# (that would read as the Holy Roman Empire's arms).
EAGLE_PICK = 'ui2_eagle_s1_00001_'


def hires(name, text, seed, w, h):
    g = comfy.zimage(text, seed, w, h, prefix='ui2/' + name)
    g['20'] = {'class_type': 'LatentUpscaleBy', 'inputs': {'samples': ['8', 0], 'upscale_method': 'bislerp', 'scale_by': 2.0}}
    g['21'] = {'class_type': 'KSampler', 'inputs': {'model': ['6', 0], 'positive': ['4', 0], 'negative': ['5', 0],
                                                    'latent_image': ['20', 0], 'seed': seed + 1, 'steps': 9, 'cfg': 1,
                                                    'sampler_name': 'res_multistep', 'scheduler': 'simple', 'denoise': 0.45}}
    g['9']['inputs']['samples'] = ['21', 0]
    return comfy.run(g, name, {'kind': 'zimage_hires', 'seed': seed, 'w': w, 'h': h, 'prompt': text})


def gen(names, seeds=2):
    for n in names:
        text, seed, (w, h), size, kind = TABLE[n]
        for j in range(seeds if kind != 'mask' else 3):
            nm = f'ui2_{n}_s{j}'
            if kind == 'hires':
                hires(nm, text, seed + j * 11, w, h)
            else:
                comfy.gen_image(nm, text, seed + j * 11, w=w, h=h, sub='ui2')


def finish(names):
    for n in names:
        text, seed, (w, h), (fw, fh), kind = TABLE[n]
        stem = PICK[n]
        im = Image.open(RAW / (stem + '.png')).convert('RGB')
        ar = fw / fh
        W, H = im.size
        if W / H > ar:
            nw = int(H * ar); im = im.crop(((W - nw) // 2, 0, (W - nw) // 2 + nw, H))
        else:
            nh = int(W / ar); im = im.crop((0, (H - nh) // 2, W, (H - nh) // 2 + nh))
        if im.size != (fw, fh):
            im = im.resize((fw, fh), Image.LANCZOS).filter(ImageFilter.UnsharpMask(1.2, 40, 2))
        im.save(DST / f'{n}.png', optimize=True)
        print('ui2', n, im.size, 'from', stem)


if __name__ == '__main__':
    mode, names = sys.argv[1], sys.argv[2:]
    if mode == 'gen':
        gen(names or list(TABLE))
    elif mode == 'finish':
        finish(names or list(PICK))
        Image.open(RAW / (EAGLE_PICK + '.png')).transpose(Image.FLIP_LEFT_RIGHT).save(RAW / 'ui2_eagle_pick.png')
