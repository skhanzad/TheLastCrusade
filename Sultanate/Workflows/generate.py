"""Queue the local ComfyUI workflows from the project root."""
from pathlib import Path
import requests,sys,os,json,shutil
api='http://127.0.0.1:8188/api'
shared=Path(os.environ['LOCALAPPDATA'])/'Comfy-Desktop'/'ComfyUI-Shared'
base=Path('Sultanate')
prefix='TheLastCrusade/Sultanate/'
out=shared/'output'/prefix
def queue(g,n):
 (base/'Workflows'/(n+'.json')).write_text(json.dumps(g,indent=2))
 r=requests.post(api+'/prompt',json={'prompt':g})
 print(n,r.text[:550],flush=True)
 r.raise_for_status()
 with open(base/'Workflows'/'jobs.txt','a') as f:f.write(n+' '+r.json()['prompt_id']+'\n')
descs={
'Faris':"""An elite Muslim heavy cavalryman standing on foot, a tall broad shouldered Levantine veteran with a short black beard, fierce dark eyes. Pointed polished steel conical helmet with embossed bronze brow band, nasal guard and fine chainmail aventail, dark teal scarf, steel lamellar cuirass over a knee length mail hauberk and turquoise quilted coat, gold woven armbands, belted waist, black gauntlets and high russet leather boots. Right fist holds a broad single edged gently curved steel saber pointing diagonally down and out on the left of the picture. On his left forearm a medium round dark peacock teal shield with brass rim, gold eight pointed star around a domed steel boss facing the camera. Entire blade and shield visible.""",
'Spearguard':"""A robust Egyptian foot soldier, muscular man with deep brown skin and trimmed black beard, cream cotton turban wrapped around a simple pointed iron helmet. Ochre padded knee length gambeson reinforced with horizontal iron lamellar plates over a long sleeved dark green tunic, wrapped burgundy sash, leather wrist guards, boots, dark baggy trousers. He firmly grips a stout upright wooden spear by its shaft at chest height in his right hand beside his body on the left of the picture. Butt planted on ground beside the right foot, leaf shaped steel spearhead visible just above head height. Other hand relaxed at side.""",
'MaceGuard':"""A powerful broad-shouldered palace guard, stern middle aged man with a thick dark beard and prominent cheekbones. Tall pointed blued steel helmet, gold bands and mail drape, crimson scarf. Blackened steel lamellar armor with rows of bronze rivets over a long wine red coat with gold edging and iron mail sleeves. Thick waist belt of bronze plaques, gloves, black trousers, tall riding boots. He holds a single short heavy war mace with steel flanged head and stout dark wooden haft angled up and away from his body in his right fist, on the left of the picture. Left hand at his side.""",
'Sultan':"""A majestic Muslim sultan of the medieval Levant in his fifties, strong aquiline nose, wise expression, dark greying full beard. Enormous elegant ivory silk turban with one magnificent central gold and emerald brooch. Wearing a dramatic floor length cloak of deep emerald green silk brocade with wide ornate gold arabesque borders over a rich ankle length dark turquoise robe, wide gold embroidered sash with jeweled belt, leather boots. Hands rest together over the gilded pommel of a sheathed sword held vertically in front of his waist. Gold capped dark scabbard standing between his feet. Regal dignity and authority.""",
'Emir':"""A distinguished mature Muslim emir, proud silver bearded military commander of Damascus. A rich layered indigo turban pinned with a golden jewel, luxurious fur lined navy mantle over a richly embroidered royal blue long riding coat with a wide gold patterned border and gold woven armbands, metal chain mail sleeves, broad leather belt with circular gilt plaques, high brown riding boots. He cradles a polished conical silver helmet with golden brow band under his left arm against his hip on the right of the photo. His right hand is relaxed at his side.""",
'Wali':"""A young aristocratic governor of Aleppo, confident handsome man of thirty with a close trimmed dark beard. Rich rust red wrapped turban around a tall gold cap. Long tailored saffron silk coat with subtle woven geometric designs and ornate aubergine and gold embroidered borders over maroon trousers, dark red shoulder cloak, elegant tooled leather belt with large round gold buckle. High brown riding boots. Holding a short carved ivory baton with golden ends angled down in his right hand at his side, other hand on his hip.""",
'Grower':"""A sun weathered rural Syrian peasant farmer of forty years with dark eyes, coarse black and grey beard. Loose sand colored linen headwrap, worn faded ochre knee length tunic with rolled sleeves, rough brown sleeveless wool vest, simple rope belt, loose brown trousers with cloth leg bindings, worn leather shoes. His strong right hand grips the middle of an upright long wooden hoe resting on the ground at his side, large dark iron hoe blade at the top beside his shoulder on the left of the picture. His left arm hangs at his side. Calloused hands, dusty well patched farming clothes.""",
'Weaver':"""An adult Muslim village woman in her thirties from the Levant. Gentle confident expression, brown eyes, olive skin. Modest cream linen headscarf draped over her shoulders covering her hair and neck, long full length faded madder red woven dress with indigo embroidered cuffs and dark blue geometric embroidered bib panel, simple woven belt, leather shoes. She holds a single large round terracotta water jug securely in both hands in front of her waist. Ochre pottery with a handle and dark painted geometric bands. Simple rustic country clothing.""",
'Scribe':"""A humble Muslim scholar of Damascus, middle aged man with a neat dark brown beard and kind expressive eyes. Simple oatmeal linen turban. An unadorned brown wool open robe over a muted pale olive ankle length tunic, woven sash, brown leather slippers. Satchel hanging at his hip. He holds a thick closed oxblood leather bound manuscript with a single embossed gold geometric rosette cover in both hands against his middle. Quiet, contemplative pose.""",
'Qadi':"""A venerable elderly Muslim judge and religious scholar with a long flowing white beard, lined face, a voluminous white wrapped turban. Long charcoal black robe with subtle gold embroidered trim and full sleeves over a long ivory tunic, muted dark green sash, worn brown leather shoes. His right hand grips a thick straight polished walnut walking staff standing upright planted beside his right foot on the left side of the picture, decorated brass round knob level with his shoulder. His left hand cradles a closed emerald green leather bound volume against his chest.""",
'Bowman':"""A lean young adult Turkic archer on foot in the service of a Muslim sultan, alert dark eyes and thin black beard. Red felt conical cap with dark fur brim. Sea green knee length quilted riding coat with dark leather scale cuirass, leather wrist guards, russet sash, brown baggy trousers and tall boots. Leather quiver of fletched arrows over his shoulder. His left hand holds the centre of a single elegant thick recurved wood and horn composite bow vertically at his side on the right of the picture. Both curved tips of the bow clearly visible. His other arm at his side.""",
'AlamBearer':"""A tall Muslim standard bearer, handsome dark bearded Arab soldier wearing conical iron helmet wound with a cream turban, dark chainmail shirt under a teal sleeveless knee length tunic trimmed in gold. Wide leather belt, leather bracers and tall boots. His right hand grips a stout upright wooden flagstaff at chest height on the left of the picture. Pole planted beside his boot. A rectangular emerald green silk banner with a single large golden eight-pointed star in the centre and golden fringe extends from the pole to the left of the picture away from his body beside his head. Gilded spear finial just above his helmet. Other arm at his side. Entire flag in frame, no lettering."""
}
def ref(n,seed):
 g=json.load(open('Workflows/Knight.json'))
 g['4']['inputs']['text']='An extremely realistic full length studio photograph of a single person from the medieval Islamic world during the Crusades, Ayyubid era, 12th century. Entire body from head to soles of both shoes visible with white margin on all sides. '+descs[n]+' Standing facing the camera in a natural balanced stance, feet slightly apart. Authentic gritty historical reenactment clothing with realistic fabric folds, subtle dirt and wear, intricate tactile material details. Life size natural human proportions, anatomically accurate. Clean solid pure white seamless background, isolated, no scenery or floor, soft even studio lighting, crisp focus. Eye level 85mm lens, centered, no writing.'
 g['8']['inputs']['seed']=seed
 g['10']['inputs']['filename_prefix']=prefix+n
 queue(g,n)
def mesh(n):
 g=json.load(open('Workflows/Knight_3D.json'))
 src=sorted(out.glob(n+'_*.png'))[-1]
 shutil.copyfile(src,base/'References'/(n+'.png'))
 shutil.copyfile(src,shared/'input'/('TLC_S_'+n+'.png'))
 g['122']['inputs']['image']='TLC_S_'+n+'.png'
 g['322']['inputs']['filename_prefix']=prefix+n
 queue(g,n+'_3D')
if __name__=='__main__':
 if sys.argv[1]=='refs':
  for i,n in enumerate(descs):ref(n,386112+i)
 elif sys.argv[1]=='mesh':
  for n in sys.argv[2:] or descs:mesh(n)
 elif sys.argv[1]=='retry':ref(sys.argv[2],int(sys.argv[3]))
