extends Node3D
## Settlements at campaign scale, built from the baked building meshes (one MultiMesh per mesh
## type per settlement): walled cities (culture walls, towers, gates; cathedral or great mosque;
## citadel; dense houses; market), castles on their hills, villages with wells, haystacks and
## mills. Owner banners, siege camps with engines, burning raided villages, hearth smoke, marsh
## mist, and strategic-zoom icons. Fields and town ground are painted into the terrain's
## settlement texture. Reads CampaignState only.

const Data := preload("res://campaign/map/map_data.gd")
const FX := preload("res://campaign/map/map_fx.gd")
const BANNER := preload("res://campaign/map/shaders/cmap_banner.gdshader")
const ICON := preload("res://campaign/map/shaders/cmap_icon.gdshader")
const MESH_DIR := "res://assets/campaign/meshes/"
const KM := 0.001
const S_HOUSE := 30.0 * KM
const S_WALL := 44.0 * KM
const S_KEEP := 44.0 * KM
const S_LAND := 40.0 * KM
const ICON_FROM := 150.0             ## camera distance where icons fade in
const DETAIL_TO := 230.0             ## camera distance where buildings disappear

var map: Node3D
var state: CampaignState
var data: Data
var mat: StandardMaterial3D
var banner_mat: ShaderMaterial
var icon_mat: ShaderMaterial
var _meshes := {}
var _sites := {}                     ## id -> site dictionary
var _banner_mm: MultiMesh
var _banner_slots: Array = []        ## [{site, xf}]
var _icons := {}                     ## kind -> MultiMeshInstance3D
var _icon_order := {}                ## kind -> [site ids]
var _mists: Array[GPUParticles3D] = []
var _check_t := 0.0
var _last_icon_dist := -1.0
var _time := 0.0


func build(m: Node3D, s: CampaignState) -> void:
	map = m
	state = s
	data = m.data
	mat = StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.albedo_color = Color(0.78, 0.75, 0.70)
	mat.roughness = 0.82
	mat.metallic_specular = 0.3
	banner_mat = ShaderMaterial.new()
	banner_mat.shader = BANNER
	icon_mat = ShaderMaterial.new()
	icon_mat.shader = ICON
	_paint_ground()
	for st in s.settlements:
		_build_site(st)
	_build_banners()
	_build_icons()
	_build_mists()


# ------------------------------------------------------------------ helpers
func _mesh(nm: String) -> Mesh:
	if not _meshes.has(nm):
		var p := MESH_DIR + nm + ".res"
		_meshes[nm] = load(p) if ResourceLoader.exists(p) else null
	return _meshes[nm]


func _gy(p: Vector2) -> float:
	return map.ground_y(p)


## Base height for a footprint (lowest corner, so nothing floats).
func _base_y(p: Vector2, r: float) -> float:
	var y := _gy(p)
	for k in 4:
		var a := TAU * k / 4.0 + 0.785
		y = minf(y, _gy(p + Vector2(cos(a), sin(a)) * r))
	return y - 0.004


func _xf(p: Vector2, yaw: float, sc: float, r: float) -> Transform3D:
	var b := Basis(Vector3.UP, yaw).scaled(Vector3(sc, sc, sc))
	return Transform3D(b, Vector3(p.x, _base_y(p, r), p.y))


func _add(lists: Dictionary, nm: String, xf: Transform3D) -> void:
	if not lists.has(nm):
		lists[nm] = []
	lists[nm].append(xf)


func _flush(parent: Node3D, lists: Dictionary, vis_end: float) -> void:
	for nm in lists:
		var mesh := _mesh(nm)
		if mesh == null:
			continue
		var arr: Array = lists[nm]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = arr.size()
		for i in arr.size():
			mm.set_instance_transform(i, arr[i])
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.material_override = mat
		mi.visibility_range_end = vis_end
		mi.visibility_range_end_margin = 20.0
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		parent.add_child(mi)


func _culture(c: StringName) -> String:
	return "Sultanate" if c == &"sultanate" else "Kingdom"


func _faction_color(fid: int) -> Color:
	var f := state.faction(fid)
	return f.color if f else Color(0.45, 0.42, 0.38)


func _emblem(fid: int) -> float:
	var f := state.faction(fid)
	if f == null:
		return 3.0
	return 2.0 if f.culture == &"sultanate" else 1.0


## Directions (radians, 0 = east, y south) in which roads or tracks leave the site.
func _road_dirs(c: Vector2, r: float) -> Array:
	var hits := []
	var prev := false
	for k in 48:
		var a := TAU * k / 48.0
		var cl := data.cls_at(c + Vector2(cos(a), sin(a)) * r)
		var on := cl == Data.ROAD or cl == Data.FORD
		if on and not prev:
			hits.append(a)
		prev = on
	return hits


func _importance(s: Settlement) -> float:
	return clampf((float(s.population) - 4000.0) / 40000.0, 0.0, 1.0)


# ------------------------------------------------------------------ sites
func _build_site(s: Settlement) -> void:
	var node := Node3D.new()
	node.name = "S%d" % s.id
	add_child(node)
	var rng := RandomNumberGenerator.new()
	rng.seed = s.id * 7919 + 17
	var lists := {}
	var site := {"s": s, "node": node, "r": 0.4, "top": 0.4, "faction": s.faction, "flags": [], "siege": null,
		"fire": null, "sieged": false, "raided": false, "smoke": []}
	match s.kind:
		&"city":
			_city(s, rng, lists, site)
			_flush(node, lists, DETAIL_TO + 60.0)
		&"castle":
			_castle(s, rng, lists, site)
			_flush(node, lists, DETAIL_TO)
		_:
			_village(s, rng, lists, site)
			_flush(node, lists, DETAIL_TO - 60.0)
	# hearth smoke
	if s.kind != &"castle":
		var sm := FX.smoke(0.12 if s.kind == &"village" else 0.2, 0.8, 0.32, 5 if s.kind == &"village" else 9)
		sm.position = Vector3(s.pos.x, _gy(s.pos) + 0.1, s.pos.y)
		sm.visibility_range_end = 90.0
		node.add_child(sm)
	_sites[s.id] = site


func _city(s: Settlement, rng: RandomNumberGenerator, lists: Dictionary, site: Dictionary) -> void:
	var cul := _culture(s.culture)
	var imp := _importance(s)
	var R := 1.15 + 0.75 * imp
	var c := s.pos
	var nv := 11
	var ring: Array[Vector2] = []
	var rr: Array[float] = []
	var a0 := rng.randf() * TAU
	for i in nv:
		var a := a0 + TAU * i / nv + rng.randf_range(-0.12, 0.12)
		var r := R * rng.randf_range(0.86, 1.08)
		ring.append(c + Vector2(cos(a), sin(a)) * r)
		rr.append(r)
	var gates := _road_dirs(c, R)
	if gates.is_empty():
		gates = [a0 + 0.3]
	_wall_ring(ring, gates, c, cul, lists, 1.0, true)
	# citadel on the highest ground inside the walls
	var best := c
	var by := -1e9
	for k in 10:
		var a := TAU * k / 10.0
		var q := c + Vector2(cos(a), sin(a)) * R * 0.58
		var y := _gy(q)
		if y > by:
			by = y
			best = q
	var keep := "EmirsFort" if s.culture == &"sultanate" else "RoyalKeep"
	var kyaw := (c - best).angle() + PI * 0.5
	_add(lists, keep, _xf(best, -kyaw, S_KEEP * (1.0 + 0.25 * imp), 0.3))
	site["flags"].append(Vector3(best.x, _base_y(best, 0.3) + 20.5 * S_KEEP * (1.0 + 0.25 * imp) + 0.02, best.y))
	# landmark: cathedral or great mosque at the heart, a second religious house in big cities
	var land := "MosqueCourt" if s.culture == &"sultanate" else "Cathedral"
	var lc := c + Vector2(rng.randf_range(-0.15, 0.15), rng.randf_range(-0.15, 0.15))
	_add(lists, land, _xf(lc, rng.randf() * TAU, S_LAND * (1.0 + 0.3 * imp), 0.3))
	var second := ""
	if imp > 0.35:
		second = "GovernorsDiwan" if s.culture == &"sultanate" else "Monastery"
	var sec_p := c + (c - best).normalized() * R * 0.5
	if second != "":
		_add(lists, second, _xf(sec_p, rng.randf() * TAU, S_LAND * 0.95, 0.25))
	# market
	for k in 6:
		var a := TAU * k / 6.0 + rng.randf() * 0.3
		var q := lc + Vector2(cos(a), sin(a)) * 0.42
		_add(lists, "MarketStall", _xf(q, -a, S_HOUSE * 1.3, 0.05))
	# houses: two street orientations, packed grid
	var street := rng.randf() * PI
	var dir := Vector2(cos(street), sin(street))
	var nrm := Vector2(-dir.y, dir.x)
	var sp := 0.23
	var n := int(R / sp) + 1
	var mud_share := 0.55 if s.culture == &"sultanate" else 0.3
	for i in range(-n, n + 1):
		for j in range(-n, n + 1):
			var q := c + dir * (i * sp) + nrm * (j * sp * 1.1) + Vector2(rng.randf_range(-0.04, 0.04), rng.randf_range(-0.04, 0.04))
			var off := q - c
			var lim := _ring_radius(off.angle() - a0, rr, nv) * 0.9 - 0.12
			if off.length() > lim:
				continue
			if q.distance_to(best) < 0.52 * (1.0 + 0.25 * imp) or q.distance_to(lc) < 0.55 or (second != "" and q.distance_to(sec_p) < 0.42):
				continue
			if absi(j) % 5 == 0 and rng.randf() < 0.7:
				continue          # streets
			var t := rng.randf()
			var nm := "MudBrickHouse" if t < mud_share else ("LevantHouse_B" if t < 0.88 else "LevantHouse_A")
			var yaw := street + (PI * 0.5 if rng.randf() < 0.5 else 0.0) + rng.randf_range(-0.08, 0.08)
			_add(lists, nm, _xf(q, -yaw, S_HOUSE * rng.randf_range(0.85, 1.2), 0.1))
	# suburbs outside the gates
	for a in gates:
		for k in rng.randi_range(4, 8):
			var q: Vector2 = c + Vector2(cos(a), sin(a)) * (R + rng.randf_range(0.35, 1.2)) + Vector2(rng.randf_range(-0.35, 0.35), rng.randf_range(-0.35, 0.35))
			_add(lists, "MudBrickHouse" if rng.randf() < 0.6 else "LevantHouse_B", _xf(q, rng.randf() * TAU, S_HOUSE * 0.95, 0.1))
	site.r = R
	site.top = 20.5 * S_KEEP * (1.0 + 0.25 * imp) + 0.2


func _ring_radius(a: float, rr: Array[float], nv: int) -> float:
	var t := fposmod(a, TAU) / TAU * nv
	var i := int(t) % nv
	return lerpf(rr[i], rr[(i + 1) % nv], t - floorf(t))


## Walls along a closed polygon with towers at the corners and gates facing the roads.
func _wall_ring(ring: Array[Vector2], gates: Array, c: Vector2, cul: String, lists: Dictionary, sc: float, mid_towers: bool) -> void:
	var seg := 6.25 * S_WALL * sc
	var nv := ring.size()
	var used := {}
	for i in nv:
		var a := ring[i]
		var b := ring[(i + 1) % nv]
		var e := b - a
		var L := e.length()
		var yaw := -e.angle()
		var n := maxi(1, int(round(L / seg)))
		var gate_k := -1
		for g in gates:
			var gp: Vector2 = c + Vector2(cos(g), sin(g)) * (a - c).length()
			var gv := Geometry2D.get_closest_point_to_segment(gp, a, b)
			if gv.distance_to(gp) < L * 0.6 and not used.has(g):
				var t := (gv - a).length() / L
				gate_k = clampi(int(t * n), 0, n - 1)
				used[g] = true
				break
		for k in n:
			var p := a + e * ((k + 0.5) / n)
			if k == gate_k:
				_add(lists, cul + "Gate", _xf(p, yaw, S_WALL * sc, 0.12))
			else:
				var stretch := L / (n * seg)
				var xf := _xf(p, yaw, S_WALL * sc, 0.12)
				xf.basis = xf.basis * Basis.from_scale(Vector3(stretch, 1.0, 1.0))
				_add(lists, cul + "Wall", xf)
			if mid_towers and n >= 6 and k == n / 2 and k != gate_k:
				_add(lists, cul + "Tower", _xf(a + e * (float(k) / n), yaw, S_WALL * sc, 0.13))
		_add(lists, cul + "Tower", _xf(a, yaw, S_WALL * sc * 1.05, 0.14))


func _castle(s: Settlement, rng: RandomNumberGenerator, lists: Dictionary, site: Dictionary) -> void:
	var cul := _culture(s.culture)
	var c := s.pos
	var R := 0.48
	var ring: Array[Vector2] = []
	var a0 := rng.randf() * TAU
	for i in 6:
		var a := a0 + TAU * i / 6.0
		ring.append(c + Vector2(cos(a), sin(a)) * R * rng.randf_range(0.9, 1.1))
	var gates := _road_dirs(c, R + 0.4)
	if gates.is_empty():
		gates = [a0]
	_wall_ring(ring, [gates[0]], c, cul, lists, 0.95, false)
	var keep := "EmirsFort" if s.culture == &"sultanate" else ("RoyalKeep" if s.walls >= 2 else "BaronsTower")
	var ks := S_KEEP * (0.95 if keep == "BaronsTower" else 0.8)
	_add(lists, keep, _xf(c, -a0, ks, 0.25))
	var kh := (13.1 if keep == "BaronsTower" else (14.2 if keep == "EmirsFort" else 20.5)) * ks
	site["flags"].append(Vector3(c.x, _base_y(c, 0.25) + kh + 0.02, c.y))
	# hamlet below the castle on the road side
	var ga: float = gates[0]
	for k in rng.randi_range(4, 7):
		var q := c + Vector2(cos(ga), sin(ga)) * rng.randf_range(0.9, 1.6) + Vector2(rng.randf_range(-0.4, 0.4), rng.randf_range(-0.4, 0.4))
		_add(lists, "LevantHouse_B" if rng.randf() < 0.5 else "MudBrickHouse", _xf(q, rng.randf() * TAU, S_HOUSE * 0.95, 0.1))
	site.r = R
	site.top = kh + 0.2


func _village(s: Settlement, rng: RandomNumberGenerator, lists: Dictionary, site: Dictionary) -> void:
	var c := s.pos
	var n := rng.randi_range(7, 12)
	var pts: Array[Vector2] = []
	var tries := 0
	while pts.size() < n and tries < 200:
		tries += 1
		var q := c + Vector2(rng.randf_range(-0.55, 0.55), rng.randf_range(-0.55, 0.55))
		var ok := q.distance_to(c) > 0.12
		for o in pts:
			if o.distance_to(q) < 0.2:
				ok = false
				break
		if ok and data.is_land(q):
			pts.append(q)
	var mud := 0.65 if s.culture == &"sultanate" else 0.35
	for q in pts:
		var nm := "MudBrickHouse" if rng.randf() < mud else ("LevantHouse_B" if rng.randf() < 0.8 else "LevantHouse_A")
		_add(lists, nm, _xf(q, rng.randf() * TAU, S_HOUSE * rng.randf_range(0.85, 1.1), 0.1))
	_add(lists, "VillageWell", _xf(c, rng.randf() * TAU, S_HOUSE * 1.4, 0.04))
	for k in rng.randi_range(2, 4):
		var a := rng.randf() * TAU
		_add(lists, "Haystack", _xf(c + Vector2(cos(a), sin(a)) * rng.randf_range(0.65, 0.9), rng.randf() * TAU, S_HOUSE * 1.2, 0.05))
	if data.near_class(c, 2.5, [Data.RIVER, Data.FORD]):
		var best := c
		for k in 16:
			var a := TAU * k / 16.0
			for r in [0.8, 1.4, 2.0, 2.5]:
				var q: Vector2 = c + Vector2(cos(a), sin(a)) * r
				var cl := data.cls_at(q)
				if cl == Data.RIVER or cl == Data.FORD:
					best = q
					break
			if best != c:
				break
		if best != c:
			_add(lists, "Watermill", _xf(best + (c - best).normalized() * 0.18, (c - best).angle(), S_HOUSE * 1.3, 0.08))
	site.r = 0.55
	site.top = 0.35


# ------------------------------------------------------------------ ground painting
func _paint_ground() -> void:
	var tv = map.terrain
	var img: Image = tv.settle_img
	var cellk: float = tv.settle_cell
	var w := img.get_width()
	var h := img.get_height()
	var data_bytes := img.get_data()
	for s in state.settlements:
		var fr := 6.5 if s.kind == &"city" else (3.6 if s.kind == &"castle" else 3.4)
		var tr := 0.0
		if s.kind == &"city":
			tr = 1.15 + 0.75 * _importance(s)
		elif s.kind == &"castle":
			tr = 0.45
		else:
			tr = 0.3
		var cx := s.pos.x / cellk
		var cy := s.pos.y / cellk
		var rad := int(ceil(fr / cellk)) + 1
		for y in range(maxi(0, int(cy) - rad), mini(h, int(cy) + rad + 1)):
			for x in range(maxi(0, int(cx) - rad), mini(w, int(cx) + rad + 1)):
				var p := Vector2(x, y) * cellk
				var d := p.distance_to(s.pos)
				if d > fr:
					continue
				var i := (y * w + x) * 4
				var cl := data.cls_at(p)
				var suit := 1.0
				if cl == Data.MOUNTAIN or cl == Data.MARSH or cl == Data.SEA or cl == Data.LAKE:
					suit = 0.0
				elif cl == Data.FOREST:
					suit = 0.55
				elif cl == Data.DESERT:
					suit = clampf(data.cover_at(p).b * 1.5, 0.15, 1.0)
				var a := (p - s.pos).angle()
				var fr2 := fr * (0.78 + 0.16 * sin(3.0 * a + s.id) + 0.1 * sin(5.0 * a + 2.3 * s.id) + 0.06 * sin(9.0 * a + s.id * 0.7))
				var f := (1.0 - smoothstep(fr2 * 0.4, fr2, d)) * suit
				data_bytes[i] = maxi(data_bytes[i], int(f * 255.0))
				if d < tr + cellk * 0.5:
					var g := 1.0 - smoothstep(tr * 0.75, tr + cellk * 0.5, d)
					data_bytes[i + 1] = maxi(data_bytes[i + 1], int(g * 255.0))
	img.set_data(w, h, false, Image.FORMAT_RGBA8, data_bytes)
	_paint_burn()


func _paint_burn() -> void:
	var tv = map.terrain
	var img: Image = tv.settle_img
	var cellk: float = tv.settle_cell
	var w := img.get_width()
	var b := img.get_data()
	for i in range(2, b.size(), 4):
		b[i] = 0
	for s in state.settlements:
		if s.raided_until <= state.day:
			continue
		var cx := int(s.pos.x / cellk)
		var cy := int(s.pos.y / cellk)
		for y in range(cy - 2, cy + 3):
			for x in range(cx - 2, cx + 3):
				if x < 0 or y < 0 or x >= w or y >= img.get_height():
					continue
				var d := Vector2(x, y).distance_to(Vector2(cx, cy))
				b[(y * w + x) * 4 + 2] = maxi(b[(y * w + x) * 4 + 2], int(clampf(1.0 - d / 2.5, 0.0, 1.0) * 255.0))
	img.set_data(w, img.get_height(), false, Image.FORMAT_RGBA8, b)
	tv.upload_settle()


# ------------------------------------------------------------------ banners
static func banner_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pole := Color(0.25, 0.20, 0.15, 0.0)
	var ph := 1.0
	var pw := 0.025
	for i in 4:
		var a0 := TAU * i / 4.0
		var a1 := TAU * (i + 1) / 4.0
		var p00 := Vector3(cos(a0) * pw, 0, sin(a0) * pw)
		var p10 := Vector3(cos(a1) * pw, 0, sin(a1) * pw)
		for q in [p00, p10 + Vector3(0, ph, 0), p10, p00, p00 + Vector3(0, ph, 0), p10 + Vector3(0, ph, 0)]:
			st.set_color(pole)
			st.set_uv(Vector2.ZERO)
			st.add_vertex(q)
	var cloth := Color(1, 1, 1, 1)
	var nx := 8
	var ny := 3
	var cw := 0.62
	var chh := 0.4
	for i in nx:
		for j in ny:
			var u0 := float(i) / nx
			var u1 := float(i + 1) / nx
			var v0 := float(j) / ny
			var v1 := float(j + 1) / ny
			var q00 := Vector3(u0 * cw, ph - v0 * chh, 0)
			var q10 := Vector3(u1 * cw, ph - v0 * chh, 0)
			var q01 := Vector3(u0 * cw, ph - v1 * chh, 0)
			var q11 := Vector3(u1 * cw, ph - v1 * chh, 0)
			for t in [[q00, Vector2(u0, v0)], [q10, Vector2(u1, v0)], [q11, Vector2(u1, v1)], [q00, Vector2(u0, v0)], [q11, Vector2(u1, v1)], [q01, Vector2(u0, v1)]]:
				st.set_color(cloth)
				st.set_uv(t[1])
				st.add_vertex(t[0])
	st.generate_normals()
	return st.commit()


func _build_banners() -> void:
	_banner_slots.clear()
	for id in _sites:
		var site: Dictionary = _sites[id]
		for f in site.flags:
			var sc := 0.34 if (site.s as Settlement).kind == &"city" else 0.26
			_banner_slots.append({"site": site, "xf": Transform3D(Basis(Vector3.UP, randf() * TAU).scaled(Vector3.ONE * sc), f)})
	_banner_mm = MultiMesh.new()
	_banner_mm.transform_format = MultiMesh.TRANSFORM_3D
	_banner_mm.use_custom_data = true
	_banner_mm.mesh = banner_mesh()
	_banner_mm.instance_count = _banner_slots.size()
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = _banner_mm
	mi.material_override = banner_mat
	mi.visibility_range_end = DETAIL_TO + 60.0
	add_child(mi)
	_refresh_banners()


func _refresh_banners() -> void:
	for i in _banner_slots.size():
		var sl: Dictionary = _banner_slots[i]
		var s: Settlement = sl.site.s
		_banner_mm.set_instance_transform(i, sl.xf)
		var c := _faction_color(s.faction)
		_banner_mm.set_instance_custom_data(i, Color(c.r, c.g, c.b, _emblem(s.faction)))


# ------------------------------------------------------------------ icons (strategic zoom)
func _icon_mesh(kind: StringName) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var stone := Color(0.86, 0.80, 0.68, 1.0)
	var roof := Color(0, 0, 0, 0.0)
	match kind:
		&"city":
			_cyl(st, Vector3.ZERO, 1.0, 0.35, 14, stone)
			for k in 6:
				var a := TAU * k / 6.0
				_cyl(st, Vector3(cos(a), 0, sin(a)) * 1.0, 0.22, 0.55, 8, stone)
				_cone(st, Vector3(cos(a), 0.55, sin(a)) * 1.0, 0.26, 0.3, 8, roof)
			_cyl(st, Vector3(0, 0, 0), 0.45, 0.8, 10, stone)
			_cone(st, Vector3(0, 0.8, 0), 0.5, 0.5, 10, roof)
		&"castle":
			_cyl(st, Vector3.ZERO, 0.55, 0.45, 8, stone)
			for k in 4:
				var a := TAU * k / 4.0 + 0.785
				_cyl(st, Vector3(cos(a), 0, sin(a)) * 0.55, 0.18, 0.62, 6, stone)
				_cone(st, Vector3(cos(a), 0.62, sin(a)) * 0.55, 0.22, 0.25, 6, roof)
			_cyl(st, Vector3.ZERO, 0.28, 0.85, 6, stone)
			_cone(st, Vector3(0, 0.85, 0), 0.32, 0.35, 6, roof)
		_:
			for k in 3:
				var a := TAU * k / 3.0
				var o := Vector3(cos(a), 0, sin(a)) * 0.32
				_cyl(st, o, 0.2, 0.2, 4, stone)
				_cone(st, o + Vector3(0, 0.2, 0), 0.26, 0.2, 4, roof)
	st.generate_normals()
	return st.commit()


func _cyl(st: SurfaceTool, base: Vector3, r: float, h: float, n: int, c: Color) -> void:
	for i in n:
		var a0 := TAU * i / n
		var a1 := TAU * (i + 1) / n
		var p0 := base + Vector3(cos(a0) * r, 0, sin(a0) * r)
		var p1 := base + Vector3(cos(a1) * r, 0, sin(a1) * r)
		var u := Vector3(0, h, 0)
		for q in [p0, p1 + u, p1, p0, p0 + u, p1 + u]:
			st.set_color(c)
			st.add_vertex(q)
		for q in [base + u, p1 + u, p0 + u]:
			st.set_color(c)
			st.add_vertex(q)


func _cone(st: SurfaceTool, base: Vector3, r: float, h: float, n: int, c: Color) -> void:
	for i in n:
		var a0 := TAU * i / n
		var a1 := TAU * (i + 1) / n
		var p0 := base + Vector3(cos(a0) * r, 0, sin(a0) * r)
		var p1 := base + Vector3(cos(a1) * r, 0, sin(a1) * r)
		for q in [p0, base + Vector3(0, h, 0), p1]:
			st.set_color(c)
			st.add_vertex(q)


func _build_icons() -> void:
	for kind in [&"city", &"castle", &"village"]:
		var ids := []
		for id in _sites:
			var s: Settlement = _sites[id].s
			var k: StringName = s.kind if s.kind in [&"city", &"castle"] else &"village"
			if k == kind:
				ids.append(id)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = _icon_mesh(kind)
		mm.instance_count = ids.size()
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.material_override = icon_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_begin = ICON_FROM
		add_child(mi)
		_icons[kind] = mi
		_icon_order[kind] = ids


func _update_icons(dist: float) -> void:
	var hov: Dictionary = map.hover
	var sel: Dictionary = map.selected
	for kind in _icons:
		var mm: MultiMesh = (_icons[kind] as MultiMeshInstance3D).multimesh
		var ids: Array = _icon_order[kind]
		var base := 0.0095 if kind == &"city" else (0.0075 if kind == &"castle" else 0.0045)
		var sc := dist * base * smoothstep(ICON_FROM, ICON_FROM * 1.6, dist)
		for i in ids.size():
			var site: Dictionary = _sites[ids[i]]
			var s: Settlement = site.s
			var p := s.pos
			mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * maxf(sc, 0.001)), Vector3(p.x, _gy(p) + 0.05, p.y)))
			var c := _faction_color(s.faction)
			var hl := 0.0
			if (hov.get("kind") == &"settlement" and hov.get("id") == s.id) or (sel.get("kind") == &"settlement" and sel.get("id") == s.id):
				hl = 0.6
			mm.set_instance_custom_data(i, Color(c.r, c.g, c.b, hl))


# ------------------------------------------------------------------ marsh mist
func _build_mists() -> void:
	## One low mist emitter per 4 km block that is mostly marsh (read from the cover layer).
	var w: int = data.w
	var h: int = data.h
	var cov: PackedByteArray = data.cover
	var blk := 8
	for by in range(0, h - blk, blk):
		for bx in range(0, w - blk, blk):
			var n := 0
			for sy in range(1, blk, 2):
				for sx in range(1, blk, 2):
					if cov[((by + sy) * w + bx + sx) * 4] > 110:
						n += 1
			if n < 6:
				continue
			var p := Vector2((bx + blk * 0.5) * data.cell, (by + blk * 0.5) * data.cell)
			var jit := Vector2(sin(float(bx) * 12.9898 + float(by) * 78.233), cos(float(bx) * 39.346 + float(by) * 11.135))
			p += jit * 1.1
			var m := FX.mist(2.7, 10 + n)
			m.position = Vector3(p.x, _gy(p) + 0.06, p.y)
			m.visibility_range_end = 140.0
			add_child(m)
			_mists.append(m)


# ------------------------------------------------------------------ per frame
func update(dt: float) -> void:
	_time += dt
	banner_mat.set_shader_parameter("time_s", _time)
	var dist: float = map.camera_distance()
	if absf(dist - _last_icon_dist) > _last_icon_dist * 0.02 or Engine.get_process_frames() % 15 == 0:
		_last_icon_dist = dist
		_update_icons(dist)
	# marsh mist thickest at dawn and dusk
	var hr: float = map.hour()
	# only at dawn and dusk: a sunlit veil by day read as white blobs and straight haze edges
	var mist_a := clampf(maxf(1.0 - absf(hr - 6.0) / 2.5, 1.0 - absf(hr - 19.0) / 2.5), 0.0, 1.0)
	var mm := FX._mat(2)
	mm.albedo_color = Color(1, 1, 1, mist_a)
	var mist_on := mist_a > 0.01
	if _mists.size() > 0 and _mists[0].visible != mist_on:
		for m in _mists:
			m.visible = mist_on
	_check_t -= dt
	if _check_t > 0.0:
		return
	_check_t = 0.3
	var banners_dirty := false
	var burn_dirty := false
	for id in _sites:
		var site: Dictionary = _sites[id]
		var s: Settlement = site.s
		if s.faction != site.faction:
			site.faction = s.faction
			banners_dirty = true
		var sieged := not s.siege.is_empty()
		if sieged != site.sieged:
			site.sieged = sieged
			_set_siege(site, sieged)
		var raided := s.raided_until > state.day
		if raided != site.raided:
			site.raided = raided
			_set_fire(site, raided)
			burn_dirty = true
	if banners_dirty:
		_refresh_banners()
	if burn_dirty:
		_paint_burn()


func _set_siege(site: Dictionary, on: bool) -> void:
	if site.siege:
		(site.siege as Node).queue_free()
		site.siege = null
	if not on:
		return
	var s: Settlement = site.s
	var camp := Node3D.new()
	site.node.add_child(camp)
	site.siege = camp
	var bcul := &"crusader"
	for pid in s.siege.get("parties", []):
		var p := state.party(int(pid))
		if p:
			var f := state.faction(p.faction)
			if f:
				bcul = f.culture
			break
	var rng := RandomNumberGenerator.new()
	rng.seed = s.id * 31 + int(state.day)
	var lists := {}
	var R: float = site.r + 0.75
	var tent := "AyyubidTent" if bcul == &"sultanate" else "CrusaderPavilion"
	var a0 := rng.randf() * TAU
	for k in 14:
		var a := a0 + rng.randf_range(-1.1, 1.1)
		var q := s.pos + Vector2(cos(a), sin(a)) * (R + rng.randf_range(0.4, 1.3))
		_add(lists, tent, _xf(q, rng.randf() * TAU, S_HOUSE * 1.5, 0.12))
	var engines := ["Trebuchet", "Trebuchet", "Mangonel", "Mangonel", "SiegeTower"]
	var eng: Dictionary = s.siege.get("engines", {})
	if not eng.is_empty():
		engines = []
		for t in eng:
			for i in mini(int(eng[t]), 3):
				engines.append(String(t))
	for k in engines.size():
		var a := a0 + (k - engines.size() * 0.5) * 0.28
		var q := s.pos + Vector2(cos(a), sin(a)) * R
		var nm: String = engines[k]
		if _mesh(nm) == null:
			nm = "Trebuchet"
		_add(lists, nm, _xf(q, -(s.pos - q).angle() - PI * 0.5, S_HOUSE * 1.6, 0.1))
	_flush(camp, lists, DETAIL_TO)
	for k in 3:
		var a := a0 + rng.randf_range(-0.8, 0.8)
		var q := s.pos + Vector2(cos(a), sin(a)) * rng.randf_range(0.2, site.r)
		var sm := FX.smoke(0.45, 2.6, 0.18, 18)
		sm.position = Vector3(q.x, _gy(q) + 0.1, q.y)
		camp.add_child(sm)


func _set_fire(site: Dictionary, on: bool) -> void:
	if site.fire:
		(site.fire as Node).queue_free()
		site.fire = null
	if not on:
		return
	var s: Settlement = site.s
	var n := Node3D.new()
	site.node.add_child(n)
	site.fire = n
	for k in 3:
		var q := s.pos + Vector2(randf_range(-0.35, 0.35), randf_range(-0.35, 0.35))
		var f := FX.fire(0.09, 16)
		f.position = Vector3(q.x, _gy(q) + 0.05, q.y)
		n.add_child(f)
		var sm := FX.smoke(0.4, 2.2, 0.12, 16)
		sm.position = Vector3(q.x, _gy(q) + 0.15, q.y)
		n.add_child(sm)


# ------------------------------------------------------------------ queries
func anchor(s: Settlement, f: float) -> Vector3:
	var site: Dictionary = _sites.get(s.id, {})
	var top: float = site.get("top", 0.4)
	return Vector3(s.pos.x, _gy(s.pos) + top * f + 0.05, s.pos.y)


func pick_radius_px(s: Settlement, cam: Camera3D) -> float:
	var site: Dictionary = _sites.get(s.id, {})
	var r: float = site.get("r", 0.4)
	var d := cam.global_position.distance_to(Vector3(s.pos.x, _gy(s.pos), s.pos.y))
	var vh := float(cam.get_viewport().get_visible_rect().size.y)
	var px := r / maxf(d * tan(deg_to_rad(cam.fov * 0.5)), 0.001) * vh * 0.5
	var base := 26.0 if s.kind == &"village" else 34.0
	return maxf(base, px * 1.15)


func site_radius(s: Settlement) -> float:
	return float((_sites.get(s.id, {}) as Dictionary).get("r", 0.4))


## Dev (--cmap-fxtest): show a siege camp at the city and raid fires at the village nearest `p`.
## Visual only; CampaignState is not touched (the next state check restores the truth).
func fx_test(p: Vector2) -> void:
	var best_c: Dictionary = {}
	var best_v: Dictionary = {}
	for id in _sites:
		var site: Dictionary = _sites[id]
		var s: Settlement = site.s
		var d := s.pos.distance_to(p)
		if s.kind == &"city" and (best_c.is_empty() or d < (best_c.s as Settlement).pos.distance_to(p)):
			best_c = site
		if s.kind == &"village" and (best_v.is_empty() or d < (best_v.s as Settlement).pos.distance_to(p)):
			best_v = site
	if not best_c.is_empty():
		_set_siege(best_c, true)
	if not best_v.is_empty():
		_set_fire(best_v, true)
	_check_t = 1e9
