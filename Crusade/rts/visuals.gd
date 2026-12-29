extends RefCounted
## Building visuals: model instancing, staged construction sites, collision bodies (physics
## layer 2), gate doors and farmland. b.node is the visual root handed to Game.fx.collapse() on
## destruction; the collision body and the farmland live under the economy node so they can be
## removed at once.
##
## Models come from Buildings/Workflows/citadel (one shared material, see
## assets/buildings/look/). Each model may have <Model>_site.glb (construction kit: Ground,
## Footing, Scaffold, Frame, Crane + CraneWheel, Yard) and an entry in assets/buildings/meta.json
## (struct = top of the masonry, roof = top of the roofs, crane pivot/axis).
##
## Construction stages, driven by Building.progress (see stage()):
##   0.00-0.05  staked ground, string lines, lime outline, materials yard
##   0.05-0.14  foundation courses rise out of the trench
##   0.14-0.80  walls rise course by course inside scaffolding (treadwheel crane on big builds)
##   0.55-0.97  roof framing (rafters, dome centering) where the walls are up
##   0.80-0.99  roof coverings and timber works go on, bottom up
##   1.00       scaffolding struck, decor/banners/gardens appear, dust puff

const SITE_PROPS := [[&"Timber", Vector2(-1, 1), 0.4], [&"Tools", Vector2(1, 1), -0.3], [&"Timber", Vector2(1, -1), 1.9]]
## Decor props around finished buildings that have no model of their own (camps) or a field.
const DECOR := {
	&"farm": [&"Hay", &"Wagon"],
	&"camp": [],
}
const META_PATH := "res://assets/buildings/meta.json"
const SITE_MAT := "res://assets/buildings/look/building_site.tres"
const DETAIL_RANGE := 260.0

const FOOT_END := 0.05
const WALL_START := 0.14
const WALL_END := 0.80
const FRAME_START := 0.55
const FRAME_END := 0.97
const ROOF_START := 0.80
const ROOF_END := 0.985

const FARM_SHADER := """
shader_type spatial;
render_mode cull_disabled;
global uniform float game_time;
uniform sampler2D soil_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_tex = false;
uniform vec4 soil_color : source_color = vec4(0.34, 0.25, 0.17, 1.0);
uniform vec4 crop_color : source_color = vec4(0.36, 0.48, 0.16, 1.0);
uniform vec4 ripe_color : source_color = vec4(0.80, 0.67, 0.33, 1.0);
uniform float phase = 0.0;
uniform float period = 300.0;
uniform float tex_scale = 0.22;

float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }

void fragment() {
	vec2 uv = UV;
	float row = sin(uv.x * 6.2831 / 1.15) * 0.5 + 0.5;
	float ridge = smoothstep(0.15, 0.85, row);
	vec3 soil = has_tex ? texture(soil_tex, uv * tex_scale).rgb : soil_color.rgb;
	soil *= mix(0.68, 1.1, ridge);
	float g = fract((game_time + phase) / period);
	float growth = smoothstep(0.05, 0.75, g) * (1.0 - smoothstep(0.93, 1.0, g));
	float n = hash(floor(uv * vec2(2.5, 4.0)));
	float cover = smoothstep(0.3, 0.85, ridge) * clamp(growth * (0.8 + 0.4 * n), 0.0, 1.0);
	vec3 crop = mix(crop_color.rgb, ripe_color.rgb, clamp(g * 1.6 - 0.6, 0.0, 1.0));
	crop *= 0.85 + 0.3 * n;
	vec2 e = min(UV2, vec2(1.0) - UV2);
	float edge = smoothstep(0.0, 0.05, min(e.x, e.y));
	ALBEDO = mix(soil * 0.9, mix(soil, crop, cover), edge);
	ROUGHNESS = 0.95;
	SPECULAR = 0.2;
}
"""

static var _meta := {}
static var _meta_loaded := false
static var _site_mat: Material

var eco
var _wood_mat: StandardMaterial3D
var _found_mat: StandardMaterial3D
var _farm_shader: Shader
var _farm_tex: Texture2D
var _farm_tex_checked := false
var _box_cache := {}


func _init(e) -> void:
	eco = e
	_wood_mat = StandardMaterial3D.new()
	_wood_mat.albedo_color = Color(0.45, 0.33, 0.21)
	_wood_mat.roughness = 0.9
	_found_mat = StandardMaterial3D.new()
	_found_mat.albedo_color = Color(0.5, 0.42, 0.32)
	_found_mat.roughness = 1.0
	var track := "res://assets/ground/Track.png"
	if ResourceLoader.exists(track):
		_found_mat.albedo_texture = load(track)
		_found_mat.uv1_scale = Vector3(3, 3, 3)
		_found_mat.albedo_color = Color(0.85, 0.78, 0.68)


static func meta(model: StringName) -> Dictionary:
	if not _meta_loaded:
		_meta_loaded = true
		if FileAccess.file_exists(META_PATH):
			var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(META_PATH))
			if j is Dictionary:
				_meta = j
	return _meta.get(String(model), {})


static func site_material() -> Material:
	if _site_mat == null and ResourceLoader.exists(SITE_MAT):
		_site_mat = load(SITE_MAT)
	return _site_mat


static func model_key(b: Building) -> StringName:
	var d := b.def()
	return d.get("model", d.get("prop", &""))


# ---------------------------------------------------------------------------
# Creation
# ---------------------------------------------------------------------------
func make(b: Building, instant: bool) -> void:
	var root := Node3D.new()
	root.name = "B%d_%s" % [b.id, b.type]
	eco.add_child(root)
	root.global_position = b.pos
	root.rotation.y = b.yaw
	b.node = root
	var model := _instance_model(b)
	model.name = "Model"
	root.add_child(model)
	b.user["rts.model"] = model
	b.user["rts.meshes"] = meshes_of(model)
	prepare(model, _team_color(b))
	if b.role() == &"gate":
		_find_doors(b, model)
	_make_body(b)
	if not instant:
		_start_site(b)


## Per-instance setup of a freshly instanced model: team colour on the banners, a draw distance
## on the small "Detail" props. Static so the preview lab and cinema can reuse it.
static func prepare(model: Node, team: Color) -> void:
	for mi in meshes_of(model):
		mi.set_instance_shader_parameter(&"team_color", team)
		if String(mi.name).begins_with("Detail"):
			mi.visibility_range_end = DETAIL_RANGE
			mi.visibility_range_end_margin = 20.0


static func meshes_of(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if n is MeshInstance3D:
		out.append(n)
	for c in n.find_children("*", "MeshInstance3D", true, false):
		out.append(c as MeshInstance3D)
	return out


## Instances a cached scene; null when the file is missing or failed to load (e.g. while it is
## being re-imported), so callers fall back instead of erroring.
func _inst(path: String) -> Node3D:
	if path == "" or not ResourceLoader.exists(path):
		return null
	var ps: PackedScene = eco.scene(path)
	if ps == null:
		return null
	return ps.instantiate() as Node3D


func _team_color(b: Building) -> Color:
	var f := Game.faction(b.faction)
	if f == null:
		return Color(0.55, 0.5, 0.42)
	return f.color


func _instance_model(b: Building) -> Node3D:
	var d := b.def()
	var path := Defs.building_path(b.type)
	var n: Node3D
	if path != "":
		n = _inst(path)
	if n != null:
		if b.user.has("rts.len") and d.has("prop"):
			var base: float = Defs.building(b.type).get("size", Vector2(6, 6)).x
			n.scale.x = float(b.user["rts.len"]) / maxf(0.5, base)
		return n
	n = Node3D.new()
	var parts: Array = d.get("parts", [])
	for part in parts:
		var pp := Defs.prop_path(part[0])
		var c := _inst(pp)
		if c != null:
			c.position = part[1]
			c.rotation.y = part[2]
			n.add_child(c)
	if parts.is_empty() or n.get_child_count() == 0:
		# placeholder block in culture colours
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(b.size.x, b.height, b.size.y)
		mi.mesh = bm
		mi.position.y = b.height * 0.5
		var m := StandardMaterial3D.new()
		var f := Game.faction(b.faction)
		m.albedo_color = (f.cdef().get("trim", Color(0.8, 0.75, 0.65)) as Color) if f else Color(0.7, 0.7, 0.7)
		mi.material_override = m
		n.add_child(mi)
	if d.get("role", &"") == &"camp":
		_add_camp_ground(b, n)
	return n


func _add_camp_ground(b: Building, parent: Node3D) -> void:
	var mi := MeshInstance3D.new()
	var pm := BoxMesh.new()
	pm.size = Vector3(b.size.x * 0.95, 0.12, b.size.y * 0.95)
	mi.mesh = pm
	mi.position.y = 0.02
	mi.material_override = _found_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


# ---------------------------------------------------------------------------
# Collision (layer 2). Gates: two piers + lintel + a door slab toggled by the doors.
# ---------------------------------------------------------------------------
func _make_body(b: Building) -> void:
	var body := StaticBody3D.new()
	body.name = "Body%d" % b.id
	body.collision_layer = 2
	body.collision_mask = 0
	eco.bodies.add_child(body)
	body.global_transform = Transform3D(b.basis(), b.pos)
	b.body = body
	var h := b.height if b.complete or b.progress > 0.99 else maxf(1.0, b.height * 0.1)
	if b.role() == &"gate":
		var w := b.size.x
		var open_w := clampf(w * 0.56, 2.5, 4.0) if b.def().has("prop") else w * 0.3
		var pier := (w - open_w) * 0.5
		var arch_h := 4.4 if b.def().has("prop") else b.height * 0.3
		_box(body, Vector3(pier, b.height, b.size.y), Vector3(-(open_w + pier) * 0.5, b.height * 0.5, 0))
		_box(body, Vector3(pier, b.height, b.size.y), Vector3((open_w + pier) * 0.5, b.height * 0.5, 0))
		_box(body, Vector3(open_w, b.height - arch_h, b.size.y), Vector3(0, arch_h + (b.height - arch_h) * 0.5, 0))
		var door := _box(body, Vector3(open_w, arch_h, 0.5), Vector3(0, arch_h * 0.5, 0.25))
		b.user["rts.door_shape"] = door
		return
	if b.role() == &"camp":
		h = 1.4
	var cs := _box(body, Vector3(b.size.x * 0.96, h, b.size.y * 0.96), Vector3(0, h * 0.5, 0))
	b.user["rts.shape"] = cs


func _box(body: StaticBody3D, size: Vector3, at: Vector3) -> CollisionShape3D:
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	cs.position = at
	body.add_child(cs)
	return cs


func _resize_body(b: Building, h: float) -> void:
	var cs: CollisionShape3D = b.user.get("rts.shape")
	if cs == null or not is_instance_valid(cs):
		return
	var bs := cs.shape as BoxShape3D
	bs.size.y = h
	cs.position.y = h * 0.5


# ---------------------------------------------------------------------------
# Construction site
# ---------------------------------------------------------------------------
func _start_site(b: Building) -> void:
	var root := b.node
	var model: Node3D = b.user.get("rts.model")
	var key := model_key(b)
	var site: Node3D = null
	var path := Defs.building_path(b.type).get_basename() + "_site.glb"
	if key != &"":
		site = _inst(path)
	if site != null:
		site.name = "Site"
		if model:
			site.scale = model.scale
		root.add_child(site)
		b.user["rts.site_kit"] = true
	else:
		site = _generic_site(b)
	b.user["rts.site"] = site
	var m := meta(key)
	b.user["rts.meta"] = m
	begin_site(model, site, m)
	update_site(b)


## Generic site for buildings without a site kit (camps, old assets): foundation slab and a
## box scaffold around the footprint.
func _generic_site(b: Building) -> Node3D:
	var site := Node3D.new()
	site.name = "Site"
	b.node.add_child(site)
	var fm := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(b.size.x + 1.2, 0.3, b.size.y + 1.2)
	fm.mesh = bm
	fm.material_override = _found_mat
	site.add_child(fm)
	if b.size.x * b.size.y > 40.0 and b.role() != &"camp":
		var sc := MeshInstance3D.new()
		sc.name = "GenericScaffold"
		sc.mesh = _scaffold_mesh(b.size, b.height)
		sc.material_override = _wood_mat
		site.add_child(sc)
		for p in SITE_PROPS:
			var path := Defs.prop_path(p[0])
			var n := _inst(path)
			if n == null:
				continue
			var c: Vector2 = p[1]
			n.position = Vector3(c.x * (b.size.x * 0.5 + 2.6), 0, c.y * (b.size.y * 0.5 + 2.4))
			n.rotation.y = p[2]
			site.add_child(n)
	return site


## Switch a model and its site kit to the construction material (shared by every site).
static func begin_site(model: Node3D, site: Node3D, _m: Dictionary) -> void:
	var mat := site_material()
	if mat == null:
		return
	if model:
		for mi in meshes_of(model):
			mi.material_override = mat
	if site:
		for mi in meshes_of(site):
			if mi.material_override == null:
				mi.material_override = mat


## Show a site at progress p (0..1). Static: the game and the preview lab call it.
## Returns the masonry height reached (for the collision body).
static func stage(model: Node3D, site: Node3D, m: Dictionary, p: float, spin := 0.0) -> float:
	var struct_h: float = float(m.get("struct", 8.0)) + 0.3
	var roof_top: float = maxf(float(m.get("roof", 0.0)), struct_h) + 0.6
	var wall_h := -1.0
	if p >= WALL_START:
		wall_h = struct_h * clampf((p - WALL_START) / (WALL_END - WALL_START), 0.0, 1.0)
	var roof_h := -1.0
	if p >= ROOF_START:
		roof_h = roof_top * clampf((p - ROOF_START) / (ROOF_END - ROOF_START), 0.0, 1.0)
	if model:
		for mi in meshes_of(model):
			mi.set_instance_shader_parameter(&"build_h", wall_h)
			mi.set_instance_shader_parameter(&"roof_h", roof_h)
			mi.visible = p >= WALL_START - 0.01
	if site:
		for c in site.get_children():
			var n := String(c.name)
			var vis := true
			var h := 100000.0
			if n.begins_with("Footing"):
				h = lerpf(-0.9, 0.35, clampf((p - FOOT_END) / (WALL_START - FOOT_END), 0.0, 1.0))
				vis = p >= FOOT_END
			elif n.begins_with("Scaffold"):
				vis = p >= WALL_START - 0.02 and p < 0.995
				h = wall_h + 2.2
			elif n.begins_with("Frame"):
				vis = p >= FRAME_START and p < FRAME_END
				h = wall_h + 1.2
			elif n.begins_with("Crane"):
				vis = p >= WALL_START - 0.02 and p < 0.96
			elif n.begins_with("Ground") or n.begins_with("Yard"):
				vis = p < 0.995
			if c is Node3D:
				(c as Node3D).visible = vis
			if vis:
				for mi in meshes_of(c):
					mi.set_instance_shader_parameter(&"build_h", h)
					mi.set_instance_shader_parameter(&"roof_h", h)
			if n.begins_with("Crane") and spin != 0.0:
				var wheel := c.get_node_or_null("CraneWheel") as Node3D
				if wheel == null and n.begins_with("CraneWheel"):
					wheel = c as Node3D
				if wheel:
					var cr: Dictionary = m.get("crane", {}) if m.get("crane") is Dictionary else {}
					var ax: Array = cr.get("axis", [1, 0, 0])
					wheel.rotate(Vector3(float(ax[0]), float(ax[1]), float(ax[2])).normalized(), spin)
	return maxf(wall_h, 0.0)


func update_site(b: Building) -> void:
	var model: Node3D = b.user.get("rts.model")
	if model == null or not is_instance_valid(model):
		return
	var p := b.progress
	var shown: float = b.user.get("rts.shown", -1.0)
	if absf(shown - p) < 0.002:
		return
	var spin := (p - shown) * 260.0 if shown >= 0.0 else 0.0
	b.user["rts.shown"] = p
	var site: Node3D = b.user.get("rts.site")
	if not b.user.get("rts.site_kit", false):
		site = null
	var m: Dictionary = b.user.get("rts.meta", {})
	if m.is_empty():
		m = {"struct": b.height * 0.75, "roof": b.height}
	var wall_h := stage(model, site, m, p, spin)
	var hb: float = b.user.get("rts.body_h", 0.0)
	var h := maxf(1.0, minf(b.height, wall_h))
	if h - hb > b.height * 0.1:
		b.user["rts.body_h"] = h
		_resize_body(b, h)


func finish(b: Building) -> void:
	var model: Node3D = b.user.get("rts.model")
	if model and is_instance_valid(model):
		model.visible = true
		for mi in meshes_of(model):
			mi.material_override = null
	var site: Node3D = b.user.get("rts.site")
	var had_site := site != null and is_instance_valid(site)
	if had_site:
		site.queue_free()
	b.user.erase("rts.site")
	b.user.erase("rts.site_kit")
	if b.role() != &"camp":
		_resize_body(b, b.height)
	if had_site and Game.running and Game.fx:
		# scaffolding struck: a dust puff around the footprint
		var bas := b.basis()
		for k in 4:
			var a := TAU * k / 4.0 + 0.4
			var off := Vector3(sin(a) * b.size.x * 0.45, 0.5, cos(a) * b.size.y * 0.45)
			Game.fx.dust(b.pos + bas * off, maxf(3.0, b.size.length() * 0.18), 0.8)
	_add_decor(b)


func _add_decor(b: Building) -> void:
	if b.is_wall() or b.node == null:
		return
	var role := b.role()
	var list: Array = DECOR.get(role, [])
	if list.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = b.id * 7919
	var fld: Vector2 = b.def().get("farm", {}).get("field", Vector2(26, 18))
	var slots := [Vector3(fld.x * 0.42, 0, fld.y * 0.38), Vector3(-fld.x * 0.4, 0, -fld.y * 0.36)]
	for i in mini(list.size(), slots.size()):
		var path := Defs.prop_path(list[i])
		var n := _inst(path)
		if n == null:
			continue
		var at: Vector3 = slots[i]
		var world := b.pos + b.basis() * at
		at.y = Game.terrain.height(world.x, world.z) - b.pos.y
		n.position = at
		n.rotation.y = rng.randf_range(-PI, PI)
		b.node.add_child(n)


func _scaffold_mesh(size: Vector2, height: float) -> ArrayMesh:
	var key := "%d_%d_%d" % [int(size.x * 2), int(size.y * 2), int(height * 2)]
	if _box_cache.has(key):
		return _box_cache[key]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hx := size.x * 0.5 + 0.7
	var hz := size.y * 0.5 + 0.7
	var top := height + 0.8
	var poles: Array[Vector2] = []
	var corners := [Vector2(-hx, -hz), Vector2(hx, -hz), Vector2(hx, hz), Vector2(-hx, hz)]
	for i in 4:
		var a: Vector2 = corners[i]
		var c: Vector2 = corners[(i + 1) % 4]
		var n := maxi(1, int(a.distance_to(c) / 3.6))
		for k in n:
			poles.append(a.lerp(c, float(k) / n))
	poles.append(poles[0])
	for i in poles.size() - 1:
		var p: Vector2 = poles[i]
		_add_box(st, Vector3(p.x, top * 0.5, p.y), Vector3(0.16, top, 0.16))
		var q: Vector2 = poles[i + 1]
		var mid := (p + q) * 0.5
		var span := p.distance_to(q)
		var ang := atan2(q.x - p.x, q.y - p.y)
		var lv := 2.4
		while lv < top:
			_add_box(st, Vector3(mid.x, lv, mid.y), Vector3(0.1, 0.1, span), ang)
			lv += 2.4
	st.generate_normals()
	var mesh := st.commit()
	_box_cache[key] = mesh
	return mesh


func _add_box(st: SurfaceTool, c: Vector3, s: Vector3, yaw := 0.0, pitch := 0.0) -> void:
	var basis := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -pitch)
	var h := s * 0.5
	var v := [Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(-h.x, h.y, -h.z),
		Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z)]
	for i in 8:
		v[i] = c + basis * v[i]
	var faces := [[0, 1, 2, 3], [5, 4, 7, 6], [4, 0, 3, 7], [1, 5, 6, 2], [3, 2, 6, 7], [4, 5, 1, 0]]
	for f in faces:
		st.add_vertex(v[f[0]])
		st.add_vertex(v[f[1]])
		st.add_vertex(v[f[2]])
		st.add_vertex(v[f[0]])
		st.add_vertex(v[f[2]])
		st.add_vertex(v[f[3]])


# ---------------------------------------------------------------------------
# Damage and removal (fx owns the damage visuals: overlays, holes, collapse)
# ---------------------------------------------------------------------------
func on_stage(_b: Building, _stage: int) -> void:
	pass


func on_destroyed(b: Building) -> void:
	_free_body(b)
	var site: Node3D = b.user.get("rts.site")
	if site and is_instance_valid(site):
		site.queue_free()
	b.user.erase("rts.site")
	_free_field(b)


func on_removed(b: Building) -> void:
	_free_body(b)
	_free_field(b)


func _free_body(b: Building) -> void:
	if b.body and is_instance_valid(b.body):
		b.body.queue_free()
	b.body = null


func _free_field(b: Building) -> void:
	var fld: Node3D = b.user.get("rts.field")
	if fld and is_instance_valid(fld):
		fld.queue_free()
	b.user.erase("rts.field")


# ---------------------------------------------------------------------------
# Gates
# ---------------------------------------------------------------------------
func _find_doors(b: Building, model: Node) -> void:
	var left: Node3D = null
	var right: Node3D = null
	for n in model.find_children("*", "Node3D", true, false):
		var nm := String(n.name)
		if nm.begins_with("LeftDoor"):
			left = n
		elif nm.begins_with("RightDoor"):
			right = n
	if left and right:
		b.user["rts.doors"] = [left, right]
		b.user["rts.door_t"] = 0.0


func animate_gate(b: Building, dt: float) -> void:
	var t: float = b.user.get("rts.door_t", 0.0)
	var target := 1.0 if b.gate_open else 0.0
	if absf(t - target) < 0.001:
		return
	t = move_toward(t, target, dt * 0.9)
	b.user["rts.door_t"] = t
	var doors: Array = b.user.get("rts.doors", [])
	if doors.size() == 2 and is_instance_valid(doors[0]) and is_instance_valid(doors[1]):
		var sgn: float = b.user.get("rts.door_sign", -1.0)
		var a := smoothstep(0.0, 1.0, t) * 1.45
		(doors[0] as Node3D).rotation.y = a * sgn
		(doors[1] as Node3D).rotation.y = -a * sgn
	var door: CollisionShape3D = b.user.get("rts.door_shape")
	if door and is_instance_valid(door):
		door.disabled = t > 0.5
	if t == 1.0 or t == 0.0:
		Game.audio.play(&"wood_crash" if t == 0.0 else &"ui_click", b.pos, -18.0, 0.6)


# ---------------------------------------------------------------------------
# Farmland
# ---------------------------------------------------------------------------
func make_farmland(b: Building) -> void:
	var fd: Dictionary = b.def().get("farm", {})
	var fld: Vector2 = fd.get("field", Vector2(26, 18))
	var step := 2.0
	var nx := maxi(2, int(ceil(fld.x / step)) + 1)
	var nz := maxi(2, int(ceil(fld.y / step)) + 1)
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var idx := PackedInt32Array()
	var basis := b.basis()
	for j in nz:
		for i in nx:
			var lx := -fld.x * 0.5 + fld.x * float(i) / (nx - 1)
			var lz := -fld.y * 0.5 + fld.y * float(j) / (nz - 1)
			var w := b.pos + basis * Vector3(lx, 0, lz)
			w.y = Game.terrain.height(w.x, w.z) + 0.08
			verts.append(w)
			uvs.append(Vector2(lx + fld.x * 0.5, lz + fld.y * 0.5))
			uv2s.append(Vector2(float(i) / (nx - 1), float(j) / (nz - 1)))
	for j in nz - 1:
		for i in nx - 1:
			var a := j * nx + i
			idx.append_array([a, a + 1, a + nx, a + 1, a + nx + 1, a + nx])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_TEX_UV2] = uv2s
	arr[Mesh.ARRAY_INDEX] = idx
	var st := SurfaceTool.new()
	st.create_from_arrays(arr)
	st.generate_normals()
	var mesh := st.commit()
	var mi := MeshInstance3D.new()
	mi.name = "Field%d" % b.id
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.material_override = _farm_material(b)
	eco.fields.add_child(mi)
	b.user["rts.field"] = mi


func _farm_material(b: Building) -> ShaderMaterial:
	if _farm_shader == null:
		_farm_shader = Shader.new()
		_farm_shader.code = FARM_SHADER
	if not _farm_tex_checked:
		_farm_tex_checked = true
		for p in ["res://assets/generated/ground/Farmland_albedo.png", "res://assets/generated/ground/Farmland.png",
				"res://assets/generated/ground/Farmland_A_albedo.png"]:
			if ResourceLoader.exists(p):
				_farm_tex = load(p)
				break
		if _farm_tex == null and FileAccess.file_exists("res://assets/generated/ground/manifest.json"):
			var j: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/generated/ground/manifest.json"))
			if j is Dictionary:
				for k in j:
					if String(k).begins_with("Farmland") and j[k] is Dictionary and j[k].has("albedo"):
						var p2 := "res://assets/generated/ground/" + String(j[k].albedo)
						if ResourceLoader.exists(p2):
							_farm_tex = load(p2)
							break
	var m := ShaderMaterial.new()
	m.shader = _farm_shader
	if _farm_tex:
		m.set_shader_parameter("soil_tex", _farm_tex)
		m.set_shader_parameter("has_tex", true)
	m.set_shader_parameter("phase", float(b.id * 37 % 300))
	var f := Game.faction(b.faction)
	if f and f.culture == &"sultanate":
		m.set_shader_parameter("crop_color", Color(0.30, 0.46, 0.18))
		m.set_shader_parameter("ripe_color", Color(0.86, 0.72, 0.38))
	return m
