"""Pin Godot import settings for generated textures (the editor's detect_3d never runs headless, which would
leave them lossless without mipmaps). VRAM-compressed + mipmaps for anything sampled in 3D; normal maps get
compress/normal_map=1 (RGTC). UI art stays lossless. Run after the first import created the .import files,
then run tools/import.sh again."""
import re
from pathlib import Path

GEN = Path(__file__).resolve().parent.parent.parent / 'Crusade' / 'assets' / 'generated'


def patch(p, **kv):
    s = p.read_text()
    for k, v in kv.items():
        key = k.replace('__', '/')
        line = f'{key}={v}'
        if re.search(rf'^{re.escape(key)}=.*$', s, re.M):
            s = re.sub(rf'^{re.escape(key)}=.*$', line, s, flags=re.M)
        else:
            s = s.rstrip('\n') + '\n' + line + '\n'
    p.write_text(s)


def main():
    n = 0
    for sub in ('decals', 'ground'):
        for imp in sorted((GEN / sub).glob('*.png.import')):
            name = imp.name[:-len('.png.import')]
            is_n = name.endswith('_n') or name.endswith('_normal')
            patch(imp, compress__mode=2, compress__high_quality='false', mipmaps__generate='true',
                  compress__normal_map=1 if is_n else 2, detect_3d__compress_to=0,
                  process__fix_alpha_border='true')
            n += 1
    print('patched', n)


if __name__ == '__main__':
    main()
