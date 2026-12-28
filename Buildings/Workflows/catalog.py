"""Create the offline contact sheet from the two Blender export manifests."""
from pathlib import Path
import json,re
root=Path('Buildings')
def words(name):
    special={'FletchersRange':"Fletcher’s range",'BaronsTower':"Baron’s tower",'EmirsFort':"Emir’s fort",'BowyersYard':"Bowyer’s yard",'GovernorsDiwan':"Governor’s diwan",'Weaver':'Water carrier','Grower':'Farmer','AlamBearer':'Standard-bearer','StandardBearer':'Standard-bearer','Spearguard':'Spear guard','AxeGuard':'Axe guard'}
    return special.get(name,re.sub(r'([a-z])([A-Z])',r'\1 \2',name).capitalize())
rows=[]
for faction in ('Crusaders','Sultanate'):
    panel=json.loads((root/(faction+'.json')).read_text())
    for i,(actor,b) in enumerate(panel.items()):
        unit=words(actor)
        name=words(b['name'])
        dims=' × '.join(f'{x:.2f}' for x in b['footprint'])+' m'
        assert (root/b['file']).exists() and (root/b['preview']).exists()
        rows.append((i,f'''<article data-side="{faction}" data-text="{unit} {name} {actor} {faction}">
<a href="{b['preview']}" title="Open full render"><img loading="lazy" width="1600" height="1360" src="{b['preview']}" alt="{unit} beside the {name.lower()}"></a>
<div><small>{faction} &nbsp; / &nbsp; {unit}</small><h2>{name}</h2>
<footer><span>{dims}</span><a href="{b['file']}" download>GLB ↓</a></footer></div></article>'''))
template="""<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Buildings · The Last Crusade</title>
<style>
*{box-sizing:border-box}body{margin:auto;background:#12191e;color:#faf0da;max-width:1620px;padding:44px 4.4vw;font:16px system-ui}
header{display:flex;align-items:flex-end;justify-content:space-between;gap:20px;flex-wrap:wrap;padding-bottom:28px;border-bottom:1px solid #475253}
small{font:600 11px system-ui;letter-spacing:.14em;text-transform:uppercase;color:#e8bd89}
h1,h2{font-family:Georgia,serif;font-weight:400;margin:8px 0 0}h1{font-size:clamp(40px,5vw,70px);letter-spacing:-.03em}
h2{font-size:clamp(23px,2.1vw,32px)}a{color:inherit;text-decoration:none}a:hover{text-decoration:underline}
aside{display:flex;gap:20px}aside a{color:#e2c69c;font-size:14px}
nav{display:flex;flex-wrap:wrap;align-items:center;gap:9px;margin:26px 0}button,input{font:inherit;font-size:14px;border:1px solid #536166;background:transparent;color:inherit;padding:10px 16px;border-radius:5px}
button{cursor:pointer}button[aria-pressed=true]{background:#ead0a7;color:#202529;border-color:#ead0a7}
input{margin-left:auto;width:240px}input::placeholder{color:#afbbbd}
main{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:24px 18px}
article{background:#202b31;border-radius:7px;overflow:hidden}
article div{padding:17px}article[data-side=Sultanate] small{color:#8fd6c5}
img{display:block;max-width:100%;height:auto;background:#465460}footer{display:flex;justify-content:space-between;margin-top:17px;align-items:center;font-size:13px;color:#b2c1c5}
footer a{font-size:14px;color:#f0d5ac;font-weight:600}p{color:#aebcbe;font-size:14px}
@media(max-width:1100px){main{grid-template-columns:repeat(2,minmax(0,1fr))}}
@media(max-width:650px){input{width:100%}button{padding:10px}main{grid-template-columns:1fr}}
</style>
<header><div><small>The Last Crusade &nbsp; / &nbsp; 24 exteriors</small><h1>Buildings</h1></div>
<aside><a href="Crusaders.blend">Crusaders.blend</a><a href="Sultanate.blend">Sultanate.blend</a></aside></header>
<nav><button aria-pressed="true">All</button><button aria-pressed="false">Crusaders</button><button aria-pressed="false">Sultanate</button><input type="search" aria-label="Find a building or unit" placeholder="Find a building or unit"></nav>
<main>CARDS</main>
<p id="none" hidden>No matches. Try a different unit or building.</p>
<p>Open any image for a full-size view. Dimensions show the paved footprint. Each GLB contains the building and its fixtures. Characters appear in previews for scale.</p>
<script>
const filters=[...document.querySelectorAll('button')],search=document.querySelector('input');
function draw(){
 const side=filters.find(b=>b.getAttribute('aria-pressed')==='true').textContent;
 const term=search.value.trim().toLowerCase();
 let count=0;
 for(const c of document.querySelectorAll('article')){
 c.hidden=(side!=='All'&&c.dataset.side!==side)||!c.dataset.text.toLowerCase().includes(term);
 if(!c.hidden)count++;
 }
 document.getElementById('none').hidden=count>0;
}
filters.forEach(btn=>btn.onclick=()=>{filters.forEach(b=>b.setAttribute('aria-pressed',String(b===btn)));draw()});
search.oninput=draw;
</script></html>"""
(root/'Catalog.html').write_text(template.replace('CARDS','\n'.join(item for i,item in sorted(rows,key=lambda pair:pair[0]))),encoding='utf-8')

