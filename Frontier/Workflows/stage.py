"""Stage the game's subset as glTF with deduplicated external textures."""
import json,struct,hashlib,sys
from pathlib import Path
dst=Path('Frontier/Game/Assets')
textures=dst/'Surfaces'
textures.mkdir(exist_ok=True)
def stage(path,cat):
    buf=path.read_bytes()
    n=struct.unpack_from('<I',buf,12)[0]
    g=json.loads(buf[20:20+n])
    src=buf[28+n:]
    blocks=g['bufferViews']
    images={}
    for im in g.get('images',[]):
        i=im.pop('bufferView')
        v=blocks[i]
        raw=src[v.get('byteOffset',0):v.get('byteOffset',0)+v['byteLength']]
        p=textures/(hashlib.sha256(raw).hexdigest()[:18]+('.png' if im.pop('mimeType')=='image/png' else '.jpg'))
        if not p.exists():p.write_bytes(raw)
        im['uri']='../Surfaces/'+p.name
        images[i]=p.name
    out=bytearray()
    views=[];idx={}
    for i,v in enumerate(blocks):
        if i in images:continue
        start=v.get('byteOffset',0)
        idx[i]=len(views)
        v['byteOffset']=len(out)
        out.extend(src[start:start+v['byteLength']])
        out.extend(bytes(-len(out)%4));views.append(v)
    for a in g['accessors']:a['bufferView']=idx[a['bufferView']]
    g['bufferViews']=views
    g['buffers']=[dict(uri=path.stem+'.bin',byteLength=len(out))]
    p=dst/cat/path.stem
    p.with_suffix('.bin').write_bytes(out)
    p.with_suffix('.gltf').write_text(json.dumps(g,separators=(',',':')))
if __name__=='__main__':
 for path in Path('Frontier/Kit').glob('*/*.glb'):
    if path.parent.name=='Animals':
        (dst/'Animals'/path.name).write_bytes(path.read_bytes())
    else:stage(path,'Props')
 for faction,names in [('',('Knight','Spearman','Archer','Axeman','Farmer')),('Sultanate',('AxeGuard','Spearguard','Faris','Bowman','AlamBearer'))]:
    for n in names:stage(Path(faction)/'Rigged/Units'/(n+'.glb'),'Units')
 for n in ['RoyalKeep','ChapterHouse','HarvestFarm','PikeBarracks','FletchersRange','AxeSmithy','FarisStables','WaterwheelFarm']:
    stage(next(Path('Buildings').glob('*/'+n+'.glb')),'Buildings')
print('Shared images',len(list(textures.glob('*.png'))))

