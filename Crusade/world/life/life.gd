extends Node3D
## Villages (procedural flat-roofed Levantine houses, courtyards, props, fields, hearth
## smoke), civilians wandering between houses/fields/well, grazing herds (food nodes),
## bird flocks and vultures circling over places where many have died.

const Gen = preload("res://world/gen/terrain_gen.gd")
const PM = preload("res://world/veg/plant_meshes.gd")
const BIRD_SHADER = preload("res://world/shaders/bird.gdshader")
const MAX_CIVILIANS := 60

var world
var gen: Gen
var rng := RandomNumberGenerator.new()
var houses: Array = []          ## {pos: Vector3, size: Vector3, yaw, village}
var village_spots: Array = []   ## per village: {center: Vector3, points: Array[Vector3] (doors/well/fields)}
var fields: Array = []          ## {c: Vector2, size: Vector2, yaw}
var civilians: Array = []       ## {s: Soldier, village: int, next: float}
var herds: Array = []           ## {center: Vector3, animals: Array, kind}
var animals: Array = []         ## {node: ResourceNode, inst: Node3D, far: int, pos, target, yaw, herd, t, alive}
var _far_mm: MultiMeshInstance3D
var flocks: Array = []          ## {mm: MultiMeshInstance3D, pos: PackedVector3Array, vel: PackedVector3Array, center, kind}
var deaths := {}                ## Vector2i(64 m) -> count
var vulture_spots: Array = []   ## Vector3
var _started := false
var _anim_paths := {}
var _manifest = null


func plan(p_world) -> void:
	world = p_world
	gen = world.gen
	rng.seed = gen.seed * 104729 + 3
	for vi in gen.villages.size():
		_plan_village(vi, gen.villages[vi])


# =============================================================================
# villages
# =============================================================================
func _plan_village(vi: int, v: Dictionary) -> void:
	var c: Vector2 = v.pos
	var yaw: float = v.yaw
	var r: float = v.r
	var spot := {"center": Vector3(c.x, gen.height_at(c.x, c.y), c.y), "points": [], "kind": v.kind}
	var ax := Vector2(cos(yaw), sin(yaw))
	var ay := Vector2(-ax.y, ax.x)
	var want := rng.randi_range(9, 15)
	var placed := 0
	for t in 200:
		if placed >= want:
			break
		# houses cluster along two crossing lanes with a small square in the middle
		var lane := rng.randi() % 2
		var along := rng.randf_range(-r * 0.95, r * 0.95)
		var side := (1.0 if rng.randf() < 0.5 else -1.0) * rng.randf_range(6.5, 11.0)
		var p := c + (ax if lane == 0 else ay) * along + (ay if lane == 0 else ax) * side
		if p.distance_to(c) < 11.0:
			continue
		var sz := Vector3(rng.randf_range(5.0, 8.5), rng.randf_range(3.0, 4.4), rng.randf_range(4.5, 7.5))
		var hy := yaw + (0.0 if lane == 0 else PI * 0.5) + rng.randf_range(-0.06, 0.06)
		if not _house_fits(p, sz, hy):
			continue
		var base: float = _level_under(p, sz, hy)
		houses.append({"pos": Vector3(p.x, base, p.y), "size": sz, "yaw": hy, "village": vi,
			"upper": rng.randf() < 0.3, "court": rng.randf() < 0.45, "tone": rng.randf()})
		spot.points.append(Vector3(p.x, base, p.y) + Vector3((c - p).normalized().x, 0, (c - p).normalized().y) * (sz.z * 0.5 + 2.0))
		placed += 1
	spot.points.append(spot.center + Vector3(3, 0, 0))
	_plan_mill(vi, c, r)
	# fields around the village
	var nf := rng.randi_range(4, 7) if gen.bid != 1 else rng.randi_range(2, 4)
	for t in 60:
		if nf <= 0:
			break
		var a := rng.randf() * TAU
		var d := r + rng.randf_range(22.0, 85.0)
		var fc := c + Vector2(cos(a), sin(a)) * d
		var fs := Vector2(rng.randf_range(28.0, 55.0), rng.randf_range(18.0, 36.0))
		var fy := yaw + (PI * 0.5 if rng.randf() < 0.5 else 0.0) + rng.randf_range(-0.12, 0.12)
		if not _field_ok(fc, fs, fy):
			continue
		gen.paint_field(fc, fs, fy, 1.0)
		fields.append({"c": fc, "size": fs, "yaw": fy, "village": vi})
		spot.points.append(Vector3(fc.x, gen.height_at(fc.x, fc.y), fc.y))
		nf -= 1
	village_spots.append(spot)


func _plan_mill(vi: int, c: Vector2, r: float) -> void:
	## A watermill on the nearest river bank within ~90 m of the village (wheel over the water).
	var info = _gen_info("Watermill", true)   # any map with a flowing river
	if info == null or gen.bid == 1:
		return
	var sz := Vector3(7.1, 5.1, 9.2)
	var best := {}
	for ai in 36:
		var a := TAU * ai / 36.0
		var dir := Vector2(cos(a), sin(a))
		var d := r * 0.7
		while d < r + 90.0:
			var q := c + dir * d
			if world._wm(q.x, q.y) != 0:
				break
			d += 2.0
		if d >= r + 90.0 or d < r * 0.7 + 6.0:
			continue
		while d > 0.0 and world._wm(c.x + dir.x * (d - 0.5), c.y + dir.y * (d - 0.5)) != 0:
			d -= 0.5
		var e := c + dir * d
		if gen.coast_dist(e.x, e.y) < 25.0:
			continue   # sea, not a river
		if not best.is_empty() and d >= float(best.d):
			continue
		var p := e - dir * 4.2
		var yaw := atan2(-dir.y, dir.x)   # local +X faces the water
		if not _mill_fits(p, sz, yaw):
			continue
		best = {"d": d, "p": p, "yaw": yaw, "dir": dir}
	if best.is_empty():
		return
	var bp: Vector2 = best.p
	var bdir: Vector2 = best.dir
	# sit on the lower, water-side ground; the landward side is buried a little
	var y := INF
	for o in [Vector2.ZERO, bdir * 2.5, -bdir * 2.5]:
		var q: Vector2 = bp + o
		y = minf(y, gen.height_at(q.x, q.y))
	houses.append({"pos": Vector3(bp.x, y - 0.15, bp.y), "size": sz, "yaw": best.yaw, "village": vi,
		"upper": false, "court": false, "tone": 0.0, "asset": "Watermill"})
	if Game.flag("wnear"):
		print("WORLD mill village %d at %s yaw %.2f" % [vi, Vector3(bp.x, y, bp.y), best.yaw])


func _mill_fits(p: Vector2, sz: Vector3, yaw: float) -> bool:
	var b := Basis(Vector3.UP, yaw)
	for h in houses:
		if Vector2(h.pos.x, h.pos.z).distance_to(p) < (Vector2(sz.x, sz.z).length() + Vector2(h.size.x, h.size.z).length()) * 0.5 + 1.5:
			return false
	for sx in [-0.5, 0.0]:
		for sz2 in [-0.5, 0.0, 0.5]:
			var q: Vector3 = b * Vector3(sz.x * sx, 0, sz.z * sz2)
			var k: int = gen.ctl_index(p.x + q.x, p.y + q.z)
			if gen.wmask[k] != 0 or gen.ctl_a[k * 4] > 90:
				return false
	if world._bridge_at(p.x, p.y) >= 0:
		return false
	return world.slope(p.x, p.y) < 0.6


func _gen_info(name_: String, any_biome := false):
	## Manifest entry of a generated prop usable in this biome (null when absent).
	if _manifest == null:
		_manifest = {}
		var mp := "res://assets/generated/props/manifest.json"
		if FileAccess.file_exists(mp):
			var d = JSON.parse_string(FileAccess.get_file_as_string(mp))
			if d is Dictionary:
				_manifest = d
	var e = _manifest.get(name_)
	if not e is Dictionary:
		return null
	var biomes: Array = e.get("biomes", [])
	if not any_biome and not biomes.is_empty() and not String(gen.biome) in biomes:
		return null
	if not ResourceLoader.exists("res://assets/generated/props/" + String(e.get("file", ""))):
		return null
	return e


func _gen_scene(name_: String, any_biome := false) -> PackedScene:
	var e = _gen_info(name_, any_biome)
	return load("res://assets/generated/props/" + String(e.file)) if e != null else null


func _house_fits(p: Vector2, sz: Vector3, yaw: float) -> bool:
	var b := Basis(Vector3.UP, yaw)
	for h in houses:
		if Vector2(h.pos.x, h.pos.z).distance_to(p) < (Vector2(sz.x, sz.z).length() + Vector2(h.size.x, h.size.z).length()) * 0.5 + 1.5:
			return false
	for sx in [-0.5, 0.0, 0.5]:
		for sz2 in [-0.5, 0.0, 0.5]:
			var q: Vector3 = b * Vector3(sz.x * sx, 0, sz.z * sz2)
			var k: int = gen.ctl_index(p.x + q.x, p.y + q.z)
			if gen.wmask[k] != 0 or gen.ctl_a[k * 4] > 90:
				return false
	return world.slope(p.x, p.y) < 0.25


func _field_ok(c: Vector2, sz: Vector2, yaw: float) -> bool:
	if absf(c.x) > gen.half - sz.length() or absf(c.y) > gen.half - sz.length():
		return false
	var cs := cos(yaw)
	var sn := sin(yaw)
	for s in gen.slots:
		if Vector2(s.pos.x, s.pos.z).distance_to(c) < 200.0:
			return false
	for f in fields:
		if (f.c as Vector2).distance_to(c) < (sz.length() + (f.size as Vector2).length()) * 0.5 + 4.0:
			return false
	for i in 5:
		for j in 5:
			var lx := (i / 4.0 - 0.5) * sz.x
			var lz := (j / 4.0 - 0.5) * sz.y
			var x := c.x + lx * cs + lz * sn
			var z := c.y - lx * sn + lz * cs
			var k: int = gen.ctl_index(x, z)
			if gen.wmask[k] != 0 or gen.ctl_a[k * 4] > 100 or gen.ctl_b[k * 4 + 1] > 120:
				return false
			if world.slope(x, z) > 0.16:
				return false
	return true


func _level_under(p: Vector2, sz: Vector3, yaw: float) -> float:
	var hh: float = gen.height_at(p.x, p.y)
	var hx := sz.x * 0.5 + 0.8
	var hz := sz.z * 0.5 + 0.8
	var reach := Vector2(hx, hz).length() + 2.5
	var cs := cos(yaw)
	var sn := sin(yaw)
	for j in range(maxi(0, int(p.y + gen.half - reach)), mini(gen.n - 1, int(p.y + gen.half + reach) + 1) + 1):
		for i in range(maxi(0, int(p.x + gen.half - reach)), mini(gen.n - 1, int(p.x + gen.half + reach) + 1) + 1):
			var x := -gen.half + i - p.x
			var z := -gen.half + j - p.y
			var lx := x * cs - z * sn
			var lz := x * sn + z * cs
			var d := Vector2(maxf(absf(lx) - hx, 0.0), maxf(absf(lz) - hz, 0.0)).length()
			if d < 2.5:
				var k := j * gen.n + i
				gen.h[k] = lerpf(gen.h[k], hh, 1.0 - smoothstep(0.0, 2.5, d))
	return hh


## Village footprints block building placement (world.can_build).
func blocks(center: Vector3, size: Vector2, _yaw: float) -> bool:
	var rr := size.length() * 0.5
	for h in houses:
		var hr: float = Vector2(h.size.x, h.size.z).length() * 0.5 + 1.0
		if Vector2(h.pos.x - center.x, h.pos.z - center.z).length() < rr + hr:
			return true
	return false


func build() -> void:
	_build_houses()
	_build_props()
	await get_tree().process_frame
	_build_herds()
	_build_birds()


func _plaster_texture() -> ImageTexture:
	## Bright lime-plaster mottling around 1.0 so vertex colours keep their value.
	var nz := FastNoiseLite.new()
	nz.seed = gen.seed + 7
	nz.frequency = 0.05
	nz.fractal_octaves = 5
	var src := nz.get_seamless_image(256, 256, false, false, 0.2, true)
	src.convert(Image.FORMAT_L8)
	var d := src.get_data()
	var out := PackedByteArray()
	out.resize(d.size() * 3)
	for i in d.size():
		var v := 200 + (int(d[i]) - 128) * 45 / 128
		out[i * 3] = clampi(v + 6, 0, 255)
		out[i * 3 + 1] = clampi(v, 0, 255)
		out[i * 3 + 2] = clampi(v - 8, 0, 255)
	var img := Image.create_from_data(256, 256, false, Image.FORMAT_RGB8, out)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _box(st: SurfaceTool, xf: Transform3D, lo: Vector3, hi: Vector3, col: Color, top := true, bottom_shade := 0.8) -> void:
	var c := [Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, lo.y, hi.z), Vector3(lo.x, lo.y, hi.z),
		Vector3(lo.x, hi.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)]
	var faces := [[0, 1, 5, 4, Vector3(0, 0, -1)], [1, 2, 6, 5, Vector3(1, 0, 0)], [2, 3, 7, 6, Vector3(0, 0, 1)], [3, 0, 4, 7, Vector3(-1, 0, 0)]]
	if top:
		faces.append([4, 5, 6, 7, Vector3(0, 1, 0)])
	for f in faces:
		var nrm: Vector3 = xf.basis * (f[4] as Vector3)
		var q := [xf * (c[f[0]] as Vector3), xf * (c[f[1]] as Vector3), xf * (c[f[2]] as Vector3), xf * (c[f[3]] as Vector3)]
		var cols := [col * bottom_shade, col * bottom_shade, col, col] if f[4] != Vector3(0, 1, 0) else [col, col, col, col]
		for k in [0, 2, 1, 0, 3, 2]:
			st.set_color(cols[k])
			st.set_normal(nrm)
			st.set_uv(Vector2(q[k].x + q[k].z, q[k].y) * 0.25 if f[4] != Vector3(0, 1, 0) else Vector2(q[k].x, q[k].z) * 0.25)
			st.add_vertex(q[k])


func _build_houses() -> void:
	if houses.is_empty():
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var palette := [Color(1.0, 0.94, 0.82), Color(0.96, 0.88, 0.74), Color(0.9, 0.82, 0.7), Color(1.05, 1.0, 0.92), Color(0.86, 0.76, 0.62)]
	var body := StaticBody3D.new()
	body.name = "VillageBodies"
	body.collision_layer = 1 << 6
	body.collision_mask = 0
	add_child(body)
	# content-generated houses for this biome: [scene, native size]
	var pool: Array = []
	for nm in ["LevantHouse_A", "LevantHouse_B", "MudBrickHouse"]:
		var e = _gen_info(nm)
		if e != null:
			var sa: Array = e.get("size", [7.0, 5.1, 6.8])
			pool.append([load("res://assets/generated/props/" + String(e.file)), Vector3(sa[0], sa[1], sa[2])])
	for h in houses:
		var p: Vector3 = h.pos
		var sz: Vector3 = h.size
		var xf := Transform3D(Basis(Vector3.UP, h.yaw), p)
		if h.has("asset"):
			# a placed generated building at its native size (watermill)
			var ps: PackedScene = _gen_scene(String(h.asset), true)
			if ps:
				var an: Node3D = ps.instantiate()
				an.transform = xf
				add_child(an)
			var csa := CollisionShape3D.new()
			var boxa := BoxShape3D.new()
			boxa.size = sz
			csa.shape = boxa
			csa.transform = Transform3D(Basis(Vector3.UP, h.yaw), p + Vector3(0, sz.y * 0.5, 0))
			body.add_child(csa)
			continue
		if not pool.is_empty() and rng.randf() < 0.55:
			# content-generated house, scaled to the planned footprint
			var pick: Array = pool[rng.randi() % pool.size()]
			var ns: Vector3 = pick[1]
			var gh: Node3D = (pick[0] as PackedScene).instantiate()
			var sc := clampf(minf(sz.x / ns.x, sz.z / ns.z), 0.75, 1.2)
			gh.transform = Transform3D(Basis(Vector3.UP, h.yaw).scaled(Vector3(sc, sc, sc)), p - Vector3(0, 0.15, 0))
			add_child(gh)
			h.size = ns * sc
			var cs0 := CollisionShape3D.new()
			var box0 := BoxShape3D.new()
			box0.size = h.size
			cs0.shape = box0
			cs0.transform = Transform3D(Basis(Vector3.UP, h.yaw), p + Vector3(0, h.size.y * 0.5, 0))
			body.add_child(cs0)
			continue
		var col: Color = palette[int(float(h.tone) * palette.size()) % palette.size()]
		var hx := sz.x * 0.5
		var hz := sz.z * 0.5
		# walls (sunk 0.6 m into the ground), roof slab, parapet
		_box(st, xf, Vector3(-hx, -0.6, -hz), Vector3(hx, sz.y, hz), col, false)
		_box(st, xf, Vector3(-hx - 0.12, sz.y, -hz - 0.12), Vector3(hx + 0.12, sz.y + 0.18, hz + 0.12), col * 0.92)
		for e in [[Vector3(-hx - 0.12, 0, -hz - 0.12), Vector3(hx + 0.12, 0, -hz + 0.15)], [Vector3(-hx - 0.12, 0, hz - 0.15), Vector3(hx + 0.12, 0, hz + 0.12)],
				[Vector3(-hx - 0.12, 0, -hz), Vector3(-hx + 0.15, 0, hz)], [Vector3(hx - 0.15, 0, -hz), Vector3(hx + 0.12, 0, hz)]]:
			var a: Vector3 = e[0]
			var b: Vector3 = e[1]
			_box(st, xf, Vector3(a.x, sz.y + 0.18, a.z), Vector3(b.x, sz.y + 0.6, b.z), col * 0.95)
		# door + small windows (dark insets) on the front (-z) face
		var dark := Color(0.12, 0.1, 0.08)
		_box(st, xf, Vector3(-0.55, 0.0, -hz - 0.03), Vector3(0.55, 2.0, -hz + 0.02), dark)
		for wx in [-hx * 0.6, hx * 0.6]:
			_box(st, xf, Vector3(wx - 0.3, 1.6, -hz - 0.03), Vector3(wx + 0.3, 2.1, -hz + 0.02), dark)
		_box(st, xf, Vector3(-0.3, 1.7, hz - 0.02), Vector3(0.3, 2.2, hz + 0.03), dark)
		# wooden roof beams sticking out
		for bx in [-hx * 0.5, 0.0, hx * 0.5]:
			_box(st, xf, Vector3(bx - 0.08, sz.y - 0.35, -hz - 0.35), Vector3(bx + 0.08, sz.y - 0.2, -hz), Color(0.3, 0.22, 0.15))
		if h.upper:
			var ux := hx * 0.55
			var uz := hz * 0.6
			var ox := hx * 0.3
			_box(st, xf, Vector3(-ux + ox, sz.y, -uz), Vector3(ux + ox, sz.y + 2.6, uz), col * 1.02)
			_box(st, xf, Vector3(-ux + ox - 0.1, sz.y + 2.6, -uz - 0.1), Vector3(ux + ox + 0.1, sz.y + 2.8, uz + 0.1), col * 0.92)
			_box(st, xf, Vector3(ox - 0.3, sz.y + 0.9, -uz - 0.03), Vector3(ox + 0.3, sz.y + 1.6, -uz + 0.02), dark)
		if h.court:
			# low courtyard wall in front of the house
			var cz := hz + 5.0
			var wc := col * 0.9
			_box(st, xf, Vector3(-hx, -0.5, hz), Vector3(-hx + 0.4, 1.6, cz), wc)
			_box(st, xf, Vector3(hx - 0.4, -0.5, hz), Vector3(hx, 1.6, cz), wc)
			_box(st, xf, Vector3(-hx, -0.5, cz - 0.4), Vector3(-0.9, 1.6, cz), wc)
			_box(st, xf, Vector3(0.9, -0.5, cz - 0.4), Vector3(hx, 1.6, cz), wc)
		# collision
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(sz.x, sz.y + 0.6, sz.z)
		cs.shape = box
		cs.transform = Transform3D(Basis(Vector3.UP, h.yaw), p + Vector3(0, sz.y * 0.5, 0))
		body.add_child(cs)
	st.index()
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = _plaster_texture()
	mat.roughness = 0.92
	mat.uv1_scale = Vector3(1, 1, 1)
	var mi := MeshInstance3D.new()
	mi.name = "Villages"
	mi.mesh = mesh
	mi.material_override = mat
	add_child(mi)
	# hearth smoke from some houses
	for h in houses:
		if not h.has("asset") and h.size.y > 2.9 and rng.randf() < 0.3:
			_smoke(h.pos + Vector3(0, h.size.y + 0.8, 0))


func _smoke(p: Vector3) -> void:
	var ps := GPUParticles3D.new()
	ps.amount = 18
	ps.lifetime = 9.0
	ps.preprocess = 9.0
	ps.visibility_aabb = AABB(Vector3(-20, -2, -20), Vector3(40, 40, 40))
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 8.0
	pm.initial_velocity_min = 0.5
	pm.initial_velocity_max = 0.9
	pm.gravity = Vector3(0.25, 0.15, 0.1)
	pm.damping_min = 0.05
	pm.damping_max = 0.1
	pm.scale_min = 0.8
	pm.scale_max = 1.4
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0.4))
	sc.add_point(Vector2(1, 3.5))
	var sct := CurveTexture.new()
	sct.curve = sc
	pm.scale_curve = sct
	var grad := Gradient.new()
	grad.set_color(0, Color(0.55, 0.53, 0.5, 0.0))
	grad.set_color(1, Color(0.7, 0.7, 0.7, 0.0))
	grad.add_point(0.12, Color(0.45, 0.43, 0.4, 0.35))
	grad.add_point(0.6, Color(0.65, 0.64, 0.62, 0.18))
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	ps.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(1.6, 1.6)
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	var g2 := GradientTexture2D.new()
	var gg := Gradient.new()
	gg.set_color(0, Color(1, 1, 1, 1))
	gg.set_color(1, Color(1, 1, 1, 0))
	g2.gradient = gg
	g2.fill = GradientTexture2D.FILL_RADIAL
	g2.fill_from = Vector2(0.5, 0.5)
	g2.fill_to = Vector2(1.0, 0.5)
	g2.width = 64
	g2.height = 64
	m.albedo_texture = g2
	quad.material = m
	ps.draw_pass_1 = quad
	ps.position = p
	ps.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ps.visibility_range_end = 900.0
	add_child(ps)


func _props_scene(name_: String) -> PackedScene:
	var p := "res://assets/props/%s.glb" % name_
	return load(p) if ResourceLoader.exists(p) else null


func _build_props() -> void:
	var well := _gen_scene("VillageWell")
	if well == null:
		well = _props_scene("Well")
	var stall := _gen_scene("MarketStall")
	var opts := ["Wagon", "Hay", "Jars", "Trough", "Crates", "Barrels"]
	var scenes := {}
	for o in opts:
		scenes[o] = _props_scene(o)
	var tent := _props_scene("CaravanTent")
	for vi in village_spots.size():
		var sp: Dictionary = village_spots[vi]
		var c: Vector3 = sp.center
		if well:
			var w: Node3D = well.instantiate()
			w.position = Vector3(c.x, gen.height_at(c.x, c.z), c.z)
			add_child(w)
			w.rotation.y = rng.randf() * TAU
			houses.append({"pos": w.position, "size": Vector3(3.7, 2.3, 3.7), "yaw": 0.0, "village": vi, "upper": false, "court": false, "tone": 0.0})
		if stall:
			# market stalls around the square, awnings facing the well
			var ns := rng.randi_range(1, 3)
			var a0 := rng.randf() * TAU
			for k in 8:
				if ns <= 0:
					break
				var a := a0 + k * TAU / 8.0
				var q := Vector2(c.x, c.z) + Vector2(cos(a), sin(a)) * rng.randf_range(6.5, 8.5)
				if blocks(Vector3(q.x, 0, q.y), Vector2(4.2, 2.4), 0.0) or world._wm(q.x, q.y) != 0 or world.slope(q.x, q.y) > 0.3:
					continue
				var m: Node3D = stall.instantiate()
				m.position = Vector3(q.x, gen.height_at(q.x, q.y) - 0.05, q.y)
				m.rotation.y = -a + PI * 0.5
				add_child(m)
				houses.append({"pos": m.position, "size": Vector3(4.1, 2.7, 2.4), "yaw": m.rotation.y, "village": vi, "upper": false, "court": false, "tone": 0.0})
				ns -= 1
		for k in rng.randi_range(6, 10):
			var key: String = opts[rng.randi() % opts.size()]
			var ps: PackedScene = scenes[key]
			if ps == null:
				continue
			var a := rng.randf() * TAU
			var d := rng.randf_range(5.0, float(gen.villages[vi].r) * 0.8)
			var q := Vector2(c.x + cos(a) * d, c.z + sin(a) * d)
			if blocks(Vector3(q.x, 0, q.y), Vector2(3, 3), 0.0) or not world._wm(q.x, q.y) == 0:
				continue
			var n: Node3D = ps.instantiate()
			n.position = Vector3(q.x, gen.height_at(q.x, q.y), q.y)
			n.rotation.y = rng.randf() * TAU
			add_child(n)
		if (sp.kind == &"oasis" or rng.randf() < 0.35) and tent:
			for k in 2:
				var a := rng.randf() * TAU
				var q := Vector2(c.x, c.z) + Vector2(cos(a), sin(a)) * (float(gen.villages[vi].r) + 8.0)
				if world._wm(q.x, q.y) != 0 or blocks(Vector3(q.x, 0, q.y), Vector2(7, 7), 0.0):
					continue
				var t: Node3D = tent.instantiate()
				t.position = Vector3(q.x, gen.height_at(q.x, q.y), q.y)
				t.rotation.y = rng.randf() * TAU
				add_child(t)
				houses.append({"pos": t.position, "size": Vector3(6, 4, 6), "yaw": t.rotation.y, "village": vi, "upper": false, "court": false, "tone": 0.0})


# =============================================================================
# herds (food) — sheep/goats with idle/walk animation near, low-poly far
# =============================================================================
func _build_herds() -> void:
	var a: Vector3 = gen.slots[0].pos
	var b: Vector3 = gen.slots[1].pos
	var to_b := Vector2(b.x - a.x, b.z - a.z).normalized()
	# start herds and wild flocks further out: same relative spot for both sides
	# [angle (0 = towards the enemy), distance on a 1.5 km map, animals, kind]
	var s := clampf(gen.size / 1536.0, 0.62, 1.3)
	for e in [[0.25, 52.0, 6, &"Sheep"], [-1.0, 140.0, 6, &"Goat"], [1.25, 250.0, 7, &"Sheep"],
			[-1.25, 270.0, 7, &"Goat"]]:
		var dist: float = float(e[1]) * (1.0 if float(e[1]) < 100.0 else s)
		for side in 2:
			var base: Vector3 = gen.slots[side].pos
			var dir := to_b if side == 0 else -to_b
			var q: Vector2 = Vector2(base.x, base.z) + dir.rotated(float(e[0])) * dist
			q = _free_spot(q)
			if q != Vector2.INF:
				_herd(Vector3(q.x, 0, q.y), int(e[2]), &"Goat" if gen.bid == 1 else e[3])
	# village flocks (neutral food, tended by herders)
	for vi in village_spots.size():
		var c: Vector3 = village_spots[vi].center
		var ang := rng.randf() * TAU
		var q := _free_spot(Vector2(c.x, c.z) + Vector2(cos(ang), sin(ang)) * (float(gen.villages[vi].r) + 45.0))
		if q != Vector2.INF:
			_herd(Vector3(q.x, 0, q.y), rng.randi_range(5, 9), &"Goat" if gen.bid == 1 or rng.randf() < 0.5 else &"Sheep")


func _free_spot(q: Vector2) -> Vector2:
	for ring in 10:
		for s in maxi(1, ring * 6):
			var a := TAU * s / maxi(1, ring * 6)
			var p := q + Vector2(cos(a), sin(a)) * ring * 6.0
			if absf(p.x) < gen.half - 30.0 and absf(p.y) < gen.half - 30.0 and world._wm(p.x, p.y) == 0 \
					and world.slope(p.x, p.y) < 0.25 and not blocks(Vector3(p.x, 0, p.y), Vector2(8, 8), 0.0):
				return p
	return Vector2.INF


func _herd(center: Vector3, count: int, kind: StringName) -> void:
	var path := "res://assets/animals/%s.glb" % kind
	var ps: PackedScene = load(path) if ResourceLoader.exists(path) else null
	var herd := {"center": center, "kind": kind, "animals": []}
	for k in count:
		var a := rng.randf() * TAU
		var d := rng.randf_range(1.0, 6.0)
		var p := Vector3(center.x + cos(a) * d, 0, center.z + sin(a) * d)
		p.y = world.height(p.x, p.z)
		var node := ResourceNode.new()
		node.id = 600000 + animals.size()
		node.kind = &"food"
		node.source = &"sheep"
		node.pos = p
		node.radius = 0.8
		node.amount = 100.0
		node.max_amount = 100.0
		node.user["world"] = true
		Game.resource_nodes.append(node)
		var inst: Node3D = null
		if ps:
			inst = ps.instantiate()
			inst.position = p
			inst.rotation.y = rng.randf() * TAU
			add_child(inst)
			for mi in inst.find_children("*", "MeshInstance3D", true, false):
				(mi as MeshInstance3D).visibility_range_end = 220.0
			var ap: AnimationPlayer = inst.find_child("AnimationPlayer", true, false)
			if ap and ap.has_animation(&"Idle"):
				ap.play(&"Idle")
				ap.seek(rng.randf() * 2.0, true)
		var an := {"node": node, "inst": inst, "pos": p, "target": p, "yaw": rng.randf() * TAU, "herd": herds.size(),
			"t": rng.randf_range(1.0, 8.0), "alive": true, "moving": false}
		animals.append(an)
		herd.animals.append(an)
	herds.append(herd)


func _update_animals(dt: float) -> void:
	for an in animals:
		if not an.alive:
			continue
		an.t -= dt
		var p: Vector3 = an.pos
		if an.t <= 0.0:
			var h: Dictionary = herds[an.herd]
			var c: Vector3 = h.center
			var a := rng.randf() * TAU
			var tgt := Vector3(c.x + cos(a) * rng.randf_range(0.5, 7.0), 0, c.z + sin(a) * rng.randf_range(0.5, 7.0))
			an.target = tgt
			an.t = rng.randf_range(4.0, 14.0)
			an.moving = rng.randf() < 0.6
			_anim(an, &"Walk" if an.moving else &"Idle")
		if an.moving:
			var tg: Vector3 = an.target
			var d := Vector2(tg.x - p.x, tg.z - p.z)
			if d.length() < 0.3:
				an.moving = false
				_anim(an, &"Idle")
			else:
				var step := minf(d.length(), 0.6 * dt)
				var dir := d.normalized()
				p.x += dir.x * step
				p.z += dir.y * step
				p.y = world.height(p.x, p.z)
				an.yaw = lerp_angle(an.yaw, atan2(dir.x, dir.y), clampf(dt * 3.0, 0.0, 1.0))
				an.pos = p
				(an.node as ResourceNode).pos = p
				if an.inst:
					(an.inst as Node3D).position = p
					(an.inst as Node3D).rotation.y = an.yaw


func _anim(an: Dictionary, name_: StringName) -> void:
	if an.inst == null:
		return
	var ap: AnimationPlayer = (an.inst as Node3D).find_child("AnimationPlayer", true, false)
	if ap and ap.has_animation(name_) and ap.current_animation != name_:
		ap.play(name_, 0.3)


func node_depleted(node: ResourceNode) -> void:
	for an in animals:
		if an.node == node and an.alive:
			an.alive = false
			if an.inst:
				(an.inst as Node3D).queue_free()
				an.inst = null


# =============================================================================
# birds & vultures
# =============================================================================
func _bird_mesh(span: float, col: Color) -> ArrayMesh:
	## Body + two wing triangles; UV.x = wing position (0 body .. 1 tip) for the flap shader.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hs := span * 0.5
	var tris := [
		[Vector3(0, 0, 0.35 * span * 0.4), Vector3(-hs, 0, -0.05 * span), Vector3(0, 0, -0.15 * span)],
		[Vector3(0, 0, 0.35 * span * 0.4), Vector3(0, 0, -0.15 * span), Vector3(hs, 0, -0.05 * span)],
		[Vector3(0, 0.02, 0.3 * span), Vector3(-0.05 * span, 0, -0.35 * span), Vector3(0.05 * span, 0, -0.35 * span)],
	]
	for t in tris:
		for v in t:
			var pv: Vector3 = v
			st.set_color(col)
			st.set_uv(Vector2(absf(pv.x) / hs, 0))
			st.set_normal(Vector3.UP)
			st.add_vertex(pv)
	return st.commit()


func _build_birds() -> void:
	var nflocks := 3 if gen.bid != 1 else 1
	for f in nflocks:
		var c := Vector3(rng.randf_range(-gen.half * 0.7, gen.half * 0.7), 0, rng.randf_range(-gen.half * 0.7, gen.half * 0.7))
		c.y = world.height(c.x, c.z) + rng.randf_range(25.0, 45.0)
		_flock(c, rng.randi_range(14, 26), 0.35, Color(0.12, 0.1, 0.09), 6.0, &"small")


func _flock(center: Vector3, count: int, span: float, col: Color, speed: float, kind: StringName) -> Dictionary:
	var mat := ShaderMaterial.new()
	mat.shader = BIRD_SHADER
	mat.set_shader_parameter("flap_speed", 14.0 if kind == &"small" else 2.2)
	mat.set_shader_parameter("flap_amount", 0.6 if kind == &"small" else 0.18)
	var mesh := _bird_mesh(span, col)
	mesh.surface_set_material(0, mat)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = count
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.custom_aabb = AABB(Vector3(-3000, -500, -3000), Vector3(6000, 1500, 6000))
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mmi)
	var pos := PackedVector3Array()
	var vel := PackedVector3Array()
	for k in count:
		pos.append(center + Vector3(rng.randf_range(-8, 8), rng.randf_range(-3, 3), rng.randf_range(-8, 8)))
		vel.append(Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized() * speed)
		mm.set_instance_custom_data(k, Color(rng.randf(), 0, 0, 0))
	var fl := {"mm": mmi, "pos": pos, "vel": vel, "center": center, "kind": kind, "speed": speed, "t": 0.0, "goal": center}
	flocks.append(fl)
	return fl


func _update_flocks(dt: float) -> void:
	for fl in flocks:
		var pos: PackedVector3Array = fl.pos
		var vel: PackedVector3Array = fl.vel
		var n := pos.size()
		var spd: float = fl.speed
		fl.t -= dt
		if fl.kind == &"small" and fl.t <= 0.0:
			# wander to a new goal over open ground
			var g := Vector3(rng.randf_range(-gen.half * 0.8, gen.half * 0.8), 0, rng.randf_range(-gen.half * 0.8, gen.half * 0.8))
			g.y = world.height(g.x, g.z) + rng.randf_range(20.0, 50.0)
			fl.goal = g
			fl.t = rng.randf_range(20.0, 45.0)
		var center := Vector3.ZERO
		var avg_v := Vector3.ZERO
		for k in n:
			center += pos[k]
			avg_v += vel[k]
		center /= n
		avg_v /= n
		var goal: Vector3 = fl.goal
		for k in n:
			var p := pos[k]
			var v := vel[k]
			var acc := Vector3.ZERO
			if fl.kind == &"small":
				acc += (center - p) * 0.25 + (avg_v - v) * 0.6 + (goal - center).normalized() * 2.0
				for j in range(k + 1, mini(n, k + 4)):
					var d := p - pos[j]
					if d.length_squared() < 4.0:
						acc += d.normalized() * 4.0
			else:
				# vultures: circle the spot on thermals at different radii
				var to_c := Vector3(goal.x - p.x, 0, goal.z - p.z)
				var rad := 25.0 + float(k % 4) * 9.0
				var tang := Vector3(-to_c.z, 0, to_c.x).normalized()
				acc += tang * 2.0 + to_c.normalized() * (to_c.length() - rad) * 0.15
				acc.y = (goal.y + float(k % 3) * 8.0 - p.y) * 0.3
			var ground_y: float = world.height(p.x, p.z) + 12.0
			if p.y < ground_y:
				acc.y += (ground_y - p.y) * 2.0
			v += acc * dt
			var l := v.length()
			if l > 0.001:
				v = v / l * clampf(l, spd * 0.6, spd * 1.3)
			p += v * dt
			pos[k] = p
			vel[k] = v
			var fwd := v.normalized()
			var bank := clampf(acc.dot(fwd.cross(Vector3.UP)) * -0.08, -0.8, 0.8)
			var basis := Basis.looking_at(-fwd, Vector3.UP).rotated(fwd, bank) if absf(fwd.y) < 0.98 else Basis()
			(fl.mm as MultiMeshInstance3D).multimesh.set_instance_transform(k, Transform3D(basis, p))
		fl.pos = pos
		fl.vel = vel


func soldier_died(s: Soldier) -> void:
	if s == null:
		return
	var p: Vector3 = s.pos
	var c := Vector2i(floori(p.x / 64.0), floori(p.z / 64.0))
	deaths[c] = int(deaths.get(c, 0)) + 1
	if deaths[c] == 10 and vulture_spots.size() < 6:
		var spot := Vector3(c.x * 64.0 + 32.0, 0, c.y * 64.0 + 32.0)
		spot.y = world.height(spot.x, spot.z) + 55.0
		vulture_spots.append(spot)
		var start := spot + Vector3(rng.randf_range(-400, 400), 30, rng.randf_range(-400, 400))
		var fl := _flock(start, rng.randi_range(4, 7), 2.4, Color(0.09, 0.08, 0.07), 9.0, &"vulture")
		fl.goal = spot


# =============================================================================
# civilians
# =============================================================================
func start() -> void:
	if _started:
		return
	_started = true
	if Game.sim == null or village_spots.is_empty():
		return
	var per := clampi(MAX_CIVILIANS / maxi(1, village_spots.size()), 4, 16)
	for vi in village_spots.size():
		var sp: Dictionary = village_spots[vi]
		var pts: Array = sp.points
		for k in per:
			if civilians.size() >= MAX_CIVILIANS:
				break
			var p: Vector3 = pts[rng.randi() % pts.size()] + Vector3(rng.randf_range(-3, 3), 0, rng.randf_range(-3, 3))
			p.y = world.height(p.x, p.z)
			var muslim := rng.randf() < 0.55
			var type := &"Fellah" if muslim else &"Peasant"
			var model := (&"Grower" if rng.randf() < 0.5 else &"Weaver") if muslim else (&"Farmer" if rng.randf() < 0.5 else &"Villager")
			var s: Soldier = Game.sim.spawn_soldier(type, -1, p, rng.randf() * TAU, null, model)
			if s:
				civilians.append({"s": s, "village": vi, "next": rng.randf_range(2.0, 20.0)})


func _update_civilians(dt: float) -> void:
	for c in civilians:
		var s: Soldier = c.s
		if s == null or not is_instance_valid(s) or not s.alive:
			continue
		c.next -= dt
		if c.next > 0.0:
			continue
		c.next = rng.randf_range(15.0, 45.0)
		var pts: Array = village_spots[c.village].points
		var to: Vector3 = pts[rng.randi() % pts.size()] + Vector3(rng.randf_range(-4, 4), 0, rng.randf_range(-4, 4))
		# flee from nearby fighting: go to the village centre and stay
		Game.sim.move_soldier(s, world.ground(to), false)


func _process(delta: float) -> void:
	var dt := delta * Game.time_scale if not Game.paused else 0.0
	if dt <= 0.0:
		return
	_update_animals(dt)
	_update_flocks(dt)
	if _started:
		_update_civilians(dt)
