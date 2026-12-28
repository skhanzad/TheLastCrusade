extends Node3D
## Gothic landmarks of a fought-over frontier (procedural set dressing; nav obstacles and
## collision for the bigger ones):
##  - a roofless Crusader chapel: lancet windows with mullion-and-oculus tracery, a west
##    front with a rose window, buttresses, a polygonal apse and a broken chancel arch, with
##    a churchyard (CrusaderGraves) beside it
##  - ruined watchtowers with arrow slits and a breached wall
##  - a neutral Roman / Byzantine colonnade (standing and fallen column drums)
##  - burnt farmsteads: roofless shells, charred beams, scorched ground and a smoke column
##  - battlefield remains: broken lances, Crusader heater shields and Ayyubid round shields
##    (plain or geometric: no script), torn banners, bones, a few skulls on stakes; crows
##  - wayside calvaries (stone crosses) and gibbets by the roads
## Faith rule: no mosques or Arabic religious text anywhere; the Christian ruins and the
## dead of both armies are the dressing. Built after vegetation (hides the plants it covers)
## and life (villages); keeps clear of the start areas, villages and resource sites.

const PM = preload("res://world/veg/plant_meshes.gd")
const BIRD_SHADER = preload("res://world/shaders/bird.gdshader")
const RUIN_SHADER = preload("res://world/shaders/ruin_stone.gdshader")

var world
var gen
var rng := RandomNumberGenerator.new()
var sites: Array = []        ## {pos: Vector3, r: float, kind: StringName}
var obstacles: Array = []    ## nav obstacles {pos: Vector3, size: Vector2, yaw: float}
var crows: Array = []        ## {mm, center, pos, vel, r}
var stone_mat: StandardMaterial3D   ## small carved stone (crosses, headstones, bones)
var ruin_mat: ShaderMaterial        ## ruin masonry (ruin_stone.gdshader)
var marble_mat: StandardMaterial3D
var wood_mat: StandardMaterial3D
var iron_mat: StandardMaterial3D
var paint_mat: StandardMaterial3D
var body: StaticBody3D
var _slots: Array = []
var _ground_y := 0.0   ## ground level of the site being built (ruin_stone.gdshader)


func build(p_world) -> void:
	world = p_world
	gen = world.gen
	rng.seed = gen.seed + 6661
	var t0 := Time.get_ticks_msec()
	_materials()
	body = StaticBody3D.new()
	body.name = "LandmarkBodies"
	body.collision_layer = 1 << 6
	body.collision_mask = 0
	add_child(body)
	for s in gen.slots:
		_slots.append(Vector2(s.pos.x, s.pos.z))
	var area := pow(gen.size / 1536.0, 2.0)
	_try(&"chapel", 1, 17.0)
	_try(&"tower", 1 + int(area > 1.3), 7.0)
	_try(&"colonnade", 1, 15.0)
	_try(&"farm", 1 if gen.bid == 1 else 2, 11.0)
	_try(&"battle", 2, 15.0)
	_roadside(&"calvary", 3 + int(area > 1.3))
	_roadside(&"gibbet", 2)
	var kinds := {}
	for s in sites:
		kinds[s.kind] = int(kinds.get(s.kind, 0)) + 1
	print("WORLD landmarks: %s, %d crow flocks, %d ms (build %s)" % [kinds, crows.size(), Time.get_ticks_msec() - t0, _ms])
	if Game.flag("wmarks"):
		for s in sites:
			print("WORLD landmark %s at %s" % [s.kind, (s.pos as Vector3).snapped(Vector3.ONE)])


# -----------------------------------------------------------------------------
# materials and mesh helpers
# -----------------------------------------------------------------------------
func _materials() -> void:
	# the pale, desaturated limestone detail the quarries use (vegetation.gd)
	var tex: Texture2D = world.vegetation._limestone_tex() if world.vegetation else null
	stone_mat = StandardMaterial3D.new()
	stone_mat.vertex_color_use_as_albedo = true
	stone_mat.albedo_texture = tex
	stone_mat.uv1_triplanar = true
	stone_mat.uv1_world_triplanar = true
	stone_mat.uv1_scale = Vector3(0.45, 0.45, 0.45)
	stone_mat.roughness = 0.93
	ruin_mat = ShaderMaterial.new()
	ruin_mat.shader = RUIN_SHADER
	ruin_mat.set_shader_parameter("detail_tex", tex)
	ruin_mat.set_shader_parameter("moss_amount", [1.0, 0.12, 1.15, 0.8, 1.5][clampi(gen.bid, 0, 4)])
	marble_mat = stone_mat.duplicate()
	marble_mat.albedo_color = Color(1.15, 1.12, 1.05)
	marble_mat.roughness = 0.75
	wood_mat = StandardMaterial3D.new()
	wood_mat.vertex_color_use_as_albedo = true
	wood_mat.roughness = 0.95
	iron_mat = StandardMaterial3D.new()
	iron_mat.vertex_color_use_as_albedo = true
	iron_mat.metallic = 0.6
	iron_mat.roughness = 0.62
	paint_mat = StandardMaterial3D.new()
	paint_mat.vertex_color_use_as_albedo = true
	paint_mat.roughness = 0.85
	paint_mat.cull_mode = BaseMaterial3D.CULL_DISABLED


class Buf:
	## Plain vertex arrays (much cheaper than SurfaceTool calls for thousands of blocks).
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var c := PackedColorArray()

	func quad(q: Array, nrm: Vector3, col: Color) -> void:
		## Two triangles, wound clockwise as seen from the side `nrm` points to (Godot front faces).
		var e: Vector3 = ((q[2] as Vector3) - (q[0] as Vector3)).cross((q[1] as Vector3) - (q[0] as Vector3))
		var order := [0, 1, 2, 0, 2, 3] if e.dot(nrm) > 0.0 else [0, 2, 1, 0, 3, 2]
		for k in order:
			v.append(q[k])
			n.append(nrm)
			c.append(col)

	func poly(pts: Array, nrm: Vector3, cols: Array) -> void:
		## Convex polygon (fan), wound for the side `nrm` points to; per-vertex colours.
		## Newell's normal, so repeated (collapsed) corners don't flip the winding.
		var nw := Vector3.ZERO
		var m := pts.size()
		for i in m:
			nw += (pts[i] as Vector3).cross(pts[(i + 1) % m] as Vector3)
		var keep := nw.dot(nrm) < 0.0
		for i in range(1, m - 1):
			var idx := [0, i, i + 1] if keep else [0, i + 1, i]
			for k in idx:
				v.append(pts[k])
				n.append(nrm)
				c.append(cols[k])

	func vert(p: Vector3, nrm: Vector3, col: Color) -> void:
		v.append(p)
		n.append(nrm)
		c.append(col)


func _st() -> Buf:
	return Buf.new()


func _commit(st: Buf, mat: Material, nm: String, shadow := true) -> void:
	if st.v.is_empty():
		return
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = st.v
	arr[Mesh.ARRAY_NORMAL] = st.n
	arr[Mesh.ARRAY_COLOR] = st.c
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 2600.0
	add_child(mi)
	if mat == ruin_mat:
		mi.set_instance_shader_parameter(&"ground_y", _ground_y)


func _quad(st: Buf, q: Array, n: Vector3, col: Color) -> void:
	st.quad(q, n, col)


func _box(st: Buf, xf: Transform3D, lo: Vector3, hi: Vector3, col: Color, shade_bottom := 0.85) -> void:
	var c := [Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, lo.y, hi.z), Vector3(lo.x, lo.y, hi.z),
		Vector3(lo.x, hi.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)]
	var faces := [[0, 1, 5, 4, Vector3(0, 0, -1)], [1, 2, 6, 5, Vector3(1, 0, 0)], [2, 3, 7, 6, Vector3(0, 0, 1)],
		[3, 0, 4, 7, Vector3(-1, 0, 0)], [4, 5, 6, 7, Vector3(0, 1, 0)]]
	for f in faces:
		var n: Vector3 = (xf.basis * (f[4] as Vector3)).normalized()
		var q := [xf * (c[f[0]] as Vector3), xf * (c[f[1]] as Vector3), xf * (c[f[2]] as Vector3), xf * (c[f[3]] as Vector3)]
		_quad(st, q, n, col * (shade_bottom if (f[4] as Vector3).y < -0.5 else 1.0))


func _beam(st: Buf, a: Vector3, b: Vector3, w: float, col: Color) -> void:
	## Square-section beam from a to b (world space).
	var d := b - a
	var l := d.length()
	if l < 0.001:
		return
	var y := d / l
	var x := y.cross(Vector3.UP if absf(y.y) < 0.95 else Vector3.RIGHT).normalized()
	var z := x.cross(y).normalized()
	_box(st, Transform3D(Basis(x, y, z), a), Vector3(-w * 0.5, 0, -w * 0.5), Vector3(w * 0.5, l, w * 0.5), col)


func _cyl(st: Buf, xf: Transform3D, r: float, h: float, col: Color, sides := 12, r_top := -1.0) -> void:
	var rt := r if r_top < 0.0 else r_top
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var p0 := Vector3(cos(a0), 0, sin(a0))
		var p1 := Vector3(cos(a1), 0, sin(a1))
		var q := [xf * (p0 * r), xf * (p1 * r), xf * (p1 * rt + Vector3(0, h, 0)), xf * (p0 * rt + Vector3(0, h, 0))]
		var n := (xf.basis * (p0 + p1).normalized()).normalized()
		_quad(st, q, n, col)
		var tq := [xf * Vector3(0, h, 0), xf * (p0 * rt + Vector3(0, h, 0)), xf * (p1 * rt + Vector3(0, h, 0)), xf * Vector3(0, h, 0)]
		_quad(st, tq, (xf.basis * Vector3.UP).normalized(), col * 1.05)


func _stone_col(v: float, soot := 0.0) -> Color:
	## Weathered limestone: pale to grey blocks, damp and dark at the foot, soot-blackened tops.
	var c := Color(0.74, 0.71, 0.64).lerp(Color(0.6, 0.6, 0.58), rng.randf() * 0.5)
	c *= rng.randf_range(0.93, 1.04)
	c *= lerpf(0.62, 1.0, smoothstep(0.0, 1.6, v))
	if soot > 0.0:
		c = c.lerp(Color(0.12, 0.11, 0.1), soot * smoothstep(0.5, 3.0, v) * rng.randf_range(0.6, 1.0))
	c.a = 1.0
	return c


func _vcol(base: Color, v: float, soot: float, a: float) -> Color:
	## Per-vertex wall tone: damp and dark at the foot, soot-blackened higher up.
	var c := base * lerpf(0.62, 1.0, smoothstep(0.0, 1.6, v))
	if soot > 0.0:
		c = c.lerp(Color(0.12, 0.11, 0.1), soot * smoothstep(0.5, 3.0, v) * 0.85)
	c.a = a
	return c


func _one(c: Color) -> Color:
	## A single dressed stone (ruin_stone.gdshader draws no joints on it).
	c.a = 0.5
	return c


# -----------------------------------------------------------------------------
# masonry walls with Gothic openings
# -----------------------------------------------------------------------------
func _profile(n: int, h: float, keep := 0.75, jag := 1.0) -> PackedFloat32Array:
	## Ruined wall top (n samples along the wall): standing near `h` with up to two collapsed
	## stretches whose break lines slope at their own angles, a slow undulation and losses.
	var out := PackedFloat32Array()
	out.resize(n)
	var dips: Array = []
	for k in rng.randi_range(1 if n >= 10 else 0, 2):
		var hw := rng.randf_range(1.2, maxf(1.5, n * 0.25))
		dips.append([rng.randf() * n, hw, rng.randf_range(h * (1.0 - keep), h * 0.85),
			rng.randf_range(0.25, 0.95) * hw, rng.randf_range(0.25, 0.95) * hw])
	var f1 := rng.randf_range(0.25, 0.5)
	var p1 := rng.randf() * TAU
	for i in n:
		var v := h
		for d in dips:
			# trapezoid: a broken floor between two slanted break lines
			var x := float(i) - float(d[0])
			var sl: float = d[3] if x < 0.0 else d[4]
			var t := clampf((float(d[1]) - absf(x)) / sl, 0.0, 1.0)
			v = minf(v, h - float(d[2]) * t)
		v += (sin(i * f1 + p1) * 0.35 - 0.15) * jag + rng.randf_range(-0.45, 0.12) * jag
		out[i] = maxf(0.9, v)
	return out


func _op_half(o: Dictionary) -> float:
	return float(o.r) if o.has("r") else float(o.w) * 0.5


func _op_iv(o: Dictionary, u: float) -> Vector2:
	## Vertical extent of an opening at u: round (rose window) or a two-centred lancet (arcs
	## of radius = span struck from the opposite springing points: an equilateral arch).
	var du := absf(u - float(o.u))
	if o.has("r"):
		var r: float = o.r
		var s := sqrt(maxf(0.0, r * r - du * du))
		return Vector2(float(o.cy) - s, float(o.cy) + s)
	var w: float = o.w
	var e := minf(du, w * 0.5) + w * 0.5
	return Vector2(float(o.sill), float(o.spring) + sqrt(maxf(0.0, w * w - e * e)))


func _pieces(u: float, h: float, act: Array, base: float) -> Array:
	## Solid spans of a wall at u, bottom to top, between the openings of this strip and
	## clipped by the broken top h: Vector3(lo, hi, 1 if hi is the broken top).
	var out: Array = []
	var lo := base
	for o in act:
		var iv := _op_iv(o, u)
		var a := minf(lo, h)
		out.append(Vector3(a, maxf(a, minf(iv.x, h)), 1.0 if iv.x >= h else 0.0))
		lo = maxf(lo, iv.y)
	var a2 := minf(lo, h)
	out.append(Vector3(a2, h, 1.0))
	return out


static func _isub(a: Array, b: Array) -> Array:
	## Parts of the spans `a` not covered by the spans `b` (z: still ends at the broken top).
	var out: Array = []
	for s in a:
		var parts: Array = [Vector2(s.x, s.y)]
		for t in b:
			if t.y - t.x < 0.002:
				continue
			var nxt: Array = []
			for p in parts:
				if t.y <= p.x or t.x >= p.y:
					nxt.append(p)
					continue
				if t.x > p.x:
					nxt.append(Vector2(p.x, t.x))
				if t.y < p.y:
					nxt.append(Vector2(t.y, p.y))
			parts = nxt
		for p in parts:
			if p.y - p.x > 0.004:
				out.append(Vector3(p.x, p.y, s.z if absf(p.y - s.y) < 0.001 else 0.0))
	return out


func _h_at(cu: PackedFloat32Array, hs: PackedFloat32Array, u: float) -> float:
	var i := clampi(cu.bsearch(u) - 1, 0, cu.size() - 2)
	var t := clampf((u - cu[i]) / maxf(cu[i + 1] - cu[i], 1e-4), 0.0, 1.0)
	return lerpf(hs[i], hs[i + 1], t)


func _wq(st: Buf, xf: Transform3D, q: Array, n: Vector3, wc: Color, soot: float, a: float) -> void:
	## Wall-local polygon (x along, y up, z across) -> world, tone per vertex by height.
	var pts := []
	var cols := []
	for p in q:
		pts.append(xf * (p as Vector3))
		cols.append(_vcol(wc, (p as Vector3).y, soot, a))
	st.poly(pts, (xf.basis * n).normalized(), cols)


func _wall(st: Buf, xf: Transform3D, length: float, thick: float, top: PackedFloat32Array, ops: Array, soot := 0.0, base := -0.6, piles := true) -> void:
	## Ruined masonry wall along local +x from 0 to `length`, centred on z = 0. Built from thin
	## vertical strips (packed across the openings), so the broken top is an organic line of
	## slanted breaks with chipped, bevelled arrises and the lancets are true two-centred
	## arches; courses, joints, moss and ivy come from ruin_stone.gdshader. Loose stones sit
	## on the break, hood moulds and tracery survive where the wall stands to the arch, and
	## rubble heaps gather at the foot where the wall has fallen.
	var n := top.size()
	var hw := thick * 0.5
	var us: Array = []
	var segs := maxi(2, int(ceil(length / 0.3)))
	for i in segs + 1:
		us.append(length * i / segs)
	for o in ops:
		var oh := _op_half(o)
		var m := 18 if o.has("r") else (6 if oh < 0.3 else 12)
		for j in m + 1:
			var uu := float(o.u) - oh * cos(PI * j / m)
			if uu > 0.0 and uu < length:
				us.append(uu)
	us.sort()
	var cu := PackedFloat32Array()
	for uu in us:
		if cu.is_empty() or float(uu) - cu[cu.size() - 1] > 0.015:
			cu.append(uu)
	cu[cu.size() - 1] = length
	# broken top at each strip edge: the control line, chipped, the odd lost block corner
	var hs := PackedFloat32Array()
	var bv := PackedFloat32Array()
	hs.resize(cu.size())
	bv.resize(cu.size())
	var hmax := 0.0
	for i in cu.size():
		var x := clampf(cu[i] / length * n - 0.5, 0.0, n - 1.0)
		var i0 := int(x)
		var i1 := mini(i0 + 1, n - 1)
		var hv := lerpf(top[i0], top[i1], x - i0) - rng.randf() * 0.12
		if rng.randf() < 0.12:
			hv -= rng.randf_range(0.15, 0.45)   # a lost block
		hs[i] = maxf(hv, 0.45)
		bv[i] = rng.randf_range(0.04, 0.12)
		hmax = maxf(hmax, hs[i])
	var wc := _stone_col(1.6)
	var prev: Array = []
	var prev_act: Array = []
	for s in cu.size() - 1:
		var ua := cu[s]
		var ub := cu[s + 1]
		var um := (ua + ub) * 0.5
		var act: Array = []
		for o in ops:
			if absf(um - float(o.u)) < _op_half(o):
				act.append(o)
		if act.size() > 1:
			act.sort_custom(func(p, q): return _op_iv(p, um).x < _op_iv(q, um).x)
		var pa := _pieces(ua, hs[s], act, base)
		var pb := _pieces(ub, hs[s + 1], act, base)
		# wall end, and the jambs where the openings start or stop
		if s == 0:
			_wall_end(st, xf, ua, [], pa, hw, bv[s], wc, soot)
		elif act != prev_act:
			_wall_end(st, xf, ua, prev, pa, hw, bv[s], wc, soot)
		for k in pa.size():
			var A: Vector3 = pa[k]
			var Bp: Vector3 = pb[k]
			if A.y - A.x < 0.004 and Bp.y - Bp.x < 0.004:
				continue
			var ba := minf(bv[s], (A.y - A.x) * 0.45) if A.z > 0.5 else 0.0
			var bb := minf(bv[s + 1], (Bp.y - Bp.x) * 0.45) if Bp.z > 0.5 else 0.0
			for side in [1.0, -1.0]:
				var z: float = hw * side
				_wq(st, xf, [Vector3(ua, A.x, z), Vector3(ub, Bp.x, z), Vector3(ub, Bp.y - bb, z), Vector3(ua, A.y - ba, z)],
					Vector3(0, 0, side), wc, soot, 1.0)
			var tn := Vector3(-(Bp.y - A.y), ub - ua, 0).normalized()
			if A.z > 0.5 or Bp.z > 0.5:
				# broken top: chipped bevels either side of the rubble-core bed
				_wq(st, xf, [Vector3(ua, A.y - ba, hw), Vector3(ub, Bp.y - bb, hw), Vector3(ub, Bp.y, hw - bb), Vector3(ua, A.y, hw - ba)],
					(tn + Vector3(0, 0, 1)).normalized(), wc, soot, 0.5)
				_wq(st, xf, [Vector3(ua, A.y, hw - ba), Vector3(ub, Bp.y, hw - bb), Vector3(ub, Bp.y, -hw + bb), Vector3(ua, A.y, -hw + ba)],
					tn, wc * 0.92, soot, 0.0)
				_wq(st, xf, [Vector3(ua, A.y, -hw + ba), Vector3(ub, Bp.y, -hw + bb), Vector3(ub, Bp.y - bb, -hw), Vector3(ua, A.y - ba, -hw)],
					(tn + Vector3(0, 0, -1)).normalized(), wc, soot, 0.5)
			else:
				# sill of the opening above
				_wq(st, xf, [Vector3(ua, A.y, hw), Vector3(ub, Bp.y, hw), Vector3(ub, Bp.y, -hw), Vector3(ua, A.y, -hw)], tn, wc, soot, 1.0)
			if A.x > base + 0.001 or Bp.x > base + 0.001:
				# soffit: the underside of the arch (or rose) this span springs from
				_wq(st, xf, [Vector3(ua, A.x, hw), Vector3(ub, Bp.x, hw), Vector3(ub, Bp.x, -hw), Vector3(ua, A.x, -hw)],
					Vector3(Bp.x - A.x, -(ub - ua), 0).normalized(), wc, soot, 1.0)
		prev = pb
		prev_act = act
	_wall_end(st, xf, length, prev, [], hw, bv[cu.size() - 1], wc, soot)
	_wall_details(st, xf, length, thick, cu, hs, hmax, ops, wc, soot, piles)


func _wall_end(st: Buf, xf: Transform3D, u: float, left: Array, right: Array, hw: float, b: float, wc: Color, soot: float) -> void:
	## End faces at u: solid on the left but not the right face +x, and the other way round.
	for pass_ in 2:
		var dir := 1.0 if pass_ == 0 else -1.0
		var spans := _isub(left, right) if pass_ == 0 else _isub(right, left)
		for sp in spans:
			var lo: float = sp.x
			var hi: float = sp.y
			var q: Array
			if sp.z > 0.5:
				var bb := minf(b, (hi - lo) * 0.45)
				q = [Vector3(u, lo, -hw), Vector3(u, lo, hw), Vector3(u, hi - bb, hw), Vector3(u, hi, hw - bb),
					Vector3(u, hi, -hw + bb), Vector3(u, hi - bb, -hw)]
			else:
				q = [Vector3(u, lo, -hw), Vector3(u, lo, hw), Vector3(u, hi, hw), Vector3(u, hi, -hw)]
			_wq(st, xf, q, Vector3(dir, 0, 0), wc, soot, 1.0)


func _wall_details(st: Buf, xf: Transform3D, length: float, thick: float, cu: PackedFloat32Array, hs: PackedFloat32Array,
		hmax: float, ops: Array, wc: Color, soot: float, piles: bool) -> void:
	var hw := thick * 0.5
	var trc := _one(Color(0.76, 0.73, 0.66))
	for o in ops:
		var uo: float = o.u
		if o.has("r"):
			var cy: float = o.cy
			var r: float = o.r
			_band(st, xf, Vector2(uo, cy), r + 0.03, r + 0.24, 0.0, TAU, 22, hw, cu, hs)
			if _h_at(cu, hs, uo) > cy + r + 0.3:
				_rose(st, xf, Vector3(uo, cy, 0.0), r, thick)
			continue
		var w: float = o.w
		if w < 0.9:
			continue
		var sp: float = o.spring
		# hood mould over the arch on both faces (the two arcs cross at the apex)
		_band(st, xf, Vector2(uo + w * 0.5, sp), w + 0.03, w + 0.21, PI, PI * 2.0 / 3.0 - 0.07, 8, hw, cu, hs)
		_band(st, xf, Vector2(uo - w * 0.5, sp), w + 0.03, w + 0.21, 0.0, PI / 3.0 + 0.07, 8, hw, cu, hs)
		# bar tracery where the window stands to its apex: mullion, two cusped lights, an oculus
		var apex := sp + w * 0.866
		if w < 1.2 or float(o.sill) < 0.5 or _h_at(cu, hs, uo) < apex + 0.3 \
				or _h_at(cu, hs, uo - w * 0.5) < sp + 0.5 or _h_at(cu, hs, uo + w * 0.5) < sp + 0.5:
			continue
		var nz := (xf.basis * Vector3(0, 0, 1)).normalized()
		var sub := w * 0.5
		_bar(st, xf * Vector3(uo, float(o.sill), 0), xf * Vector3(uo, sp + sub * 0.866, 0), 0.13, 0.26, nz, trc)
		for lc in [uo - w * 0.25, uo + w * 0.25]:
			for arc in [[lc + sub * 0.5, PI, PI * 2.0 / 3.0], [lc - sub * 0.5, 0.0, PI / 3.0]]:
				for k in 5:
					var a0 := lerpf(float(arc[1]), float(arc[2]), k / 5.0)
					var a1 := lerpf(float(arc[1]), float(arc[2]), (k + 1) / 5.0)
					var c := Vector2(float(arc[0]), sp)
					_bar(st, xf * Vector3(c.x + cos(a0) * sub, c.y + sin(a0) * sub, 0), xf * Vector3(c.x + cos(a1) * sub, c.y + sin(a1) * sub, 0), 0.1, 0.22, nz, trc)
		var oc := Vector2(uo, sp + w * 0.62)
		var orr := w * 0.17
		for k in 14:
			var a0 := TAU * k / 14.0
			var a1 := TAU * (k + 1) / 14.0
			_bar(st, xf * Vector3(oc.x + cos(a0) * orr, oc.y + sin(a0) * orr, 0), xf * Vector3(oc.x + cos(a1) * orr, oc.y + sin(a1) * orr, 0), 0.09, 0.22, nz, trc)
	# loose, displaced stones along the break (the upper courses coming apart)
	var u := rng.randf_range(0.3, 1.2)
	while u < length - 0.4:
		var free := true
		for o in ops:
			if absf(u - float(o.u)) < _op_half(o) + 0.45:
				free = false
		var h := _h_at(cu, hs, u)
		if free and rng.randf() < 0.55:
			var slope := (_h_at(cu, hs, minf(u + 0.3, length)) - _h_at(cu, hs, maxf(u - 0.3, 0.0))) / 0.6
			var sz := Vector3(rng.randf_range(0.45, 0.85), rng.randf_range(0.26, 0.4), thick * rng.randf_range(0.5, 0.92))
			var b := Basis(Vector3(0, 0, 1), clampf(atan(slope), -0.55, 0.55) + rng.randf_range(-0.12, 0.12)).rotated(Vector3.UP, rng.randf_range(-0.12, 0.12))
			var c := Vector3(u, h - sz.y * 0.3, rng.randf_range(-0.1, 0.1) * thick)
			_stone(st, xf * Transform3D(b, c), sz, _one(_vcol(wc, h, soot, 0.5) * rng.randf_range(0.9, 1.06)))
		u += rng.randf_range(0.8, 2.2)
	if not piles:
		return
	# fallen masonry heaped at the foot, more where more of the wall has come down
	u = rng.randf_range(0.3, 1.0)
	while u < length - 0.3:
		var lost := hmax - _h_at(cu, hs, u)
		if (lost > 1.4 and rng.randf() < 0.8) or rng.randf() < 0.12:
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			var amt := clampf(lost / 6.0, 0.15, 1.0)
			var rx := lerpf(0.6, 1.7, amt) * rng.randf_range(0.8, 1.2)
			var rz := lerpf(0.5, 1.2, amt) * rng.randf_range(0.8, 1.2)
			var hh := lerpf(0.18, 0.62, amt) * rng.randf_range(0.8, 1.15)
			var c := Vector3(u, 0.0, side * (hw + rz * 0.55))
			_heap(st, xf, c, rx, rz, hh, wc)
			for k in 1 + int(amt * 6.0):
				var p := c + Vector3(rng.randf_range(-rx, rx) * 0.75, hh * rng.randf_range(0.2, 0.75), rng.randf_range(-rz, rz) * 0.75)
				var sz := Vector3(rng.randf_range(0.3, 0.75), rng.randf_range(0.22, 0.4), rng.randf_range(0.25, 0.5))
				var b := Basis(Vector3.UP, rng.randf() * TAU).rotated(Vector3(rng.randf(), 0, rng.randf()).normalized(), rng.randf_range(-0.5, 0.5))
				_stone(st, xf * Transform3D(b, p), sz, _one(_vcol(wc, 1.0, soot * 0.6, 0.5) * rng.randf_range(0.85, 1.05)))
		u += rng.randf_range(1.2, 2.6)


func _band(st: Buf, xf: Transform3D, c: Vector2, r0: float, r1: float, a0: float, a1: float, segs: int, hw: float,
		cu: PackedFloat32Array, hs: PackedFloat32Array) -> void:
	## Projecting moulding along an arc (hood mould, rose window ring) on both wall faces;
	## segments above the broken top are gone.
	var col := _one(Color(0.78, 0.75, 0.68))
	var proj := 0.07
	for k in segs:
		var t0 := lerpf(a0, a1, float(k) / segs)
		var t1 := lerpf(a0, a1, float(k + 1) / segs)
		var tm := (t0 + t1) * 0.5
		var mid := c + Vector2(cos(tm), sin(tm)) * r1
		if mid.x < 0.0 or mid.x > cu[cu.size() - 1] or mid.y + 0.2 > _h_at(cu, hs, mid.x):
			continue
		var d0 := Vector2(cos(t0), sin(t0))
		var d1 := Vector2(cos(t1), sin(t1))
		for side in [1.0, -1.0]:
			var z0: float = hw * side
			var z1: float = (hw + proj) * side
			var i0 := c + d0 * r0
			var i1 := c + d1 * r0
			var o0 := c + d0 * r1
			var o1 := c + d1 * r1
			var face := [xf * Vector3(i0.x, i0.y, z1), xf * Vector3(i1.x, i1.y, z1), xf * Vector3(o1.x, o1.y, z1), xf * Vector3(o0.x, o0.y, z1)]
			st.quad(face, (xf.basis * Vector3(0, 0, side)).normalized(), col)
			var dm := Vector3(cos(tm), sin(tm), 0)
			st.quad([xf * Vector3(o0.x, o0.y, z0), xf * Vector3(o1.x, o1.y, z0), xf * Vector3(o1.x, o1.y, z1), xf * Vector3(o0.x, o0.y, z1)],
				(xf.basis * dm).normalized(), col)
			st.quad([xf * Vector3(i0.x, i0.y, z0), xf * Vector3(i1.x, i1.y, z0), xf * Vector3(i1.x, i1.y, z1), xf * Vector3(i0.x, i0.y, z1)],
				(xf.basis * -dm).normalized(), col * 0.8)


func _bar(st: Buf, a: Vector3, b: Vector3, w: float, d: float, nz: Vector3, col: Color) -> void:
	## Tracery bar from a to b (world) lying in the wall plane: w wide, d deep along nz.
	var dv := b - a
	var l := dv.length()
	if l < 0.001:
		return
	var y := dv / l
	var x := y.cross(nz).normalized()
	_box(st, Transform3D(Basis(x, y, nz), a), Vector3(-w * 0.5, -w * 0.3, -d * 0.5), Vector3(w * 0.5, l + w * 0.3, d * 0.5), col)


func _stone(st: Buf, xf: Transform3D, s: Vector3, col: Color) -> void:
	## A rough block: chamfered edges and corners (chipped, rounded look), corners jittered so
	## no two stones are alike; the buried bottom is left open.
	var h := s * 0.5
	var b := minf(minf(s.x, s.y), s.z) * rng.randf_range(0.16, 0.28)
	var P: Array = []
	for ci in 8:
		var sg := Vector3(1.0 if ci & 1 else -1.0, 1.0 if ci & 2 else -1.0, 1.0 if ci & 4 else -1.0)
		var c := sg * h + Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * b * 0.5
		P.append([c - Vector3(0, sg.y * b, sg.z * b), c - Vector3(sg.x * b, 0, sg.z * b), c - Vector3(sg.x * b, sg.y * b, 0)])
	var ax := [Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)]
	var tone := [1.0, 1.06, 0.96]
	# faces
	for a in 3:
		var u := (a + 1) % 3
		var v := (a + 2) % 3
		for sa in [-1, 1]:
			if a == 1 and sa < 0:
				continue
			var pts := []
			for sv in [[-1, -1], [1, -1], [1, 1], [-1, 1]]:
				var ci := 0
				var sgn := [0, 0, 0]
				sgn[a] = sa
				sgn[u] = sv[0]
				sgn[v] = sv[1]
				ci = (1 if sgn[0] > 0 else 0) + (2 if sgn[1] > 0 else 0) + (4 if sgn[2] > 0 else 0)
				pts.append(xf * (P[ci][a] as Vector3))
			st.quad(pts, (xf.basis * (ax[a] as Vector3) * sa).normalized(), col * float(tone[a]))
	# edge bevels
	for a1 in 3:
		for a2 in range(a1 + 1, 3):
			var a3 := 3 - a1 - a2
			for s1 in [-1, 1]:
				for s2 in [-1, 1]:
					if (a1 == 1 and s1 < 0) or (a2 == 1 and s2 < 0):
						continue
					var cs := []
					for s3 in [-1, 1]:
						var sgn := [0, 0, 0]
						sgn[a1] = s1
						sgn[a2] = s2
						sgn[a3] = s3
						cs.append((1 if sgn[0] > 0 else 0) + (2 if sgn[1] > 0 else 0) + (4 if sgn[2] > 0 else 0))
					var q := [xf * (P[cs[0]][a1] as Vector3), xf * (P[cs[1]][a1] as Vector3), xf * (P[cs[1]][a2] as Vector3), xf * (P[cs[0]][a2] as Vector3)]
					var nn: Vector3 = (ax[a1] as Vector3) * s1 + (ax[a2] as Vector3) * s2
					st.quad(q, (xf.basis * nn).normalized(), col * 0.97)
	# corners
	for ci in 8:
		var sg := Vector3(1.0 if ci & 1 else -1.0, 1.0 if ci & 2 else -1.0, 1.0 if ci & 4 else -1.0)
		if sg.y < 0.0:
			continue
		st.poly([xf * (P[ci][0] as Vector3), xf * (P[ci][1] as Vector3), xf * (P[ci][2] as Vector3)], (xf.basis * sg).normalized(), [col, col, col])


func _heap(st: Buf, xf: Transform3D, c: Vector3, rx: float, rz: float, h: float, wc: Color) -> void:
	## Low, lumpy mound of fallen rubble and dust (rubble-core shading), skirt sunk into the ground.
	var col := Color(wc.r * 0.8, wc.g * 0.77, wc.b * 0.72, 0.0)
	var segs := 12
	var rings := 4
	var prev: Array = []
	var topp := xf * (c + Vector3(0, h * rng.randf_range(0.9, 1.1), 0))
	for j in range(1, rings + 1):
		var t := float(j) / rings
		var ring: Array = []
		for i in segs:
			var a := TAU * i / segs
			var rr := t * rng.randf_range(0.85, 1.12)
			var y := h * (1.0 - t * t) * rng.randf_range(0.8, 1.15) - (0.25 if j == rings else 0.0)
			ring.append(xf * (c + Vector3(cos(a) * rx * rr, y, sin(a) * rz * rr)))
		for i in segs:
			var i1 := (i + 1) % segs
			if j == 1:
				_tri_up(st, [topp, ring[i], ring[i1]], col)
			else:
				_tri_up(st, [prev[i], ring[i], ring[i1]], col)
				_tri_up(st, [prev[i], ring[i1], prev[i1]], col)
		prev = ring


func _tri_up(st: Buf, p: Array, col: Color) -> void:
	var nn: Vector3 = ((p[1] as Vector3) - (p[0] as Vector3)).cross((p[2] as Vector3) - (p[0] as Vector3)).normalized()
	if nn.y < 0.0:
		nn = -nn
	st.poly(p, nn, [col, col, col])


func _rose(st: Buf, xf: Transform3D, c: Vector3, r: float, thick: float) -> void:
	## Rose window tracery: moulded rim, inner ring and radiating spokes.
	var col := _one(Color(0.74, 0.72, 0.66))
	var nz := (xf.basis * Vector3(0, 0, 1)).normalized()
	for ring in [[r * 0.96, 0.18], [r * 0.5, 0.12]]:
		var rr: float = ring[0]
		for k in 20:
			var a0 := TAU * k / 20.0
			var a1 := TAU * (k + 1) / 20.0
			_bar(st, xf * (c + Vector3(cos(a0), sin(a0), 0) * rr), xf * (c + Vector3(cos(a1), sin(a1), 0) * rr), float(ring[1]), 0.26, nz, col)
	for k in 8:
		var a := TAU * k / 8.0 + 0.2
		_bar(st, xf * (c + Vector3(cos(a), sin(a), 0) * r * 0.5), xf * (c + Vector3(cos(a), sin(a), 0) * r * 0.95), 0.1, 0.22, nz, col)
	_cyl(st, xf * Transform3D(Basis(Vector3.RIGHT, PI * 0.5), c + Vector3(0, 0, -0.08)), r * 0.16, 0.16, col, 10)


func _rubble(st: Buf, xf: Transform3D, center: Vector3, spread: Vector3, count: int, soot := 0.0) -> void:
	for k in count:
		var p := center + Vector3(rng.randf_range(-spread.x, spread.x), 0, rng.randf_range(-spread.z, spread.z))
		var s := Vector3(rng.randf_range(0.35, 0.9), rng.randf_range(0.25, 0.45), rng.randf_range(0.3, 0.6))
		var b := Basis(Vector3.UP, rng.randf() * TAU).rotated(Vector3(rng.randf(), 0, rng.randf()).normalized(), rng.randf_range(-0.4, 0.4))
		_stone(st, xf * Transform3D(b, p + Vector3(0, s.y * 0.3 - 0.08, 0)), s, _one(_stone_col(0.8, soot)))


# -----------------------------------------------------------------------------
# siting
# -----------------------------------------------------------------------------
func _site_ok(p: Vector2, r: float, road_ok := false) -> bool:
	if absf(p.x) > gen.half - r - 30.0 or absf(p.y) > gen.half - r - 30.0:
		return false
	for s in _slots:
		if (s as Vector2).distance_to(p) < 240.0 + r:
			return false
	for s in sites:
		if Vector2(s.pos.x, s.pos.z).distance_to(p) < 130.0 + r:
			return false
	var lo := INF
	var hi := -INF
	for k in 17:
		var q := p
		if k > 0:
			var a := TAU * k / 8.0
			q += Vector2(cos(a), sin(a)) * (r if k <= 8 else r * 0.5)
		var ci: int = gen.ctl_index(q.x, q.y)
		if gen.wmask[ci] != 0 or world._bridge_at(q.x, q.y) >= 0:
			return false
		if not road_ok and gen.ctl_a[ci * 4] > 50:
			return false
		if gen.ctl_a[ci * 4 + 2] > 225 and gen.bid != 1:
			return false   # not in mud or marsh fringes
		var h: float = gen.height_at(q.x, q.y)
		lo = minf(lo, h)
		hi = maxf(hi, h)
	if hi - lo > maxf(1.2, r * 0.13):
		return false
	if world.life and world.life.blocks(Vector3(p.x, 0, p.y), Vector2(r * 2.0 + 30.0, r * 2.0 + 30.0), 0.0):
		return false
	# keep resource sites (gold, stone, food) and their approaches free
	for n in Game.resource_nodes:
		if n.alive and n.kind != &"wood" and Vector2(n.pos.x - p.x, n.pos.z - p.y).length() < r + 45.0:
			return false
	return true


func _clear_plants(p: Vector2, r: float) -> int:
	## Hide the plants on the footprint; returns the number of trees (wood nodes) it covers.
	var veg = world.vegetation
	if veg == null:
		return 0
	var trees := 0
	for i in veg._items_in(Vector3(p.x, 0, p.y), r):
		var node = veg.it_node[i]
		if node != null:
			trees += 1
			node.alive = false
			node.amount = 0.0
			Game.resource_nodes.erase(node)
		veg._hide(i)
	return trees


func _count_trees(p: Vector2, r: float) -> int:
	var veg = world.vegetation
	if veg == null:
		return 0
	var n := 0
	for i in veg._items_in(Vector3(p.x, 0, p.y), r):
		if veg.it_node[i] != null:
			n += 1
	return n


func _base_y(p: Vector2, r: float) -> float:
	var lo := INF
	for k in 9:
		var q := p
		if k > 0:
			var a := TAU * k / 8.0
			q += Vector2(cos(a), sin(a)) * r * 0.7
		lo = minf(lo, gen.height_at(q.x, q.y))
	return lo


func _try(kind: StringName, count: int, r: float) -> void:
	for t in 90:
		if count <= 0:
			return
		var p := Vector2(rng.randf_range(-gen.half, gen.half), rng.randf_range(-gen.half, gen.half))
		if not _site_ok(p, r) or _count_trees(p, r) > 4:
			continue
		_place(kind, p, r)
		count -= 1


func _roadside(kind: StringName, count: int) -> void:
	## Beside a road: find a road cell, step off it sideways.
	for t in 3000:
		if count <= 0:
			return
		var p := Vector2(rng.randf_range(-gen.half + 60.0, gen.half - 60.0), rng.randf_range(-gen.half + 60.0, gen.half - 60.0))
		if gen.ctl_a[gen.ctl_index(p.x, p.y) * 4] < 200:
			continue
		var a0 := rng.randf() * TAU
		for k in 8:
			var a := a0 + TAU * k / 8.0
			var q := p + Vector2(cos(a), sin(a)) * 7.5
			if gen.ctl_a[gen.ctl_index(q.x, q.y) * 4] > 20:
				continue
			if _site_ok(q, 2.5, true) and _count_trees(q, 3.0) == 0:
				_place(kind, q, 3.0, atan2(p.x - q.x, p.y - q.y))
				count -= 1
				break


var _ms := {}


func _place(kind: StringName, p: Vector2, r: float, yaw := INF) -> void:
	var tp := Time.get_ticks_usec()
	_clear_plants(p, r + 1.5)
	var y := _base_y(p, r)
	var yw := yaw if yaw != INF else rng.randf() * TAU
	if kind == &"chapel":
		yw = rng.randf_range(-0.15, 0.15)   # apse to the east
	var xf := Transform3D(Basis(Vector3.UP, yw), Vector3(p.x, y, p.y))
	sites.append({"pos": Vector3(p.x, y, p.y), "r": r, "kind": kind})
	# the build draws from its own seed, so changing a builder never moves later sites
	var saved := rng.state
	rng.seed = hash(Vector3i(gen.seed, int(p.x * 8.0), int(p.y * 8.0)))
	_ground_y = y
	match kind:
		&"chapel":
			_chapel(xf, p)
		&"tower":
			_tower(xf)
		&"colonnade":
			_colonnade(xf)
		&"farm":
			_farm(xf, p)
		&"battle":
			_battle(xf, p)
		&"calvary":
			_calvary(xf)
		&"gibbet":
			_gibbet(xf, p)
	rng.state = saved
	_ms[kind] = int(_ms.get(kind, 0)) + (Time.get_ticks_usec() - tp) / 1000


func _collider(xf: Transform3D, lo: Vector3, hi: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = hi - lo
	cs.shape = bs
	cs.transform = xf * Transform3D(Basis(), (lo + hi) * 0.5)
	body.add_child(cs)


func _obstacle(xf: Transform3D, size: Vector2) -> void:
	obstacles.append({"pos": xf.origin, "size": size, "yaw": xf.basis.get_euler().y})


## Village-style footprint test for world.can_build.
func blocks(center: Vector3, size: Vector2, _yaw: float) -> bool:
	var rr := size.length() * 0.5
	for o in obstacles:
		var orr: float = (o.size as Vector2).length() * 0.5 + 1.0
		if Vector2(o.pos.x - center.x, o.pos.z - center.z).length() < rr + orr:
			return true
	return false


# -----------------------------------------------------------------------------
# landmarks
# -----------------------------------------------------------------------------
func _chapel(xf: Transform3D, p: Vector2) -> void:
	var st := _st()
	var L := 20.0
	var W := 9.0
	var T := 0.95
	var eave := 9.6
	var x0 := -L * 0.5
	# side walls (x along the nave): lancet windows, a south door; buttresses outside
	for side in [-1.0, 1.0]:
		var wx := xf * Transform3D(Basis(), Vector3(x0, 0, side * W * 0.5))
		var ops := []
		for k in 4:
			ops.append({"u": 4.0 + k * 4.0, "w": 1.8, "sill": 2.5, "spring": 6.0})
		if side < 0.0:
			ops.append({"u": 1.6, "w": 1.5, "sill": -1.0, "spring": 2.5})
		var keep := 0.7 if side < 0.0 else 0.92
		_wall(st, wx, L, T, _profile(24, eave, keep), ops)
		# buttresses between the bays (windows at 4, 8, 12, 16 m), one at the west corner
		for bu in [0.35, 6.0, 10.0, 14.0, 18.0]:
			var bx: float = x0 + bu
			var bz: float = side * (W * 0.5 + T * 0.5)
			var bh := rng.randf_range(3.5, 7.2) if rng.randf() < 0.75 else rng.randf_range(1.2, 3.0)
			_box(st, xf, Vector3(bx - 0.5, -0.6, bz - (0.55 if side < 0 else 0.0)), Vector3(bx + 0.5, minf(bh, 4.2), bz + (0.0 if side < 0 else 0.55)), _stone_col(1.0))
			if bh > 4.2:
				_box(st, xf, Vector3(bx - 0.42, 4.2, bz - (0.35 if side < 0 else 0.0)), Vector3(bx + 0.42, bh, bz + (0.0 if side < 0 else 0.35)), _stone_col(3.0))
	# west front with portal and rose window; gabled, broken
	var wf := xf * Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(x0, 0, -W * 0.5 - T * 0.5 - 0.03))
	var gt := PackedFloat32Array()
	for i in 14:
		var u := (i + 0.5) / 14.0
		gt.append(eave + 4.8 * (1.0 - absf(u - 0.5) * 2.0) + rng.randf_range(-0.8, 0.3))
	var wl := W + T + 0.06   # proud of the side walls' faces (no coplanar flicker)
	if rng.randf() < 0.5:
		for i in range(9, 14):
			gt[i] = minf(gt[i], rng.randf_range(4.0, 6.5))
	_wall(st, wf, wl, T * 1.2, gt, [{"u": wl * 0.5, "w": 2.3, "sill": -1.0, "spring": 3.3}, {"u": wl * 0.5, "cy": 7.9, "r": 1.7}])
	# chancel arch across the nave and the polygonal apse beyond it
	var ca := xf * Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(L * 0.5 - 0.6, 0, -W * 0.5))
	var at := PackedFloat32Array()
	for i in 12:
		at.append(rng.randf_range(10.0, 11.5) if i < 4 or rng.randf() < 0.6 else rng.randf_range(6.5, 8.5))
	_wall(st, ca, W, 1.1, at, [{"u": W * 0.5, "w": 6.0, "sill": -1.0, "spring": 4.8}])
	var ac := Vector3(L * 0.5, 0, 0)
	var ar := W * 0.5
	for k in 5:
		var a0 := -PI * 0.5 + PI * k / 5.0
		var a1 := -PI * 0.5 + PI * (k + 1) / 5.0
		var pa := ac + Vector3(cos(a0), 0, sin(a0)) * ar
		var pb := ac + Vector3(cos(a1), 0, sin(a1)) * ar
		var d := pb - pa
		var seg := xf * Transform3D(Basis(Vector3.UP, -atan2(d.z, d.x)), pa)
		var sl := d.length()
		var standing := rng.randf() < 0.7
		_wall(st, seg, sl, T, _profile(5, (rng.randf_range(7.0, 9.5) if standing else rng.randf_range(1.5, 3.5)), 0.9, 0.6),
			[{"u": sl * 0.5, "w": 1.2, "sill": 2.6, "spring": 6.0}])
		if k > 0:
			# buttress at each angle of the apse (also hides the joint between the facets)
			var bh := rng.randf_range(4.0, 7.5) if rng.randf() < 0.7 else rng.randf_range(1.2, 3.0)
			var bxf := xf * Transform3D(Basis(Vector3.UP, -a0), pa)
			_box(st, bxf, Vector3(-0.2, -0.6, -0.45), Vector3(1.0, minf(bh, 4.0), 0.45), _stone_col(1.0))
			if bh > 4.0:
				_box(st, bxf, Vector3(-0.2, 4.0, -0.36), Vector3(0.7, bh, 0.36), _stone_col(3.0))
	# fallen masonry, a broken altar, column drums in the nave
	_rubble(st, xf, Vector3(-2, 0, -W * 0.5 + 1.5), Vector3(6, 0, 1.2), 26)
	_rubble(st, xf, Vector3(3, 0, W * 0.5 - 1.5), Vector3(5, 0, 1.0), 14)
	_rubble(st, xf, Vector3(x0 - 1.5, 0, 2.0), Vector3(1.5, 0, 3.0), 12)
	_box(st, xf, Vector3(L * 0.5 + 1.2, -0.3, -1.1), Vector3(L * 0.5 + 2.3, 1.05, 1.1), _one(_stone_col(1.2)))
	for k in 3:
		var dx := rng.randf_range(-7.0, 6.0)
		_cyl(st, xf * Transform3D(Basis(Vector3.FORWARD, PI * 0.5).rotated(Vector3.UP, rng.randf() * TAU), Vector3(dx, 0.35, rng.randf_range(-2.5, 2.5))), 0.36, rng.randf_range(0.7, 1.4), _one(_stone_col(1.5)), 10)
	_commit(st, ruin_mat, "Chapel")
	_collider(xf, Vector3(x0, -1, -W * 0.5 - T), Vector3(x0 + L, 7, -W * 0.5 + T * 0.5))
	_collider(xf, Vector3(x0, -1, W * 0.5 - T * 0.5), Vector3(x0 + L, 7, W * 0.5 + T))
	_obstacle(xf, Vector2(L + 6.0, W + 3.0))
	# churchyard: graves and a few headstones, a cypress or two (where trees grow)
	var gr := _gen_scene("CrusaderGraves")
	var yard := xf * Transform3D(Basis(), Vector3(0, 0, W * 0.5 + 8.5))
	for k in 4:
		var gp := yard * Vector3(rng.randf_range(-8, 8), 0, rng.randf_range(-3, 3))
		gp.y = gen.height_at(gp.x, gp.z)
		if gr:
			var g: Node3D = gr.instantiate()
			g.position = gp
			g.rotation.y = xf.basis.get_euler().y + rng.randf_range(-0.15, 0.15)
			add_child(g)
	var hs := _st()
	for k in 7:
		var hp := Vector3(rng.randf_range(-9, 9), 0, rng.randf_range(-4, 4))
		var tilt := Basis(Vector3.RIGHT, rng.randf_range(-0.25, 0.2)).rotated(Vector3.FORWARD, rng.randf_range(-0.15, 0.15))
		_cross(hs, yard * Transform3D(tilt, hp + Vector3(0, gen.height_at((yard * hp).x, (yard * hp).z) - xf.origin.y - 0.4, 0)), 0.85, 0.12, rng.randf() < 0.5)
	_commit(hs, stone_mat, "Headstones")
	_crows(xf.origin + Vector3(0, 14, 0), rng.randi_range(5, 8), 16.0)


func _gen_scene(name_: String) -> PackedScene:
	var p := "res://assets/generated/props/%s.glb" % name_
	return load(p) if ResourceLoader.exists(p) else null


func _cross(st: Buf, xf: Transform3D, h: float, w: float, slab: bool) -> void:
	## Stone cross (or a round-headed slab) standing on the ground at xf.
	var c := _stone_col(1.2)
	if slab:
		_box(st, xf, Vector3(-h * 0.22, 0, -w * 0.5), Vector3(h * 0.22, h * 0.8, w * 0.5), c)
		_cyl(st, xf * Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0, h * 0.8, -w * 0.5)), h * 0.22, w, c, 10)
		return
	_box(st, xf, Vector3(-w * 0.5, 0, -w * 0.5), Vector3(w * 0.5, h, w * 0.5), c)
	_box(st, xf, Vector3(-h * 0.3, h * 0.62, -w * 0.5), Vector3(h * 0.3, h * 0.62 + w * 1.1, w * 0.5), c)


func _tower(xf: Transform3D) -> void:
	var st := _st()
	var S := 6.6
	var T := 1.15
	var H := rng.randf_range(13.0, 16.5)
	var breach := rng.randi() % 4
	for k in 4:
		# pinwheel: each wall runs from its corner into the next wall (no coplanar faces)
		var wx := xf * Transform3D(Basis(Vector3.UP, -PI * 0.5 * k), Vector3(0, 0, 0)) * Transform3D(Basis(), Vector3(-S * 0.5, 0, -S * 0.5 + T * 0.5))
		var prof := PackedFloat32Array()
		for i in 8:
			var corner := 1.0 if i < 2 or i > 5 else 0.0
			prof.append(H - (1.0 - corner) * rng.randf_range(0.5, 2.5) + rng.randf_range(-0.4, 0.3))
		if k == breach:
			for i in range(2, 7):
				prof[i] = minf(prof[i], rng.randf_range(3.5, 6.0))
		var ops := []
		for lv in [3.4, 7.4, 11.4]:
			ops.append({"u": S * 0.5 + rng.randf_range(-1.2, 1.2), "w": 0.36, "sill": lv, "spring": lv + 1.3})
		if k == 0:
			ops.append({"u": S * 0.5, "w": 1.3, "sill": -1.0, "spring": 2.2})
		_wall(st, wx, S - T + 0.03, T, prof, ops)
	_rubble(st, xf, Vector3(0, 0, 0), Vector3(5.5, 0, 5.5), 30)
	_commit(st, ruin_mat, "Watchtower")
	_collider(xf, Vector3(-S * 0.5, -1, -S * 0.5), Vector3(S * 0.5, 8, S * 0.5))
	_obstacle(xf, Vector2(S + 3.0, S + 3.0))
	_crows(xf.origin + Vector3(0, H + 6.0, 0), rng.randi_range(4, 7), 11.0)


func _colonnade(xf: Transform3D) -> void:
	## Roman / Byzantine colonnade: stylobate, standing and broken columns, a fallen run of
	## drums, an architrave block resting on two columns.
	var st := _st()
	var n := 7
	var sp := 3.8
	var L := sp * (n - 1) + 3.0
	_box(st, xf, Vector3(-L * 0.5, -0.8, -1.4), Vector3(L * 0.5, 0.35, 1.4), _stone_col(0.6))
	var heights: Array = []
	for i in n:
		var x := -sp * (n - 1) * 0.5 + i * sp
		var full := rng.randf() < 0.45
		var h := 6.2 if full else rng.randf_range(0.8, 4.6)
		if rng.randf() < 0.18:
			h = 0.0
		heights.append(h)
		if h <= 0.0:
			continue
		var cx := xf * Transform3D(Basis(), Vector3(x, 0.35, 0))
		_box(st, cx, Vector3(-0.62, 0, -0.62), Vector3(0.62, 0.3, 0.62), _stone_col(1.0))
		var y := 0.3
		while y < h - 0.05:
			var dh := minf(rng.randf_range(0.9, 1.3), h - y)
			_cyl(st, cx * Transform3D(Basis(Vector3.UP, rng.randf() * TAU), Vector3(rng.randf_range(-0.03, 0.03), y, rng.randf_range(-0.03, 0.03))), 0.4, dh, _stone_col(1.2 + y), 14, 0.385)
			y += dh
		if full:
			_box(st, cx, Vector3(-0.6, h, -0.6), Vector3(0.6, h + 0.45, 0.6), _stone_col(5.0))
	for i in n - 1:
		if float(heights[i]) >= 6.2 and float(heights[i + 1]) >= 6.2:
			var x := -sp * (n - 1) * 0.5 + i * sp
			_box(st, xf, Vector3(x - 0.5, 6.2 + 0.35 + 0.45, -0.55), Vector3(x + sp + 0.5, 6.2 + 0.35 + 1.25, 0.55), _stone_col(6.0))
			break
	# a toppled column: drums rolled apart along the ground
	var fall := Basis(Vector3.UP, rng.randf_range(0.3, 1.2))
	var fx := xf * Transform3D(fall, Vector3(rng.randf_range(-4, 4), 0.38, 3.6))
	for k in 5:
		_cyl(st, fx * Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(k * 1.25 + rng.randf_range(0, 0.3), 0, rng.randf_range(-0.25, 0.25))), 0.39, 1.1, _stone_col(1.3), 14)
	_rubble(st, xf, Vector3(0, 0, 0), Vector3(L * 0.5, 0, 3.0), 16)
	_commit(st, marble_mat, "Colonnade")
	var rc := _gen_scene("RuinedColumn")
	if rc:
		for s in [-1.0, 1.0]:
			var c: Node3D = rc.instantiate()
			var cp := xf * Vector3(s * (L * 0.5 + 2.5), 0, rng.randf_range(-1.0, 1.0))
			c.position = Vector3(cp.x, gen.height_at(cp.x, cp.z), cp.z)
			c.rotation.y = rng.randf() * TAU
			add_child(c)
	_collider(xf, Vector3(-L * 0.5, -1, -1.4), Vector3(L * 0.5, 0.35, 1.4))
	_obstacle(xf, Vector2(L + 2.0, 4.0))


func _farm(xf: Transform3D, p: Vector2) -> void:
	## Burnt farmstead: soot-blackened roofless shell, charred beams, a byre wall, scorched
	## ground and a thin smoke column still rising.
	var st := _st()
	var A := 7.5
	var B := 5.5
	var T := 0.6
	var corners := [Vector3(-A * 0.5, 0, -B * 0.5), Vector3(A * 0.5, 0, -B * 0.5), Vector3(A * 0.5, 0, B * 0.5), Vector3(-A * 0.5, 0, B * 0.5)]
	for k in 4:
		var a: Vector3 = corners[k]
		var b: Vector3 = corners[(k + 1) % 4]
		var d := b - a
		var wx := xf * Transform3D(Basis(Vector3.UP, -atan2(d.z, d.x)), a)
		var ops := []
		if k == 0:
			ops.append({"u": d.length() * 0.35, "w": 1.1, "sill": -1.0, "spring": 1.6})
		else:
			ops.append({"u": d.length() * 0.5, "w": 0.6, "sill": 1.1, "spring": 1.8})
		_wall(st, wx, d.length(), T, _profile(9, rng.randf_range(2.6, 3.4), 0.85), ops, 0.85, -0.4)
	# low byre wall
	_wall(st, xf * Transform3D(Basis(), Vector3(A * 0.5 + 0.3, 0, B * 0.5 - 0.3)), 6.0, 0.5, _profile(7, 1.3, 0.5, 0.4), [], 0.4, -0.4)
	_rubble(st, xf, Vector3(0, 0, 0), Vector3(A * 0.4, 0, B * 0.4), 10, 0.8)
	_commit(st, ruin_mat, "Farmstead")
	var ws := _st()
	var charcoal := Color(0.06, 0.05, 0.045)
	for k in 6:
		var a := xf * Vector3(rng.randf_range(-A * 0.5, A * 0.5), rng.randf_range(1.8, 3.0), -B * 0.5 + rng.randf_range(-0.2, 0.2))
		var b := xf * Vector3(rng.randf_range(-A * 0.4, A * 0.4), 0.1, B * 0.5 * rng.randf_range(-0.6, 0.8))
		if rng.randf() < 0.5:
			a = xf * Vector3(rng.randf_range(-A * 0.5, A * 0.5), 0.15, rng.randf_range(-B * 0.4, B * 0.4))
			b = a + xf.basis * Vector3(rng.randf_range(-3, 3), 0.1, rng.randf_range(-2, 2))
		_beam(ws, a, b, rng.randf_range(0.16, 0.24), charcoal * rng.randf_range(0.8, 1.6))
	_commit(ws, wood_mat, "Beams")
	world._burn(Vector3(p.x, 0, p.y), 13.0, 0.85)
	if world.life:
		world.life._smoke(xf.origin + Vector3(0, 1.0, 0))
	_collider(xf, Vector3(-A * 0.5, -1, -B * 0.5), Vector3(A * 0.5, 2.5, B * 0.5))
	_obstacle(xf, Vector2(A + 2.0, B + 2.0))
	_crows(xf.origin + Vector3(0, 12, 0), rng.randi_range(3, 5), 9.0)


func _skull(st: Buf, xf: Transform3D, s := 1.0) -> void:
	var bone := Color(0.74, 0.7, 0.6)
	var r := RandomNumberGenerator.new()
	r.seed = rng.randi()
	_blob_xf(st, xf, Vector3(0, 0.11, 0) * s, Vector3(0.09, 0.1, 0.11) * s, bone, r)
	_blob_xf(st, xf, Vector3(0, 0.05, 0.06) * s, Vector3(0.06, 0.05, 0.06) * s, bone * 0.95, r)
	for e in [-1.0, 1.0]:
		_blob_xf(st, xf, Vector3(e * 0.035, 0.1, 0.095) * s, Vector3(0.025, 0.025, 0.02) * s, Color(0.05, 0.04, 0.035), r)


func _blob_xf(st: Buf, xf: Transform3D, c: Vector3, r: Vector3, col: Color, rr: RandomNumberGenerator) -> void:
	## PM._blob in the landmark's frame (blobs are generated in world space).
	var tmp := SurfaceTool.new()
	tmp.begin(Mesh.PRIMITIVE_TRIANGLES)
	PM._blob(tmp, c, r, col, rr, 2, 6, 0.05, 0.75)
	var arr := tmp.commit_to_arrays()
	var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var cs: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	for i in vs.size():
		st.vert(xf * vs[i], (xf.basis * ns[i]).normalized(), cs[i])


func _battle(xf: Transform3D, p: Vector2) -> void:
	## Remains of a fight: broken lances, shields of both sides, a torn banner, bones, and a
	## few skulls on stakes. Crows and, high above, the odd vulture.
	var ws := _st()
	var ps := _st()
	var bs := _st()
	var wood := Color(0.36, 0.28, 0.2)
	for k in rng.randi_range(12, 18):
		var q := Vector3(rng.randf_range(-13, 13), 0, rng.randf_range(-13, 13))
		var l := rng.randf_range(1.2, 3.4)
		var dir: Vector3
		if rng.randf() < 0.55:
			dir = Vector3(rng.randf_range(-1, 1), rng.randf_range(0.9, 2.2), rng.randf_range(-1, 1)).normalized()
			q.y = -0.3
		else:
			dir = Vector3(rng.randf_range(-1, 1), 0.04, rng.randf_range(-1, 1)).normalized()
			q.y = 0.06
		var gq := xf * q
		gq.y = gen.height_at(gq.x, gq.z) + q.y
		_beam(ws, gq, gq + (xf.basis * dir) * l, 0.07, wood * rng.randf_range(0.8, 1.2))
	for k in rng.randi_range(7, 11):
		var q := xf * Vector3(rng.randf_range(-12, 12), 0, rng.randf_range(-12, 12))
		q.y = gen.height_at(q.x, q.z) + 0.05
		var tilt := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, -PI * 0.5 + rng.randf_range(-0.25, 0.35))
		if rng.randf() < 0.5:
			_heater(ps, Transform3D(tilt, q))
		else:
			_round_shield(ps, Transform3D(tilt, q))
	# banner: broken pole, torn cloth (Crusader red cross on white, or plain Ayyubid yellow)
	for k in 2:
		var q := xf * Vector3(rng.randf_range(-9, 9), 0, rng.randf_range(-9, 9))
		q.y = gen.height_at(q.x, q.z) - 0.3
		var lean := Vector3(rng.randf_range(-0.35, 0.35), 1, rng.randf_range(-0.35, 0.35)).normalized()
		var top := q + lean * rng.randf_range(2.6, 3.4)
		_beam(ws, q, top, 0.08, wood)
		_banner(ps, top - lean * 0.15, k == 0)
	# bones, skulls on the ground and on stakes
	for k in rng.randi_range(14, 22):
		var q := xf * Vector3(rng.randf_range(-12, 12), 0, rng.randf_range(-12, 12))
		q.y = gen.height_at(q.x, q.z) + 0.03
		var d := Vector3(rng.randf_range(-1, 1), 0.02, rng.randf_range(-1, 1)).normalized()
		_beam(bs, q, q + d * rng.randf_range(0.25, 0.45), 0.035, Color(0.72, 0.68, 0.58))
	for k in rng.randi_range(3, 5):
		var q := xf * Vector3(rng.randf_range(-11, 11), 0, rng.randf_range(-11, 11))
		q.y = gen.height_at(q.x, q.z)
		_skull(bs, Transform3D(Basis(Vector3.UP, rng.randf() * TAU).rotated(Vector3.RIGHT, rng.randf_range(-0.6, 0.6)), q - Vector3(0, 0.04, 0)))
	for k in rng.randi_range(2, 3):
		var q := xf * Vector3(rng.randf_range(-6, 6), 0, rng.randf_range(-6, 6))
		q.y = gen.height_at(q.x, q.z) - 0.3
		var top := q + Vector3(rng.randf_range(-0.15, 0.15), rng.randf_range(2.0, 2.4), rng.randf_range(-0.15, 0.15))
		_beam(ws, q, top, 0.09, wood * 0.8)
		_skull(bs, Transform3D(Basis(Vector3.UP, rng.randf() * TAU), top - Vector3(0, 0.05, 0)), 1.05)
	_commit(ws, wood_mat, "Lances")
	_commit(ps, paint_mat, "Shields")
	_commit(bs, stone_mat, "Bones", false)
	for nm in ["Stakes", "Spears"]:
		var path := "res://assets/props/%s.glb" % nm
		if ResourceLoader.exists(path):
			var sc: PackedScene = load(path)
			var q := xf * Vector3(rng.randf_range(-10, 10), 0, rng.randf_range(-10, 10))
			var n: Node3D = sc.instantiate()
			n.position = Vector3(q.x, gen.height_at(q.x, q.z), q.z)
			n.rotation = Vector3(rng.randf_range(-0.2, 0.2), rng.randf() * TAU, rng.randf_range(-0.25, 0.25))
			add_child(n)
	_crows(xf.origin + Vector3(0, 10, 0), rng.randi_range(6, 9), 13.0)


func _heater(st: Buf, xf: Transform3D) -> void:
	## Crusader heater shield lying in the grass: painted field with a cross or a bend.
	var schemes := [[Color(0.85, 0.83, 0.76), Color(0.6, 0.06, 0.05)], [Color(0.62, 0.07, 0.06), Color(0.85, 0.72, 0.3)],
		[Color(0.12, 0.2, 0.45), Color(0.85, 0.75, 0.35)], [Color(0.85, 0.83, 0.76), Color(0.08, 0.08, 0.08)]]
	var sc: Array = schemes[rng.randi() % schemes.size()]
	var fld: Color = (sc[0] as Color) * rng.randf_range(0.6, 0.9)
	var chg: Color = (sc[1] as Color) * rng.randf_range(0.6, 0.9)
	var pts := [Vector3(-0.32, 0.45, 0), Vector3(0.32, 0.45, 0), Vector3(0.3, 0.0, 0), Vector3(0.18, -0.3, 0), Vector3(0.0, -0.45, 0), Vector3(-0.18, -0.3, 0), Vector3(-0.3, 0.0, 0)]
	var c := Vector3(0, 0.05, 0)
	for k in pts.size():
		var a: Vector3 = pts[k]
		var b: Vector3 = pts[(k + 1) % pts.size()]
		_quad(st, [xf * c, xf * a, xf * b, xf * c], (xf.basis * Vector3(0, 0, 1)).normalized(), fld)
	# the charge, raised a hair off the face
	_box(st, xf, Vector3(-0.05, -0.38, 0.005), Vector3(0.05, 0.42, 0.02), chg)
	_box(st, xf, Vector3(-0.28, 0.12, 0.005), Vector3(0.28, 0.22, 0.02), chg)


func _round_shield(st: Buf, xf: Transform3D) -> void:
	## Ayyubid round shield: painted field, darker rim, an iron boss (no script or emblems).
	var cols := [Color(0.75, 0.55, 0.2), Color(0.55, 0.12, 0.08), Color(0.2, 0.35, 0.25), Color(0.62, 0.5, 0.38)]
	var fld: Color = (cols[rng.randi() % cols.size()] as Color) * rng.randf_range(0.6, 0.9)
	var n := (xf.basis * Vector3(0, 0, 1)).normalized()
	for k in 14:
		var a0 := TAU * k / 14.0
		var a1 := TAU * (k + 1) / 14.0
		var p0 := Vector3(cos(a0), sin(a0), 0)
		var p1 := Vector3(cos(a1), sin(a1), 0)
		_quad(st, [xf * Vector3(0, 0, 0.06), xf * (p0 * 0.3 + Vector3(0, 0, 0.03)), xf * (p1 * 0.3 + Vector3(0, 0, 0.03)), xf * Vector3(0, 0, 0.06)], n, fld)
		_quad(st, [xf * (p0 * 0.3 + Vector3(0, 0, 0.03)), xf * (p0 * 0.38), xf * (p1 * 0.38), xf * (p1 * 0.3 + Vector3(0, 0, 0.03))], n, fld * 0.55)
	_blob_xf(st, xf, Vector3(0, 0, 0.06), Vector3(0.08, 0.08, 0.05), Color(0.2, 0.19, 0.17), rng)


func _banner(st: Buf, top: Vector3, crusader: bool) -> void:
	## Torn, hanging cloth: a strip of quads with ragged ends.
	var field := Color(0.78, 0.76, 0.68) if crusader else Color(0.78, 0.62, 0.22)
	var side := Vector3(cos(rng.randf() * TAU), 0, sin(rng.randf() * TAU)).normalized()
	var n := side.cross(Vector3.UP).normalized()
	var w := 0.9
	var rows := 5
	var tone := rng.randf_range(0.55, 0.75)   # faded, dirty cloth
	for j in rows:
		var y0 := -j * 0.3
		var y1 := y0 - 0.3
		for i in 3:
			if j >= 3 and rng.randf() < 0.45:
				continue   # torn away
			var u0 := i * w / 3.0
			var u1 := u0 + w / 3.0
			var sway := n * (j * 0.05)
			var c := field * tone
			if crusader and (i == 1 or j == 1):
				c = Color(0.5, 0.06, 0.05) * tone
			_quad(st, [top + side * u0 + Vector3(0, y0, 0) + sway, top + side * u1 + Vector3(0, y0, 0) + sway,
				top + side * u1 + Vector3(0, y1, 0) + sway + n * 0.05, top + side * u0 + Vector3(0, y1, 0) + sway + n * 0.05], n, c)


func _calvary(xf: Transform3D) -> void:
	## Wayside cross on a stepped base; some have lost their head (lying beside the base).
	var st := _st()
	for k in 3:
		var s := 1.3 - k * 0.32
		_box(st, xf, Vector3(-s, -0.5 + k * 0.32, -s), Vector3(s, -0.18 + k * 0.32, s), _stone_col(0.9))
	var broken := rng.randf() < 0.3
	var top := xf * Transform3D(Basis(), Vector3(0, 0.78, 0))
	if broken:
		_box(st, top, Vector3(-0.17, 0, -0.17), Vector3(0.17, 1.6, 0.17), _stone_col(2.0))
		_cross(st, xf * Transform3D(Basis(Vector3.RIGHT, PI * 0.5 - 0.08).rotated(Vector3.UP, rng.randf() * TAU), Vector3(1.8, 0.1, 0.6)), 2.4, 0.3, false)
	else:
		_cross(st, top, 3.4, 0.32, false)
	_commit(st, stone_mat, "Calvary")
	_collider(xf, Vector3(-1.3, -0.5, -1.3), Vector3(1.3, 1.0, 1.3))
	_obstacle(xf, Vector2(3.0, 3.0))


func _gibbet(xf: Transform3D, p: Vector2) -> void:
	## Roadside gibbet: post, arm and brace, a chain and an iron cage with what is left inside.
	var ws := _st()
	var is_ := _st()
	var wood := Color(0.24, 0.19, 0.14)
	var base := xf.origin - Vector3(0, 0.4, 0)
	var up := base + Vector3(0, 5.4, 0)
	var arm := xf.basis * Vector3(1, 0, 0)
	_beam(ws, base, up, 0.26, wood)
	_beam(ws, up - Vector3(0, 0.15, 0) - arm * 0.2, up - Vector3(0, 0.15, 0) + arm * 2.1, 0.2, wood)
	_beam(ws, up - Vector3(0, 1.3, 0), up - Vector3(0, 0.2, 0) + arm * 1.1, 0.13, wood)
	var hook := up - Vector3(0, 0.25, 0) + arm * 1.85
	var cage_top := hook - Vector3(0, 1.0, 0)
	_beam(is_, hook, cage_top, 0.04, Color(0.13, 0.12, 0.11))
	var ch := 1.65
	for k in 8:
		var a := TAU * k / 8.0
		var o := Vector3(cos(a), 0, sin(a)) * 0.33
		_beam(is_, cage_top + o * 0.6, cage_top + o - Vector3(0, 0.3, 0), 0.035, Color(0.12, 0.11, 0.1))
		_beam(is_, cage_top + o - Vector3(0, 0.3, 0), cage_top + o - Vector3(0, ch, 0), 0.035, Color(0.12, 0.11, 0.1))
	for ring in [0.3, 0.9, ch]:
		for k in 8:
			var a0 := TAU * k / 8.0
			var a1 := TAU * (k + 1) / 8.0
			_beam(is_, cage_top + Vector3(cos(a0), 0, sin(a0)) * 0.33 - Vector3(0, ring, 0), cage_top + Vector3(cos(a1), 0, sin(a1)) * 0.33 - Vector3(0, ring, 0), 0.04, Color(0.12, 0.11, 0.1))
	_skull(ws, Transform3D(Basis(Vector3.RIGHT, 0.5), cage_top - Vector3(0.05, ch - 0.05, 0.02)), 0.95)
	_commit(ws, wood_mat, "Gibbet")
	_commit(is_, iron_mat, "Cage")
	_collider(xf, Vector3(-0.3, -0.4, -0.3), Vector3(0.3, 4.0, 0.3))
	_crows(xf.origin + Vector3(0, 9, 0), rng.randi_range(3, 5), 7.0)


# -----------------------------------------------------------------------------
# crows
# -----------------------------------------------------------------------------
func _crows(center: Vector3, n: int, radius: float) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hs := 0.42
	for t in [[Vector3(0, 0, 0.1), Vector3(-hs, 0, -0.04), Vector3(0, 0, -0.14)], [Vector3(0, 0, 0.1), Vector3(0, 0, -0.14), Vector3(hs, 0, -0.04)],
			[Vector3(0, 0.02, 0.28), Vector3(-0.04, 0, -0.25), Vector3(0.04, 0, -0.25)]]:
		for v in t:
			st.set_color(Color(0.05, 0.05, 0.055))
			st.set_uv(Vector2(absf((v as Vector3).x) / hs, 0))
			st.set_normal(Vector3.UP)
			st.add_vertex(v)
	var m := st.commit()
	var mat := ShaderMaterial.new()
	mat.shader = BIRD_SHADER
	mat.set_shader_parameter("flap_speed", 9.0)
	mat.set_shader_parameter("flap_amount", 0.45)
	m.surface_set_material(0, mat)
	mm.mesh = m
	mm.instance_count = n
	var pos := PackedVector3Array()
	var ph := PackedFloat32Array()
	for k in n:
		mm.set_instance_custom_data(k, Color(rng.randf(), 0, 0, 0))
		ph.append(rng.randf() * TAU)
		pos.append(center)
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.custom_aabb = AABB(Vector3(-3000, -200, -3000), Vector3(6000, 800, 6000))
	mi.visibility_range_end = 700.0
	add_child(mi)
	crows.append({"mm": mm, "center": center, "r": radius, "ph": ph})


func _process(delta: float) -> void:
	if crows.is_empty():
		return
	var cam := get_viewport().get_camera_3d()
	var cp := cam.global_position if cam else Vector3.ZERO
	var t := Game.time
	for c in crows:
		var ctr: Vector3 = c.center
		if cp.distance_squared_to(ctr) > 700.0 * 700.0:
			continue
		var mm: MultiMesh = c.mm
		var ph: PackedFloat32Array = c.ph
		var r: float = c.r
		for k in mm.instance_count:
			# each crow on its own loose circle, rising and dipping
			var w := 0.35 + 0.08 * float(k % 3)
			var a := t * w + ph[k]
			var rr := r * (0.7 + 0.12 * float(k % 4)) + sin(t * 0.3 + ph[k]) * 2.0
			var p := ctr + Vector3(cos(a) * rr, sin(t * 0.5 + ph[k] * 2.0) * 2.5 + float(k % 3) * 1.5, sin(a) * rr)
			var fwd := Vector3(-sin(a), 0, cos(a))
			var b := Basis.looking_at(-fwd, Vector3.UP).rotated(fwd, -0.3)
			mm.set_instance_transform(k, Transform3D(b, p))
