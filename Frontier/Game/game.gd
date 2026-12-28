extends Node3D
const Valley=preload("res://world.gd")
const Interface=preload("res://hud.gd")
const WEAPONS=["Ballista","Mangonel","Trebuchet"]
const DELAY=[1.65,4.8,7.5]
const RADIUS=[1.68,3.92,5.41]
const POWER=[125.,105.,184.]
const ROSTER=[
    "Spearguard Spearguard Faris AxeGuard Spearguard BatteringRam Faris AxeGuard Bowman Spearguard",
    "Spearguard Bowman AxeGuard BatteringRam Spearguard Faris Bowman Faris AxeGuard BatteringRam AxeGuard Spearguard Faris Bowman AlamBearer AxeGuard",
    "AlamBearer Spearguard Faris AxeGuard SiegeTower Bowman Bowman AxeGuard Spearguard Faris BatteringRam AxeGuard Faris Bowman Spearguard Faris SiegeTower Faris BatteringRam AxeGuard Spearguard Faris"
]
var world=Valley.new()
var cam=Camera3D.new()
var hud
var focus=Vector3.ZERO
var zoom=29.
var selected=0
var engines=[]
var cooled=[0.,0.,0.]
var friends=[]
var foes=[]
var shots=[]
var dust=[]
var supplies=120
var hp=500.
var wave=0
var roster=[]
var deployed=0
var kills=0
var state="ready"
var paused=false
var spawn_timer=0.
var arrow_timer=0.
var time=0.
var aim=Node3D.new()
var flash_text=""
var flash_time=0.
var mute=false
var args=OS.get_cmdline_user_args()
var quick="--capture" in args
var scripted="--verify" in args or "--lose" in args
var snapshots=0
var nextshot=0.
var drag=false
var rng=RandomNumberGenerator.new()
var shotsfx={}
var inspecting=-1
var gait=0
const ANIMALS=["Destrier","Courser","Sheep","Goat","Ox","Camel"]

func _ready():
    rng.seed=1875
    add_child(world)
    world.setup()
    add_child(cam)
    cam.projection=Camera3D.PROJECTION_ORTHOGONAL
    cam.far=225.
    center()
    for i in 3:
        var pos=[Vector3(-5.2,0,-3.42),Vector3(6.24,0,-3.536),Vector3(-12,0,-10.52)][i]
        engines.append(world.place(WEAPONS[i],pos))
    for k in [-1,1]:
        friends.append(actor("Spearman",Vector3(k*3.05,0,.47),true))
        friends.append(actor("Knight",Vector3(k*1.31,0,-1.83),true))
    var canvas=CanvasLayer.new()
    add_child(canvas)
    hud=Interface.new()
    hud.game=self
    canvas.add_child(hud)
    hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    add_child(aim)
    aim.hide()
    for i in 32:
        var theta=TAU*i/32.
        var mark=solid(Vector3(.13,.039,.042),Color("ffbb47"),aim)
        mark.position=Vector3(sin(theta),.102,cos(theta))
        mark.rotation.y=theta
    if not scripted:
        for t in ["throw","hit","order","bell"]:make_sound(t)
    print("VALLEY_READY ",world.animals.size()," animals, ",world.mounts.size()," mount points")
    if scripted or quick:check_animals()
    if not scripted and not quick:notify("Press 6 to inspect the animals   •   Press Space to defend the pass")
    if "--controls" in args:call_deferred("test_controls")

func check_animals():
    assert(world.animals.size()==6 and world.mounts.size()==2)
    for a in world.animals:
        var player=a.find_children("*","AnimationPlayer",true,false)[0]
        for clip in ["Walk","Idle"]:
            player.play(clip)
            player.advance(.3)
            assert(player.current_animation==clip)
    for i in 2:
        var a=world.horses[i]
        var ap=a.find_children("*","AnimationPlayer",true,false)[0]
        var sock=world.mounts[i]
        assert(sock.bone_idx>=0 and ap.has_animation("Trot"))
        ap.play("Trot")
        ap.advance(.16)
        ap.play("Idle")
        ap.advance(.05)
        print("MOUNT ",a.name," ",sock.bone_name," local seat height ",sock.position.y)

func make_sound(key):
    var sample=AudioStreamWAV.new()
    sample.format=AudioStreamWAV.FORMAT_16_BITS
    sample.mix_rate=22050
    var buf=PackedByteArray()
    var n=int(22050*(.85 if key=="bell" else .4))
    buf.resize(n*2)
    var prev=0.
    for i in n:
        var t=i/22050.
        var noise=randf_range(-1.,1.)
        prev=lerpf(prev,noise,.23)
        var v=0.0
        match key:
            "hit":v=(prev*1.48+.43*sin(t*(554.-t*432.)))*exp(-t*10.)
            "throw":v=prev*1.6*exp(-pow((t-.09)*11.,2))+sin(t*914.)*.37*exp(-t*28.)
            "order":v=(sin(t*2850.)+.2*noise)*exp(-t*64.)
            "bell":v=(sin(3198.*t)+.39*sin(t*7791.))*exp(-t*5.7)
        buf.encode_s16(i*2,int(clamp(v,-1.,1.)*17888))
    sample.data=buf
    shotsfx[key]=sample

func sound(key):
    if mute or scripted or DisplayServer.get_name()=="headless":return
    var player=AudioStreamPlayer.new()
    add_child(player)
    player.stream=shotsfx[key]
    player.volume_db=-10.
    player.pitch_scale=randf_range(.92,1.06)
    player.finished.connect(player.queue_free)
    player.play()

func solid(dim,col,parent=self):
    var item=MeshInstance3D.new()
    item.mesh=BoxMesh.new()
    item.mesh.size=dim
    var mat=StandardMaterial3D.new()
    mat.albedo_color=col
    mat.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
    item.material_override=mat
    parent.add_child(item)
    return item

func center():
    cam.size=zoom
    cam.position=focus+Vector3(9.9,47,45)
    cam.look_at(focus)

func at_ground(pos):
    var origin=cam.project_ray_origin(pos)
    var d=cam.project_ray_normal(pos)
    return origin-d*(origin.y/d.y)

func notify(s):
    flash_text=s
    flash_time=2.12

func actor(id,p,ally):
    var heavy=id in ["BatteringRam","SiegeTower"]
    var node=world.place(id,p,0. if ally else PI,1., "Props" if heavy else "Units")
    var life={"BatteringRam":430,"SiegeTower":556,"Faris":128,"AxeGuard":91,"Knight":161,"Spearman":101,"Bowman":64,"AlamBearer":134}.get(id,78)
    var sk=node.find_children("*","Skeleton3D",true,false)
    var bones={}
    if sk:
        for k in ["UpperLeg.L","UpperLeg.R","LowerLeg.L","LowerLeg.R","UpperArm.R","Spine"]:
            var b=sk[0].find_bone(k)
            if b>=0:bones[k]=[b,sk[0].get_bone_pose_rotation(b)]
    return {"node":node,"id":id,"heavy":heavy,"hp":float(life),"initial":life,"speed":.99 if heavy else (2.64 if ally else rng.randf_range(1.64,2.06)),"timer":.6,"home":p,"sk":sk,"bones":bones,"walk":rng.randf()*TAU,"lane":rng.randf_range(-1.42,1.42),"wheels":node.find_children("Wheel*","Node3D",true,false)}

func start_wave():
    if state!="ready" or paused:return
    roster=ROSTER[wave].split(" ")
    wave+=1
    state="fighting"
    deployed=0
    spawn_timer=0.
    arrow_timer=.3
    road()
    sound("bell")
    notify("Assault %d  /  Break the siege engines first" % wave)

func leave_inspection():
    if inspecting>=0:
        world.animals[inspecting].find_children("*","AnimationPlayer",true,false)[0].play("Idle",.14)
    inspecting=-1
    gait=0

func inspect_animal(next):
    if paused or state!="ready":return
    if next or inspecting<0:
        var index=(inspecting+1)%world.animals.size()
        leave_inspection()
        inspecting=index
    var a=world.animals[inspecting]
    var player=a.find_children("*","AnimationPlayer",true,false)[0]
    if not next:gait=(gait+1)%(3 if player.has_animation("Trot") else 2)
    var clip=["Idle","Walk","Trot"][gait]
    player.play(clip,.12)
    focus=a.position+Vector3.UP*.85
    zoom=5.6
    center()
    notify(ANIMALS[inspecting]+"   /   "+clip+"       [6] Next animal      [7] Change gait      [F] Fort")
    flash_time=999.

func road():
    leave_inspection()
    focus=Vector3(0,0,8)
    zoom=34.
    center()

func order(i):
    if paused or state in ["lost","won"]:return
    if i<3:
        selected=i
        sound("order")
        return
    var price=35 if i==3 else 45
    if supplies<price:
        notify("You need %d supplies" % price)
        return
    if i==3:
        if friends.size()>=10:
            notify("The guard is at full strength")
            return
        var x=-3. if friends.size()%2==0 else 3.
        var g=actor("Axeman",Vector3(x*.32,0,-5.5),true)
        g.home=Vector3(x+rng.randf_range(-.57,.57),0,1.+rng.randf_range(0.,2.))
        if state=="ready":g.node.position=g.home
        friends.append(g)
        notify("Axeman deployed")
    else:
        if hp>=500.:
            notify("The gate is sound")
            return
        hp=min(500.,hp+139.)
        notify("The gate has been reinforced")
    supplies-=price
    sound("order")

func dispatch():
    if state in ["lost","won"]:get_tree().reload_current_scene()
    elif paused:paused=false
    elif state=="ready":start_wave()
    else:road()

func _input(event):
    if not hud:return
    if event is InputEventKey and event.pressed and not event.echo:
        match event.keycode:
            KEY_1,KEY_2,KEY_3,KEY_4,KEY_5:order(event.keycode-KEY_1)
            KEY_SPACE,KEY_ENTER:dispatch()
            KEY_ESCAPE,KEY_P,KEY_H:
                if state not in ["lost","won"]:paused=not paused
            KEY_M:mute=not mute
            KEY_R:
                if paused or state in ["lost","won"]:get_tree().reload_current_scene()
            KEY_6:inspect_animal(true)
            KEY_7:inspect_animal(false)
            KEY_HOME,KEY_F:
                leave_inspection();flash_time=0.
                zoom=31.;focus=Vector3.ZERO;center()
            KEY_Q:
                if paused or state in ["won","lost"]:get_tree().quit()
    if event is InputEventMouseButton:
        if event.button_index==MOUSE_BUTTON_MIDDLE:drag=event.pressed
        if not event.pressed:return
        if event.button_index==MOUSE_BUTTON_LEFT and hud.click(event.position):return
        if paused or state in ["lost","won"]:return
        match event.button_index:
            MOUSE_BUTTON_LEFT:fire(at_ground(event.position))
            MOUSE_BUTTON_RIGHT:order((selected+1)%3)
            MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN:
                var before=at_ground(event.position)
                zoom=clampf(zoom*(.899 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.112),6.,52.)
                center()
                focus+=before-at_ground(event.position)
    if event is InputEventMouseMotion and drag and not paused:
        focus+=at_ground(event.position-event.relative)-at_ground(event.position)

func fire(goal):
    if state!="fighting":
        notify("Begin an assault to fire")
        return
    if cooled[selected]>.0:
        notify("%s reloading" % WEAPONS[selected])
        return
    if goal.z< -5.95 or goal.z>37. or abs(goal.x)>24.:
        notify("Aim outside the gate on the approach road")
        return
    var e=engines[selected]
    var src=e.position+Vector3.UP*[2.05,2.6,7.1][selected]
    e.rotation.y=atan2(goal.x-src.x,goal.z-src.z)
    var pivot=e.find_child("Arm*" if selected else "Prod*",true,false)
    if pivot:
        var anim=create_tween()
        anim.tween_property(pivot,"rotation:x",[-.175,1.23,1.37][selected],.16)
        anim.tween_property(pivot,"rotation:x",0.,DELAY[selected]*.72)
    projectile(src,goal,selected,POWER[selected])
    cooled[selected]=DELAY[selected]
    sound("throw")

func projectile(start,dest,kind,damage):
    var bolt=kind<=0
    var ob=solid(Vector3(.065,.063,1.226),Color("ffd795") if bolt else Color("4c392b"))
    if not bolt:
        ob.mesh=SphereMesh.new()
        ob.mesh.radius=.278 if kind==1 else .375
        ob.mesh.height=ob.mesh.radius*2.
    ob.position=start
    var t=clampf(start.distance_to(dest)*.014,.18,.562)
    if kind==1:t+=.31
    if kind==2:t+=.45
    shots.append({"o":ob,"start":start,"end":dest+Vector3.UP*.32,"age":0.,"duration":t,"k":kind,"dmg":damage})

func burst(p,count,col):
    if scripted:return
    for i in count:
        var a=solid(Vector3.ONE*randf_range(.048,.177),col)
        a.position=p+Vector3.UP*.267
        var v=Vector3(randf_range(-3.,3.),randf_range(1.4,4.83),randf_range(-3.,3.))
        dust.append([a,v,.53])

func hit(c,value):
    if c.hp<=0:return
    c.hp-=value
    if c.hp<=0:
        var ally=c in friends
        if not ally:
            supplies+=15 if c.heavy else 4
            kills+=1
        burst(c.node.position,21 if c.heavy else 5,Color("b29062"))
        c.node.queue_free()
        if ally:friends.erase(c)
        else:foes.erase(c)

func impacts(delta):
    for d in dust.duplicate():
        d[1].y-=10.*delta;d[2]-=delta
        d[0].position+=d[1]*delta
        d[0].scale*=.972
        if d[2]<=0:
            d[0].queue_free();dust.erase(d)
    for s in shots.duplicate():
        s.age+=delta
        var t=minf(1.,s.age/s.duration)
        var next=s.start.lerp(s.end,t)+Vector3.UP*4.*t*(1.-t)*[.85,4.9,7.89,1.54][s.k]
        if s.k<=0 and s.o.position.distance_to(next)>.001:s.o.look_at(next)
        s.o.position=next
        if t<1.:continue
        s.o.queue_free();shots.erase(s)
        if s.k==-1:continue
        sound("hit")
        burst(s.end,11+s.k*7,Color("deae69"))
        for c in foes.duplicate():
            var r=RADIUS[s.k]+(1. if c.heavy else 0.)
            var dist=Vector2(c.node.position.x-s.end.x,c.node.position.z-s.end.z).length()
            if dist<=r:hit(c,s.dmg*(1.-.31*dist/r))

func nearest(c,army,limit):
    var best=null
    for other in army:
        var length=c.node.position.distance_to(other.node.position)
        if length<limit:
            best=other
            limit=length
    return best

func pose(c,key,angle):
    if not c.bones.has(key):return
    var frame=c.bones[key]
    c.sk[0].set_bone_pose_rotation(frame[0],Quaternion(Vector3.RIGHT,angle)*frame[1])

func advance(c,ally,dt):
    c.timer-=dt
    var bow=c.id=="Bowman"
    var target=null if c.heavy else nearest(c,foes if ally else friends,8.5 if ally else (11. if bow else 3.45))
    var goal=c.home if ally else Vector3(c.lane,0,-5.28)
    if target:goal=target.node.position
    var dist=goal-c.node.position
    var reach=1.53 if target else (.09 if ally else .38)
    if c.heavy:reach=2.45
    if bow:reach=10.7
    var step=minf(c.speed*dt,maxf(0.,dist.length()-reach))
    if step>0. or target or not ally:c.node.rotation.y=atan2(dist.x,dist.z)
    else:c.node.rotation.y=0.
    if step>.00001:
        var velocity=dist.normalized()*step
        if not c.heavy:
            for peer in (friends if ally else foes):
                if peer==c:continue
                var diff=c.node.position-peer.node.position
                if diff.length_squared()<.82:velocity+=diff.normalized()*minf(.86,.91-diff.length())*dt*1.44
        c.node.position+=velocity
        c.walk+=step*4.41
        for w in c.wheels:w.rotate_x(step/.5)
    elif (not ally or target) and c.timer<=0:
        var dmg=24. if ally else 13.+wave*1.65
        if c.heavy:dmg=89. if c.id=="BatteringRam" else 63.
        if bow:
            projectile(c.node.position+Vector3.UP*1.58,goal+Vector3.UP,-1,0.)
            dmg=10.
        if target:hit(target,dmg)
        else:
            hp=maxf(0.,hp-dmg)
            sound("hit")
            burst(Vector3(c.lane,1.2,-6.4),11,Color("cca46c"))
        c.timer=2.15 if c.heavy else (1.87 if bow else 1.14)
        if c.heavy:
            var part=c.node.find_child("Log*" if c.id=="BatteringRam" else "Bridge*",true,false)
            if part:
                var tw=create_tween()
                if c.id=="BatteringRam":
                    tw.tween_property(part,"position:z",part.position.z+.78,.17)
                    tw.tween_property(part,"position:z",part.position.z,.7)
                else:tw.tween_property(part,"rotation:x",1.48,.71)
    if not c.heavy:
        var stride=.32*sin(c.walk) if step>.00001 else 0.
        pose(c,"UpperLeg.L",stride);pose(c,"UpperLeg.R",-stride)
        pose(c,"LowerLeg.L",maxf(0.,-stride));pose(c,"LowerLeg.R",maxf(0.,stride))
        pose(c,"UpperArm.R",-.58 if c.timer>.86 else stride*.51)
        pose(c,"Spine",.12 if c.timer>.93 else .0)

func simulate(dt):
    time+=dt
    flash_time-=dt
    for i in 3:cooled[i]=maxf(0.,cooled[i]-dt)
    impacts(dt)
    if state!="fighting":return
    spawn_timer-=dt
    if deployed<roster.size() and spawn_timer<=0:
        var id=roster[deployed]
        var x=rng.randf_range(-8.6,8.6)
        if id in ["BatteringRam","SiegeTower"]:x*=.47
        foes.append(actor(id,Vector3(x,0,28.4),false))
        deployed+=1
        spawn_timer=[1.69,1.29,1.04][wave-1]
    for c in friends.duplicate():advance(c,true,dt)
    for c in foes.duplicate():advance(c,false,dt)
    arrow_timer-=dt
    if arrow_timer<=0 and foes:
        var nearest_foe=foes[0]
        for c in foes:
            if c.node.position.z<nearest_foe.node.position.z:nearest_foe=c
        if nearest_foe.node.position.z<14.:
            var loc=Vector3((4.2+2.721*(kills%4))*(1 if int(time)%2 else -1),6.05,-6.89)
            projectile(loc,nearest_foe.node.position+Vector3.UP,-1,0.)
            hit(nearest_foe,11.)
            arrow_timer=.92
    if hp<=0:
        state="lost"
        for k in [-1,1]:
            var door=world.gate.find_child("LeftDoor*" if k<0 else "RightDoor*",true,false)
            if door:create_tween().tween_property(door,"rotation:y",k*1.49,.58)
        sound("bell")
    elif deployed==roster.size() and foes.is_empty():
        state="won" if wave==3 else "ready"
        supplies+=55
        for c in friends:
            c.hp=c.initial
            c.node.position=c.home
            c.node.rotation.y=0.
            for k in c.bones:pose(c,k,0.)
        sound("bell")
        notify("Assault repelled     +55 supplies")

func verify_run():
    var win="--verify" in args
    var step=1./60. if "--realtime-step" in args else .1
    for j in (36 if step<.1 else 6):
        if state=="ready":
            start_wave()
            print("ASSAULT ",wave," gate=",hp," guard=",friends.size())
        simulate(step)
        if win and foes and time>=nextshot:
            for i in [0,1,2]:
                if cooled[i]<=0.:
                    selected=i
                    fire(foes[0].node.position+Vector3(0,0,-.72))
                    nextshot=time+.83
                    break
        if state in ["lost","won"] or time>240:
            print("RESULT ",state," gate=",hp," kills=",kills," seconds=",time)
            get_tree().quit(0 if state==("won" if win else "lost") else 1)
            return

func capture():
    snapshots+=1
    if snapshots in [9,21,32,45]:
        var file={9:"Gate",21:"Battle",32:"Stable",45:"Valley"}[snapshots]
        var pic=get_viewport().get_texture().get_image()
        pic.save_png(ProjectSettings.globalize_path("res://../Previews/"+file+".png"))
        if snapshots==9:
            start_wave()
            for i in 146:simulate(.1)
            selected=1
            fire(Vector3(1,0,6))
            simulate(.32)
        elif snapshots==21:
            zoom=5.7;focus=Vector3(-7,1.08,-17.5);center()
            cam.position=focus+Vector3(13,33,32)
            cam.look_at(focus)
            hud.hide();aim.hide()
        elif snapshots==32:
            zoom=56.;focus=Vector3(10,0,-3);center()
        else:get_tree().quit()

func _process(delta):
    if scripted:
        verify_run()
        return
    if quick:
        capture()
        hud.queue_redraw()
        return
    var dt=minf(delta,.09)
    if not paused:
        simulate(dt)
        var dir=Vector3(Input.get_axis("ui_left","ui_right")+int(Input.is_key_pressed(KEY_D))-int(Input.is_key_pressed(KEY_A)),0,Input.get_axis("ui_up","ui_down")+int(Input.is_key_pressed(KEY_S))-int(Input.is_key_pressed(KEY_W)))
        focus+=dir.rotated(Vector3.UP,.217)*dt*zoom*.56
        focus.x=clampf(focus.x,-28.,34.)
        focus.z=clampf(focus.z,-29.,34.)
        center()
    var mouse=get_viewport().get_mouse_position()
    var goal=at_ground(mouse)
    aim.visible=not paused and state=="fighting" and mouse.y>84 and mouse.y<hud.size.y-119 and goal.z>=-5.95 and goal.z<=37. and abs(goal.x)<=24.
    aim.position=goal
    aim.scale=Vector3(RADIUS[selected],1.,RADIUS[selected])
    hud.queue_redraw()

func press(key):
    var event=InputEventKey.new()
    event.keycode=key
    event.pressed=true
    _input(event)

func test_controls():
    for k in 6:
        press(KEY_6)
        assert(inspecting==k)
        press(KEY_7)
        press(KEY_7)
        assert(gait==(2 if k<2 else 0))
    press(KEY_F)
    assert(inspecting==-1)
    hud.click(hud.slot(3).get_center())
    assert(friends.size()==5 and supplies==85)
    hp=310.
    press(KEY_5)
    assert(hp==449 and supplies==40)
    press(KEY_SPACE)
    assert(state=="fighting")
    press(KEY_P)
    assert(paused)
    press(KEY_P)
    for i in 3:
        hud.click(hud.slot(i).get_center())
        assert(selected==i)
        var mouse=InputEventMouseButton.new()
        mouse.position=hud.size*.5
        mouse.button_index=MOUSE_BUTTON_LEFT
        mouse.pressed=true
        _input(mouse)
        assert(cooled[i]>0.)
    print("CONTROLS supply=",supplies," hp=",hp," guards=",friends.size()," shots=",shots.size())
    get_tree().quit()

