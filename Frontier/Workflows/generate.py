"""ComfyUI prompts. Run from TheLastCrusade."""
import json,requests,sys,os,shutil
from pathlib import Path
base=Path('Frontier')
api='http://127.0.0.1:8188/api'
shared=Path(os.environ['LOCALAPPDATA'])/'Comfy-Desktop'/'ComfyUI-Shared'
out=shared/'output'/'TheLastCrusade'/'Frontier'
animals={
'Destrier':'Powerful bay medieval war horse with deep chestnut brown coat, black lower legs, white blaze on forehead, shiny black mane and full flowing dark tail. Empty brown leather medieval riding saddle with high cantle, brass hardware, stirrups and crimson quilted saddle pad. Simple brown bridle. Athletic, majestic.',
'Courser':'Elegant ivory grey Arabian horse with a long silver mane, dark charcoal muzzle and white tail, athletic build. Empty dark leather medieval saddle over a rich emerald green woven saddle blanket with narrow golden edge. Brass fittings and leather stirrups. Dark bridle.',
'Camel':'A sturdy golden tan single hump dromedary camel with long curved neck and long slim legs. Two modest brown leather panniers and rolled up patterned red rug on a wooden pack saddle. Desert caravan animal.',
'Ox':'Strong large rusty brown and white working ox with two symmetrical short curved ivory horns. Shaggy fur, cloven hooves, relaxed tail. No harness.',
'Sheep':'A single full grown ewe with thick dense curly cream white fleece, dark brown face, soft dark ears, black lower legs, tiny dark hooves, short tail.',
'Goat':'An adult warm brown mountain goat with dark markings, two long curved ridged horns swept back, a little beard, white socks and short upright tail.'}
surfaces={'Track':'compacted dusty ochre earth country road, small stones and fine wagon tracks, subtle sand variations','Scrub':'short wild dry grasses broken up by tufts of sage green grass and exposed light tan soil, arid steppe','Grass':'dense wild olive green meadow grass with diverse green and yellow blades and a scattering of tiny dry leaves','Sand':'warm desert dune sand with subtle wind ripples and a few pebbles','Cliff':'weathered tawny limestone cliff face, irregular blocky strata with crevices and cracks','Gravel':'grey and tan river gravel with scattered small warm pebbles on pale silt','Bark':'coarse brown deeply fissured vertical oak bark'}
def submit(g,n):
    (base/'Workflows'/(n+'.json')).write_text(json.dumps(g,indent=2))
    r=requests.post(api+'/prompt',json={'prompt':g});r.raise_for_status()
    print(n,r.json()['prompt_id'],flush=True)
if __name__=='__main__':
 mode=sys.argv[1]
 for i,n in enumerate(sys.argv[2:] or (surfaces if mode=='ground' else animals)):
    if mode=='mesh':
        g=json.load(open('Workflows/Knight_3D.json'))
        src=sorted(out.glob(n+'_*.png'))[-1]
        shutil.copyfile(src,base/'References'/(n+'.png'))
        shutil.copyfile(src,shared/'input'/('TLC_'+n+'.png'))
        g['122']['inputs']['image']='TLC_'+n+'.png'
        g['322']['inputs']['filename_prefix']='TheLastCrusade/Frontier/'+n
        submit(g,n+'_3D')
    else:
        if mode=='ground':
            g=json.load(open('Buildings/Workflows/Slate.json'))
            txt='Seamless tileable square photorealistic PBR albedo texture of '+surfaces[n]+'. Orthographic top down surface scan, flat even diffuse light, detail across entire frame, no objects or border, edge to edge material.'
        else:
            g=json.load(open('Workflows/Knight.json'))
            g['7']['inputs'].update(width=1216,height=960)
            txt='Photorealistic full body studio photograph of one single animal, standing in profile, facing to the left, side view with a slight angle toward the camera. '+animals[n]+' All four legs clearly visible, naturally staggered feet, full animal from ears to hooves and entire tail inside frame. Authentic historical medieval details. No humans. Lifesize accurate anatomy, sharp photo, neutral diffuse lighting. Isolated on plain white seamless background with white margin all around. No ground, no scenery, no letters.'
        g['4']['inputs']['text']=txt
        g['8']['inputs']['seed']=int(os.getenv('TLC_SEED',705181))+i
        g['10']['inputs']['filename_prefix']='TheLastCrusade/Frontier/'+n
        submit(g,n)

