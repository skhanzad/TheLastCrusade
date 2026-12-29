extends Node3D
## Ground decals as projected boxes in two MultiMeshes (one draw call each):
##   blood  — pools, impact spatter, smears, drips (shaders/decal_blood.gdshader)
##   scorch — burn marks and boulder craters (shaders/decal_scorch.gdshader)
## Ring buffers: when full, the oldest decals fade out over a few seconds and are reused.
## Everything (growth, oxidation, fade) is animated on the GPU from per-instance data,
## so the CPU only writes an instance when a decal is created.
## Textures: the generated decal set (assets/generated/decals/manifest.json: albedo + normal
## per decal, size_m, rough) is packed at start into Texture2DArrays when present
## ("content" mode); otherwise the procedural atlases from fx/textures are used.

const SH_BLOOD := preload("res://fx/shaders/decal_blood.gdshader")
const SH_SCORCH := preload("res://fx/shaders/decal_scorch.gdshader")

## Atlas cells (blood_atlas.png, 4x4)
const POOLS := [0, 1, 2, 3]
const SPATTER := [4, 5, 6, 7, 8, 9]
const SMEARS := [10, 11, 12]
const DRIPS := [13, 14, 15]

var pool_cap := 1500           ## corpse pools (own ring so spatter never evicts them)
var blood_cap := 2500          ## spatter, smears, drips, trails
var scorch_cap := 256
var ground_cap := 600          ## hoofprints (content decals only)
var ash_cap := 1536            ## wildfire ash with glowing embers (own ring: never evicts craters)
var fade_ahead := 0.06       ## fraction of the ring that is already fading before reuse

var _layers := {}            ## name -> {mm, mmi, cap, next, count}
var _rng := RandomNumberGenerator.new()

const MANIFEST := "res://assets/generated/decals/manifest.json"
const DIR := "res://assets/generated/decals/"
## blood kinds -> manifest kind, and size relative to fx's own decal sizes
const C_BLOOD := {&"pool": [&"blood_pool", 1.0], &"spatter": [&"blood_splat", 1.1],
		&"smear": [&"blood_smear", 2.0], &"drip": [&"blood_splat", 0.9]}
const C_DRY := {&"scorch": [&"scorch", 1.05], &"crater": [&"crater", 1.25], &"hoof": [&"hoofprints", 1.0]}
var content := false         ## generated decal textures in use
var _c_layers := {}          ## kind -> PackedInt32Array of array layers (blood + dry arrays)
var _c_scale := {}           ## kind -> size factor


func setup(textures: Dictionary) -> void:
	name = "Decals"
	_rng.seed = 4242
	var bm := ShaderMaterial.new()
	bm.shader = SH_BLOOD
	bm.set_shader_parameter("atlas", textures.get("blood"))
	bm.render_priority = -20
	_layers["blood"] = _make_layer("BloodDecals", blood_cap, bm)
	_layers["pool"] = _make_layer("BloodPools", pool_cap, bm)
	var sm := ShaderMaterial.new()
	sm.shader = SH_SCORCH
	sm.set_shader_parameter("atlas", textures.get("scorch"))
	sm.set_shader_parameter("noise_tex", textures.get("noise"))
	sm.render_priority = -21
	_layers["scorch"] = _make_layer("ScorchDecals", scorch_cap, sm)
	_layers["ash"] = _make_layer("AshDecals", ash_cap, sm)
	if not Game.flag("fx-procedural-decals"):
		_load_content(bm, sm)
	# wildfire ash: the ember bed behind a front is a sparse scatter of fine glowing specks
	# that dies down quickly, not a glowing carpet (shared shader, own parameters)
	var am := sm.duplicate() as ShaderMaterial
	am.set_shader_parameter("ember_fine", 1.0)
	(_layers.ash.mmi as MultiMeshInstance3D).material_override = am
	if content:
		_layers["ground"] = _make_layer("GroundDecals", ground_cap, sm)


## Packs the generated decals into texture arrays (albedo / normal) and switches both decal
## shaders to them. Any problem (missing file, headless renderer, mismatched images) keeps
## the procedural atlases.
func _load_content(bm: ShaderMaterial, sm: ShaderMaterial) -> void:
	if not FileAccess.file_exists(MANIFEST):
		return
	var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	if typeof(j) != TYPE_DICTIONARY:
		return
	var man: Dictionary = j
	var keys := man.keys()
	keys.sort()
	var t0 := Time.get_ticks_usec()
	var built := []
	for spec in [[C_BLOOD, bm, 16], [C_DRY, sm, 8]]:
		var table: Dictionary = spec[0]
		var alb: Array[Image] = []
		var nor: Array[Image] = []
		var rough := PackedFloat32Array()
		var layers := {}
		var used := {}
		for kind in table:
			var mk: StringName = table[kind][0]
			var idx := PackedInt32Array()
			for k in keys:
				var e: Dictionary = man[k]
				if StringName(e.get("kind", "")) != mk:
					continue
				if used.has(k):
					idx.append(int(used[k]))
					continue
				var ai := _img(DIR + String(e.get("file", "")))
				var ni := _img(DIR + String(e.get("normal", "")))
				if ai == null or ni == null:
					continue
				used[k] = alb.size()
				idx.append(alb.size())
				alb.append(ai)
				nor.append(ni)
				rough.append(float(e.get("rough", 0.5)))
			layers[kind] = idx
		for kind in layers:
			if (layers[kind] as PackedInt32Array).is_empty():
				return
		if alb.size() > int(spec[2]):
			return
		var at := _array(alb)
		var nt := _array(nor)
		if at == null or nt == null:
			return
		while rough.size() < int(spec[2]):
			rough.append(0.5)
		built.append([spec[1], at, nt, rough, layers, table])
	for b in built:
		var m: ShaderMaterial = b[0]
		m.set_shader_parameter("content", true)
		m.set_shader_parameter("c_albedo", b[1])
		m.set_shader_parameter("c_normal", b[2])
		m.set_shader_parameter("c_rough", b[3])
		var layers: Dictionary = b[4]
		var table: Dictionary = b[5]
		for kind in layers:
			_c_layers[kind] = layers[kind]
			_c_scale[kind] = float(table[kind][1])
	content = true
	print("FX decals: generated set (%d blood, %d dry layers) in %d ms" % [(built[0][1] as Texture2DArray).get_layers(),
			(built[1][1] as Texture2DArray).get_layers(), (Time.get_ticks_usec() - t0) / 1000])


func _img(path: String) -> Image:
	if not ResourceLoader.exists(path):
		return null
	var t := load(path) as Texture2D
	return t.get_image() if t else null


## Texture2DArray from same-sized images; mismatched formats are normalised to RGBA8.
func _array(imgs: Array[Image]) -> Texture2DArray:
	if imgs.is_empty():
		return null
	var same := true
	for im in imgs:
		if im.get_format() != imgs[0].get_format() or im.get_size() != imgs[0].get_size() or im.has_mipmaps() != imgs[0].has_mipmaps():
			same = false
	if not same:
		for i in imgs.size():
			var im := imgs[i].duplicate() as Image
			if im.is_compressed():
				im.decompress()
			im.convert(Image.FORMAT_RGBA8)
			im.resize(1024, 1024, Image.INTERPOLATE_BILINEAR)
			im.generate_mipmaps()
			imgs[i] = im
	var arr := Texture2DArray.new()
	if arr.create_from_images(imgs) != OK:
		return null
	return arr


func _make_layer(nm: String, cap: int, mat: ShaderMaterial) -> Dictionary:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	mm.mesh = box
	mm.instance_count = cap
	mm.visible_instance_count = 0
	mm.custom_aabb = AABB(Vector3(-3000, -500, -3000), Vector3(6000, 2000, 6000))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = nm
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.layers = 1 << 2
	mmi.extra_cull_margin = 16384.0
	add_child(mmi)
	return {"mm": mm, "mmi": mmi, "cap": cap, "next": 0, "count": 0}


func _alloc(layer: Dictionary) -> int:
	var i: int = layer.next
	var cap: int = layer.cap
	layer.next = (i + 1) % cap
	if layer.count < cap:
		layer.count += 1
		(layer.mm as MultiMesh).visible_instance_count = layer.count
	if layer.count >= cap * (1.0 - fade_ahead):
		# start fading the slot that will be reused a few hundred decals from now
		var j := (i + int(cap * fade_ahead)) % cap
		if j < layer.count:
			var mm: MultiMesh = layer.mm
			var c := mm.get_instance_color(j)
			if c.b < 0.0:
				c.b = Game.time
				c.a = 6.0
				mm.set_instance_color(j, c)
	return i


func _basis(normal: Vector3, yaw: float, sx: float, depth: float, sz: float) -> Basis:
	var up := normal.normalized() if normal.length_squared() > 0.01 else Vector3.UP
	var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
	var x := up.cross(fwd)
	if x.length_squared() < 1e-4:
		x = up.cross(Vector3.RIGHT)
	x = x.normalized()
	var z := x.cross(up).normalized()
	return Basis(x * sx, up * depth, z * sz)


## Blood decal. kind: &"pool" &"spatter" &"smear" &"drip". yaw orients spatter/smears along the
## spray (yaw of the travel direction). delay: seconds until it appears (droplet flight time).
func blood(pos: Vector3, size: float, kind: StringName, yaw := 0.0, delay := 0.0, grow := 0.15,
		opacity := 1.0, normal := Vector3.ZERO) -> void:
	var layer: Dictionary = _layers.pool if kind == &"pool" and size > 0.9 else _layers.blood
	var cells: Array = POOLS
	var sx := size
	var sz := size
	match kind:
		&"spatter":
			cells = SPATTER
		&"smear":
			cells = SMEARS
			sx = size * 0.55
			sz = size * 1.3
		&"drip":
			cells = DRIPS
	var n := normal
	if n == Vector3.ZERO and Game.terrain:
		n = Game.terrain.normal(pos.x, pos.z)
	var cell: int = cells[_rng.randi() % cells.size()]
	if content:
		var cl: PackedInt32Array = _c_layers.get(kind, _c_layers[&"spatter"])
		cell = cl[_rng.randi() % cl.size()]
		# the generated set is authored square at its own scale
		var k: float = _c_scale.get(kind, 1.0)
		sx = size * k
		sz = size * k
	# smears/spatter cells run along +u in the atlas -> rotate so +u follows the yaw
	var y := yaw + (PI * 0.5 if kind in [&"smear", &"spatter"] else _rng.randf() * TAU)
	var depth := clampf(size * 0.3, 0.3, 0.8)
	var i := _alloc(layer)
	var mm: MultiMesh = layer.mm
	mm.set_instance_transform(i, Transform3D(_basis(n, y, sx, depth, sz), pos))
	mm.set_instance_custom_data(i, Color(Game.time + delay, grow, float(cell), _rng.randf()))
	mm.set_instance_color(i, Color(opacity, _rng.randf_range(150.0, 260.0), -1.0, 6.0))


## Scorch / crater. kind: &"scorch" (burn, glowing embers for ember_s seconds) or &"crater".
func scorch(pos: Vector3, size: float, kind: StringName = &"scorch", ember_s := 0.0, opacity := 1.0) -> void:
	var layer: Dictionary = _layers.scorch
	var n := Game.terrain.normal(pos.x, pos.z) if Game.terrain else Vector3.UP
	var cell := (_rng.randi() % 2) if kind == &"scorch" else 2 + (_rng.randi() % 2)
	if content:
		var cl: PackedInt32Array = _c_layers.get(kind, _c_layers[&"scorch"])
		cell = cl[_rng.randi() % cl.size()]
		size *= float(_c_scale.get(kind, 1.0))
	var i := _alloc(layer)
	var mm: MultiMesh = layer.mm
	var depth := clampf(size * 0.4, 0.6, 3.0)
	mm.set_instance_transform(i, Transform3D(_basis(n, _rng.randf() * TAU, size, depth, size), pos))
	mm.set_instance_custom_data(i, Color(Game.time, maxf(ember_s, 0.01), float(cell), _rng.randf()))
	mm.set_instance_color(i, Color(opacity, 1.0 if kind == &"crater" else 0.15, -1.0, 8.0))


## Wildfire ash behind the front: a burn mark whose embers glow for `ember_s` seconds
## (own ring, so a grass fire never evicts craters and building scorch).
func ash(pos: Vector3, size: float, ember_s: float) -> void:
	var layer: Dictionary = _layers.ash
	var n := Game.terrain.normal(pos.x, pos.z) if Game.terrain else Vector3.UP
	var cell := _rng.randi() % 2
	if content:
		var cl: PackedInt32Array = _c_layers.get(&"scorch")
		cell = cl[_rng.randi() % cl.size()]
		size *= float(_c_scale.get(&"scorch", 1.0))
	var i := _alloc(layer)
	var mm: MultiMesh = layer.mm
	mm.set_instance_transform(i, Transform3D(_basis(n, _rng.randf() * TAU, size, 2.2, size), pos))
	mm.set_instance_custom_data(i, Color(Game.time, maxf(ember_s, 0.01), float(cell), _rng.randf()))
	mm.set_instance_color(i, Color(0.9, 0.15, -1.0, 8.0))


## Trampled ground / hoofprints (generated set only; silently nothing without it).
func ground_mark(pos: Vector3, size: float, yaw: float, kind: StringName = &"hoof", opacity := 0.8) -> void:
	if not content or not _c_layers.has(kind):
		return
	var layer: Dictionary = _layers.ground
	var n := Game.terrain.normal(pos.x, pos.z) if Game.terrain else Vector3.UP
	var cl: PackedInt32Array = _c_layers[kind]
	var i := _alloc(layer)
	var mm: MultiMesh = layer.mm
	mm.set_instance_transform(i, Transform3D(_basis(n, yaw, size, 0.6, size), pos))
	mm.set_instance_custom_data(i, Color(Game.time, 0.01, float(cl[_rng.randi() % cl.size()]), _rng.randf()))
	mm.set_instance_color(i, Color(opacity, 0.6, -1.0, 8.0))


func count(layer_name: String) -> int:
	if layer_name == "blood":
		return int(_layers.blood.count) + int(_layers.pool.count)
	return int(_layers[layer_name].count) if _layers.has(layer_name) else 0
