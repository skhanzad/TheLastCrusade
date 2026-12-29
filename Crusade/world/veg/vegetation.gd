extends Node3D
## Trees, shrubs, rocks, resource nodes (wood/stone/gold/berries) and GPU grass.
## Items live in 256 m blocks of MultiMeshInstance3Ds (near/far LOD by visibility range).
## Every tree is a wood ResourceNode; start kits are mirrored for fairness.

const PM = preload("res://world/veg/plant_meshes.gd")
const Gen = preload("res://world/gen/terrain_gen.gd")
const FOLIAGE = preload("res://world/shaders/foliage.gdshader")
const GRASS = preload("res://world/shaders/grass.gdshader")
const ORE = preload("res://world/shaders/ore.gdshader")
const BLOCK := 256.0

## species: mesh variants, LOD ranges, resource
enum { OLIVE, CYPRESS, PALM, SHRUB, DRYSHRUB, BERRY, ROCK, STONE, GOLD, REED, OAK, PINE, FEATHER, OUTCROP, DEADTREE }

var world
var gen: Gen
var quality := 2
var species := {}            ## id -> {near: Array[Mesh], far: Array[Mesh], near_end, far_end, shadow}
var blocks := {}             ## key "sp:lod:mesh:bx:bz" -> MultiMeshInstance3D
# item arrays
var it_pos := PackedVector3Array()
var it_sp := PackedInt32Array()
var it_var := PackedInt32Array()
var it_rot := PackedFloat32Array()
var it_scale := PackedFloat32Array()
var it_block := []           ## per item: [[block key, slot], ...] one per LOD
var it_alive := PackedByteArray()
var it_node := []            ## ResourceNode or null
var _grid := {}              ## Vector2i(32 m cell) -> PackedInt32Array of items
var _node_item := {}         ## ResourceNode.id -> item index
var _rng := RandomNumberGenerator.new()
var _next_id := 500000
var grass: MultiMeshInstance3D
var grass_mat: ShaderMaterial
var clear_img: Image
var clear_tex: ImageTexture
var _clear_dirty := false
var counts := {}
var has_reeds := false


func build(p_world) -> void:
	name = "Vegetation"
	world = p_world
	gen = world.gen
	quality = world.quality
	_rng.seed = gen.seed * 7919 + 13
	var t0 := Time.get_ticks_msec()
	_make_species()
	var t1 := Time.get_ticks_msec()
	_start_kits()
	_contested()
	await get_tree().process_frame
	_scatter()
	var t2 := Time.get_ticks_msec()
	_build_blocks()
	_make_grass()
	print("WORLD veg: species %d ms, place %d ms, blocks %d ms, items=%d counts=%s nodes=%d" % [
		t1 - t0, t2 - t1, Time.get_ticks_msec() - t2, it_pos.size(), counts, Game.resource_nodes.size()])


# -----------------------------------------------------------------------------
# species & materials
# -----------------------------------------------------------------------------
func _mat(color: Color, sway: float, sway_h: float, soft := false, center := Vector3.ZERO, tex: Texture2D = null, cut := 0.0, rough := 0.85, transl := 0.3) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = FOLIAGE
	m.set_shader_parameter("albedo", color)
	m.set_shader_parameter("sway", sway)
	m.set_shader_parameter("sway_height", sway_h)
	m.set_shader_parameter("soft_normals", soft)
	m.set_shader_parameter("canopy_center", center)
	m.set_shader_parameter("roughness", rough)
	m.set_shader_parameter("translucency", transl)
	m.set_shader_parameter("flutter", 0.02 if soft else 0.0)
	if tex:
		m.set_shader_parameter("albedo_tex", tex)
		m.set_shader_parameter("use_tex", true)
	m.set_shader_parameter("alpha_cut", cut)
	return m


func _with_mat(mesh: Mesh, mat: Material) -> Mesh:
	for s in mesh.get_surface_count():
		mesh.surface_set_material(s, mat)
	return mesh


func _asset_mesh(path: String, sway: float, sway_h: float, scale := 1.0) -> Mesh:
	## All MeshInstance3Ds of a GLB merged (optionally scaled), materials converted to the wind shader.
	if not ResourceLoader.exists(path):
		return null
	var ps: PackedScene = load(path)
	if ps == null:
		return null
	var root := ps.instantiate()
	var found: Array = root.find_children("*", "MeshInstance3D", true, false)
	var out: ArrayMesh = null
	if found.size() > 0:
		out = ArrayMesh.new()
	for mi: MeshInstance3D in found:
		var src: Mesh = mi.mesh
		if src == null:
			continue
		# transform relative to the scene root (nodes are not in the tree)
		var xf: Transform3D = mi.transform
		var par := mi.get_parent()
		while par and par != root:
			if par is Node3D:
				xf = (par as Node3D).transform * xf
			par = par.get_parent()
		if scale != 1.0:
			xf = Transform3D(Basis().scaled(Vector3.ONE * scale), Vector3.ZERO) * xf
		for s in src.get_surface_count():
			var arr := src.surface_get_arrays(s)
			if xf != Transform3D.IDENTITY:
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				for k in v.size():
					v[k] = xf * v[k]
				arr[Mesh.ARRAY_VERTEX] = v
				if arr[Mesh.ARRAY_NORMAL] != null:
					var nn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
					for k in nn.size():
						nn[k] = (xf.basis * nn[k]).normalized()
					arr[Mesh.ARRAY_NORMAL] = nn
				arr[Mesh.ARRAY_TANGENT] = null
			arr[Mesh.ARRAY_BONES] = null
			arr[Mesh.ARRAY_WEIGHTS] = null
			var si := out.get_surface_count()
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			var sm := src.surface_get_material(s)
			if mi.get_surface_override_material(s):
				sm = mi.get_surface_override_material(s)
			var col := Color.WHITE
			var tex: Texture2D = null
			var cut := 0.0
			if sm is StandardMaterial3D:
				col = sm.albedo_color
				tex = sm.albedo_texture
				if sm.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
					cut = sm.alpha_scissor_threshold
				elif sm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
					cut = 0.5
			out.surface_set_material(si, _mat(col, sway, sway_h, false, Vector3.ZERO, tex, cut, 0.85, 0.25 if tex == null else 0.15))
	root.free()
	return out


func _lods(levels: Array, shadow: bool) -> Dictionary:
	## levels: [[meshes: Array, end: float], ...] (begin = previous end)
	var out := []
	for l in levels:
		out.append({"m": l[0], "end": float(l[1])})
	return {"lods": out, "shadow": shadow}


func _card_mat(tex: Texture2D, sway: float, sway_h: float, transl := 0.3, rough := 0.85) -> ShaderMaterial:
	## Alpha-tested leaf cards: outward crown normals light both faces (no dark undersides
	## when cards are seen from above), low specular so they never read as wet/plastic.
	var m := _mat(Color.WHITE, sway, sway_h, false, Vector3.ZERO, tex, 0.4, rough, transl)
	m.set_shader_parameter("two_sided_normal", true)
	m.set_shader_parameter("specular", 0.18)
	return m


func _blob_mat(tex: Texture2D, center: Vector3, sway_h: float) -> ShaderMaterial:
	## Far canopy blobs: the leaf texture (opaque, spherical UVs) breaks up the smooth lump
	## so bushes don't read as boulders; vertex colours carry only shading.
	var m := _mat(Color.WHITE, 0.03, sway_h, true, center, tex, 0.0, 0.95, 0.25)
	m.set_shader_parameter("specular", 0.12)
	return m


func _make_species() -> void:
	var leaf_center := Vector3(0, 3.2, 0)
	var olive_m := _mat(Color.WHITE, 0.025, 4.5, true, leaf_center, null, 0.0, 0.8, 0.22)
	var olive_tex := PM.leaf_texture(gen.seed + 11, Color(0.24, 0.29, 0.18), Color(0.52, 0.56, 0.44), 6.5, 1.6, 420, 128)
	var olive_leaf := _card_mat(olive_tex, 0.025, 4.5, 0.3, 0.75)
	var bark_m := _mat(Color.WHITE, 0.025, 4.5, false)
	var oliv_cards: Array = []
	var oliv_near: Array = []
	var oliv_far: Array = []
	var gen_olives := _generated("tree", "Olive")
	# variants per LOD are draw calls per block: 3 for the nearest procedural LOD, 2 beyond
	for v in 3:
		if v < 2 or gen_olives.is_empty():
			var mc := PM.olive_cards(gen.seed + v * 31)
			mc.surface_set_material(0, bark_m)
			mc.surface_set_material(1, olive_leaf)
			oliv_cards.append(mc)
		if v < 2:
			oliv_near.append(_with_mat(PM.olive(gen.seed + v * 31, 0), olive_m))
			oliv_far.append(_with_mat(PM.olive(gen.seed + v * 31, 1), olive_m))
	if gen_olives.size() > 0:
		species[OLIVE] = _lods([[gen_olives, 110.0], [oliv_cards, 330.0], [oliv_far, 2600.0]], true)
	else:
		species[OLIVE] = _lods([[oliv_cards, 140.0], [oliv_near, 330.0], [oliv_far, 2600.0]], true)
	# Mediterranean cypress: dark but readable green, tidy spindle
	var cyp_far_m := _mat(Color.WHITE, 0.02, 9.0, true, Vector3(0, 5, 0), null, 0.0, 0.85, 0.2)
	var cyp_tex := PM.leaf_texture(gen.seed + 14, Color(0.12, 0.19, 0.09), Color(0.3, 0.39, 0.2), 3.4, 1.7, 760, 128)
	var cyp_leaf := _card_mat(cyp_tex, 0.012, 10.0, 0.25, 0.85)
	var cyp_bark := _mat(Color.WHITE, 0.012, 10.0, false)
	var cyp_near: Array = []
	for v in 3:
		var cm := PM.cypress_cards(gen.seed + 50 + v)
		cm.surface_set_material(0, cyp_bark)
		cm.surface_set_material(1, cyp_leaf)
		cyp_near.append(cm)
	var cyp_far := _with_mat(PM.cypress_far(gen.seed + 5), cyp_far_m)
	species[CYPRESS] = _lods([[cyp_near, 260.0], [[cyp_far], 2600.0]], true)
	# palms: generated date palms where the content agent made them (coast/river/desert)
	var palm_far := _with_mat(PM.palm_far(gen.seed + 9), _mat(Color.WHITE, 0.02, 9.0, false))
	var palms := _generated("tree", "DatePalm", 0.02, 9.0)
	if palms.is_empty():
		var palm: Mesh = _asset_mesh("res://assets/props/Palm.glb", 0.02, 9.0)
		palms = [palm if palm else palm_far]
	species[PALM] = _lods([[palms, 220.0], [[palm_far], 2600.0]], true)
	# shrubs: leaf cards (or generated shrubs) near, leaf-textured blobs far
	var shrub_tex := PM.leaf_texture(gen.seed + 12, Color(0.18, 0.24, 0.11), Color(0.42, 0.48, 0.28), 4.5, 2.2, 380, 128)
	var dry_tex := PM.leaf_texture(gen.seed + 13, Color(0.32, 0.3, 0.2), Color(0.64, 0.6, 0.44), 4.0, 1.8, 380, 128)
	var berry_tex := PM.leaf_texture(gen.seed + 15, Color(0.14, 0.22, 0.09), Color(0.36, 0.46, 0.22), 4.0, 2.4, 420, 128)
	var shrub_leaf := _card_mat(shrub_tex, 0.03, 1.2, 0.3, 0.9)
	var dry_leaf := _card_mat(dry_tex, 0.03, 1.2, 0.3, 0.9)
	var berry_leaf := _card_mat(berry_tex, 0.03, 1.2, 0.3, 0.9)
	var shrub_far := _blob_mat(shrub_tex, Vector3(0, 0.3, 0), 1.2)
	var dry_far := _blob_mat(dry_tex, Vector3(0, 0.3, 0), 1.2)
	dry_far.set_shader_parameter("albedo", Color(0.78, 0.8, 0.74))   # sage-grey, not hay
	var berry_far := _blob_mat(berry_tex, Vector3(0, 0.3, 0), 1.2)
	var fruit_m := _mat(Color.WHITE, 0.03, 1.2, false, Vector3.ZERO, null, 0.0, 0.45, 0.4)
	var shr_c: Array = []
	var dry_c: Array = []
	var shr: Array = []
	var dry: Array = []
	for v in 3:
		shr_c.append(_with_mat(PM.shrub_cards(gen.seed + 100 + v), shrub_leaf))
		dry_c.append(_with_mat(PM.shrub_cards(gen.seed + 200 + v), dry_leaf))
		if v < 2:
			shr.append(_with_mat(PM.shrub(gen.seed + 100 + v, false, false, true), shrub_far))
			dry.append(_with_mat(PM.shrub(gen.seed + 200 + v, false, true, true), dry_far))
	var gen_shrubs := _generated("shrub", "Shrub", 0.03, 1.2)
	if gen_shrubs.size() > 0:
		shr_c = gen_shrubs
	species[SHRUB] = _lods([[shr_c, 90.0], [shr, 520.0]], false)
	species[DRYSHRUB] = _lods([[dry_c, 90.0], [dry, 520.0]], false)
	# berry bushes (food): leafy cards hung with fruit near, fruit-studded blob far
	var bn := PM.berry_cards(gen.seed + 300)
	bn.surface_set_material(0, berry_leaf)
	bn.surface_set_material(1, fruit_m)
	var bf := PM.shrub(gen.seed + 300, true, false, true)
	bf.surface_set_material(0, berry_far)
	bf.surface_set_material(1, fruit_m)
	species[BERRY] = _lods([[[bn], 110.0], [[bf], 1400.0]], true)
	# rocks: generated desert boulders near, matching low-poly lumps far
	var rocks_near: Array = []
	var rocks_far: Array = []
	for b in [["DesertBoulder_A", 1.15], ["DesertBoulder_B", 1.6]]:
		var bp := "res://assets/generated/props/%s.glb" % b[0]
		var bm: Mesh = _asset_mesh(bp, 0.0, 1.0, float(b[1]))
		if bm == null:
			continue
		var sm: ShaderMaterial = bm.surface_get_material(0)
		var tint := Color(0.72, 0.69, 0.65)   # the generated boulders are bright; sit them into the ground
		sm.set_shader_parameter("albedo", tint)
		sm.set_shader_parameter("specular", 0.2)
		sm.set_shader_parameter("roughness", 0.95)
		rocks_near.append(bm)
		var ab := bm.get_aabb()
		# texture average is sRGB; the foliage shader multiplies vertex colour in linear space
		var avg := _tex_avg(sm.get_shader_parameter("albedo_tex"), Color(0.66, 0.6, 0.52))
		var lum := avg.get_luminance()
		avg = avg.lerp(Color(lum, lum, lum), 0.5)   # far stand-ins: the atlas average runs warm
		var col := (avg * tint * 0.85).srgb_to_linear()
		if rocks_far.is_empty():   # one far stand-in serves both boulders (half the draw calls)
			var far := PM.boulder(gen.seed + 400, ab, col)
			rocks_far.append(_with_mat(far, _mat(Color.WHITE, 0.0, 1.0, false, Vector3.ZERO, null, 0.0, 0.95, 0.0)))
	if rocks_near.is_empty():
		var rock: Mesh = _asset_mesh("res://assets/props/Rock.glb", 0.0, 1.0)
		if rock:
			for si in rock.get_surface_count():
				var rm: ShaderMaterial = rock.surface_get_material(si)
				if rm:
					rm.set_shader_parameter("albedo", Color(0.8, 0.76, 0.7))
		var rock_far := _with_mat(PM.outcrop(gen.seed + 400, 0.8, Color(0.62, 0.6, 0.56), 2), _mat(Color.WHITE, 0.0, 1.0))
		rocks_near = [rock if rock else rock_far]
		rocks_far = [rock_far]
	species[ROCK] = _lods([[rocks_near, 200.0], [rocks_far, 650.0]], true)
	# stone: pale cut-limestone quarry faces with blocks and rubble (one LOD: low poly)
	species[STONE] = _lods([[[_quarry_mesh(0), _quarry_mesh(1)], 2600.0]], true)
	species[GOLD] = _lods([[[_gold_mesh()], 2600.0]], true)
	# reeds along river banks (decoration, no resource)
	var reeds := _generated("shrub", "Reeds", 0.05, 2.0, true)
	species[REED] = _lods([[reeds if not reeds.is_empty() else [_with_mat(PM.grass_tuft(gen.seed + 600), shrub_leaf)], 130.0]], false)
	has_reeds = not reeds.is_empty()
	_make_more_species()


func _tex_avg(tex: Texture2D, fallback: Color) -> Color:
	## Average colour of a texture (its 1x1 mip), for far LOD stand-ins.
	if tex == null:
		return fallback
	var img := tex.get_image()
	if img == null:
		return fallback
	if img.is_compressed():
		img.decompress()
	if not img.has_mipmaps():
		img.resize(64, 64, Image.INTERPOLATE_BILINEAR)
		img.generate_mipmaps()
	img.convert(Image.FORMAT_RGBA8)
	var d := img.get_data()
	var o := img.get_mipmap_offset(img.get_mipmap_count())
	return Color8(d[o], d[o + 1], d[o + 2])


func _generated(category: String, prefix: String, sway := 0.02, sway_h := 5.0, any_biome := false) -> Array:
	## Meshes from the content agent's generated props (assets/generated/props/manifest.json).
	var out: Array = []
	var mp := "res://assets/generated/props/manifest.json"
	if not FileAccess.file_exists(mp):
		return out
	var d = JSON.parse_string(FileAccess.get_file_as_string(mp))
	if not d is Dictionary:
		return out
	for key in d:
		var e = d[key]
		if not e is Dictionary or String(e.get("category", "")) != category or not String(key).begins_with(prefix):
			continue
		var biomes: Array = e.get("biomes", [])
		if not any_biome and not biomes.is_empty() and not String(gen.biome) in biomes:
			continue
		var m := _asset_mesh("res://assets/generated/props/" + String(e.get("file", "")), sway, sway_h)
		if m:
			out.append(m)
	return out


func _gold_mesh() -> Mesh:
	## Dark host rock cut by quartz veins (vertex colours over the limestone detail texture)
	## with glinting gold (ore.gdshader) on the second surface.
	var m := PM.gold_vein(gen.seed + 500)
	var rock_m := _mat(Color.WHITE, 0.0, 1.0, false, Vector3.ZERO, _limestone_tex(), 0.0, 0.62, 0.0)
	rock_m.set_shader_parameter("specular", 0.45)
	m.surface_set_material(0, rock_m)
	var om := ShaderMaterial.new()
	om.shader = ORE
	m.surface_set_material(1, om)
	return m


# -----------------------------------------------------------------------------
# placement helpers
# -----------------------------------------------------------------------------
func _ok(p: Vector2, max_slope := 0.38, allow_road := false) -> bool:
	if absf(p.x) > gen.half - 12.0 or absf(p.y) > gen.half - 12.0:
		return false
	var k: int = gen.ctl_index(p.x, p.y)
	if gen.wmask[k] != 0:
		return false
	if not allow_road and gen.ctl_a[k * 4] > 60:
		return false
	if world.slope(p.x, p.y) > max_slope:
		return false
	if world._bridge_at(p.x, p.y) >= 0:
		return false
	if world.life and world.life.blocks(Vector3(p.x, 0, p.y), Vector2(3, 3), 0.0):
		return false
	return true


func _near_items(p: Vector2, r: float) -> bool:
	var c := Vector2i(floori(p.x / 32.0), floori(p.y / 32.0))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var arr = _grid.get(c + Vector2i(dx, dz))
			if arr == null:
				continue
			for i in arr:
				if it_alive[i] and Vector2(it_pos[i].x, it_pos[i].z).distance_squared_to(p) < r * r:
					return true
	return false


func _add(sp: int, p: Vector2, scale := 1.0, kind: StringName = &"", amount := 0.0, radius := 1.0, source: StringName = &"") -> int:
	var i := it_pos.size()
	var y: float = gen.height_at(p.x, p.y)
	it_pos.append(Vector3(p.x, y, p.y))
	it_sp.append(sp)
	var nvar := 1
	for l in species[sp].lods:
		nvar = maxi(nvar, (l.m as Array).size())
	it_var.append(_rng.randi() % nvar)
	it_rot.append(_rng.randf() * TAU)
	it_scale.append(scale)
	it_block.append([])
	it_alive.append(1)
	var node: ResourceNode = null
	if kind != &"":
		node = ResourceNode.new()
		_next_id += 1
		node.id = _next_id
		node.kind = kind
		node.source = source
		node.pos = Vector3(p.x, y, p.y)
		node.radius = radius
		node.amount = amount
		node.max_amount = amount
		node.user["world"] = true
		Game.resource_nodes.append(node)
		_node_item[node.id] = i
	it_node.append(node)
	var c := Vector2i(floori(p.x / 32.0), floori(p.y / 32.0))
	if not _grid.has(c):
		_grid[c] = PackedInt32Array()
	_grid[c].append(i)
	counts[sp] = int(counts.get(sp, 0)) + 1
	return i


func _tree_sp_for(p: Vector2) -> int:
	var k: int = gen.ctl_index(p.x, p.y)
	var wet: float = gen.ctl_a[k * 4 + 2] / 255.0
	match gen.bid:
		1:
			return PALM
		2:
			return PALM if wet > 0.6 and _rng.randf() < 0.6 else (CYPRESS if _rng.randf() < 0.15 else OLIVE)
		3:
			return PALM if (gen.ctl_b[k * 4 + 2] > 60 or _rng.randf() < 0.25) else (CYPRESS if _rng.randf() < 0.15 else OLIVE)
		4:
			# marsh islands: tamarisk thickets, oaks on the drier knolls, few olives
			if species.has(FEATHER) and _rng.randf() < 0.5:
				return FEATHER
			return OAK if species.has(OAK) and _rng.randf() < 0.6 else OLIVE
		_:
			return CYPRESS if _rng.randf() < 0.18 else OLIVE


func _grove(center: Vector2, count: int, spread: float, min_d: float, forced_sp := -1) -> int:
	var n := 0
	for t in count * 6:
		if n >= count:
			break
		var a := _rng.randf() * TAU
		var d := sqrt(_rng.randf()) * spread
		var p := center + Vector2(cos(a), sin(a)) * d
		if not _ok(p, 0.4) or _near_items(p, min_d):
			continue
		var sp := forced_sp if forced_sp >= 0 else _tree_sp_for(p)
		var amount := 100.0 if sp == OLIVE else 120.0
		_add(sp, p, _rng.randf_range(0.85, 1.2), &"wood", amount, 0.9 if sp != PALM else 0.7, &"tree")
		n += 1
	return n


func _cluster(kind: StringName, center: Vector2, count: int, amount: float) -> int:
	var n := 0
	for t in count * 10:
		if n >= count:
			break
		var a := _rng.randf() * TAU
		var d := sqrt(_rng.randf()) * (5.0 + count * 1.6)
		var p := center + Vector2(cos(a), sin(a)) * d
		if not _ok(p, 0.45) or _near_items(p, 5.0 if kind == &"stone" else (4.4 if kind == &"gold" else 3.4)):
			continue
		# deposits sized to read from the RTS camera (radius = where workers stand)
		match kind:
			&"stone":
				_add(STONE, p, _rng.randf_range(0.8, 1.0), &"stone", amount, 2.0, &"rock")
			&"gold":
				_add(GOLD, p, _rng.randf_range(0.9, 1.12), &"gold", amount, 1.9, &"gold")
			_:
				_add(BERRY, p, _rng.randf_range(1.15, 1.4), &"food", amount, 1.3, &"berries")
		n += 1
	return n


func _find_spot(target: Vector2, need: float) -> Vector2:
	## Nearest point to `target` (spiral search) with a clear radius `need`.
	for ring in 14:
		var r := ring * 6.0
		var steps := maxi(1, ring * 6)
		for s in steps:
			var a := TAU * s / steps + ring
			var p := target + Vector2(cos(a), sin(a)) * r
			if _area_ok(p, need):
				return p
	return Vector2.INF


func _area_ok(p: Vector2, need: float) -> bool:
	for k in 7:
		var a := TAU * k / 7.0
		var q := p + (Vector2(cos(a), sin(a)) * need * 0.7 if k > 0 else Vector2.ZERO)
		if not _ok(q, 0.4):
			return false
	for s in gen.slots:
		var sp: Vector3 = s.pos
		if Vector2(sp.x, sp.z).distance_to(p) < 52.0 + need:
			return false
	return not _near_items(p, need * 0.6)


# -----------------------------------------------------------------------------
# fair start kits + contested resources
# -----------------------------------------------------------------------------
## angle 0 = towards the enemy; [kind, angle, dist, count, amount, clear radius]
const KIT := [
	[&"wood", 2.5, 98.0, 22, 0.0, 24.0],
	[&"wood", -2.2, 122.0, 20, 0.0, 24.0],
	[&"food", 0.9, 66.0, 8, 150.0, 10.0],
	[&"stone", 1.75, 92.0, 4, 400.0, 10.0],
	[&"gold", -1.45, 96.0, 4, 700.0, 10.0],
	[&"wood", 0.4, 150.0, 16, 0.0, 22.0],
	[&"stone", -2.85, 160.0, 3, 400.0, 10.0],
	[&"gold", 2.95, 165.0, 3, 700.0, 10.0],
]

## Expansion sites further out (same format; distances are for a 1.5 km map and scale with
## the map). Each site groups a few deposits ~30-50 m apart so one Mining Camp or Lumber Camp
## serves it: the reason to leave the castle and expand.
const EXPANSIONS := [
	# forward-left: rich mine (gold + stone), a grove and berries
	[&"gold", 0.85, 300.0, 6, 900.0, 12.0],
	[&"stone", 0.97, 300.0, 5, 600.0, 11.0],
	[&"wood", 0.69, 322.0, 22, 0.0, 24.0],
	[&"food", 0.9, 262.0, 6, 150.0, 9.0],
	# forward-right: quarry with some gold and a larger wood
	[&"stone", -0.9, 320.0, 6, 700.0, 12.0],
	[&"gold", -1.02, 318.0, 4, 900.0, 10.0],
	[&"wood", -0.74, 342.0, 26, 0.0, 26.0],
	# flanks: forests with food or gold, safer to hold than the forward sites
	[&"wood", 1.35, 205.0, 34, 0.0, 30.0],
	[&"food", 1.12, 196.0, 8, 150.0, 10.0],
	[&"wood", -1.35, 215.0, 30, 0.0, 28.0],
	[&"gold", -1.12, 205.0, 4, 800.0, 10.0],
]


func _start_kits() -> void:
	_place_kit(KIT, 1.0)
	_place_kit(EXPANSIONS, clampf(gen.size / 1536.0, 0.62, 1.3))


func _place_kit(table: Array, dist_scale: float) -> void:
	var a: Vector3 = gen.slots[0].pos
	var b: Vector3 = gen.slots[1].pos
	var to_b := Vector2(b.x - a.x, b.z - a.z).normalized()
	for e in table:
		var kind: StringName = e[0]
		var ang: float = e[1]
		var dist: float = e[2] * dist_scale
		var cnt: int = e[3]
		var amount: float = e[4]
		var need: float = e[5]
		# same relative spot for both sides (point symmetry); shift both until both fit
		var spots: Array = []
		for tries in 8:
			var ang2 := ang + (tries % 2 * 2 - 1) * 0.18 * ceilf(tries / 2.0)
			var pa := Vector2(a.x, a.z) + to_b.rotated(ang2) * dist
			var pb := Vector2(b.x, b.z) + (-to_b).rotated(ang2) * dist
			var qa := _find_spot(pa, need)
			var qb := _find_spot(pb, need)
			if qa != Vector2.INF and qb != Vector2.INF:
				spots = [qa, qb]
				break
		if spots.is_empty():
			push_warning("world: start kit %s at %.1f rad could not be placed" % [kind, ang])
			continue
		var got := []
		for q in spots:
			match kind:
				&"wood":
					got.append(_grove(q, cnt, need, 3.2))
				_:
					got.append(_cluster(kind, q, cnt, amount))
		# equalise: if one side got fewer, top up the other side's deficit nearby
		if got[0] != got[1]:
			var lo := 0 if got[0] < got[1] else 1
			var missing: int = absi(got[0] - got[1])
			var q2: Vector2 = spots[lo]
			for t in 3:
				if missing <= 0:
					break
				var more := _grove(q2, missing, need * 1.6, 3.0) if kind == &"wood" else _cluster(kind, q2, missing, amount)
				missing -= more


func _contested() -> void:
	## Rich gold and stone in the middle ground, point-symmetric about the centre.
	var a: Vector3 = gen.slots[0].pos
	var b: Vector3 = gen.slots[1].pos
	var axis := Vector2(b.x - a.x, b.z - a.z).normalized()
	var perp := Vector2(-axis.y, axis.x)
	var s := clampf(gen.size / 1536.0, 0.62, 1.3)
	var picks := [[&"gold", perp * 150.0 + axis * 30.0, 5, 800.0], [&"stone", perp * -240.0 + axis * 60.0, 5, 600.0],
		[&"wood", perp * 320.0 - axis * 40.0, 24, 0.0],
		# the richest gold sits near the centre line: worth fighting over
		[&"gold", perp * 70.0 * s, 6, 1000.0],
		[&"food", perp * -150.0 * s - axis * 60.0 * s, 8, 150.0],
		[&"stone", (perp * 380.0 + axis * 100.0) * s, 5, 700.0],
		[&"wood", (perp * -360.0 + axis * 120.0) * s, 30, 0.0]]
	if gen.size >= 1900.0:
		picks.append([&"gold", perp * -420.0 - axis * 80.0, 4, 800.0])
		picks.append([&"stone", perp * 520.0 - axis * 160.0, 5, 700.0])
	for e in picks:
		var off: Vector2 = e[1]
		for side in [1.0, -1.0]:
			var q := _find_spot(off * side, 14.0)
			if q == Vector2.INF:
				continue
			if e[0] == &"wood":
				_grove(q, e[2], 30.0, 3.4)
			else:
				_cluster(e[0], q, e[2], e[3])


# -----------------------------------------------------------------------------
# natural scatter
# -----------------------------------------------------------------------------
func _scatter() -> void:
	## Natural cover. Garrigue/terra-rossa patches follow the terrain shader's macro noise
	## (`_patches`), so dark shrub patches sit on the darker scrub ground; oak/pine maquis
	## woods climb the stony hills, tamarisk lines the water, olives fill the open ground and
	## stand in rows around villages. Base surroundings and the lane between the bases stay
	## open for building and battle.
	_macro_init()
	_village_orchards()
	var grove_n := FastNoiseLite.new()
	grove_n.seed = gen.seed + 1234
	grove_n.frequency = 0.006
	grove_n.fractal_octaves = 3
	var shrub_n := FastNoiseLite.new()
	shrub_n.seed = gen.seed + 4321
	shrub_n.frequency = 0.02
	var cell := 7.0 if quality >= 2 else 9.0
	var cnt := int(gen.size / cell)
	var tree_density: float = [0.55, 0.05, 0.6, 0.45, 0.35][gen.bid]
	var shrub_density: float = [0.6, 0.12, 0.7, 0.5, 0.35][gen.bid]
	var bases: Array = []
	for s in gen.slots:
		bases.append(Vector2(s.pos.x, s.pos.z))
	var la: Vector2 = bases[0]
	var lb: Vector2 = bases[1]
	var lab := lb - la
	for j in cnt:
		for i in cnt:
			var p := Vector2(-gen.half + (i + _rng.randf()) * cell, -gen.half + (j + _rng.randf()) * cell)
			var db := INF
			for bp in bases:
				db = minf(db, (bp as Vector2).distance_to(p))
			if db < 75.0:
				continue
			var k: int = gen.ctl_index(p.x, p.y)
			if gen.wmask[k] != 0:
				# marsh: half-drowned dead trees and snags standing in the shallows
				if gen.bid == 4 and gen.wmask[k] == 1 and _rng.randf() < 0.035 and species.has(DEADTREE) and not _near_items(p, 9.0):
					_add(DEADTREE, p, _rng.randf_range(0.7, 1.2))
				continue
			var road: int = gen.ctl_a[k * 4]
			if road > 40:
				continue
			var field: int = gen.ctl_a[k * 4 + 1]
			var wet: float = gen.ctl_a[k * 4 + 2] / 255.0
			var rock: float = gen.ctl_b[k * 4 + 1] / 255.0
			var fert: float = gen.ctl_b[k * 4 + 3] / 255.0
			var g := grove_n.get_noise_2d(p.x, p.y) * 0.5 + 0.5
			var slope := _slope_at(p)
			var pt := _patches(p, slope)
			var gar := pt.x * (1.0 - smoothstep(0.55, 0.85, wet))
			var ros := pt.y
			# open ground: around the bases (building) and along the lane between them (battle)
			var t := clampf((p - la).dot(lab) / lab.length_squared(), 0.0, 1.0)
			var lane_d := p.distance_to(la + lab * t)
			var lane := 1.0 - 0.6 * (1.0 - smoothstep(45.0, 120.0, lane_d)) * smoothstep(0.12, 0.25, t) * (1.0 - smoothstep(0.75, 0.88, t))
			var keep := smoothstep(75.0, 135.0, db) * lane
			var fld := 1.0 - float(field) / 255.0
			# reeds: clumps along wet river banks (not on sandy beaches)
			if has_reeds and wet > 0.9 and gen.ctl_b[k * 4 + 2] < 60 and _rng.randf() < (0.2 if gen.bid == 4 else 0.6):
				for t2 in 3:
					var q := p + Vector2(_rng.randf_range(-3.5, 3.5), _rng.randf_range(-3.5, 3.5))
					if _ok(q, 0.6) and not _near_items(q, 1.8):
						_add(REED, q, _rng.randf_range(0.75, 1.2))
			var r := _rng.randf()
			# trees: groves where the grove noise is high and the soil is decent, maquis woods
			# where garrigue meets the grove noise on the hills
			var tp := smoothstep(0.5, 0.78, g) * (0.25 + fert) * tree_density * (1.0 - rock)
			if gen.bid != 1:
				tp = maxf(tp, smoothstep(0.42, 0.72, g) * gar * tree_density * (0.6 + minf(slope * 3.0, 0.8)) * (1.0 - rock * 0.6))
			if gen.bid == 1:
				tp = smoothstep(0.55, 0.85, wet) * 0.9 + smoothstep(0.12, 0.3, wet) * (1.0 - smoothstep(0.4, 0.6, wet)) * 0.05
			elif gen.bid == 2:
				tp = maxf(tp, smoothstep(0.6, 0.9, wet) * 0.6)
			else:
				tp = maxf(tp, smoothstep(0.7, 0.92, wet) * 0.35)
			tp *= fld * minf(1.0, keep + 0.35)
			if r < tp * 0.55:
				if _ok(p, 0.42) and not _near_items(p, 3.8):
					var sp := _tree_ctx(p, wet, slope, rock, gar)
					var sc := _rng.randf_range(0.8, 1.25) * (0.8 if sp == FEATHER else 1.0)
					_add(sp, p, sc, &"wood", 100.0 if sp == OLIVE else 120.0, 0.9 if sp != PALM else 0.7, &"tree")
				continue
			# shrubs: dense in garrigue patches, a scatter elsewhere, few on red soil
			var sn := shrub_n.get_noise_2d(p.x, p.y) * 0.5 + 0.5
			var shp := (smoothstep(0.4, 0.8, sn) * 0.4 + gar * 1.0) * shrub_density * fld * keep * (1.0 - ros * 0.5)
			if r < tp * 0.55 + shp * 0.5:
				var n := 1 + int(gar * 1.3 * keep)
				for m in n:
					var q := p + Vector2(_rng.randf_range(-cell * 0.5, cell * 0.5), _rng.randf_range(-cell * 0.5, cell * 0.5))
					if _ok(q, 0.5) and not _near_items(q, 1.7):
						var dry := gen.bid == 1 or (wet < 0.35 and _rng.randf() < (0.55 - gar * 0.3))
						_add(DRYSHRUB if dry else SHRUB, q, _rng.randf_range(0.65, 1.45) * (1.0 + gar * 0.35))
				continue
			# rocks: boulders on stony ground and below scarps, pale bedrock outcrops on ridges
			var rp := (rock * 0.25 + gar * 0.03 + (0.05 if gen.bid == 1 else 0.012)) * minf(1.0, keep + 0.3)
			if r > 1.0 - rp:
				if _ok(p, 0.7, false) and not _near_items(p, 3.0):
					if rock > 0.3 and gen.bid != 1 and _rng.randf() < 0.45:
						_add(OUTCROP, p, _rng.randf_range(0.8, 1.9))
					else:
						_add(ROCK, p, _rng.randf_range(0.5, 1.8) * (1.4 if rock > 0.5 else 1.0))
				continue
			# the odd dead tree on dry open ground
			if r > 0.5 and r < 0.5 + 0.0016 * keep and wet < 0.4 and species.has(DEADTREE):
				if _ok(p, 0.35) and not _near_items(p, 5.0):
					_add(DEADTREE, p, _rng.randf_range(0.8, 1.15), &"wood", 60.0, 0.6, &"tree")
	_paint_aprons()


# -----------------------------------------------------------------------------
# multimesh blocks
# -----------------------------------------------------------------------------
func _xf(i: int) -> Transform3D:
	var s: float = it_scale[i]
	var sp: int = it_sp[i]
	var hard := sp == ROCK or sp == STONE or sp == GOLD or sp == OUTCROP
	var basis := Basis(Vector3.UP, it_rot[i]).scaled(Vector3(s, s * (1.0 if hard else _rng.randf_range(0.92, 1.1)), s))
	var p: Vector3 = it_pos[i]
	var sink := (0.25 if sp != STONE else 0.12) if hard else 0.05
	return Transform3D(basis, p - Vector3(0, sink * s, 0))


func _build_blocks() -> void:
	## One MultiMeshInstance3D per (species, LOD, mesh variant, block). LODs group
	## their own variants, so far LODs with fewer meshes also need fewer draw calls.
	var groups := {}
	# dev: --wveg 3,4 draws only those species (diagnostics / screenshots)
	var only := PackedInt32Array()
	if Game.args.has("wveg"):
		for s in Game.arg("wveg").split(","):
			only.append(int(s))
	var xfs: Array[Transform3D] = []
	xfs.resize(it_pos.size())
	for i in it_pos.size():
		it_block[i] = []
		if not only.is_empty() and not it_sp[i] in only:
			continue
		xfs[i] = _xf(i)
		var sp: int = it_sp[i]
		var lods: Array = species[sp].lods
		for li in lods.size():
			var bs := _block_size(lods[li].end)
			var bx := floori((it_pos[i].x + gen.half) / bs)
			var bz := floori((it_pos[i].z + gen.half) / bs)
			var mv: int = it_var[i] % (lods[li].m as Array).size()
			var key := "%d:%d:%d:%d:%d" % [sp, li, mv, bx, bz]
			if not groups.has(key):
				groups[key] = PackedInt32Array()
			it_block[i].append([key, groups[key].size()])
			groups[key].append(i)
	for key in groups:
		var items: PackedInt32Array = groups[key]
		var parts: PackedStringArray = key.split(":")
		var sp := int(parts[0])
		var li := int(parts[1])
		var mv := int(parts[2])
		var def: Dictionary = species[sp]
		var bs := _block_size(def.lods[li].end)
		var center := Vector3(-gen.half + (int(parts[3]) + 0.5) * bs, 0.0, -gen.half + (int(parts[4]) + 0.5) * bs)
		var begin: float = 0.0 if li == 0 else float(def.lods[li - 1].end)
		var shadow: bool = def.shadow and (li < 2 or quality >= 2)
		blocks[key] = _mm(def.lods[li].m[mv], items, xfs, center, begin, def.lods[li].end, shadow, bs * 0.7072 + 16.0)


func _block_size(lod_end: float) -> float:
	## Short-range LODs (heavy meshes) use small blocks so whole blocks of collapsed
	## instances are rarely submitted; long-range LODs use big blocks for few draw calls.
	if lod_end <= 130.0:
		return 64.0
	if lod_end <= 280.0:
		return 128.0
	return BLOCK


func _mm(mesh: Mesh, items: PackedInt32Array, xfs: Array[Transform3D], center: Vector3, begin: float, end: float, shadow: bool, reach: float) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = items.size()
	var buf := PackedFloat32Array()
	buf.resize(items.size() * 16)
	var o := 0
	for i in items:
		var xf: Transform3D = xfs[i]
		xf.origin -= center
		var b := xf.basis
		buf[o] = b.x.x; buf[o + 1] = b.y.x; buf[o + 2] = b.z.x; buf[o + 3] = xf.origin.x
		buf[o + 4] = b.x.y; buf[o + 5] = b.y.y; buf[o + 6] = b.z.y; buf[o + 7] = xf.origin.y
		buf[o + 8] = b.x.z; buf[o + 9] = b.y.z; buf[o + 10] = b.z.z; buf[o + 11] = xf.origin.z
		var tone := 0.88 + 0.24 * fposmod(sin(float(i) * 12.9898) * 43758.5453, 1.0)
		buf[o + 12] = tone; buf[o + 13] = tone; buf[o + 14] = tone * 0.98; buf[o + 15] = 1.0
		o += 16
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.position = center
	# the node range only culls whole blocks (half-diagonal + crown slack); the exact
	# per-instance switch is done in foliage.gdshader from `lod_range`
	mmi.visibility_range_begin = maxf(0.0, begin - reach)
	mmi.visibility_range_end = end + reach
	mmi.set_instance_shader_parameter(&"lod_range", Vector2(begin, end))
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.layers = 1 << 3   # render layer 4: vegetation
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mmi)
	return mmi


func _set_instance(i: int, xf: Transform3D, col := Color(-1, 0, 0)) -> void:
	for e in it_block[i]:
		var mmi: MultiMeshInstance3D = blocks.get(e[0])
		if mmi == null:
			continue
		var local := xf
		local.origin -= mmi.position
		mmi.multimesh.set_instance_transform(int(e[1]), local)
		if col.r >= 0.0:
			mmi.multimesh.set_instance_color(int(e[1]), col)


func _hide(i: int) -> void:
	if not it_alive[i]:
		return
	it_alive[i] = 0
	_set_instance(i, Transform3D(Basis().scaled(Vector3.ZERO), it_pos[i]))


# -----------------------------------------------------------------------------
# grass
# -----------------------------------------------------------------------------
func _make_grass() -> void:
	## GPU ground cover around the camera (no CPU cost): grass tussocks, summer forbs and
	## pebbles, each one MultiMesh of identity instances placed by grass.gdshader.
	clear_img = Image.create_empty(gen.m, gen.m, false, Image.FORMAT_L8)
	clear_tex = ImageTexture.create_from_image(clear_img)
	var q := quality
	var gg: int = [0, 100, 150, 180][q]
	if gg == 0:
		return
	# green season: a dense near sward and a coarser mid layer around it (both centred
	# on the camera's ground focus, so RTS views get grass where they look)
	var near_sp := 0.48
	grass = _cover("Grass", PM.grass_clump(gen.seed + 77, 22), gg, near_sp, 0, 1, 55.0)
	grass_mat = grass.multimesh.mesh.surface_get_material(0)
	grass_mat.set_shader_parameter("thin_range", Vector2(14.0, 46.0))
	var mg: int = [0, 110, 150, 170][q]
	# (sub-pixel from the default RTS height, where it cost ~1 ms GPU: shrinks away by 88 m)
	var mid := _cover("GrassMid", PM.grass_clump(gen.seed + 78, 12, true), mg, 1.05, 0, 1, 88.0)
	var mm_mat: ShaderMaterial = mid.multimesh.mesh.surface_get_material(0)
	_mid_inner = gg * near_sp * 0.5
	_mid_mat = mm_mat
	mm_mat.set_shader_parameter("inner", _mid_inner)
	mm_mat.set_shader_parameter("thin_range", Vector2(45.0, 190.0))
	mm_mat.set_shader_parameter("seed_offset", 517.3)
	mm_mat.set_shader_parameter("above_fade", Vector2(62.0, 86.0))
	var fg: int = [0, 50, 76, 90][q]
	if fg > 0:
		_cover("Forbs", PM.forbs(gen.seed + 79), fg, 1.15, 1, 8, 65.0)
	var sg: int = [0, 50, 70, 84][q]
	_cover("Pebbles", PM.pebbles(gen.seed + 80), sg, 1.0, 2, 4, 45.0)
	# reed beds and sedges on wet banks, mud and in the marsh shallows (dry cells exit early)
	if gen.bid != 1:
		var rg: int = [0, 60, 76, 88][q]
		var rm := _cover("Reeds", PM.reeds(gen.seed + 81, q < 2), rg, 1.3, 3, 4, 150.0)
		(rm.multimesh.mesh.surface_get_material(0) as ShaderMaterial).set_shader_parameter("water_level", gen.water_level)
		_reeds = rm
		_reed_r = rg * 1.3 * 0.5


var covers: Array = []   ## [MultiMeshInstance3D, max camera height above ground]
var _mid_mat: ShaderMaterial    ## mid grass layer: leaves a hole for the near layer while it shows
var _mid_inner := 0.0
var _mid_hole := true
var _reeds: MultiMeshInstance3D   ## reed layer: only drawn when wet ground is near the camera focus
var _reed_r := 0.0
var _reed_wet := true
var _reed_t := 0


func _cover(nm: String, mesh: Mesh, grid: int, spacing: float, mode: int, variants: int, max_h: float, dens := 1.0) -> MultiMeshInstance3D:
	var m := ShaderMaterial.new()
	m.shader = GRASS
	var r = world.render
	m.set_shader_parameter("heightmap", r.hm_tex)
	m.set_shader_parameter("ctl_a", r.ca_tex)
	m.set_shader_parameter("ctl_b", r.cb_tex)
	m.set_shader_parameter("macro_noise", r.ground.macro)
	m.set_shader_parameter("clear_mask", clear_tex)
	m.set_shader_parameter("map_half", gen.half)
	m.set_shader_parameter("hm_size", float(gen.n))
	m.set_shader_parameter("grid", grid)
	m.set_shader_parameter("spacing", spacing)
	m.set_shader_parameter("radius", grid * spacing * 0.5)
	m.set_shader_parameter("biome", gen.bid)
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("variants", variants)
	m.set_shader_parameter("seed_offset", float(mode) * 131.7)
	if dens != 1.0:
		m.set_shader_parameter("density_scale", dens)
	mesh.surface_set_material(0, m)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = grid * grid
	# a fresh MultiMesh buffer is all zeros (degenerate); the shader places instances itself
	var buf := PackedFloat32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0])
	while buf.size() < grid * grid * 12:
		buf.append_array(buf)   # doubling: a few copies instead of a per-instance loop
	buf.resize(grid * grid * 12)
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.name = nm
	mmi.multimesh = mm
	mmi.custom_aabb = AABB(Vector3(-1e5, -1e3, -1e5), Vector3(2e5, 2e3, 2e5))
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.layers = 1 << 3
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mmi)
	covers.append([mmi, max_h])
	return mmi


func set_quality(q: int) -> void:
	quality = q
	if grass:
		grass.visible = q > 0


func _process(_delta: float) -> void:
	if not covers.is_empty():
		# skip ground cover when the camera is high above the ground (RTS zoom)
		var cam := get_viewport().get_camera_3d()
		if cam:
			var p := cam.global_position
			var above: float = p.y - world.height(p.x, p.z)
			for c in covers:
				(c[0] as MultiMeshInstance3D).visible = quality > 0 and above < float(c[1])
			if _mid_mat and grass and grass.visible != _mid_hole:
				_mid_hole = grass.visible
				_mid_mat.set_shader_parameter("inner", _mid_inner if _mid_hole else 0.0)
			if _reeds:
				_reed_t -= 1
				if _reed_t <= 0:
					_reed_t = 12
					_reed_wet = _wet_near(cam, above)
				_reeds.visible = _reeds.visible and _reed_wet
	if _clear_dirty:
		_clear_dirty = false
		clear_tex.update(clear_img)


func _wet_near(cam: Camera3D, above: float) -> bool:
	## Any reed habitat (wet > 0.74) under the reed layer's grid? (same focus as grass.gdshader)
	var p := cam.global_position
	var fwd := -cam.global_basis.z
	var shift := Vector2(fwd.x, fwd.z) * (maxf(above, 0.0) / maxf(-fwd.y, 0.25))
	if shift.length() > _reed_r * 0.85:
		shift = shift.normalized() * _reed_r * 0.85
	var f := Vector2(p.x, p.z) + shift
	for j in range(-4, 5):
		for i in range(-4, 5):
			var q := f + Vector2(i, j) * (_reed_r / 4.0)
			if absf(q.x) >= gen.half or absf(q.y) >= gen.half:
				continue
			if gen.ctl_a[gen.ctl_index(q.x, q.y) * 4 + 2] > 188:
				return true
	return false


# -----------------------------------------------------------------------------
# world hooks
# -----------------------------------------------------------------------------
func _items_in(center: Vector3, radius: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	var c0 := Vector2i(floori((center.x - radius) / 32.0), floori((center.z - radius) / 32.0))
	var c1 := Vector2i(floori((center.x + radius) / 32.0), floori((center.z + radius) / 32.0))
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var arr = _grid.get(Vector2i(cx, cz))
			if arr == null:
				continue
			for i in arr:
				if it_alive[i]:
					var dx: float = it_pos[i].x - center.x
					var dz: float = it_pos[i].z - center.z
					if dx * dx + dz * dz <= radius * radius:
						out.append(i)
	return out


func clear_area(center: Vector3, radius: float) -> void:
	for i in _items_in(center, radius):
		var node: ResourceNode = it_node[i]
		if node and node.owner_faction >= 0:
			continue
		_hide(i)
		if node:
			node.alive = false
			node.amount = 0.0
			Game.resource_nodes.erase(node)
	# grass
	var r := radius + 1.0
	var a0 := clampi(int((center.x - r + gen.half) / gen.CTL), 0, gen.m - 1)
	var a1 := clampi(int((center.x + r + gen.half) / gen.CTL) + 1, 0, gen.m - 1)
	var b0 := clampi(int((center.z - r + gen.half) / gen.CTL), 0, gen.m - 1)
	var b1 := clampi(int((center.z + r + gen.half) / gen.CTL) + 1, 0, gen.m - 1)
	for b in range(b0, b1 + 1):
		for a in range(a0, a1 + 1):
			var x := -gen.half + a * gen.CTL - center.x
			var z := -gen.half + b * gen.CTL - center.z
			if x * x + z * z <= r * r:
				clear_img.set_pixel(a, b, Color(1, 1, 1))
	_clear_dirty = true


func burn_area(center: Vector3, radius: float) -> void:
	for i in _items_in(center, radius * 1.2):
		var sp: int = it_sp[i]
		if sp in [ROCK, STONE, GOLD, OUTCROP]:
			continue
		_set_instance(i, _xf_current(i), Color(0.13, 0.11, 0.1))
		if sp in [SHRUB, DRYSHRUB, REED] and _rng.randf() < 0.6:
			_hide(i)


## Wildfire burn mask (fx/wildfire.gd owns and updates the texture): R ash, G flames per 4 m
## cell from `origin` (world xz) over `extent` metres. Every ground-cover layer (grass,
## forbs, reeds; pebbles only darken) wilts, blackens and vanishes under it (grass.gdshader).
func set_fire_mask(tex: Texture2D, origin: Vector2, extent: float) -> void:
	for c in covers:
		var mmi := c[0] as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
			continue
		var m := mmi.multimesh.mesh.surface_get_material(0) as ShaderMaterial
		if m:
			m.set_shader_parameter("fire_mask", tex)
			m.set_shader_parameter("fire_origin", origin)
			m.set_shader_parameter("fire_extent", extent)


func _xf_current(i: int) -> Transform3D:
	var s: float = it_scale[i]
	var basis := Basis(Vector3.UP, it_rot[i]).scaled(Vector3(s, s, s))
	return Transform3D(basis, it_pos[i] - Vector3(0, 0.05 * s, 0))


func ground_changed(rect: Rect2) -> void:
	var c := Vector3(rect.get_center().x, 0, rect.get_center().y)
	for i in _items_in(c, rect.size.length() * 0.5):
		var p: Vector3 = it_pos[i]
		var y: float = gen.height_at(p.x, p.z)
		if absf(y - p.y) > 0.02:
			it_pos[i] = Vector3(p.x, y, p.z)
			_set_instance(i, _xf_current(i))
			if it_node[i]:
				it_node[i].pos = it_pos[i]


func node_depleted(node: ResourceNode) -> void:
	var i = _node_item.get(node.id)
	if i != null:
		_hide(i)


# -----------------------------------------------------------------------------
# extra species: Kermes oak / carob, Aleppo pine, tamarisk or acacia, limestone outcrops,
# dead trees; quarry meshes; macro-patch sampling shared with terrain.gdshader
# -----------------------------------------------------------------------------
var _lime_tex: Texture2D


func _limestone_tex() -> Texture2D:
	## Pale, desaturated rock detail texture (from the library cliff) for quarries and veins.
	if _lime_tex:
		return _lime_tex
	var path := "res://assets/ground/Cliff.png"
	if ResourceLoader.exists(path):
		var t := load(path) as Texture2D
		var img: Image = t.get_image() if t else null
		if img:
			img = img.duplicate() as Image
			if img.is_compressed():
				img.decompress()
			img.clear_mipmaps()
			img.convert(Image.FORMAT_RGBA8)
			img.resize(512, 512, Image.INTERPOLATE_BILINEAR)
			img.adjust_bcs(1.45, 0.9, 0.15)
			img.generate_mipmaps()
			_lime_tex = ImageTexture.create_from_image(img)
	return _lime_tex


func _quarry_mesh(v: int) -> Mesh:
	var m := PM.quarry(gen.seed + 450 + v * 17)
	var mat := _mat(Color.WHITE, 0.0, 1.0, false, Vector3.ZERO, _limestone_tex(), 0.0, 0.88, 0.0)
	mat.set_shader_parameter("specular", 0.3)
	return _with_mat(m, mat)


func _make_more_species() -> void:
	var lime := _limestone_tex()
	var bark := _mat(Color.WHITE, 0.02, 5.0, false)
	if gen.bid != 1:
		# Kermes oak and carob: the dark evergreen maquis trees of the Levantine hills
		var oak_tex := PM.leaf_texture(gen.seed + 21, Color(0.09, 0.14, 0.06), Color(0.27, 0.35, 0.15), 4.0, 2.6, 520, 128)
		var carob_tex := PM.leaf_texture(gen.seed + 22, Color(0.06, 0.12, 0.05), Color(0.22, 0.31, 0.12), 5.5, 3.4, 400, 128)
		var near: Array = []
		for v in 2:
			var m := PM.oak_cards(gen.seed + 700 + v, v == 1)
			m.surface_set_material(0, bark)
			m.surface_set_material(1, _card_mat(carob_tex if v == 1 else oak_tex, 0.02, 5.0, 0.25, 0.7 if v == 1 else 0.85))
			near.append(m)
		var far := _with_mat(PM.oak_far(gen.seed + 710), _blob_mat(oak_tex, Vector3(0, 3.3, 0), 5.0))
		species[OAK] = _lods([[near, 180.0], [[far], 2600.0]], true)
		# Aleppo pine: tall, open, lighter yellow-green crowns on rocky ground
		var pine_tex := PM.leaf_texture(gen.seed + 23, Color(0.13, 0.19, 0.08), Color(0.36, 0.43, 0.19), 6.5, 0.7, 520, 96)
		var pine_bark := _mat(Color.WHITE, 0.015, 10.0, false)
		var pnear: Array = []
		for v in 2:
			var m := PM.pine_cards(gen.seed + 720 + v)
			m.surface_set_material(0, pine_bark)
			m.surface_set_material(1, _card_mat(pine_tex, 0.015, 10.0, 0.3, 0.85))
			pnear.append(m)
		var pfar := _with_mat(PM.pine_far(gen.seed + 730), _blob_mat(pine_tex, Vector3(0.3, 8.0, 0.2), 10.0))
		species[PINE] = _lods([[pnear, 220.0], [[pfar], 2600.0]], true)
	# tamarisk along water (feathery grey-green), umbrella-thorn acacia in desert wadis
	var acacia := gen.bid == 1
	var ftex := PM.leaf_texture(gen.seed + 24, Color(0.2, 0.25, 0.18), Color(0.48, 0.53, 0.42), 5.0, 0.6, 600, 96) if not acacia \
		else PM.leaf_texture(gen.seed + 25, Color(0.16, 0.21, 0.08), Color(0.4, 0.45, 0.22), 2.6, 1.3, 600, 128)
	var fnear := PM.feather_tree_cards(gen.seed + 740, acacia)
	fnear.surface_set_material(0, bark)
	fnear.surface_set_material(1, _card_mat(ftex, 0.03, 4.0, 0.3, 0.9))
	var ffar := _with_mat(PM.feather_tree_far(gen.seed + 741, acacia), _blob_mat(ftex, Vector3(0, 3.6, 0), 4.0))
	species[FEATHER] = _lods([[[fnear], 150.0], [[ffar], 2600.0]], true)
	# limestone outcrops: flat pale bedrock slabs breaking through on the hills
	var oc: ArrayMesh = PM.outcrop(gen.seed + 760, 1.3, Color(0.9, 0.88, 0.83), 5)
	var arr := oc.surface_get_arrays(0)
	var vv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	for k in vv.size():
		vv[k] = Vector3(vv[k].x, vv[k].y * 0.5, vv[k].z)
	arr[Mesh.ARRAY_VERTEX] = vv
	var ocm := ArrayMesh.new()
	ocm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var oc_mat := _mat(Color.WHITE, 0.0, 1.0, false, Vector3.ZERO, lime, 0.0, 0.9, 0.0)
	oc_mat.set_shader_parameter("specular", 0.25)
	ocm.surface_set_material(0, oc_mat)
	species[OUTCROP] = _lods([[[ocm], 1200.0]], true)
	# dead trees (generated) near, a few bare limbs far
	var dead := _generated("tree", "DeadTree", 0.01, 5.0, true)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var dc := Color(0.42, 0.38, 0.34)
	PM._tube(st, Vector3(0, -0.2, 0), Vector3(0.2, 2.6, 0.1), 0.22, 0.12, dc, 4)
	for k in 3:
		var a := TAU * k / 3.0
		PM._tube(st, Vector3(0.15, 2.2, 0.05), Vector3(0.15 + cos(a) * 1.4, 4.2, 0.05 + sin(a) * 1.4), 0.1, 0.03, dc, 3)
	var dfar := _with_mat(PM._finish(st), _mat(Color.WHITE, 0.0, 5.0, false))
	species[DEADTREE] = _lods([[dead if not dead.is_empty() else [dfar], 140.0], [[dfar], 900.0]], true)


# --- macro patches (CPU replica of terrain.gdshader garrigue_w / rossa_w) ---------------
var _mac_data := PackedByteArray()


func _macro_init() -> void:
	var r = world.render
	if r == null or r.ground == null or r.ground.macro == null:
		return
	var img: Image = r.ground.macro.get_image()
	if img and img.get_width() == 256:
		_mac_data = img.get_data()   # level 0 comes first


func _mac2(x: float, z: float, period: float, off: Vector2, ch0: int, ch1: int) -> Vector2:
	## Bilinear, wrapping sample of two channels of the 256 px macro noise (uv = xz/period + off).
	var fx := (x / period + off.x) * 256.0 - 0.5
	var fy := (z / period + off.y) * 256.0 - 0.5
	var ix := floori(fx)
	var iy := floori(fy)
	var tx := fx - ix
	var ty := fy - iy
	var x0 := ix & 255
	var x1 := (x0 + 1) & 255
	var y0 := (iy & 255) * 1024
	var y1 := ((iy + 1) & 255) * 1024
	var d := _mac_data
	var a := y0 + x0 * 4
	var b := y0 + x1 * 4
	var c := y1 + x0 * 4
	var e := y1 + x1 * 4
	var v0 := lerpf(lerpf(d[a + ch0], d[b + ch0], tx), lerpf(d[c + ch0], d[e + ch0], tx), ty)
	var v1 := lerpf(lerpf(d[a + ch1], d[b + ch1], tx), lerpf(d[c + ch1], d[e + ch1], tx), ty)
	return Vector2(v0, v1) / 255.0


func _patches(p: Vector2, slope: float) -> Vector2:
	## (garrigue, terra rossa) weights at p, matching the terrain shader (minus its 63 m
	## detail octave, which only frays the edges).
	if _mac_data.is_empty():
		return Vector2.ZERO
	var m1 := _mac2(p.x, p.y, 2300.0, Vector2.ZERO, 2, 1)                 # b, g
	var m2 := _mac2(p.x, p.y, 410.0, Vector2(0.31, 0.17), 0, 1)          # r, g
	var gar := smoothstep(0.5, 0.64, m2.x * 0.55 + m1.x * 0.45 + slope * 0.7)
	var ros := smoothstep(0.54, 0.72, m2.y * 0.6 + m1.y * 0.4)
	return Vector2(gar, ros)


func _slope_at(p: Vector2) -> float:
	## 1 - normal.y from the 1 m height grid (2 m central differences, no interpolation).
	var n: int = gen.n
	var i := clampi(int(p.x + gen.half), 2, n - 3)
	var j := clampi(int(p.y + gen.half), 2, n - 3)
	var h: PackedFloat32Array = gen.h
	var dx: float = h[j * n + i - 2] - h[j * n + i + 2]
	var dz: float = h[(j - 2) * n + i] - h[(j + 2) * n + i]
	return 1.0 - 4.0 / sqrt(dx * dx + 16.0 + dz * dz)


func _tree_ctx(p: Vector2, wet: float, slope: float, rock: float, gar: float) -> int:
	## Tree species from the site: tamarisk by water, oak/pine maquis on stony hills and in
	## garrigue, olives/cypress/palms on the open, cultivable ground (`_tree_sp_for`).
	var hill := gar > 0.45 or slope > 0.14 or rock > 0.22
	if gen.bid == 1:
		return PALM if wet > 0.5 else FEATHER
	if wet > 0.72 and species.has(FEATHER) and _rng.randf() < 0.45:
		return FEATHER
	if hill and species.has(OAK):
		var r := _rng.randf()
		if r < (0.28 + rock * 0.6 if gen.bid != 2 else 0.12):
			return PINE
		if r < 0.88:
			return OAK
	return _tree_sp_for(p)


func _village_orchards() -> void:
	## Cultivated olive groves in rows on the flat ground around villages.
	if gen.bid == 1 or not species.has(OLIVE):
		return
	for v in gen.villages:
		var c: Vector2 = v.pos
		var vy: float = v.yaw
		var want := _rng.randi_range(2, 3)
		for t in 14:
			if want <= 0:
				break
			var a := _rng.randf() * TAU
			var d: float = float(v.r) + _rng.randf_range(35.0, 110.0)
			var oc := c + Vector2(cos(a), sin(a)) * d
			var sz := Vector2(_rng.randf_range(40.0, 72.0), _rng.randf_range(30.0, 50.0))
			var yaw := vy + (PI * 0.5 if _rng.randf() < 0.5 else 0.0) + _rng.randf_range(-0.1, 0.1)
			var ax := Vector2(cos(yaw), sin(yaw))
			var ay := Vector2(-ax.y, ax.x)
			var ok := true
			for s in gen.slots:
				if Vector2(s.pos.x, s.pos.z).distance_to(oc) < 220.0:
					ok = false
			if not ok or not _ok(oc, 0.2) or _near_items(oc, 10.0):
				continue
			var sp := _rng.randf_range(7.5, 9.0)
			var nx := int(sz.x / sp)
			var ny := int(sz.y / sp)
			var planted := 0
			for i in nx:
				for j in ny:
					var q := oc + ax * ((i - (nx - 1) * 0.5) * sp) + ay * ((j - (ny - 1) * 0.5) * sp)
					q += Vector2(_rng.randf_range(-0.6, 0.6), _rng.randf_range(-0.6, 0.6))
					var k: int = gen.ctl_index(q.x, q.y)
					if gen.ctl_a[k * 4 + 1] > 30 or not _ok(q, 0.25) or _near_items(q, 4.0):
						continue
					if _rng.randf() < 0.08:
						continue   # the odd missing tree
					_add(OLIVE, q, _rng.randf_range(0.82, 1.08), &"wood", 100.0, 0.9, &"tree")
					planted += 1
			if planted > 6:
				want -= 1


func _paint_aprons() -> void:
	## Quarry spoil (pale scree) around stone, dark trampled spoil around gold veins:
	## written into the control maps so the deposits read from the RTS camera.
	var m: int = gen.m
	var changed := false
	for i in it_pos.size():
		var sp: int = it_sp[i]
		if sp != STONE and sp != GOLD:
			continue
		var p: Vector3 = it_pos[i]
		var r: float = (5.5 if sp == STONE else 4.5) * it_scale[i]
		var a0 := clampi(int((p.x - r + gen.half) / gen.CTL), 0, m - 1)
		var a1 := clampi(int((p.x + r + gen.half) / gen.CTL) + 1, 0, m - 1)
		var b0 := clampi(int((p.z - r + gen.half) / gen.CTL), 0, m - 1)
		var b1 := clampi(int((p.z + r + gen.half) / gen.CTL) + 1, 0, m - 1)
		for b in range(b0, b1 + 1):
			for a in range(a0, a1 + 1):
				var x := -gen.half + a * gen.CTL - p.x
				var z := -gen.half + b * gen.CTL - p.z
				var d := sqrt(x * x + z * z) / r
				if d >= 1.0:
					continue
				var w := 1.0 - smoothstep(0.45, 1.0, d + sin(atan2(z, x) * 3.0 + p.x) * 0.12)
				var k := b * m + a
				if gen.wmask[k] != 0:
					continue
				# rock 0.42 = scree in the terrain shader, still `dry` ground for surface()
				gen.ctl_b[k * 4 + 1] = maxi(gen.ctl_b[k * 4 + 1], int(w * 107.0))
				if sp == GOLD:
					gen.ctl_a[k * 4 + 3] = maxi(gen.ctl_a[k * 4 + 3], int(w * 52.0))
				changed = true
	if changed and world.render:
		world.render.ctl_changed()
