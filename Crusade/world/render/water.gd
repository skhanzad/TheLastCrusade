extends Node3D
## Rivers (ribbon meshes following the analytic river frames), the sea (coast biome),
## bridges (Bridge prop chained + stone piers) and ford stepping stones.

const SHADER = preload("res://world/shaders/water.gdshader")
const Gen = preload("res://world/gen/terrain_gen.gd")
const BRIDGE := "res://assets/props/Bridge.glb"
const STONE_TEX := "res://assets/ground/Cliff.png"
const PIECE := 160.0   ## ribbon chunk length (culling)

var world
var gen: Gen
var river_mat: ShaderMaterial
var sea_mat: ShaderMaterial
var wave_tex: ImageTexture
var foam_tex: ImageTexture


func build(p_world) -> void:
	name = "Water"
	world = p_world
	gen = world.gen
	_make_textures()
	river_mat = ShaderMaterial.new()
	river_mat.render_priority = -20   # before the atmosphere pass (mist over water)
	river_mat.shader = SHADER
	river_mat.set_shader_parameter("wave_normal", wave_tex)
	river_mat.set_shader_parameter("foam_tex", foam_tex)
	river_mat.set_shader_parameter("sea", false)
	match gen.bid:
		2:
			# a big silty river: green-brown body, faster current
			river_mat.set_shader_parameter("shallow_color", Color(0.3, 0.38, 0.28))
			river_mat.set_shader_parameter("deep_color", Color(0.07, 0.14, 0.11))
			river_mat.set_shader_parameter("murk_color", Color(0.36, 0.36, 0.26))
			river_mat.set_shader_parameter("clarity", 1.0)
			river_mat.set_shader_parameter("flow_speed", 1.1)
		_:
			# clear limestone stream: teal over a pale bed
			river_mat.set_shader_parameter("shallow_color", Color(0.24, 0.4, 0.36))
			river_mat.set_shader_parameter("deep_color", Color(0.04, 0.13, 0.15))
			river_mat.set_shader_parameter("clarity", 1.4)
	for ri in gen.rivers.size():
		var r: Dictionary = gen.rivers[ri]
		if r.wet:
			_river(ri, r)
	if gen.water_level > -500.0:
		_sea()
	_bridges()


func _process(_delta: float) -> void:
	## Push sky/sun colours for the Fresnel reflection and glint (the sky radiance map is
	## not readable from a spatial shader).
	var atm = world.atmosphere if world else null
	if atm == null or atm.sun == null:
		return
	var el: float = atm.sun_dir.y
	var day := smoothstep(-0.08, 0.12, el)
	var golden := (1.0 - smoothstep(0.03, 0.35, el)) * day
	var overcast: float = atm.get_meta("overcast", 0.0)
	var dusty := 1.0 if atm.weather == &"sandstorm" else (0.4 if atm.weather == &"haze" else 0.0)
	var zen := Color(0.13, 0.25, 0.5).lerp(Color(0.32, 0.3, 0.36), golden * 0.6)
	var hor := Color(0.46, 0.5, 0.56).lerp(Color(0.85, 0.58, 0.38), golden)
	var grey := Color(0.42, 0.44, 0.46)
	zen = zen.lerp(grey, overcast).lerp(Color(0.55, 0.45, 0.32), dusty * 0.6)
	hor = hor.lerp(grey * 1.1, overcast).lerp(Color(0.7, 0.55, 0.38), dusty * 0.6)
	var night := Color(0.006, 0.01, 0.022)
	zen = night.lerp(zen, day)
	hor = (night * 1.6).lerp(hor, day)
	var sc: Color = atm.sun.light_color * clampf(atm.sun.light_energy / 1.6, 0.0, 1.2) * (1.0 - overcast * 0.85)
	for m in [river_mat, sea_mat]:
		if m:
			m.set_shader_parameter("sky_zenith", Vector3(zen.r, zen.g, zen.b))
			m.set_shader_parameter("sky_horizon", Vector3(hor.r, hor.g, hor.b))
			m.set_shader_parameter("sun_color", Vector3(sc.r, sc.g, sc.b))


func _make_textures() -> void:
	var nz := FastNoiseLite.new()
	nz.seed = gen.seed + 4242
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.frequency = 0.04
	nz.fractal_octaves = 4
	var img := nz.get_seamless_image(256, 256, false, false, 0.15, true)
	img.convert(Image.FORMAT_RGBA8)
	img.bump_map_to_normal_map(5.0)
	img.generate_mipmaps()
	wave_tex = ImageTexture.create_from_image(img)
	var fz := FastNoiseLite.new()
	fz.seed = gen.seed + 99
	fz.noise_type = FastNoiseLite.TYPE_CELLULAR
	fz.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	fz.frequency = 0.03
	fz.fractal_octaves = 2
	var fi := fz.get_seamless_image(256, 256, false, false, 0.1, true)
	fi.convert(Image.FORMAT_L8)
	fi.generate_mipmaps()
	foam_tex = ImageTexture.create_from_image(fi)


func _river(ri: int, r: Dictionary) -> void:
	var lim: float = gen.half + gen.MARGIN - 30.0
	var u0: float = r.u0
	var u1: float = r.u1
	if r.trib:
		u1 -= 3.0
	var step := 3.0
	var cnt := int((u1 - u0) / step) + 1
	var across := [-1.0, -0.55, 0.0, 0.55, 1.0]
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var dist := 0.0
	var prev := Vector2.INF
	var rows := []   ## per row: inside map?
	for k in cnt:
		var lu := u0 + k * step
		var p: Vector2 = gen.river_point(ri, lu)
		var inside := absf(p.x) < lim and absf(p.y) < lim and gen.coast_dist(p.x, p.y) > -6.0
		var t: Vector2 = gen.river_tangent(r, lu)
		var side := Vector2(-t.y, t.x)
		var hw: float = gen.river_width(r, lu) + 2.5
		var y: float = gen.river_surface(r, lu)
		if prev != Vector2.INF:
			dist += p.distance_to(prev)
		prev = p
		for a in across:
			var q: Vector2 = p + side * hw * float(a)
			verts.append(Vector3(q.x, y, q.y))
			uvs.append(Vector2(a, dist))
		rows.append(inside)
	# split contiguous inside runs into pieces of ~PIECE metres
	var w := across.size()
	var k0 := 0
	while k0 < cnt - 1:
		if not rows[k0]:
			k0 += 1
			continue
		var k1 := k0
		while k1 < cnt - 1 and rows[k1 + 1] and (k1 - k0) * step < PIECE:
			k1 += 1
		if k1 > k0:
			_piece(verts, uvs, w, k0, k1)
		k0 = k1 if k1 > k0 else k0 + 1


func _piece(verts: PackedVector3Array, uvs: PackedVector2Array, w: int, k0: int, k1: int) -> void:
	var pv := PackedVector3Array()
	var pu := PackedVector2Array()
	var pn := PackedVector3Array()
	var idx := PackedInt32Array()
	var org: Vector3 = verts[k0 * w + w / 2]
	org.y = 0.0
	for k in range(k0, k1 + 1):
		for a in w:
			pv.append(verts[k * w + a] - org)
			pu.append(uvs[k * w + a])
			pn.append(Vector3.UP)
	var rows := k1 - k0 + 1
	for k in rows - 1:
		for a in w - 1:
			var i := k * w + a
			# side vector points left of the flow; order for upward (clockwise from above) faces
			var tri1 := [i, i + w, i + 1]
			var tri2 := [i + 1, i + w, i + w + 1]
			var e1 := pv[tri1[1]] - pv[tri1[0]]
			var e2 := pv[tri1[2]] - pv[tri1[0]]
			if e1.cross(e2).y > 0.0:
				tri1 = [i, i + 1, i + w]
				tri2 = [i + 1, i + w + 1, i + w]
			idx.append_array(tri1)
			idx.append_array(tri2)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = pv
	arr[Mesh.ARRAY_NORMAL] = pn
	arr[Mesh.ARRAY_TEX_UV] = pu
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = river_mat
	mi.position = org
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)


func _sea() -> void:
	sea_mat = ShaderMaterial.new()
	sea_mat.render_priority = -20   # before the atmosphere pass (mist over water)
	sea_mat.shader = SHADER
	sea_mat.set_shader_parameter("wave_normal", wave_tex)
	sea_mat.set_shader_parameter("foam_tex", foam_tex)
	sea_mat.set_shader_parameter("sea", true)
	if gen.bid == 4:
		# marsh: still, peat-stained water (tannin brown-olive), little visibility
		sea_mat.set_shader_parameter("marsh", true)
		var sz := FastNoiseLite.new()
		sz.seed = gen.seed + 777
		sz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		sz.frequency = 0.02
		sz.fractal_octaves = 4
		var si := sz.get_seamless_image(256, 256, false, false, 0.15, true)
		si.convert(Image.FORMAT_L8)
		si.generate_mipmaps()
		sea_mat.set_shader_parameter("scum_tex", ImageTexture.create_from_image(si))
		sea_mat.set_shader_parameter("shallow_color", Color(0.24, 0.22, 0.12))
		sea_mat.set_shader_parameter("deep_color", Color(0.05, 0.06, 0.03))
		sea_mat.set_shader_parameter("murk_color", Color(0.2, 0.2, 0.1))
		sea_mat.set_shader_parameter("clarity", 0.35)
		sea_mat.set_shader_parameter("wave_height", 0.0)
		sea_mat.set_shader_parameter("reflect_boost", 0.1)
		sea_mat.set_shader_parameter("foam_amount", 0.3)
	else:
		sea_mat.set_shader_parameter("shallow_color", Color(0.2, 0.5, 0.48))
		sea_mat.set_shader_parameter("deep_color", Color(0.03, 0.2, 0.3))
		sea_mat.set_shader_parameter("clarity", 3.5)
		sea_mat.set_shader_parameter("wave_height", 0.12)
		sea_mat.set_shader_parameter("reflect_boost", 0.06)
	# fine plane near the map, coarse ring outside
	var near := PlaneMesh.new()
	var ext: float = (gen.half + gen.MARGIN) * 2.0
	near.size = Vector2(ext, ext)
	near.subdivide_width = 220
	near.subdivide_depth = 220
	var mi := MeshInstance3D.new()
	mi.name = "Sea"
	mi.mesh = near
	mi.material_override = sea_mat
	mi.position = Vector3(0.0, gen.water_level, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	if gen.bid == 4:
		return   # marsh: no open sea beyond the map
	var far := PlaneMesh.new()
	far.size = Vector2(12000.0, 12000.0)
	var mf := MeshInstance3D.new()
	mf.name = "SeaFar"
	mf.mesh = far
	mf.material_override = sea_mat
	mf.position = Vector3(0.0, gen.water_level - 0.05, 0.0)
	mf.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mf)


func _stone_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	if ResourceLoader.exists(STONE_TEX):
		m.albedo_texture = load(STONE_TEX)
	m.albedo_color = Color(0.92, 0.88, 0.8)
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(0.35, 0.35, 0.35)
	m.roughness = 0.9
	return m


func _bridges() -> void:
	var ps: PackedScene = load(BRIDGE) if ResourceLoader.exists(BRIDGE) else null
	var stone := _stone_mat()
	for b in world.bridges:
		var c: Vector2 = b.c
		var d: Vector2 = b.d
		var length: float = b.hl * 2.0
		var width: float = b.hw * 2.0 - 1.0
		var deck: float = b.deck
		var yaw := atan2(d.x, d.y)
		var seg := maxi(1, int(ceil(length / 12.0)))
		var seg_len := length / seg
		var sx := width / 4.04
		var sz := seg_len / 10.14
		var sy := 1.25
		var root := Node3D.new()
		root.name = "Bridge"
		add_child(root)
		for s in seg:
			var along := -length * 0.5 + seg_len * (s + 0.5)
			var p := c + d * along
			if ps:
				var inst: Node3D = ps.instantiate()
				inst.transform = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(sx, sy, sz)), Vector3(p.x, deck - 0.35 * sy, p.y))
				root.add_child(inst)
			else:
				var deck_mi := MeshInstance3D.new()
				var bm := BoxMesh.new()
				bm.size = Vector3(width, 0.4, seg_len)
				deck_mi.mesh = bm
				deck_mi.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(p.x, deck - 0.2, p.y))
				root.add_child(deck_mi)
		# stone piers at segment joints (and abutments)
		for s in seg + 1:
			var along := -length * 0.5 + seg_len * s
			var p := c + d * along
			var bed: float = world.gen.height_at(p.x, p.y)
			var top := deck - 0.35 * sy - 0.05
			if top - bed < 0.3:
				continue
			var pier := MeshInstance3D.new()
			var bm := BoxMesh.new()
			var hgt := top - bed + 1.0
			bm.size = Vector3(width + 0.8, hgt, 1.4 if s % seg != 0 else 2.4)
			pier.mesh = bm
			pier.material_override = stone
			pier.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(p.x, bed - 1.0 + hgt * 0.5, p.y))
			root.add_child(pier)
		# collision: walkable deck on the terrain layer
		var body := StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(width, 0.5, length)
		cs.shape = box
		body.add_child(cs)
		body.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(c.x, deck - 0.25, c.y))
		root.add_child(body)
