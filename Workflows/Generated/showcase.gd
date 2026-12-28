extends SceneTree
## Windowed showcase of the generated content (props on a ground patch with decals), saves a screenshot and quits.
## tools/godot.sh --resolution 1600x900 --script d:/myGame/TheLastCrusade/Workflows/Generated/showcase.gd -- <out.png> [ground] [cam preset]

const ROOT := "res://assets/generated/"
var _frames := 0
var _out := "C:/tmp/showcase.png"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out = args[0]
	var ground := args[1] if args.size() > 1 else "DryGrass"
	var root3d := Node3D.new()
	get_root().add_child(root3d)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.ssao_enabled = true
	env.environment = e
	root3d.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, -35, 0)
	sun.shadow_enabled = true
	sun.light_energy = 1.3
	root3d.add_child(sun)
	# ground plane with a generated material
	var gm: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ROOT + "ground/manifest.json"))
	var ge: Dictionary = gm[ground]
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(ROOT + "ground/" + ge.albedo)
	mat.normal_enabled = true
	mat.normal_texture = load(ROOT + "ground/" + ge.normal)
	mat.roughness_texture = load(ROOT + "ground/" + ge.rough)
	mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GRAYSCALE
	mat.uv1_scale = Vector3(120.0 / ge.scale_m, 120.0 / ge.scale_m, 1)
	var plane := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(120, 120)
	plane.mesh = pm
	plane.material_override = mat
	root3d.add_child(plane)
	# props in a row
	var pr: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ROOT + "props/manifest.json"))
	var x := -38.0
	var keys := pr.keys()
	keys.sort()
	for k in keys:
		var e2: Dictionary = pr[k]
		var ps: PackedScene = load(ROOT + "props/" + e2.file)
		var n := ps.instantiate() as Node3D
		var w: float = e2.size[0]
		x += w * 0.5 + 1.0
		n.position = Vector3(x, 0, 0)
		root3d.add_child(n)
		x += w * 0.5 + 1.0
	# decals in front of the row
	var dm: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ROOT + "decals/manifest.json"))
	var dx := -26.0
	var dkeys := dm.keys()
	dkeys.sort()
	for k in dkeys:
		var d: Dictionary = dm[k]
		var dec := Decal.new()
		dec.texture_albedo = load(ROOT + "decals/" + d.file)
		dec.texture_normal = load(ROOT + "decals/" + d.normal)
		var s: float = d.get("size_m", 2.0)
		dec.size = Vector3(s, 1.0, s)
		dec.position = Vector3(dx, 0.0, 9.0)
		root3d.add_child(dec)
		dx += s + 0.6
	var cam := Camera3D.new()
	cam.fov = 50
	root3d.add_child(cam)
	var cx := float(args[2]) if args.size() > 2 else -6.0
	var cd := float(args[3]) if args.size() > 3 else 34.0
	cam.look_at_from_position(Vector3(cx, cd * 0.47, cd), Vector3(cx, 1.5, 2))
	cam.current = true


func _process(_d: float) -> bool:
	_frames += 1
	if _frames == 30:
		var img := get_root().get_texture().get_image()
		img.save_png(_out)
		print("SHOT ", _out)
		return true
	return false
