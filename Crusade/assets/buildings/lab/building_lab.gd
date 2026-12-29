extends Node3D
## Preview lab for the citadel building set (owned by the buildings pipeline).
## tools/godot.sh --resolution 1600x900 res://assets/buildings/lab/building_lab.tscn -- \
##     --lab-models RoyalKeep,EmirsFort --lab-out C:/abs/dir [--lab-views rts,mid,ground,close] [--lab-site 0.1,0.4,0.85]
## Saves <out>/<Model>_<view>.png (and _site<p>_<view>.png for construction progress values).

const VIEWS := {
	"rts": [Vector3(0.55, 0.78, 0.95), 1.0],
	"mid": [Vector3(0.75, 0.42, 0.85), 1.0],
	"ground": [Vector3(0.35, 0.03, 1.0), 1.0],
	"close": [Vector3(-0.25, 0.05, 1.0), 0.55],
	"back": [Vector3(0.3, 0.05, -1.0), 0.55],
	"top": [Vector3(0.05, 1.0, 0.2), 0.9],
}
const Visuals := preload("res://rts/visuals.gd")

var cam: Camera3D
var sun: DirectionalLight3D
var models: Array = []
var views: Array = []
var sites: Array = []
var out := "C:/tmp"
var holder: Node3D


func _arg(k: String, d: String) -> String:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--" + k)
	return a[i + 1] if i >= 0 and i + 1 < a.size() else d


func _ready() -> void:
	models = _arg("lab-models", "RoyalKeep").split(",")
	views = _arg("lab-views", "rts,mid,ground,close").split(",")
	var s := _arg("lab-site", "")
	if s != "":
		sites = Array(s.split(",")).map(func(x): return float(x))
	out = _arg("lab-out", "C:/tmp")
	DirAccess.make_dir_recursive_absolute(out)
	_env()
	cam = Camera3D.new()
	cam.fov = 50.0
	cam.far = 4000.0
	add_child(cam)
	cam.current = true
	holder = Node3D.new()
	add_child(holder)
	await _run()
	get_tree().quit()


func _env() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var ps := ProceduralSkyMaterial.new()
	ps.sky_top_color = Color(0.32, 0.38, 0.46)
	ps.sky_horizon_color = Color(0.62, 0.62, 0.6)
	ps.ground_bottom_color = Color(0.2, 0.18, 0.15)
	ps.ground_horizon_color = Color(0.55, 0.53, 0.5)
	ps.sun_angle_max = 30.0
	sky.sky_material = ps
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_white = 12.0
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.6
	env.ssao_power = 1.35
	env.ssao_light_affect = 0.18
	env.glow_enabled = true
	env.glow_intensity = 0.4
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.15
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.fog_enabled = true
	env.fog_density = 0.0016
	env.fog_light_color = Color(0.62, 0.64, 0.66)
	env.fog_aerial_perspective = 0.35
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.12
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	sun = DirectionalLight3D.new()
	sun.light_energy = 2.2
	sun.light_color = Color(1.0, 0.92, 0.8)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 400.0
	sun.rotation = Vector3(deg_to_rad(-38), deg_to_rad(-140), 0)
	add_child(sun)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1400, 1400)
	g.mesh = pm
	var gm := StandardMaterial3D.new()
	var tex := "res://assets/ground/Grass.png"
	if ResourceLoader.exists(tex):
		gm.albedo_texture = load(tex)
		gm.uv1_scale = Vector3(280, 280, 1)
	gm.albedo_color = Color(0.82, 0.86, 0.72)
	gm.roughness = 1.0
	g.material_override = gm
	add_child(g)


func _frames(n: int) -> void:
	for i in n:
		await RenderingServer.frame_post_draw


func _run() -> void:
	var town := _arg("lab-town", "")
	if town != "":
		await _town(town)
		return
	for m in models:
		for c in holder.get_children():
			c.queue_free()
		await _frames(2)
		var path := "res://assets/buildings/%s.glb" % m
		if not ResourceLoader.exists(path):
			path = "res://assets/props/%s.glb" % m
		if not ResourceLoader.exists(path):
			path = "res://assets/buildings/village/%s.glb" % m
		if not ResourceLoader.exists(path):
			push_warning("lab: no model " + m)
			continue
		var meta := _meta(m)
		var top: float = float(meta.get("max", [0, 20, 0])[1])
		var size: Array = meta.get("size", [20, 20])
		var radius := maxf(Vector2(float(size[0]), float(size[1])).length() * 0.5, top * 0.6)
		if _arg("lab-frac", "") != "":
			path = path.get_basename() + "_frac.glb"
		var inst: Node3D = _runtime_glb(path) if _arg("lab-frac", "") != "" else (load(path) as PackedScene).instantiate()
		holder.add_child(inst)
		if _arg("lab-frac", "") != "":
			var k := float(_arg("lab-frac", "0.3"))
			for c in inst.find_children("chunk_*", "Node3D", true, false):
				var n3 := c as Node3D
				n3.position += Vector3(n3.position.x, n3.position.y * 0.6, n3.position.z) * k
		Visuals.prepare(inst, Color(0.62, 0.08, 0.07) if not m in ["EmirsFort"] else Color(0.1, 0.4, 0.25))
		_site_model = ""
		_figures(m, float(size[1]) * 0.5)
		if sites.is_empty():
			await _shoot(m, radius, top, "")
		for p in sites:
			_stage(inst, m, float(p))
			await _shoot(m, radius, top, "_site%02d" % int(p * 100.0))


## --lab-town crusader|sultanate: a walled citadel like the siege town (octagon of wall segments,
## corner towers, a gate facing +Z, the keep and a few buildings), shot from the lab views at town scale.
func _town(cul: String) -> void:
	var c := cul == "crusader"
	var wall := "KingdomWall" if c else "SultanateWall"
	var tower := "KingdomTower" if c else "SultanateTower"
	var gate := "KingdomGate" if c else "SultanateGate"
	var keep := "RoyalKeep" if c else "EmirsFort"
	var extra := ["Cathedral", "VillageBakehouse", "PikeBarracks", "DucalManor"] if c else ["MosqueCourt", "FountainHouse", "CitadelBarracks", "GovernorsDiwan"]
	var team := Color(0.62, 0.08, 0.07) if c else Color(0.1, 0.4, 0.25)
	var R := 62.0
	var corners: Array[Vector3] = []
	for k in 8:
		var a := (float(k) - 0.5) * TAU / 8.0
		corners.append(Vector3(sin(a), 0, cos(a)) * R)
		_put("res://assets/props/%s.glb" % tower, corners[k], a, team)
	for k in 8:
		var c0: Vector3 = corners[k]
		var c1: Vector3 = corners[(k + 1) % 8]
		var d := c1 - c0
		var L := d.length()
		var dn := d / L
		var span := L - 6.0
		var n := maxi(1, int(round(span / 6.0)))
		var seg := span / n
		var yaw := atan2(d.x, d.z) + PI * 0.5
		for i in n:
			var p := c0 + dn * (3.0 + seg * (i + 0.5))
			var isg := k == 0 and i == n / 2
			var nd := _put("res://assets/props/%s.glb" % (gate if isg else wall), p, yaw, team)
			nd.scale.x = (seg + 0.2) / (6.4 if isg else 6.2)
	_put("res://assets/buildings/%s.glb" % keep, Vector3.ZERO, 0.0, team)
	var spots := [Vector3(-30, 0, -24), Vector3(30, 0, 22), Vector3(-30, 0, 20), Vector3(28, 0, -26)]
	for i in extra.size():
		_put("res://assets/buildings/%s.glb" % extra[i], spots[i], 0.0 if i % 2 == 0 else PI * 0.5, team)
	await _frames(4)
	await _shoot("Town_" + cul, R + 4.0, 34.0, "")


func _put(path: String, at: Vector3, yaw: float, team: Color) -> Node3D:
	if not ResourceLoader.exists(path):
		return Node3D.new()
	var n: Node3D = (load(path) as PackedScene).instantiate()
	holder.add_child(n)
	n.position = at
	n.rotation.y = yaw
	Visuals.prepare(n, team)
	return n


## _frac.glb files use the "keep" importer (fx/frac.gd parses them raw), so load them like fx does.
func _runtime_glb(path: String) -> Node3D:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	if doc.append_from_file(path, st) != OK:
		return Node3D.new()
	var n := doc.generate_scene(st) as Node3D
	var mas: Material = load("res://assets/buildings/look/building.tres")
	var inn: Material = load("res://assets/buildings/look/building_inner.tres")
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		for s in mi.mesh.get_surface_count():
			var sm := mi.mesh.surface_get_material(s)
			var nm := String(sm.resource_name) if sm else ""
			mi.set_surface_override_material(s, inn if nm.begins_with("Inner") else mas)
	return n


func _figures(m: String, front: float) -> void:
	var cands := ["Knight", "Spearman", "Archer", "Spearguard", "Faris"]
	var i := 0
	for u in cands:
		var p := "res://assets/units/%s.glb" % u
		if not ResourceLoader.exists(p):
			continue
		var n: Node3D = (load(p) as PackedScene).instantiate()
		n.position = Vector3(-3.0 + i * 1.6, 0, front + 3.0 + (i % 2) * 1.2)
		holder.add_child(n)
		var ap := n.find_child("AnimationPlayer", true, false) as AnimationPlayer
		if ap and ap.has_animation("Idle"):
			ap.play("Idle")
		i += 1


func _meta(m: String) -> Dictionary:
	var f := FileAccess.open("res://assets/buildings/meta.json", FileAccess.READ)
	if f == null:
		return {}
	var j: Variant = JSON.parse_string(f.get_as_text())
	return j.get(m, {}) if j is Dictionary else {}


var _site: Node3D
var _site_model := ""


func _stage(inst: Node3D, m: String, p: float) -> void:
	if _site_model != m:
		_site_model = m
		var sp := "res://assets/buildings/%s_site.glb" % m
		if not ResourceLoader.exists(sp):
			sp = "res://assets/props/%s_site.glb" % m
		_site = (load(sp) as PackedScene).instantiate() if ResourceLoader.exists(sp) else null
		if _site:
			holder.add_child(_site)
		Visuals.begin_site(inst, _site, _meta(m))
	if p >= 1.0:
		if _site:
			_site.visible = false
		for mi in Visuals.meshes_of(inst):
			mi.material_override = null
		return
	Visuals.stage(inst, _site, _meta(m), p, 0.3)


func _shoot(m: String, radius: float, top: float, tag: String) -> void:
	for v in views:
		if not VIEWS.has(v):
			continue
		var dir: Vector3 = (VIEWS[v][0] as Vector3).normalized()
		var dist: float = maxf(radius * 2.6, top * 2.0) * float(VIEWS[v][1])
		var target := Vector3(0, top * 0.38, 0)
		if v == "ground" or v == "close" or v == "back":
			target = Vector3(0, top * 0.42, 0)
			cam.position = Vector3(dir.x * dist, 1.7, dir.z * dist)
		else:
			cam.position = target + dir * dist
		cam.look_at(target, Vector3.UP)
		await _frames(12)
		var img := get_viewport().get_texture().get_image()
		img.save_png("%s/%s%s_%s.png" % [out, m, tag, v])
