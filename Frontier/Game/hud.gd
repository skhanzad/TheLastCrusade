extends Control
var game
var serif=SystemFont.new()
var ui=SystemFont.new()
const GOLD=Color("efc677")
const WHITE=Color("fff4d9")
const SUB=Color("cec8b9")
const EDGE=Color("93774e")
const PANEL=Color("151b20f5")
const RED=Color("db6651")
const TEAL=Color("79c6ad")
const NAMES=["Ballista","Mangonel","Trebuchet","Call axeman","Repair gate"]
const NOTES=["Heavy bolt","Scatter shot","Boulder","35 supplies","45 supplies"]
func _ready():
    serif.font_names=["Georgia","Times New Roman"]
    ui.font_names=["Segoe UI","Arial"]

func label(x,y,s,sz=18,c=WHITE,title=false,width=-1):
    draw_string(serif if title else ui,Vector2(x,y),s,HORIZONTAL_ALIGNMENT_LEFT if width<0 else HORIZONTAL_ALIGNMENT_CENTER,width,sz,c)

func box(rect,col=PANEL,edge=EDGE):
    draw_rect(rect,col)
    draw_rect(rect,edge,false,1.25)

func diamond(x,y,d,col):
    draw_colored_polygon(PackedVector2Array([Vector2(x,y-d),Vector2(x+d,y),Vector2(x,y+d),Vector2(x-d,y)]),col)

func slot(i):
    return Rect2(size.x*.5-618+i*188,size.y-104,180,80)

func begin():
    return Rect2(size.x*.5+340,size.y-104,278,80)

func overlay_button():
    return Rect2(size.x*.5-161,size.y*.5+116,322,54)

func click(p):
    var g=game
    if g.paused or g.state in ["lost","won"]:
        if overlay_button().has_point(p):g.dispatch()
        return true
    if p.y<=82:
        if p.x>size.x-217:g.paused=true
        return true
    for i in 5:
        if slot(i).has_point(p):g.order(i);return true
    if begin().has_point(p):
        g.dispatch()
        return true
    return p.y>=size.y-119

func _draw():
    var g=game
    var w=size.x
    var h=size.y
    var m=w*.5
    var p=get_local_mouse_position()
    for group in [g.foes,g.friends]:
        for c in group:
            var offset=1.98
            if c.heavy:offset=7.25 if c.id=="SiegeTower" else 3.5
            var pt=g.cam.unproject_position(c.node.position+Vector3.UP*offset)
            var tint=TEAL if c in g.friends else RED
            var span=60. if c.heavy else 29.
            if c.heavy or c.hp<c.initial:
                draw_rect(Rect2(pt.x-span/2-1,pt.y-1,span+2,6),PANEL)
                draw_rect(Rect2(pt.x-span/2,pt.y,span*c.hp/c.initial,4),tint)
            else:
                diamond(pt.x,pt.y,6.1,PANEL)
                diamond(pt.x,pt.y,4.6,tint)
    box(Rect2(-1,-1,w+2,81))
    diamond(50,39,26,EDGE);diamond(50,39,23,Color("813631"))
    draw_rect(Rect2(47,23,6,32),GOLD);draw_rect(Rect2(38,33,24,6),GOLD)
    label(92,32,"T H E   L A S T   C R U S A D E",15,GOLD)
    label(91,63,"Hold the Pass",29,WHITE,true)
    label(m-322,30,"ASSAULT",15,GOLD)
    label(m-322,60,"%d   /   3" % maxi(1,g.wave+int(g.state=="ready")),23)
    label(m-178,30,"GATE STRENGTH",15,GOLD)
    label(m+35,30,"%d / 500" % ceili(g.hp),16)
    draw_rect(Rect2(m-178,45,289,11),Color("414142"))
    draw_rect(Rect2(m-178,45,289*g.hp/500.,11),TEAL if g.hp>160 else RED)
    label(m+185,30,"SUPPLIES",15,GOLD);label(m+185,60,str(g.supplies),24)
    label(m+323,30,"GUARD",15,GOLD);label(m+323,60,str(g.friends.size()),24)
    label(w-213,48,"Help  [H]",18,GOLD if p.x>w-217 and p.x<w-107 else WHITE)
    label(w-109,48,"Pause  [P]",18,GOLD if p.x>w-107 else WHITE)
    var message=""
    if g.flash_time>0.:message=g.flash_text
    elif g.state=="ready":message="Hold the gate through three assaults.   Select a weapon and click the ground to fire."
    if message!="":
        var span=ui.get_string_size(message,HORIZONTAL_ALIGNMENT_LEFT,-1,18).x+58
        box(Rect2(m-span/2,98,span,44))
        label(m-span/2,126,message,18,WHITE,false,span)
    box(Rect2(m-635,h-119,1270,124))
    for i in 5:
        var r=slot(i)
        var active=g.selected==i
        var col=Color("433626") if active else Color("222a30")
        if r.has_point(p):col=col.lightened(.1)
        box(r,col,GOLD if active else Color("51504a"))
        var x=r.position.x
        label(x+13,h-72,str(i+1),16,GOLD)
        label(x+35,h-72,NAMES[i],21,WHITE,true)
        var note=NOTES[i]
        if i<3 and g.cooled[i]>0.:
            note="Loading  %.1f s" % g.cooled[i]
            draw_rect(Rect2(x,h-29,180*(1.-g.cooled[i]/g.DELAY[i]),5),GOLD)
        label(x+35,h-43,note,16,GOLD if active else SUB)
    var r=begin()
    var waiting=g.state=="ready"
    box(r,Color("813631") if waiting else Color("2b3939"),GOLD if r.has_point(p) or waiting else EDGE)
    label(r.position.x,h-70,"Begin assault" if waiting else "%d approaching" % (g.foes.size()+g.roster.size()-g.deployed),24,WHITE,true,278)
    label(r.position.x,h-42,"[ SPACE ]" if waiting else "Center on the road",16,GOLD,false,278)
    if g.paused or g.state in ["lost","won"]:
        draw_rect(Rect2(Vector2.ZERO,size),Color("0b0e14a8"))
        var y=h*.5
        box(Rect2(m-330,y-210,660,420))
        var title="Paused"
        var lines=["1 – 3   Select weapon      •      Left click   Fire      •      Right click   Cycle","4   Call an axeman      •      5   Repair the gate      •      Space   Begin","WASD   Pan     •     Wheel   Zoom     •     F   Fort     •     6   Animal     •     7   Gait","M   Sound %s      •      R   Restart      •      Q   Quit" % ("off" if g.mute else "on")]
        if not g.paused:
            title="The pass holds" if g.state=="won" else "The gate has fallen"
            lines=["Assault %d of 3     •     %d enemies defeated" % [g.wave,g.kills],"Gate strength     %d / 500" % ceili(g.hp),"","Press Space to return to the fort."]
        label(0,y-153,"T H E   L A S T   C R U S A D E",15,GOLD,false,w)
        label(0,y-93,title,40,WHITE,true,w)
        for j in 4:label(0,y-36+j*37,lines[j],18,SUB,false,w)
        box(overlay_button(),Color("813631"),GOLD)
        label(0,y+151,"Resume" if g.paused else "Play again",24,WHITE,true,w)

