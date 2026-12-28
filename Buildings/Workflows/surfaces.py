"""Generate the source materials on the local ComfyUI server from the project root."""
from pathlib import Path
import json,requests,sys,os,shutil
materials={
'GreyKeep':'the rough aged cool grey limestone masonry wall of a crusader castle. 15 horizontal courses of medium large roughly rectangular stone blocks, varied warm dusty grey tones, dark narrow recessed lime mortar, flat faces and chipped edges, subtle erosion',
'IvoryAshlar':'the sun-worn pale honey cream limestone masonry of a medieval Levantine palace. 14 horizontal courses of dressed rectangular ashlar blocks in staggered rows, sandy cream tones with subtle golden variations. Thin mortar joints, scattered pits, small chips, realistic stone',
'Fieldstone':'a rustic rubble masonry foundation, irregular chunky weathered grey and brown field stones in rough grey lime mortar, stacked in horizontal courses. Lots of rugged stones',
'Oak':'a dark chestnut brown weathered oak beam cut along its length, fine horizontal wood grain, small tight knots and fine splits, just solid antique wood, no planks',
'Boards':'13 rough sawn vertical weathered honey brown wooden boards tightly butted side by side with fine black seams, old oak planks with knots and split grain, plain wood',
'Slate':'a dark blue grey medieval roof made of small rectangular grey slate shingles. 15 even overlapping horizontal rows of staggered flat slate tiles viewed straight from above. Rough varied smoky blue-grey stone, slightly chipped edges',
'Tile':'warm burnt orange terracotta roof tiles of the southern Mediterranean. 14 evenly spaced horizontal overlapping rows of rounded barrel clay tiles, sun baked red and sienna color variation, chipped weathered edges',
'Thatch':'an old medieval cottage roof covered in thick dense golden straw thatch, countless fine dry brown and tan reeds running vertically down the image with rough ends, subtle darker horizontal courses',
'Plaster':'an aged chalky warm ivory limewashed plaster wall with subtle weathered stains, fine plaster cracks and trowel marks, warm cream stucco with subtle pale beige mottling',
'Adobe':'pale cinnamon ochre desert adobe mud plaster with flecks of straw, age cracks, worn golden earth pigments, subtle tonal variations and trowel marks',
'Sandstone':'solid pale warm beige sandstone, subtle veins of darker sand, fine speckles, scattered pits and tiny chips, uniformly light matte golden cream stone, no blocks or seams',
'Copper':'aged oxidised copper metal with uneven deep turquoise green verdigris, subtle mottling and dark patina in fine streaks, matte metal, seamless solid material',
'Mosaic':'a repetitive intricate medieval Syrian Islamic geometric tile mosaic pattern of small eight pointed stars, delicate interlaced ivory and golden lines on deep turquoise and lapis blue ceramic tiles. Plain repeating tessellation all over the square',
'Canvas':'worn undyed cream woven linen canvas fabric, very fine woven textile surface with a subtle natural irregular grain, perfectly flat cloth no folds',
'Cobbles':'worn medieval courtyard paving, many dozens of irregular rounded rectangular brownish grey limestone cobblestones set in sandy gravel, flat ground viewed directly overhead',
'Brick':'old hand made clay brick wall, 24 neat courses of faded reddish sienna brown medieval bricks with grey lime mortar and worn softened corners',
'Glass':'medieval gothic stained glass window texture, rich glowing cobalt blue, gold and ruby red small leaded glass diamonds in a repeating geometric floral design, tiny detailed translucent glass pieces with dark lead outlines, no frame, no people',
'Marble':'smooth cream white marble with subtle fine golden veins, lightly weathered carved stone, very subtle variation of warm white, no cracks'
}
root=Path('Buildings')
if __name__=='__main__':
 for i,(n,d) in enumerate(materials.items()):
    if len(sys.argv)>1 and n not in sys.argv[1:]:continue
    g=json.load(open('Workflows/Steel.json'))
    g['11']=dict(class_type='SeamlessTiling',inputs=dict(model=['6',0],tile_x=True,tile_y=True))
    g['12']=dict(class_type='SeamlessTilingVAE',inputs=dict(vae=['3',0],tile_x=True,tile_y=True))
    g['8']['inputs']['model']=['11',0]
    g['9']['inputs']['vae']=['12',0]
    g['4']['inputs']['text']='Seamless tileable square photorealistic PBR diffuse material texture of '+d+'. Perfectly orthographic flat surface scan cropped edge to edge, uniform soft neutral diffuse lighting, all over repeating material. No perspective, no shadows, no objects, no borders or text.'
    g['8']['inputs']['seed']=849221+i
    g['10']['inputs']['filename_prefix']='TheLastCrusade/Architecture/'+n
    (root/'Workflows'/(n+'.json')).write_text(json.dumps(g,indent=2))
    r=requests.post('http://127.0.0.1:8188/api/prompt',json={'prompt':g})
    r.raise_for_status()
    print(n,r.json()['prompt_id'])
