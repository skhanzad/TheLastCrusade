"""Grand-campaign UI paintings -> Crusade/assets/generated/ui/campaign/.

Settlement-screen scenes (Bannerlord-style town art, one per culture and settlement kind) and
encounter backdrops. Z-Image Turbo (local), two seeds per name; review the candidates in raw/
and set PICK, then finish.

  python campaign_ui.py gen [name ...]
  python campaign_ui.py finish [name ...]
"""
import sys
from pathlib import Path
from PIL import Image, ImageFilter
import comfy

WS = Path(__file__).resolve().parent
RAW = WS / 'raw'
DST = WS.parent.parent / 'Crusade' / 'assets' / 'generated' / 'ui' / 'campaign'

PAINT = (' Epic painterly digital oil painting, cinematic wide composition, dramatic warm light, rich atmospheric '
         'depth, highly detailed brushwork, historically grounded twelfth-century Levant. No text, no letters, '
         'no watermark, no logos, no frame, no modern objects.')

# name: (prompt, seed)
TABLE = {
    'town_crusader_castle': ('A twelfth-century crusader castle of pale limestone on a rocky spur above a green valley in '
                             'the Holy Land: concentric curtain walls, a massive square keep and round towers, white '
                             'banners with red crosses flying from the towers, a stone ramp up to the gatehouse, olive '
                             'terraces and cypress trees, mounted knights in mail and white surcoats riding up the road, '
                             'late afternoon golden light.' + PAINT, 83101),
    'town_crusader_city': ('A crusader-held walled port city in the Holy Land in 1187 seen from above the harbour: pale '
                           'golden stone walls and square towers, a Romanesque cathedral with a bell tower, flat roofs '
                           'and red tiled roofs, a busy market square with awnings, merchants and soldiers in white '
                           'surcoats with red crosses, banners on the walls, wooden ships in the harbour, warm morning '
                           'haze.' + PAINT, 83201),
    'town_crusader_village': ('A Frankish farming village in the hills of the Holy Land in 1187: small stone houses with '
                              'flat roofs around a little Romanesque stone chapel with a bell, terraces of olive trees '
                              'and vines, peasants harvesting golden wheat with sickles, sheep on a dusty track, warm '
                              'golden evening light.' + PAINT, 83301),
    'town_sultanate_castle': ('An Ayyubid hilltop citadel of honey-coloured stone in the hills of Syria in 1187: massive '
                              'square towers with arrow slits, a tall gate with a pointed arch, green and gold silk '
                              'banners on the battlements, horsemen in mail and white turbans riding up the winding '
                              'road, pine and oak covered hills, warm sunset light.' + PAINT, 83401),
    'town_sultanate_city': ('The great walled city of Damascus in 1187 seen from a garden terrace: pale stone walls, many '
                            'domes and slender minarets, a vast courtyard mosque, the covered souk with striped awnings, '
                            'orchards of poplar, apricot and orange trees along a river, camels and merchants on the '
                            'road, golden morning haze.' + PAINT, 83501),
    'town_sultanate_village': ('A small farming village on the plain of the Hauran in Syria in 1187: flat-roofed houses '
                               'of dark basalt and mud brick, a stone well, date palms and fig trees, fields of ripe '
                               'wheat, a shepherd with black goats, villagers carrying water jars, warm golden afternoon '
                               'light, blue hills in the distance.' + PAINT, 83601),
    'enc_field': ('A wide panoramic view from a rocky ridge over a dry valley in the Holy Land before a battle: far below, '
                  'two medieval armies drawn up on opposite slopes, small dark ranks of horsemen and spearmen, glints of mail and '
                  'spear points, clouds of dust; in the foreground boulders, dry thistles and a lone twisted olive tree; towering '
                  'storm clouds with shafts of golden light. The armies are distant and small, no readable banners or emblems, '
                  'no crosses, no text.' + PAINT, 83721),
    'enc_siege': ('A medieval siege camp before the walls of a fortified city in the Levant in 1187: great wooden '
                  'counterweight trebuchets, wicker mantlets, rows of tents, soldiers digging trenches, smoke rising '
                  'from the battlements, banners, evening light, wide view.' + PAINT, 83801),
    'enc_raid': ('Medieval horsemen raiding a farming village in the Levant at dusk: burning haystacks and wooden '
                 'sheds, thick smoke billowing into an orange sky, villagers fleeing with their goats and donkeys, '
                 'riders with torches, wide view.' + PAINT, 83901),
    'enc_bandits': ('A band of ragged desert brigands on horseback emerging from a narrow rocky wadi in the Judaean '
                    'desert, tattered cloaks and head scarves, spears and bows, a lone caravan of camels on the track '
                    'below, harsh midday sun and long shadows, wide view.' + PAINT, 84001),
}
# reviewed picks (name -> raw stem); default seed 0. enc_field v1 (83701) and v2 (83711) rejected: crosses on the
# Ayyubid banners and plate armour; v3 (83721) shows distant armies without emblems.
PICK = {'town_crusader_village': 'cui_town_crusader_village_s1_00001_', 'enc_field': 'cui_enc_field_s0_00003_'}
SIZE = (1280, 720)


def gen(names):
    for n in names:
        text, seed = TABLE[n]
        for j in range(2):
            comfy.gen_image(f'cui_{n}_s{j}', text, seed + j * 13, w=1536, h=864, sub='ui_campaign')


def finish(names):
    DST.mkdir(parents=True, exist_ok=True)
    for n in names:
        stem = PICK.get(n, f'cui_{n}_s0_00001_')
        im = Image.open(RAW / (stem + '.png')).convert('RGB')
        fw, fh = SIZE
        ar = fw / fh
        W, H = im.size
        if W / H > ar:
            nw = int(H * ar); im = im.crop(((W - nw) // 2, 0, (W - nw) // 2 + nw, H))
        else:
            nh = int(W / ar); im = im.crop((0, (H - nh) // 2, W, (H - nh) // 2 + nh))
        im = im.resize((fw, fh), Image.LANCZOS).filter(ImageFilter.UnsharpMask(1.1, 35, 2))
        im.save(DST / f'{n}.jpg', quality=90, optimize=True)
        print('campaign ui', n, im.size, 'from', stem)


if __name__ == '__main__':
    mode, names = sys.argv[1], sys.argv[2:]
    if mode == 'gen':
        gen(names or list(TABLE))
    else:
        finish(names or list(TABLE))
