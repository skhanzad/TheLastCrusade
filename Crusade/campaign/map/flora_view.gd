extends Node3D
## Forests, olive groves, palms, riparian thickets, shrubs, marsh reeds, drowned trees, acacias and
## rocks. Instances are generated offline (flora.res: one RGBAF texel per instance) and read by the
## vertex shader; this node only creates one near + one far MultiMesh per (32 km block, species),
## whose buffers are identity transforms (no per-instance CPU work).

const Data := preload("res://campaign/map/map_data.gd")
const SHADER := preload("res://campaign/map/shaders/cmap_flora.gdshader")
const NEAR_D := 42.0
const FAR_MAX := 430.0
## species: [sway, clear_in_fields, is_rock, size_mul]
const SPEC := {
	"oak": [0.25, 1.0, 0.0, 1.0], "pine": [0.2, 1.0, 0.0, 1.0], "cedar": [0.12, 1.0, 0.0, 1.0],
	"olive": [0.15, 0.0, 0.0, 1.0], "palm": [0.35, 0.0, 0.0, 1.0], "riparian": [0.3, 0.0, 0.0, 1.0],
	"shrub": [0.2, 1.0, 0.0, 1.0], "reed": [0.9, 0.0, 0.0, 1.0], "deadtree": [0.05, 0.0, 0.0, 1.0],
	"acacia": [0.15, 0.0, 0.0, 1.0], "rock": [0.0, 0.0, 1.0, 1.0], "cypress": [0.12, 0.0, 0.0, 1.0],
}

var data: Data
var flora_tex: ImageTexture
var mats: Array = []          ## per species: [near, far]
var far_mats: Array[ShaderMaterial] = []
var all_mats: Array[ShaderMaterial] = []
var _far_d := 300.0
var _rng := RandomNumberGenerator.new()


func build(d: Data, terrain: Node3D) -> void:
	data = d
	var img: Image = load(Data.DIR + "flora.res")
	if img == null:
		return
	flora_tex = ImageTexture.create_from_image(img)
	var species: Array = d.meta.species
	var meshes := []
	for i in species.size():
		var nm: String = species[i]
		_rng.seed = 1187 + i
		var near := _plant(nm, false)
		_rng.seed = 1187 + i
		var far := _plant(nm, true)
		meshes.append([near, far])
		var cfg: Array = SPEC.get(nm, [0.2, 0.0, 0.0, 1.0])
		var pair := []
		for lod in 2:
			var m := ShaderMaterial.new()
			m.shader = SHADER
			m.set_shader_parameter("flora_tex", flora_tex)
			m.set_shader_parameter("height_tex", terrain.tex_height)
			m.set_shader_parameter("settle_tex", terrain.tex_settle)
			m.set_shader_parameter("climate_tex", terrain.tex_climate)
			m.set_shader_parameter("tex_size", Vector2(d.w, d.h))
			m.set_shader_parameter("cell_km", d.cell)
			m.set_shader_parameter("vscale", Data.VSCALE)
			m.set_shader_parameter("settle_cell", terrain.settle_cell)
			m.set_shader_parameter("settle_size", Vector2(terrain.settle_img.get_width(), terrain.settle_img.get_height()))
			m.set_shader_parameter("lod", lod)
			m.set_shader_parameter("near_d", NEAR_D)
			m.set_shader_parameter("far_d", _far_d)
			m.set_shader_parameter("sway", cfg[0])
			m.set_shader_parameter("clear_in_fields", cfg[1])
			m.set_shader_parameter("is_rock", cfg[2])
			m.set_shader_parameter("size_mul", cfg[3])
			pair.append(m)
			all_mats.append(m)
			if lod == 1:
				far_mats.append(m)
		mats.append(pair)
	var maxc := 0
	for b in d.meta.flora_blocks:
		maxc = maxi(maxc, int(b[4]))
	var ident := PackedFloat32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0])
	while ident.size() < maxc * 12:
		ident.append_array(ident)
	var bk: float = d.meta.block_km
	for b in d.meta.flora_blocks:
		var sp := int(b[2])
		var start := int(b[3])
		var count := int(b[4])
		var lo := float(b[5]) * Data.VSCALE - 0.1
		var hi := float(b[6]) * Data.VSCALE + 0.6
		var aabb := AABB(Vector3(float(b[0]) * bk - 0.5, lo, float(b[1]) * bk - 0.5), Vector3(bk + 1.0, hi - lo, bk + 1.0))
		var buf := ident.slice(0, count * 12)
		for lod in 2:
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = meshes[sp][lod]
			mm.instance_count = count
			mm.buffer = buf
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			mi.material_override = mats[sp][lod]
			mi.custom_aabb = aabb
			mi.set_instance_shader_parameter("offset", start)
			mi.visibility_range_end = (NEAR_D if lod == 0 else FAR_MAX) + bk * 0.75
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if lod == 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)


func set_param(k: String, v: Variant) -> void:
	for m in all_mats:
		m.set_shader_parameter(k, v)


func update(_cam_pos: Vector3, dist: float) -> void:
	var fd := clampf(dist * 2.6 + 60.0, 120.0, FAR_MAX)
	if dist > 700.0:
		fd = 0.0
	if absf(fd - _far_d) > 4.0:
		_far_d = fd
		for m in far_mats:
			m.set_shader_parameter("far_d", fd)


# ------------------------------------------------------------------ procedural plant meshes (km)
func _plant(nm: String, far: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sub := 0 if far else 1
	match nm:
		"oak":
			_trunk(st, Vector3.ZERO, 0.13, 0.016, 0.009, far)
			for k in (2 if far else 4):
				var o := Vector3(_rng.randf_range(-0.05, 0.05), _rng.randf_range(0.15, 0.22), _rng.randf_range(-0.05, 0.05))
				_blob(st, o, Vector3(0.10, 0.085, 0.10) * _rng.randf_range(0.8, 1.1), Color(0.022, 0.05, 0.012), Color(0.07, 0.13, 0.03), sub, 0.22)
		"pine":
			_trunk(st, Vector3.ZERO, 0.2, 0.013, 0.007, far)
			_blob(st, Vector3(0.0, 0.23, 0.0), Vector3(0.12, 0.055, 0.12), Color(0.016, 0.045, 0.022), Color(0.05, 0.11, 0.045), sub, 0.25)
			if not far:
				_blob(st, Vector3(0.04, 0.27, -0.02), Vector3(0.08, 0.04, 0.08), Color(0.018, 0.05, 0.024), Color(0.055, 0.12, 0.05), sub, 0.25)
		"cedar":
			_trunk(st, Vector3.ZERO, 0.12, 0.018, 0.01, far)
			var tiers := 2 if far else 4
			for k in tiers:
				var t := float(k) / tiers
				_tier(st, 0.07 + t * 0.2, lerpf(0.17, 0.06, t), 0.05, Color(0.012, 0.04, 0.026), Color(0.045, 0.10, 0.06), 6 if far else 9)
		"cypress":
			_trunk(st, Vector3.ZERO, 0.04, 0.01, 0.008, far)
			_blob(st, Vector3(0.0, 0.17, 0.0), Vector3(0.035, 0.16, 0.035), Color(0.01, 0.03, 0.014), Color(0.035, 0.08, 0.03), sub, 0.12)
		"olive":
			_trunk(st, Vector3.ZERO, 0.06, 0.016, 0.011, far)
			_blob(st, Vector3(0.0, 0.095, 0.0), Vector3(0.10, 0.06, 0.10), Color(0.035, 0.05, 0.025), Color(0.085, 0.105, 0.06), sub, 0.3)
			if not far:
				_blob(st, Vector3(0.05, 0.11, 0.03), Vector3(0.06, 0.045, 0.06), Color(0.04, 0.055, 0.028), Color(0.09, 0.11, 0.065), sub, 0.3)
		"palm":
			_palm(st, far)
		"riparian":
			_trunk(st, Vector3.ZERO, 0.08, 0.012, 0.008, far)
			_blob(st, Vector3(0.0, 0.14, 0.0), Vector3(0.08, 0.10, 0.08), Color(0.03, 0.075, 0.016), Color(0.10, 0.19, 0.04), sub, 0.25)
			if not far:
				_blob(st, Vector3(0.06, 0.10, 0.02), Vector3(0.06, 0.07, 0.06), Color(0.03, 0.075, 0.016), Color(0.09, 0.18, 0.035), sub, 0.25)
		"shrub":
			_blob(st, Vector3(0.0, 0.025, 0.0), Vector3(0.06, 0.04, 0.06), Color(0.04, 0.06, 0.02), Color(0.11, 0.14, 0.05), sub, 0.35)
			if not far:
				_blob(st, Vector3(0.05, 0.02, 0.03), Vector3(0.04, 0.03, 0.04), Color(0.045, 0.065, 0.022), Color(0.13, 0.15, 0.06), 0, 0.35)
		"reed":
			_reeds(st, far)
		"deadtree":
			_deadtree(st, far)
		"acacia":
			_trunk(st, Vector3.ZERO, 0.09, 0.009, 0.006, far)
			_blob(st, Vector3(0.0, 0.11, 0.0), Vector3(0.11, 0.025, 0.11), Color(0.06, 0.075, 0.03), Color(0.15, 0.16, 0.07), sub, 0.25)
		"rock":
			_blob(st, Vector3(0.0, 0.01, 0.0), Vector3(0.07, 0.045, 0.06), Color(0.13, 0.12, 0.105), Color(0.27, 0.25, 0.22), sub, 0.45)
		_:
			_blob(st, Vector3(0.0, 0.1, 0.0), Vector3(0.08, 0.08, 0.08), Color(0.03, 0.06, 0.015), Color(0.07, 0.13, 0.03), sub, 0.2)
	st.index()
	st.generate_normals()
	return st.commit()


func _ico(sub: int) -> Array:
	var t := (1.0 + sqrt(5.0)) / 2.0
	var v: Array[Vector3] = []
	for p in [[-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t],
			[t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1]]:
		v.append(Vector3(p[0], p[1], p[2]).normalized())
	var f := [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6],
		[7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
	for _s in sub:
		var nf := []
		var mid := {}
		for tri in f:
			var m := []
			for e in 3:
				var a: int = tri[e]
				var b: int = tri[(e + 1) % 3]
				var key := Vector2i(mini(a, b), maxi(a, b))
				if not mid.has(key):
					v.append((v[a] + v[b]).normalized())
					mid[key] = v.size() - 1
				m.append(mid[key])
			nf.append([tri[0], m[0], m[2]])
			nf.append([tri[1], m[1], m[0]])
			nf.append([tri[2], m[2], m[1]])
			nf.append([m[0], m[1], m[2]])
		f = nf
	return [v, f]


func _blob(st: SurfaceTool, c: Vector3, r: Vector3, cb: Color, ct: Color, sub: int, disp: float) -> void:
	var ico := _ico(sub)
	var v: Array[Vector3] = ico[0]
	var pts: Array[Vector3] = []
	for d in v:
		var k := 1.0 + _rng.randf_range(-disp, disp) * 0.5
		pts.append(c + d * r * k)
	for tri in ico[1]:
		for i in [0, 2, 1]:
			var d: Vector3 = v[tri[i]]
			var t := clampf(d.y * 0.5 + 0.5, 0.0, 1.0)
			var col := cb.lerp(ct, t)
			col.a = lerpf(0.45, 1.0, t)
			st.set_color(col)
			st.add_vertex(pts[tri[i]])


func _trunk(st: SurfaceTool, base: Vector3, hgt: float, r0: float, r1: float, far: bool) -> void:
	var n := 3 if far else 6
	var bark0 := Color(0.06, 0.045, 0.03, 0.5)
	var bark1 := Color(0.11, 0.085, 0.06, 0.9)
	for i in n:
		var a0 := TAU * i / n
		var a1 := TAU * (i + 1) / n
		var p00 := base + Vector3(cos(a0) * r0, 0, sin(a0) * r0)
		var p10 := base + Vector3(cos(a1) * r0, 0, sin(a1) * r0)
		var p01 := base + Vector3(cos(a0) * r1, hgt, sin(a0) * r1)
		var p11 := base + Vector3(cos(a1) * r1, hgt, sin(a1) * r1)
		for q in [[p00, bark0], [p11, bark1], [p10, bark0], [p00, bark0], [p01, bark1], [p11, bark1]]:
			st.set_color(q[1])
			st.add_vertex(q[0])


func _tier(st: SurfaceTool, y: float, r: float, hgt: float, cb: Color, ct: Color, n: int) -> void:
	var apex := Vector3(0, y + hgt, 0)
	var ring: Array[Vector3] = []
	for i in n:
		var a := TAU * i / n + _rng.randf() * 0.3
		var rr := r * _rng.randf_range(0.85, 1.12)
		ring.append(Vector3(cos(a) * rr, y - _rng.randf_range(0.0, 0.015), sin(a) * rr))
	var cbot := cb
	cbot.a = 0.4
	var ctop := ct
	ctop.a = 1.0
	for i in n:
		var a := ring[i]
		var b := ring[(i + 1) % n]
		for q in [[apex, ctop], [b, cb], [a, cb]]:
			st.set_color(q[1])
			st.add_vertex(q[0])
		var under := Vector3(0, y + 0.005, 0)
		for q in [[under, cbot], [a, cbot], [b, cbot]]:
			st.set_color(q[1])
			st.add_vertex(q[0])


func _palm(st: SurfaceTool, far: bool) -> void:
	var segs := 3 if far else 6
	var top := Vector3.ZERO
	var lean := Vector3(_rng.randf_range(-0.03, 0.03), 0, _rng.randf_range(-0.03, 0.03))
	for k in segs:
		var y0 := 0.27 * k / segs
		var y1 := 0.27 * (k + 1) / segs
		var b := lean * pow(float(k) / segs, 2.0) + Vector3(0, y0, 0)
		var t := lean * pow(float(k + 1) / segs, 2.0)
		_trunk(st, b, y1 - y0, 0.010, 0.009, far)
		top = t + Vector3(0, y1, 0)
	var fronds := 5 if far else 9
	var green0 := Color(0.045, 0.09, 0.02, 0.6)
	var green1 := Color(0.13, 0.21, 0.05, 1.0)
	for i in fronds:
		var a := TAU * i / fronds + _rng.randf() * 0.4
		var dir := Vector3(cos(a), 0, sin(a))
		var side := Vector3(-dir.z, 0, dir.x) * 0.018
		var p0 := top
		var p1 := top + dir * 0.06 + Vector3(0, 0.025, 0)
		var p2 := top + dir * 0.12 + Vector3(0, -0.01, 0)
		var p3 := top + dir * 0.16 + Vector3(0, -0.06, 0)
		var strip := [[p0, 0.2], [p1, 1.0], [p2, 0.8], [p3, 0.1]]
		for k in 3:
			var a0: Vector3 = strip[k][0]
			var a1: Vector3 = strip[k + 1][0]
			var w0: float = strip[k][1]
			var w1: float = strip[k + 1][1]
			var quad := [a0 - side * w0, a0 + side * w0, a1 + side * w1, a1 - side * w1]
			for tri in [[0, 1, 2], [0, 2, 3], [0, 2, 1], [0, 3, 2]]:
				for j in tri:
					st.set_color(green0.lerp(green1, 0.3 + 0.7 * float(k) / 3.0))
					st.add_vertex(quad[j])


func _reeds(st: SurfaceTool, far: bool) -> void:
	var n := 5 if far else 14
	for i in n:
		var a := _rng.randf() * TAU
		var r := _rng.randf_range(0.0, 0.045)
		var b := Vector3(cos(a) * r, 0, sin(a) * r)
		var hgt := _rng.randf_range(0.05, 0.10)
		var lean := Vector3(_rng.randf_range(-0.02, 0.02), 0, _rng.randf_range(-0.02, 0.02))
		var side := Vector3(cos(a + 1.57), 0, sin(a + 1.57)) * 0.006
		var tip := b + lean + Vector3(0, hgt, 0)
		var c0 := Color(0.06, 0.08, 0.025, 0.5)
		var c1 := Color(0.30, 0.26, 0.11, 1.0) if _rng.randf() < 0.4 else Color(0.14, 0.19, 0.05, 1.0)
		for tri in [[b - side, b + side, tip], [b + side, b - side, tip]]:
			for j in 3:
				st.set_color(c1 if j == 2 else c0)
				st.add_vertex(tri[j])
		if not far and _rng.randf() < 0.35:
			_blob(st, tip, Vector3(0.008, 0.006, 0.008), Color(0.20, 0.15, 0.07), Color(0.34, 0.27, 0.13), 0, 0.2)


func _deadtree(st: SurfaceTool, far: bool) -> void:
	_trunk(st, Vector3.ZERO, 0.16, 0.012, 0.006, far)
	if far:
		return
	for i in 4:
		var a := TAU * i / 4.0 + _rng.randf() * 0.6
		var b := Vector3(0, _rng.randf_range(0.07, 0.13), 0)
		var dir := Vector3(cos(a), _rng.randf_range(0.4, 0.9), sin(a)).normalized()
		var tip := b + dir * _rng.randf_range(0.05, 0.08)
		var side := Vector3(-dir.z, 0, dir.x).normalized() * 0.004
		var c := Color(0.10, 0.09, 0.075, 0.8)
		for tri in [[b - side, b + side, tip], [b + side, b - side, tip]]:
			for j in 3:
				st.set_color(c)
				st.add_vertex(tri[j])
