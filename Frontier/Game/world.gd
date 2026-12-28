extends Node3D
var library = {}
var rng = RandomNumberGenerator.new()
var gate
var horses=[]
var mounts=[]
var animals=[]

func place(id,p,yaw=0.,size=1.,kind="Props"):
    var file="res://Assets/"+kind+"/"+id+(".glb" if kind=="Animals" else ".gltf")
    if not library.has(file):library[file]=load(file)
    var obj=library[file].instantiate()
    add_child(obj)
    obj.position=p
    obj.rotation.y=yaw
    obj.scale*=size
    return obj

func height(x,z):
    var t=smoothstep(31.,56.,max(abs(x),abs(z)*.9))
    if z>29 and abs(x)<24:t*=smoothstep(42.,54.,z)
    var hill=(5.9+3.4*sin(x*.187+z*.17)+3.3*cos(z*.31)+2.35*sin(x*.395))*t
    var river=abs(x-31.-1.8*sin(z*.11))
    var roll=.24*sin(x*.53+z*.28)*sin(z*.38)*smoothstep(10.,19.,abs(x))*smoothstep(-5.,6.,z)
    return hill+roll-1.77*(1.-smoothstep(2.4,4.18,river))

func terrain():
    var mesh=SurfaceTool.new()
    mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
    const N=196
    for j in N+1:
        for i in N+1:
            var x=(i-N/2)*.8
            var z=(j-N/2)*.8
            mesh.set_normal(Vector3(height(x-.4,z)-height(x+.4,z),.8,height(x,z-.4)-height(x,z+.4)).normalized())
            mesh.set_uv(Vector2(x,z)*.17)
            mesh.add_vertex(Vector3(x,height(x,z),z))
    for j in N:
        for i in N:
            var a=i+j*(N+1)
            for k in [a,a+1,a+N+1,a+1,a+N+2,a+N+1]:mesh.add_index(k)
    var ground=MeshInstance3D.new()
    ground.name="Valley"
    ground.mesh=mesh.commit()
    var material=ShaderMaterial.new()
    material.shader=preload("res://terrain.gdshader")
    var textures={"meadow":"Grass","path_tex":"Track","scrub":"Scrub","cliff":"Cliff","sand":"Sand","gravel":"Gravel"}
    for k in textures:material.set_shader_parameter(k,load("res://Assets/Ground/"+textures[k]+".png"))
    ground.material_override=material
    add_child(ground)
    ground.create_trimesh_collision()
    var water=MeshInstance3D.new()
    water.mesh=PlaneMesh.new()
    water.mesh.size=Vector2(18,133)
    var blue=StandardMaterial3D.new()
    blue.albedo_color=Color("326b72")
    blue.roughness=.31
    water.material_override=blue
    water.position=Vector3(31,-.71,0)
    add_child(water)
    place("Bridge",Vector3(32.18,.008,6),PI/2,1.19)

func light():
    var sun=DirectionalLight3D.new()
    sun.rotation_degrees=Vector3(-48,-36,0)
    sun.light_color=Color("ffeed8")
    sun.light_energy=.53
    sun.shadow_enabled=true
    sun.directional_shadow_max_distance=110.
    sun.shadow_bias=.026
    sun.shadow_blur=1.42
    add_child(sun)
    var sky=WorldEnvironment.new()
    var env=Environment.new()
    env.background_mode=Environment.BG_COLOR
    env.background_color=Color("b5cbd2")
    env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color=Color("c6d7eb")
    env.ambient_light_energy=.38
    env.tonemap_mode=Environment.TONE_MAPPER_LINEAR
    env.tonemap_exposure=.94
    env.fog_enabled=true
    env.fog_light_color=Color("f6d9af")
    env.fog_density=.00086
    sky.environment=env
    add_child(sky)

func setup():
    rng.seed=239
    light()
    terrain()
    gate=place("KingdomGate",Vector3(0,0,-7))
    for s in [-1,1]:
        for i in 4:place("KingdomWall",Vector3(s*(6+6*i),0,-7))
        for x in [15,27]:place("KingdomTower",Vector3(s*x,0,-7))
        for j in 5:place("KingdomWall",Vector3(s*27,0,-10-6*j),PI/2)
        place("KingdomStairs",Vector3(s*9,0,-11.1),PI)
        for j in 3:place("Stakes",Vector3(s*(9.2+j*4.42),.015,-1.26+j*.875),s*.139)
        for j in 4:place("Archer",Vector3(s*(4.2+2.721*j),4.672,-6.89),0.,1.,"Units")
    for i in 9:place("KingdomWall",Vector3(24-6*i,0,-37))
    for row in [["RoyalKeep",0,-26],["HarvestFarm",-17,-29],["PikeBarracks",17,-29],["AxeSmithy",18.7,-16],["ChapterHouse",-18,-16]]:
        place(row[0],Vector3(row[1],0,row[2]),0.,1.,"Buildings")
    for row in [["Hay",-9,-18],["Barrels",5.2,-10],["Ammunition",-5,-10],["Crates",11,-17],["Well",6,-16],["Timber",18,-10],["Wagon",-2.7,-14],["Tools",15,-10],["Trough",-13,-24]]:
        place(row[0],Vector3(row[1],0,row[2]))
    for i in range(170):
        var x=rng.randf_range(-46,46)
        var z=rng.randf_range(-39,44)
        if (abs(x)<27 and z<1) or (abs(x)<17 and z<29):continue
        if abs(x)<6 or (x>26 and abs(z-6)<4) or abs(x-31)<4:continue
        var id=["Cypress","Rock","Palm","Rock","Cypress"][i%5]
        place(id,Vector3(x,height(x,z)-.23,z),rng.randf()*TAU,rng.randf_range(.58,1.29))
    for x in [-12,-5,5,12]:place("CaravanTent",Vector3(x,0,36),PI)
    place("SultanateGate",Vector3(0,0,41),PI)
    for s in [-1,1]:
        for j in 3:place("SultanateWall",Vector3(s*(6+j*6),0,41),PI)
        place("SultanateTower",Vector3(s*19,0,41),PI)
    for row in [["Destrier",-7.8,-16.6,.41],["Courser",-6,-17.8,1.16],["Sheep",-21,-23,1.69],["Goat",-19,-23,.7],["Ox",-11,-22,2.62],["Camel",9,32,3.53]]:
        spawn_animal(row[0],Vector3(row[1],0,row[2]),row[3])

func spawn_animal(id,p,yaw):
    var animal=place(id,p,yaw,1.,"Animals")
    var player=animal.find_children("*","AnimationPlayer",true,false)[0]
    for k in player.get_animation_list():
        if k!="RESET":player.get_animation(k).loop_mode=Animation.LOOP_LINEAR
    player.play("Idle")
    player.seek(rng.randf()*2.8,true)
    animals.append(animal)
    if id in ["Destrier","Courser"]:
        var skel=animal.find_children("*","Skeleton3D",true,false)[0]
        var socket=BoneAttachment3D.new()
        socket.name="RiderMount"
        skel.add_child(socket)
        socket.bone_name="RiderSocket"
        mounts.append(socket)
        horses.append(animal)
    return animal

