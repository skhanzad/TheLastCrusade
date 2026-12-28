extends RefCounted
## Heightfield + feature generator for one battle map. Pure data (no nodes), so the
## heavy passes run on worker threads. Owned by the world module.
##
## Grids
##  fine    : 1 m, n x n samples, sample (i, j) is world (-half + i, -half + j). `h`.
##  coarse  : 4 m, cn x cn samples over the map plus MARGIN on every side (outer ring). `ch`.
##  control : 2 m, m x m texels, texel (a, b) is world (-half + 2a, -half + 2b). `ctl_a`, `ctl_b`, `wmask`.
##
## Features are planned first (bases, villages, rivers, coast), then the coarse macro
## landform is shaped around them, roads are routed over it with A*, and the fine pass
## adds detail and carves roads, river channels and fords.
##
## Threading note: worker methods run on this (shared) object. Hot loops only read
## member Packed*Arrays by index (in place, no refcount traffic) and write to arrays
## owned by their worker. Never touch shared Dictionaries/Arrays in hot loops.

const CELL := 1.0
const COARSE := 4.0
const MARGIN := 640.0
const CTL := 2.0
const BIG := 1.0e6
const TA := 256
const TB := 197
const RS := 28               ## river record stride in `rp`

var seed := 1187
var biome: StringName = &"levant"
var bid := 0                 ## 0 levant, 1 desert, 2 river, 3 coast
var size := 1536.0
var half := 768.0
var water_level := -1000.0
var threads := 12

# fine
var n := 0
var h := PackedFloat32Array()
var chunk_minmax := PackedFloat32Array()   ## per 128 m chunk (min, max), row-major chunks
# coarse
var cn := 0
var c0 := 0.0               ## world coordinate of coarse sample 0 on both axes
var coff := 0               ## coarse index of fine sample 0 (MARGIN / COARSE)
var ch := PackedFloat32Array()
var c_blur := PackedFloat32Array()   ## heavily blurred coarse heights (valley-ness)
var c_rd := PackedFloat32Array()     ## distance to nearest river centreline
var c_rs := PackedFloat32Array()     ## water surface of that river point
var c_rw := PackedFloat32Array()     ## half width of that river point
var c_rk := PackedByteArray()        ## river kind: 0 none, 1 wet shallow, 2 wet deep, 3 dry wadi
var c_road := PackedFloat32Array()   ## distance to nearest road centreline
var c_roadh := PackedFloat32Array()  ## graded height of that road point
var c_roadw := PackedFloat32Array()  ## half width of that road
var c_pad := PackedFloat32Array()    ## flatten weight 0..1 (bases, villages)
var c_coast := PackedFloat32Array()  ## signed distance to the coastline (+ inland), BIG if none
# control (2 m)
var m := 0
var ctl_a := PackedByteArray()   ## RGBA: road, field, wet, burn
var ctl_b := PackedByteArray()   ## RGBA: field angle, rock, sand, fertility
var wmask := PackedByteArray()   ## 0 land, 1 shallow water (wadeable), 2 deep water
var marsh := PackedByteArray()   ## marsh biome: swamp field 0..255 per control cell (empty elsewhere)
var speed := PackedByteArray()   ## ground speed * 255 per control cell (TerrainApi.bake_ground_speed)
# detail tiles
var tile_a := PackedFloat32Array()   ## TA x TA
var tile_b := PackedFloat32Array()   ## TB x TB

# plan
var rng := RandomNumberGenerator.new()
var slots: Array = []        ## [{pos: Vector3, yaw: float}]
var villages: Array = []     ## [{pos: Vector2, yaw: float, r: float, kind: StringName}]
var rivers: Array = []       ## frame-based rivers (see _make_river)
var coast := {}              ## frame-based coastline, empty if none
var pads: Array = []         ## [{pos: Vector2, r_in, r_out, h, w, base}]
var roads: Array = []        ## [{pts: PackedVector2Array, hs: PackedFloat32Array, w: float, main: bool}]
var crossings: Array = []    ## [{pos, dir, kind: &"bridge"|&"ford", len, wid, deck, river, surf}]
var fords: Array = []
var exits: Array = []
var timings := {}

# flat feature tables for worker threads
var rp := PackedFloat32Array()      ## rivers (stride RS)
var rprof := PackedFloat32Array()   ## concatenated river surface profiles
var nriv := 0
var cp := PackedFloat32Array()      ## coast frame
var pp := PackedFloat32Array()      ## pads: x z r_in r_out h w
var npad := 0
var fp := PackedFloat32Array()      ## fords: x z dx dz len wid surf
var nford := 0

# biome parameters
var p_detail := 0.6
var p_rock := 0.5


func setup(p_seed: int, p_biome: StringName, p_size: float) -> void:
	seed = p_seed
	biome = p_biome if p_biome in [&"levant", &"desert", &"river", &"coast", &"marsh"] else &"levant"
	bid = {&"levant": 0, &"desert": 1, &"river": 2, &"coast": 3, &"marsh": 4}[biome]
	size = clampf(p_size, 512.0, 4096.0)
	size = roundf(size / 128.0) * 128.0
	half = size * 0.5
	n = int(size / CELL) + 1
	cn = int((size + 2.0 * MARGIN) / COARSE) + 1
	c0 = -half - MARGIN
	coff = int(MARGIN / COARSE)
	m = int(size / CTL) + 1
	rng.seed = hash([seed, String(biome), "crusade"])
	water_level = 0.0 if bid == 3 or bid == 4 else -1000.0   # sea / standing marsh water
	threads = clampi(OS.get_processor_count() - 2, 2, 16)
	_make_noise()
	match bid:
		1:
			p_detail = 0.45
			p_rock = 0.7
		2:
			p_detail = 0.4
			p_rock = 0.35
		3:
			p_detail = 0.45
			p_rock = 0.45
		4:
			p_detail = 0.22
			p_rock = 0.08
		_:
			p_detail = 0.6
			p_rock = 0.55


# =============================================================================
# 1. PLAN
# =============================================================================
func plan() -> void:
	var t0 := Time.get_ticks_usec()
	_plan_bases()
	if bid == 3:
		_plan_coast()
	_plan_rivers()
	_plan_villages()
	_plan_pads()
	timings["plan"] = (Time.get_ticks_usec() - t0) / 1000.0


func _plan_bases() -> void:
	var diag := size * sqrt(2.0)
	var r := diag * 0.35          # bases ~70 % of the diagonal apart
	var lim := half - 170.0
	var theta := deg_to_rad(45.0 + rng.randf_range(-7.0, 7.0) + 90.0 * rng.randi_range(0, 3))
	var dir := Vector2(cos(theta), sin(theta))
	r = minf(r, lim / maxf(absf(dir.x), absf(dir.y)))
	var a := -dir * r
	var b := dir * r
	slots = [
		{"pos": Vector3(a.x, 0, a.y), "yaw": atan2(b.x - a.x, b.y - a.y)},
		{"pos": Vector3(b.x, 0, b.y), "yaw": atan2(a.x - b.x, a.y - b.y)},
	]


func base_axis() -> Vector2:
	var a: Vector3 = slots[0].pos
	var b: Vector3 = slots[1].pos
	return Vector2(b.x - a.x, b.z - a.z).normalized()


func _plan_coast() -> void:
	## Coastline parallel to the base axis, offset to one side so both bases have
	## the same distance to the sea.
	var ax := base_axis()
	var side := Vector2(-ax.y, ax.x) * (1.0 if rng.randf() < 0.5 else -1.0)
	var off := size * rng.randf_range(0.21, 0.26)
	coast = {
		"o": side * off, "u": ax, "v": -side,   # v points inland (towards the bases)
		"amp": [rng.randf_range(50.0, 80.0), rng.randf_range(18.0, 30.0), rng.randf_range(5.0, 9.0)],
		"freq": [TAU / rng.randf_range(700.0, 1000.0), TAU / rng.randf_range(220.0, 320.0), TAU / rng.randf_range(70.0, 110.0)],
		"ph": [rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU],
	}


func _plan_rivers() -> void:
	rivers.clear()
	var ax := base_axis()
	var perp := Vector2(-ax.y, ax.x)
	match bid:
		2:
			# The Jordan: a broad valley crossing between the two bases.
			var u := perp.rotated(rng.randf_range(-0.25, 0.25))
			var o := ax * rng.randf_range(-40.0, 40.0)
			rivers.append(_make_river(o, u, rng.randf_range(11.0, 13.0), 2.6, true, 170.0, 230.0,
				[rng.randf_range(55.0, 80.0), rng.randf_range(20.0, 30.0), rng.randf_range(5.0, 8.0)]))
		0:
			# A shallow stream in a valley, crossing the map between the bases.
			var u := perp.rotated(rng.randf_range(-0.6, 0.6))
			var o := ax * rng.randf_range(-120.0, 120.0)
			rivers.append(_make_river(o, u, rng.randf_range(3.2, 4.2), 0.55, true, 45.0, 140.0,
				[rng.randf_range(45.0, 70.0), rng.randf_range(15.0, 24.0), rng.randf_range(4.0, 7.0)]))
			# tributary from one side, joining the stream
			var r0: Dictionary = rivers[0]
			var ju := rng.randf_range(-size * 0.25, size * 0.25)
			var jp := _river_point(r0, ju)
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			var tdir: Vector2 = ((r0.v as Vector2) * side).rotated(rng.randf_range(-0.5, 0.5))
			var trib := _make_river(jp + tdir * size, -tdir, rng.randf_range(2.0, 2.6), 0.4, true, 25.0, 90.0,
				[rng.randf_range(25.0, 40.0), rng.randf_range(8.0, 14.0), 3.0])
			trib.u0 = 0.0
			trib.u1 = size - 4.0
			trib.trib = true
			# shift so the tributary ends exactly on the junction point
			var me := _meander(trib, trib.u1)
			trib.o = (trib.o as Vector2) - (trib.v as Vector2) * me.x
			rivers.append(trib)
		1:
			# Dry wadis: gravel beds, no water.
			for k in 2:
				var u := perp.rotated(rng.randf_range(-0.9, 0.9))
				var o := ax * rng.randf_range(-280.0, 280.0) + perp * rng.randf_range(-200.0, 200.0)
				rivers.append(_make_river(o, u, rng.randf_range(6.0, 10.0), 1.2, false, 30.0, 110.0,
					[rng.randf_range(40.0, 70.0), rng.randf_range(12.0, 22.0), 4.0]))
		3:
			# A small stream running down to the sea.
			var v: Vector2 = coast.v
			var u := -v.rotated(rng.randf_range(-0.35, 0.35))
			var o: Vector2 = (coast.o as Vector2) + v * 400.0 + (coast.u as Vector2) * rng.randf_range(-150.0, 150.0)
			rivers.append(_make_river(o, u, 3.0, 0.5, true, 35.0, 110.0, [35.0, 12.0, 4.0]))


func _make_river(o: Vector2, u: Vector2, w: float, depth: float, wet: bool, floor_w: float, side_w: float, amp: Array) -> Dictionary:
	u = u.normalized()
	var ext := half + MARGIN + 200.0
	return {
		"o": o, "u": u, "v": Vector2(-u.y, u.x), "w": w, "depth": depth, "wet": wet,
		"floor": floor_w, "side": side_w, "amp": amp,
		"freq": [TAU / rng.randf_range(650.0, 950.0), TAU / rng.randf_range(210.0, 300.0), TAU / rng.randf_range(70.0, 110.0)],
		"ph": [rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU],
		"u0": -ext, "u1": ext, "trib": false,
		"prof": PackedFloat32Array(), "pu0": -ext, "pdu": 1.0,
		"deep": wet and depth > 1.0,
	}


func _meander(r: Dictionary, lu: float) -> Vector2:
	var a: Array = r.amp
	var f: Array = r.freq
	var p: Array = r.ph
	var vc := 0.0
	var dv := 0.0
	for k in 3:
		var arg: float = f[k] * lu + p[k]
		vc += a[k] * sin(arg)
		dv += a[k] * f[k] * cos(arg)
	return Vector2(vc, dv)


func _river_point(r: Dictionary, lu: float) -> Vector2:
	var mv := _meander(r, lu)
	return (r.o as Vector2) + (r.u as Vector2) * lu + (r.v as Vector2) * mv.x


func river_point(ri: int, lu: float) -> Vector2:
	return _river_point(rivers[ri], lu)


func river_dist(r: Dictionary, x: float, z: float) -> Vector2:
	## (distance to centreline, u parameter). Analytic, approximate for gentle meanders.
	var d := Vector2(x, z) - (r.o as Vector2)
	var lu := d.dot(r.u)
	var lv := d.dot(r.v)
	var u0: float = r.u0
	var u1: float = r.u1
	if lu < u0:
		return Vector2(Vector2(x, z).distance_to(_river_point(r, u0)), u0)
	if lu > u1:
		return Vector2(Vector2(x, z).distance_to(_river_point(r, u1)), u1)
	var mv := _meander(r, lu)
	return Vector2(absf(lv - mv.x) / sqrt(1.0 + mv.y * mv.y), lu)


func river_surface(r: Dictionary, lu: float) -> float:
	var prof: PackedFloat32Array = r.prof
	if prof.size() < 2:
		return 0.0
	var f := clampf((lu - float(r.pu0)) / float(r.pdu), 0.0, prof.size() - 1.001)
	var i := int(f)
	return lerpf(prof[i], prof[i + 1], f - i)


func river_width(r: Dictionary, lu: float) -> float:
	var w: float = r.w
	return w * (1.0 + 0.22 * sin(lu * 0.011 + float(r.ph[1])) + 0.1 * sin(lu * 0.037 + float(r.ph[2])))


func river_tangent(r: Dictionary, lu: float) -> Vector2:
	var mv := _meander(r, lu)
	return ((r.u as Vector2) + (r.v as Vector2) * mv.y).normalized()


func coast_dist(x: float, z: float) -> float:
	## Signed distance to the coastline, positive inland.
	if coast.is_empty():
		return BIG
	var d := Vector2(x, z) - (coast.o as Vector2)
	var lu := d.dot(coast.u)
	var lv := d.dot(coast.v)
	var a: Array = coast.amp
	var f: Array = coast.freq
	var p: Array = coast.ph
	var vc := 0.0
	var dv := 0.0
	for k in 3:
		vc += a[k] * sin(f[k] * lu + p[k])
		dv += a[k] * f[k] * cos(f[k] * lu + p[k])
	return (lv - vc) / sqrt(1.0 + dv * dv)


func _plan_villages() -> void:
	villages.clear()
	var want := 3
	if size >= 1900.0:
		want = 4
	want += rng.randi_range(-1, 1)
	if bid == 1:
		want -= 1
	want = clampi(want, 2, 5)
	var tries := 0
	var lim := half - 140.0
	while villages.size() < want and tries < 500:
		tries += 1
		var p := Vector2(rng.randf_range(-lim, lim), rng.randf_range(-lim, lim))
		if not _village_ok(p, tries > 300):
			continue
		var kind := &"levant"
		if bid == 1:
			kind = &"oasis"
		elif bid == 3 and coast_dist(p.x, p.y) < 300.0:
			kind = &"fishing"
		villages.append({"pos": p, "yaw": rng.randf() * TAU, "r": rng.randf_range(34.0, 46.0), "kind": kind})


func _village_ok(p: Vector2, relaxed: bool) -> bool:
	for s in slots:
		var sp: Vector3 = s.pos
		if p.distance_to(Vector2(sp.x, sp.z)) < (330.0 if relaxed else 400.0):
			return false
	for v in villages:
		if p.distance_to(v.pos) < (260.0 if relaxed else 330.0):
			return false
	for r in rivers:
		var rd := river_dist(r, p.x, p.y)
		if rd.x < float(r.w) + 50.0:
			return false
		if not relaxed and bid in [0, 2] and not r.trib and rd.x > 420.0:
			return false
	if not coast.is_empty() and coast_dist(p.x, p.y) < 100.0:
		return false
	var a: Vector3 = slots[0].pos
	var b: Vector3 = slots[1].pos
	if not relaxed and _seg_dist(p, Vector2(a.x, a.z), Vector2(b.x, b.z)) < 90.0:
		return false
	return true


static func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
	return p.distance_to(a + ab * t)


func _plan_pads() -> void:
	pads.clear()
	for s in slots:
		var sp: Vector3 = s.pos
		pads.append({"pos": Vector2(sp.x, sp.z), "r_in": 78.0, "r_out": 175.0, "h": 0.0, "w": 1.0, "base": true})
	for v in villages:
		pads.append({"pos": v.pos, "r_in": float(v.r) * 0.9, "r_out": float(v.r) + 70.0, "h": 0.0, "w": 0.85, "base": false})


# =============================================================================
# 2. SHARED CONTEXT for worker threads
# Every hot loop runs as a method of a Ctx subclass and touches only its own
# members (Godot serialises cross-object access through a global lock).
# =============================================================================
class Ctx:
	extends RefCounted
	var bid := 0
	var half := 768.0
	var n := 0
	var cn := 0
	var c0 := 0.0
	var coff := 0
	var m := 0
	var rn := 0                ## raw grid samples per side (8 m)
	var water_level := -1000.0
	var p_detail := 0.6
	var p_rock := 0.5
	var nriv := 0
	var npad := 0
	var nford := 0
	var rp := PackedFloat32Array()
	var rprof := PackedFloat32Array()
	var cp := PackedFloat32Array()
	var pp := PackedFloat32Array()
	var fp := PackedFloat32Array()
	var raw8 := PackedFloat32Array()
	var cliff8 := PackedFloat32Array()
	var ch := PackedFloat32Array()
	var c_blur := PackedFloat32Array()
	var c_rd := PackedFloat32Array()
	var c_rs := PackedFloat32Array()
	var c_rw := PackedFloat32Array()
	var c_rk := PackedByteArray()
	var c_road := PackedFloat32Array()
	var c_roadh := PackedFloat32Array()
	var c_roadw := PackedFloat32Array()
	var c_pad := PackedFloat32Array()
	var c_coast := PackedFloat32Array()
	var tile_a := PackedFloat32Array()
	var tile_b := PackedFloat32Array()
	var bw := PackedFloat32Array()
	var tx := PackedFloat32Array()
	var tx_r0 := 0
	var h := PackedFloat32Array()
	var nz_base: FastNoiseLite
	var nz_hill: FastNoiseLite
	var nz_ridge: FastNoiseLite
	var nz_mask: FastNoiseLite
	var nz_valley: FastNoiseLite
	var nz_plat: FastNoiseLite
	var nz_dune: FastNoiseLite

	# ------------------------------------------------------------------ landform
	func raw_height(x: float, z: float) -> float:
		var b := nz_base.get_noise_2d(x, z)
		var mk := nz_mask.get_noise_2d(x, z)
		match bid:
			1:
				var p := nz_plat.get_noise_2d(x, z)
				var hgt := 12.0 + 20.0 * b + 9.0 * mk
				# mesas and escarpments
				hgt += 24.0 * smoothstep(0.10, 0.15, p) + 13.0 * smoothstep(0.37, 0.41, p)
				# dune seas in the low ground
				var sand := smoothstep(0.05, 0.35, -p) * smoothstep(-0.3, 0.2, mk)
				if sand > 0.01:
					var dn := nz_dune.get_noise_2d(x * 0.55 + z * 0.25, z * 1.6 - x * 0.2)
					hgt += sand * 7.0 * dn * dn
				# wadi gullies on the plateaus
				var vl := 1.0 - smoothstep(0.0, 0.12, absf(nz_valley.get_noise_2d(x, z)))
				hgt -= 5.0 * vl * vl * smoothstep(0.05, 0.2, p)
				return hgt
			_:
				var hl := nz_hill.get_noise_2d(x, z)
				var r := nz_ridge.get_noise_2d(x, z) * 0.5 + 0.5
				var vl := 1.0 - smoothstep(0.0, 0.17, absf(nz_valley.get_noise_2d(x, z)))
				vl = vl * vl * (3.0 - 2.0 * vl)
				match bid:
					4:
						# Hula / Ghab: a flat, low basin with gentle firm rises and a hill rim
						var hills := smoothstep(0.3, 0.75, mk)
						return 3.0 + 1.3 * b + 0.8 * hl + hills * (9.0 * hl + 12.0 * r * r)
					2:
						var hills := smoothstep(-0.35, 0.35, mk)
						return 26.0 + 24.0 * b + hills * (28.0 * hl + 24.0 * r * r) + 10.0 * mk - hills * 11.0 * vl
					3:
						var hills := smoothstep(-0.25, 0.45, mk)
						return 16.0 + 16.0 * b + hills * (19.0 * hl + 16.0 * r * r) + 7.0 * mk - hills * 8.0 * vl
					_:
						var hills := smoothstep(-0.3, 0.4, mk)
						return 34.0 + 32.0 * b + hills * (36.0 * hl + 30.0 * r * r) + 13.0 * mk - (4.0 + hills * 13.0) * vl

	func cliff_noise(x: float, z: float) -> float:
		return smoothstep(0.25, 0.45, nz_plat.get_noise_2d(x * 0.7, z * 0.7))

	func marsh_noise(x: float, z: float) -> float:
		## Swamp field 0..1: broad basins broken into a mosaic of shallow pools, mud and reed
		## islands (~100 m), threaded by winding open-water leads and smaller creeks; off the
		## hills and away from the map edge.
		var basin := smoothstep(-0.2, 0.22, nz_plat.get_noise_2d(x * 0.8 + 311.0, z * 0.8 - 157.0))
		var pools := smoothstep(-0.25, 0.3, nz_hill.get_noise_2d(x * 3.1 + 91.0, z * 3.1 - 47.0))
		var lead := 1.0 - smoothstep(0.0, 0.06, absf(nz_valley.get_noise_2d(x, z)))
		var creek := 1.0 - smoothstep(0.0, 0.045, absf(nz_valley.get_noise_2d(x * 2.3 - 500.0, z * 2.3 + 220.0)))
		var hills := smoothstep(0.25, 0.6, nz_mask.get_noise_2d(x, z))
		var f := basin * (0.22 + 0.78 * pools)
		f = maxf(f, maxf(lead * 0.95, creek * 0.8 * smoothstep(0.0, 0.5, basin + 0.25)))
		var edge := 1.0 - smoothstep(half - 170.0, half - 50.0, maxf(absf(x), absf(z)))
		return clampf(f * (1.0 - hills) * edge, 0.0, 1.0)

	func marsh_at(x: float, z: float) -> float:
		## Bilinear sample of the 8 m swamp field (cliff8 holds it on marsh maps).
		var fx := clampf((x - c0) / 8.0, 0.0, rn - 1.001)
		var fz := clampf((z - c0) / 8.0, 0.0, rn - 1.001)
		var i := int(fx)
		var j := int(fz)
		var tx_ := fx - i
		var tz_ := fz - j
		var q := j * rn + i
		return lerpf(lerpf(cliff8[q], cliff8[q + 1], tx_), lerpf(cliff8[q + rn], cliff8[q + rn + 1], tx_), tz_)

	func coast_shape(land: float, cd: float, cliff: float) -> float:
		if cd < 0.0:
			var floor_h := -1.2 - 11.0 * smoothstep(0.0, -220.0, cd)
			return lerpf(floor_h, floor_h - 3.0, cliff)
		var beach := 0.25 + cd * 0.045
		var inland := maxf(land, 4.0)
		var hgt := lerpf(beach, inland, smoothstep(30.0, 170.0, cd))
		if cliff > 0.0:
			var cl := lerpf(-1.0, inland + 10.0, smoothstep(1.0, 16.0, cd))
			hgt = lerpf(hgt, maxf(hgt, cl), cliff)
		return hgt

	# ------------------------------------------------------------- flat features
	func f_meander(b: int, lu: float) -> Vector2:
		var vc := 0.0
		var dv := 0.0
		for k in 3:
			var a := rp[b + 6 + k]
			var f := rp[b + 9 + k]
			var arg := f * lu + rp[b + 12 + k]
			vc += a * sin(arg)
			dv += a * f * cos(arg)
		return Vector2(vc, dv)

	func f_river_dist(b: int, x: float, z: float) -> Vector2:
		var dx := x - rp[b]
		var dz := z - rp[b + 1]
		var lu := dx * rp[b + 2] + dz * rp[b + 3]
		var lv := dx * rp[b + 4] + dz * rp[b + 5]
		var u0 := rp[b + 15]
		var u1 := rp[b + 16]
		if lu < u0 or lu > u1:
			var ue := u0 if lu < u0 else u1
			var me := f_meander(b, ue)
			var ex := rp[b] + rp[b + 2] * ue + rp[b + 4] * me.x
			var ez := rp[b + 1] + rp[b + 3] * ue + rp[b + 5] * me.x
			return Vector2(Vector2(x - ex, z - ez).length(), ue)
		var mv := f_meander(b, lu)
		return Vector2(absf(lv - mv.x) / sqrt(1.0 + mv.y * mv.y), lu)

	func f_river_surface(b: int, lu: float) -> float:
		var cnt := int(rp[b + 22])
		if cnt < 2:
			return 0.0
		var off := int(rp[b + 21])
		var f := clampf((lu - rp[b + 17]) / rp[b + 18], 0.0, cnt - 1.001)
		var i := int(f)
		return lerpf(rprof[off + i], rprof[off + i + 1], f - i)

	func f_river_width(b: int, lu: float) -> float:
		return rp[b + 19] * (1.0 + 0.22 * sin(lu * 0.011 + rp[b + 13]) + 0.1 * sin(lu * 0.037 + rp[b + 14]))

	func f_coast_dist(x: float, z: float) -> float:
		if cp.is_empty():
			return 1.0e6
		var dx := x - cp[0]
		var dz := z - cp[1]
		var lu := dx * cp[2] + dz * cp[3]
		var lv := dx * cp[4] + dz * cp[5]
		var vc := 0.0
		var dv := 0.0
		for k in 3:
			var a := cp[6 + k]
			var f := cp[9 + k]
			var arg := f * lu + cp[12 + k]
			vc += a * sin(arg)
			dv += a * f * cos(arg)
		return (lv - vc) / sqrt(1.0 + dv * dv)

	func raw_at(x: float, z: float) -> float:
		## Catmull-Rom sample of the 8 m raw grid (the shaped landform before features).
		var fx := clampf((x - c0) / 8.0, 1.0, rn - 3.001)
		var fz := clampf((z - c0) / 8.0, 1.0, rn - 3.001)
		var i := int(fx)
		var j := int(fz)
		var tx_ := fx - i
		var tz := fz - j
		var acc := 0.0
		for dj in 4:
			var wz := _cr(tz, dj)
			var row := (j - 1 + dj) * rn + i - 1
			acc += wz * (raw8[row] * _cr(tx_, 0) + raw8[row + 1] * _cr(tx_, 1) + raw8[row + 2] * _cr(tx_, 2) + raw8[row + 3] * _cr(tx_, 3))
		return acc

	static func _cr(t: float, k: int) -> float:
		match k:
			0:
				return ((-t + 2.0) * t - 1.0) * t * 0.5
			1:
				return ((3.0 * t - 5.0) * t * t + 2.0) * 0.5
			2:
				return ((-3.0 * t + 4.0) * t + 1.0) * t * 0.5
			_:
				return (t - 1.0) * t * t * 0.5


# ------------------------------------------------------------------ raw (8 m)
class RawWorker:
	extends Ctx
	var j0 := 0
	var j1 := 0
	var out := PackedFloat32Array()
	var out_cliff := PackedFloat32Array()

	func run() -> void:
		var cnt := (j1 - j0) * rn
		out.resize(cnt)
		out_cliff.resize(cnt if bid == 3 or bid == 4 else 0)
		var k := 0
		for j in range(j0, j1):
			var z := c0 + j * 8.0
			for i in rn:
				var x := c0 + i * 8.0
				out[k] = raw_height(x, z)
				if bid == 3:
					out_cliff[k] = cliff_noise(x, z)
				elif bid == 4:
					out_cliff[k] = marsh_noise(x, z)
				k += 1


# ------------------------------------------------------------ coarse (4 m)
class CoarseWorker:
	extends Ctx
	var j0 := 0
	var j1 := 0
	var hh := PackedFloat32Array()
	var rd := PackedFloat32Array()
	var rs := PackedFloat32Array()
	var rw := PackedFloat32Array()
	var rk := PackedByteArray()
	var pad := PackedFloat32Array()
	var cst := PackedFloat32Array()

	func run() -> void:
		## Fully inlined: method calls from worker threads serialise on a global lock.
		var cnt := (j1 - j0) * cn
		hh.resize(cnt)
		rd.resize(cnt)
		rs.resize(cnt)
		rw.resize(cnt)
		rk.resize(cnt)
		pad.resize(cnt)
		cst.resize(cnt)
		var k := 0
		for j in range(j0, j1):
			var z := c0 + j * 4.0
			var rj := j >> 1
			var jodd := (j & 1) == 1
			var rows0 := clampi(rj - 1, 0, rn - 1) * rn
			var rows1 := clampi(rj, 0, rn - 1) * rn
			var rows2 := clampi(rj + 1, 0, rn - 1) * rn
			var rows3 := clampi(rj + 2, 0, rn - 1) * rn
			for i in cn:
				var x := c0 + i * 4.0
				var ri_ := i >> 1
				var c1 := mini(ri_, rn - 1)
				var hgt := 0.0
				if (i & 1) == 0:
					if not jodd:
						hgt = raw8[rows1 + c1]
					else:
						hgt = (-raw8[rows0 + c1] + 9.0 * raw8[rows1 + c1] + 9.0 * raw8[rows2 + c1] - raw8[rows3 + c1]) * 0.0625
				else:
					var cm := maxi(ri_ - 1, 0)
					var c2 := mini(ri_ + 1, rn - 1)
					var c3 := mini(ri_ + 2, rn - 1)
					var v1 := (-raw8[rows1 + cm] + 9.0 * raw8[rows1 + c1] + 9.0 * raw8[rows1 + c2] - raw8[rows1 + c3]) * 0.0625
					if not jodd:
						hgt = v1
					else:
						var v0 := (-raw8[rows0 + cm] + 9.0 * raw8[rows0 + c1] + 9.0 * raw8[rows0 + c2] - raw8[rows0 + c3]) * 0.0625
						var v2 := (-raw8[rows2 + cm] + 9.0 * raw8[rows2 + c1] + 9.0 * raw8[rows2 + c2] - raw8[rows2 + c3]) * 0.0625
						var v3 := (-raw8[rows3 + cm] + 9.0 * raw8[rows3 + c1] + 9.0 * raw8[rows3 + c2] - raw8[rows3 + c3]) * 0.0625
						hgt = (-v0 + 9.0 * v1 + 9.0 * v2 - v3) * 0.0625
				# --- coast
				var cd := 1.0e6
				if bid == 3:
					var dx := x - cp[0]
					var dz := z - cp[1]
					var lu := dx * cp[2] + dz * cp[3]
					var lv := dx * cp[4] + dz * cp[5]
					var e0 := cp[9] * lu + cp[12]
					var e1 := cp[10] * lu + cp[13]
					var e2 := cp[11] * lu + cp[14]
					var vc := cp[6] * sin(e0) + cp[7] * sin(e1) + cp[8] * sin(e2)
					var dv := cp[6] * cp[9] * cos(e0) + cp[7] * cp[10] * cos(e1) + cp[8] * cp[11] * cos(e2)
					cd = (lv - vc) / sqrt(1.0 + dv * dv)
					var cliff := cliff8[rows1 + c1]
					if cd < 0.0:
						var floor_h := -1.2 - 11.0 * smoothstep(0.0, -220.0, cd)
						hgt = lerpf(floor_h, floor_h - 3.0, cliff)
					else:
						var inland := maxf(hgt, 4.0)
						var hb := lerpf(0.25 + cd * 0.045, inland, smoothstep(30.0, 170.0, cd))
						if cliff > 0.0:
							var cl := lerpf(-1.0, inland + 10.0, smoothstep(1.0, 16.0, cd))
							hb = lerpf(hb, maxf(hb, cl), cliff)
						hgt = hb
				# --- rivers / wadis: valley floors
				var best_d := 1.0e6
				var best_s := -1000.0
				var best_w := 0.0
				var best_k := 0
				for ri in nriv:
					var b := ri * 28
					var dx := x - rp[b]
					var dz := z - rp[b + 1]
					var lu := dx * rp[b + 2] + dz * rp[b + 3]
					var lv := dx * rp[b + 4] + dz * rp[b + 5]
					var luc := clampf(lu, rp[b + 15], rp[b + 16])
					var e0 := rp[b + 9] * luc + rp[b + 12]
					var e1 := rp[b + 10] * luc + rp[b + 13]
					var e2 := rp[b + 11] * luc + rp[b + 14]
					var vc := rp[b + 6] * sin(e0) + rp[b + 7] * sin(e1) + rp[b + 8] * sin(e2)
					var d := 0.0
					if lu == luc:
						var dv := rp[b + 6] * rp[b + 9] * cos(e0) + rp[b + 7] * rp[b + 10] * cos(e1) + rp[b + 8] * rp[b + 11] * cos(e2)
						d = absf(lv - vc) / sqrt(1.0 + dv * dv)
					else:
						var ex := rp[b] + rp[b + 2] * luc + rp[b + 4] * vc - x
						var ez := rp[b + 1] + rp[b + 3] * luc + rp[b + 5] * vc - z
						d = sqrt(ex * ex + ez * ez)
					var fl := rp[b + 23]
					var sd := rp[b + 24]
					if d < fl + sd or d < best_d:
						var pc := int(rp[b + 22])
						var s := 0.0
						if pc >= 2:
							var off := int(rp[b + 21])
							var f := clampf((luc - rp[b + 17]) / rp[b + 18], 0.0, pc - 1.001)
							var fi := int(f)
							s = lerpf(rprof[off + fi], rprof[off + fi + 1], f - fi)
						var rkind := int(rp[b + 20])
						if d < fl + sd:
							var floor_h := s + (0.9 if rkind == 3 else 1.3) + 0.012 * d
							if bid == 2:
								floor_h = s + 1.6 + 0.006 * d
							var t := 1.0 - smoothstep(fl, fl + sd, d)
							t = t * t * (3.0 - 2.0 * t)
							if hgt > floor_h:
								hgt = lerpf(hgt, floor_h, t)
							else:
								hgt = lerpf(hgt, floor_h, t * 0.6)
						if d < best_d:
							best_d = d
							best_s = s
							best_w = rp[b + 19] * (1.0 + 0.22 * sin(luc * 0.011 + rp[b + 13]) + 0.1 * sin(luc * 0.037 + rp[b + 14]))
							best_k = rkind
				# --- flatten pads
				var pw := 0.0
				for pi in npad:
					var q := pi * 6
					var ddx := x - pp[q]
					var ddz := z - pp[q + 1]
					var dist := sqrt(ddx * ddx + ddz * ddz)
					var ro := pp[q + 3]
					if dist < ro:
						var t := 1.0 - smoothstep(pp[q + 2], ro, dist)
						t = t * t * (3.0 - 2.0 * t) * pp[q + 5]
						hgt = lerpf(hgt, pp[q + 4], t)
						pw = maxf(pw, t)
				hh[k] = hgt
				rd[k] = best_d
				rs[k] = best_s
				rw[k] = best_w
				rk[k] = best_k
				pad[k] = pw
				cst[k] = cd
				k += 1


# ------------------------------------------------- x-upsample of coarse rows
class TxWorker:
	extends Ctx
	var r0 := 0
	var r1 := 0
	var out := PackedFloat32Array()

	func run() -> void:
		out.resize((r1 - r0) * n)
		var k := 0
		for r in range(r0, r1):
			var row := r * cn
			for i in n:
				var b := row + coff + (i >> 2) - 1
				var ph := (i & 3) * 4
				out[k] = ch[b] * bw[ph] + ch[b + 1] * bw[ph + 1] + ch[b + 2] * bw[ph + 2] + ch[b + 3] * bw[ph + 3]
				k += 1


# ------------------------------------------------------------------ fine (1 m)
class FineWorker:
	extends Ctx
	var j0 := 0
	var j1 := 0
	var out := PackedFloat32Array()
	var minmax := PackedFloat32Array()

	func run() -> void:
		var det := p_detail
		var rockp := p_rock
		out.resize((j1 - j0) * n)
		var chunks := int(ceil((n - 1) / 128.0))
		minmax.resize(chunks * 2)
		for c in chunks:
			minmax[c * 2] = INF
			minmax[c * 2 + 1] = -INF
		var k := 0
		for j in range(j0, j1):
			var cz := coff + (j >> 2)
			var phz := (j & 3) * 4
			var tr := (cz - 1 - tx_r0) * n
			var tzf := (j & 3) * 0.25
			var z := -half + j
			var tbj := (j % 197) * 197
			var taj := (j & 255) * 256
			var w0 := bw[phz]
			var w1 := bw[phz + 1]
			var w2 := bw[phz + 2]
			var w3 := bw[phz + 3]
			for i in n:
				var hgt := tx[tr + i] * w0 + tx[tr + n + i] * w1 + tx[tr + 2 * n + i] * w2 + tx[tr + 3 * n + i] * w3
				var c := cz * cn + coff + (i >> 2)
				var txf := (i & 3) * 0.25
				var x := -half + i
				var pw := lerpf(lerpf(c_pad[c], c_pad[c + 1], txf), lerpf(c_pad[c + cn], c_pad[c + cn + 1], txf), tzf)
				var bl := lerpf(lerpf(c_blur[c], c_blur[c + 1], txf), lerpf(c_blur[c + cn], c_blur[c + cn + 1], txf), tzf)
				# detail: rougher on convex ground (rocky crests), calm on pads
				var convex := clampf((hgt - bl) * 0.12, -1.0, 1.0)
				var amp := det * (1.0 - 0.85 * pw) * (0.7 + 0.6 * maxf(convex, 0.0) * (1.0 + rockp))
				var da := tile_a[taj + (i & 255)]
				var db := tile_b[tbj + (i % 197)]
				hgt += (da + db * 0.35) * amp
				if bid == 4:
					# swamp: shallow pools (0.2-0.9 m) between sedge hummocks, below the water level
					var mfx := clampf((x - c0) * 0.125, 0.0, rn - 1.001)
					var mfz := clampf((z - c0) * 0.125, 0.0, rn - 1.001)
					var mi_ := int(mfx)
					var mj_ := int(mfz)
					var mq := mj_ * rn + mi_
					mfx -= mi_
					mfz -= mj_
					var mf := lerpf(lerpf(cliff8[mq], cliff8[mq + 1], mfx), lerpf(cliff8[mq + rn], cliff8[mq + rn + 1], mfx), mfz)
					if mf > 0.02:
						var dep := clampf(mf * 0.95 - 0.28 + (da * 0.6 + db * 0.4) * 0.42, -0.45, 1.0)
						hgt = lerpf(hgt, water_level - dep, smoothstep(0.02, 0.3, mf))
				# road: graded, slightly sunken, with ruts
				if c_road[c] < 24.0:
					var rdist := lerpf(lerpf(c_road[c], c_road[c + 1], txf), lerpf(c_road[c + cn], c_road[c + cn + 1], txf), tzf)
					var rwid := maxf(maxf(c_roadw[c], c_roadw[c + 1]), maxf(c_roadw[c + cn], c_roadw[c + cn + 1]))
					if rdist < rwid + 7.0:
						var rh := lerpf(lerpf(c_roadh[c], c_roadh[c + 1], txf), lerpf(c_roadh[c + cn], c_roadh[c + cn + 1], txf), tzf)
						var t := 1.0 - smoothstep(rwid - 0.6, rwid + 7.0, rdist)
						t = t * t * (3.0 - 2.0 * t)
						var sunk := 0.14 * (1.0 - smoothstep(rwid - 1.2, rwid + 0.4, rdist))
						sunk += 0.05 * (1.0 - smoothstep(0.0, 0.5, absf(rdist - rwid * 0.45)))
						hgt = lerpf(hgt, rh - sunk + da * 0.03, t)
				# river channel
				var kind := c_rk[c]
				if kind > 0 and c_rd[c] < c_rw[c] + 14.0:
					var dr := lerpf(lerpf(c_rd[c], c_rd[c + 1], txf), lerpf(c_rd[c + cn], c_rd[c + cn + 1], txf), tzf)
					var surf := lerpf(lerpf(c_rs[c], c_rs[c + 1], txf), lerpf(c_rs[c + cn], c_rs[c + cn + 1], txf), tzf)
					var rwh := lerpf(lerpf(c_rw[c], c_rw[c + 1], txf), lerpf(c_rw[c + cn], c_rw[c + cn + 1], txf), tzf)
					var depth := 0.55
					if kind == 2:
						depth = 2.6
					elif kind == 3:
						depth = 1.3
					var q := clampf(dr / maxf(rwh, 0.5), 0.0, 3.0)
					var bed := surf - depth * maxf(0.0, 1.0 - q * q) + 0.25 * q - 0.15 + db * 0.06
					if kind == 3:
						bed = surf - depth * maxf(0.0, 1.0 - q * q * q * q) + 0.4 * q + db * 0.08
					var bt := smoothstep(1.0, 1.0 + 9.0 / maxf(rwh, 1.0), q)
					var shaped := lerpf(bed, maxf(hgt, bed), bt)
					hgt = minf(hgt, shaped) if q < 1.0 else lerpf(shaped, hgt, bt)
					for fi in nford:
						var fq := fi * 7
						var fdx := fp[fq + 2]
						var fdz := fp[fq + 3]
						var ox := x - fp[fq]
						var oz := z - fp[fq + 1]
						var lx := ox * fdx + oz * fdz
						var lz := -ox * fdz + oz * fdx
						var hl := fp[fq + 4] * 0.5
						var hw := fp[fq + 5] * 0.5
						if absf(lx) < hl + 6.0 and absf(lz) < hw + 6.0:
							var ft := (1.0 - smoothstep(hw - 1.0, hw + 5.0, absf(lz))) * (1.0 - smoothstep(hl - 2.0, hl + 6.0, absf(lx)))
							hgt = lerpf(hgt, maxf(hgt, fp[fq + 6] - 0.32 + 0.02 * da), ft)
				out[k] = hgt
				var ci := mini(i >> 7, chunks - 1)
				if hgt < minmax[ci * 2]:
					minmax[ci * 2] = hgt
				if hgt > minmax[ci * 2 + 1]:
					minmax[ci * 2 + 1] = hgt
				k += 1


# --------------------------------------------------------------- control (2 m)
class CtlWorker:
	extends Ctx
	var b0 := 0
	var b1 := 0
	var a := PackedByteArray()
	var b := PackedByteArray()
	var wm := PackedByteArray()
	var mk := PackedByteArray()
	var sp := PackedByteArray()

	func run() -> void:
		var rows := b1 - b0
		a.resize(rows * m * 4)
		b.resize(rows * m * 4)
		wm.resize(rows * m)
		mk.resize(rows * m if bid == 4 else 0)
		sp.resize(rows * m)
		var base_wet := 0.25
		if bid == 1:
			base_wet = 0.02
		elif bid == 2:
			base_wet = 0.3
		elif bid == 4:
			base_wet = 0.4
		var k := 0
		for bj in range(b0, b1):
			var j := bj * 2
			var z := -half + j
			for ai in m:
				var i := ai * 2
				var x := -half + i
				var hc := h[j * n + i]
				var il := maxi(i - 2, 0)
				var ir := mini(i + 2, n - 1)
				var jd := maxi(j - 2, 0)
				var ju := mini(j + 2, n - 1)
				var dx := (h[j * n + ir] - h[j * n + il]) / float(ir - il)
				var dz := (h[ju * n + i] - h[jd * n + i]) / float(ju - jd)
				var slope := 1.0 - 1.0 / sqrt(1.0 + dx * dx + dz * dz)
				var cz := coff + (j >> 2)
				var cx := coff + (i >> 2)
				var c := cz * cn + cx
				var tzf := (j & 3) * 0.25
				var txf := (i & 3) * 0.25
				var road_m := 0.0
				if c_road[c] < 20.0:
					var rdd := lerpf(lerpf(c_road[c], c_road[c + 1], txf), lerpf(c_road[c + cn], c_road[c + cn + 1], txf), tzf)
					var rwid := maxf(c_roadw[c], 2.2)
					road_m = 1.0 - smoothstep(rwid - 0.9, rwid + 1.1, rdd)
				var kind := c_rk[c]
				var wet := 0.0
				var wmv := 0
				var ford := false
				if kind == 1 or kind == 2:
					var dr := c_rd[c]
					var rwh := c_rw[c]
					wet = 1.0 - smoothstep(rwh + 1.0, rwh + 34.0, dr)
					var depth := c_rs[c] - hc
					if depth > 0.02 and dr < rwh + 4.0:
						wmv = 2 if depth > 0.85 else 1
						for f in nford:
							var fq := f * 7
							var fdx := fp[fq + 2]
							var fdz := fp[fq + 3]
							var ox := x - fp[fq]
							var oz := z - fp[fq + 1]
							var lx := ox * fdx + oz * fdz
							var lz := -ox * fdz + oz * fdx
							if absf(lx) < fp[fq + 4] * 0.5 + 2.0 and absf(lz) < fp[fq + 5] * 0.5 + 0.5:
								wmv = 1
								ford = true
				elif kind == 3:
					wet = 0.35 * (1.0 - smoothstep(c_rw[c], c_rw[c] + 25.0, c_rd[c]))
				var cd := c_coast[c]
				if bid == 3:
					if hc < water_level - 0.02:
						wmv = 2 if water_level - hc > 0.85 else 1
					wet = maxf(wet, 1.0 - smoothstep(-2.0, 14.0, cd))
				var mf := 0.0
				if bid == 4:
					var mfx := clampf((x - c0) * 0.125, 0.0, rn - 1.001)
					var mfz := clampf((z - c0) * 0.125, 0.0, rn - 1.001)
					var mi_ := int(mfx)
					var mj_ := int(mfz)
					var mq := mj_ * rn + mi_
					mfx -= mi_
					mfz -= mj_
					mf = lerpf(lerpf(cliff8[mq], cliff8[mq + 1], mfx), lerpf(cliff8[mq + rn], cliff8[mq + rn + 1], mfx), mfz)
					if hc < water_level - 0.02 and road_m < 0.5:
						wmv = 2 if water_level - hc > 0.95 else 1
					# standing water, then a fringe of saturated mud and wet meadow on the ground
					# just above the water line (hummocks and islands drier); causeways stay firm
					var fringe := (1.0 - smoothstep(0.05, 0.9, hc - water_level)) * smoothstep(0.04, 0.22, mf)
					wet = maxf(wet, maxf(clampf(mf * 1.6 - 0.1, 0.0, 1.0), fringe) * (1.0 - road_m))
					if wmv > 0:
						wet = maxf(wet, 0.96)
				var valley := clampf((c_blur[c] - hc) * 0.08, 0.0, 1.0)
				var ridge := clampf((hc - c_blur[c]) * 0.06, 0.0, 1.0)
				wet = clampf(maxf(wet, base_wet + valley * 0.45), 0.0, 1.0)
				var rock := smoothstep(0.12, 0.3, slope)
				rock = maxf(rock, smoothstep(0.35, 0.9, ridge + tile_a[((j * 3) & 255) * 256 + ((i * 3) & 255)] * 0.25) * p_rock)
				rock *= 1.0 - road_m
				var sand := 0.0
				if bid == 1:
					sand = smoothstep(0.05, 0.3, 1.0 - rock * 1.4) * (1.0 - valley * 0.3)
					if kind == 3 and c_rd[c] < c_rw[c] + 6.0:
						sand *= 0.4
				elif bid == 3:
					sand = (1.0 - smoothstep(18.0, 45.0, cd + tile_a[(j & 255) * 256 + (i & 255)] * 10.0)) * (1.0 - rock)
				elif kind > 0 and c_rd[c] < c_rw[c] + 3.0:
					sand = 0.5
				var fert := clampf((0.35 + wet * 0.9) * (1.0 - rock) * (1.0 - sand) * (1.0 - road_m), 0.0, 1.0)
				if bid == 1:
					fert *= 0.25 + wet
				if wmv > 0:
					fert = 0.0
				a[k * 4] = int(road_m * 255.0)
				a[k * 4 + 1] = 0
				a[k * 4 + 2] = int(wet * 255.0)
				a[k * 4 + 3] = 0
				b[k * 4] = 0
				b[k * 4 + 1] = int(rock * 255.0)
				b[k * 4 + 2] = int(clampf(sand, 0.0, 1.0) * 255.0)
				b[k * 4 + 3] = int(fert * 255.0)
				wm[k] = wmv
				if bid == 4:
					mk[k] = int(mf * 255.0)
				# ground speed (TerrainApi.ground_speed): wading by depth, mud, sand; firm roads/fords
				var spd := 1.0
				if wmv != 0:
					if not ford:
						var surf := water_level if water_level > -500.0 else -INF
						if kind == 1 or kind == 2:
							surf = maxf(surf, c_rs[c])
						spd = clampf(1.0 - (surf - hc) * 0.7, 0.3, 1.0) if wmv == 1 else 0.3
				elif road_m > 0.5:
					spd = 1.0
				elif wet > 0.882 and bid != 1:
					spd = 0.55
				elif sand > 0.5:
					spd = 0.85
				sp[k] = int(spd * 255.0)
				k += 1


# =============================================================================
# 3. CONTEXT BINDING + main-thread fitting
# =============================================================================
var ctx: Ctx                     ## main-thread context (noise + flat tables)
var rn := 0
var raw8 := PackedFloat32Array()
var cliff8 := PackedFloat32Array()
var _bw := PackedFloat32Array()
var _tx := PackedFloat32Array()
var _tx_r0 := 0


func _noise(sd: int, freq: float, octaves: int, ridged := false, warp := 0.0, warp_freq := 0.002) -> FastNoiseLite:
	var nz := FastNoiseLite.new()
	nz.seed = sd
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.frequency = freq
	nz.fractal_type = FastNoiseLite.FRACTAL_RIDGED if ridged else FastNoiseLite.FRACTAL_FBM
	nz.fractal_octaves = octaves
	nz.fractal_lacunarity = 2.07
	nz.fractal_gain = 0.48
	if warp > 0.0:
		nz.domain_warp_enabled = true
		nz.domain_warp_type = FastNoiseLite.DOMAIN_WARP_SIMPLEX_REDUCED
		nz.domain_warp_amplitude = warp
		nz.domain_warp_frequency = warp_freq
		nz.domain_warp_fractal_type = FastNoiseLite.DOMAIN_WARP_FRACTAL_PROGRESSIVE
		nz.domain_warp_fractal_octaves = 3
	return nz


func _make_noise() -> void:
	ctx = Ctx.new()
	ctx.nz_base = _noise(seed, 0.00085, 5, false, 140.0, 0.0011)
	ctx.nz_hill = _noise(seed + 11, 0.0021, 4, false, 70.0, 0.003)
	ctx.nz_ridge = _noise(seed + 17, 0.0013, 4, true, 120.0, 0.0018)
	ctx.nz_mask = _noise(seed + 31, 0.0007, 3)
	ctx.nz_valley = _noise(seed + 41, 0.0016, 3, false, 160.0, 0.0012)
	ctx.nz_plat = _noise(seed + 47, 0.0012, 4, false, 60.0, 0.004)
	ctx.nz_dune = _noise(seed + 59, 0.006, 2, true)
	rn = int((size + 2.0 * MARGIN) / 8.0) + 1
	_bind(ctx, false)


func _bind(w: Ctx, dup_noise: bool) -> void:
	## Give a context its own references to all read-only data.
	w.bid = bid
	w.half = half
	w.n = n
	w.cn = cn
	w.c0 = c0
	w.coff = coff
	w.m = m
	w.rn = rn
	w.water_level = water_level
	w.p_detail = p_detail
	w.p_rock = p_rock
	w.nriv = nriv
	w.npad = npad
	w.nford = nford
	w.rp = rp
	w.rprof = rprof
	w.cp = cp
	w.pp = pp
	w.fp = fp
	w.raw8 = raw8
	w.cliff8 = cliff8
	w.ch = ch
	w.c_blur = c_blur
	w.c_rd = c_rd
	w.c_rs = c_rs
	w.c_rw = c_rw
	w.c_rk = c_rk
	w.c_road = c_road
	w.c_roadh = c_roadh
	w.c_roadw = c_roadw
	w.c_pad = c_pad
	w.c_coast = c_coast
	w.tile_a = tile_a
	w.tile_b = tile_b
	w.bw = _bw
	w.tx = _tx
	w.tx_r0 = _tx_r0
	w.h = h
	if w != ctx:
		if dup_noise:
			w.nz_base = ctx.nz_base.duplicate()
			w.nz_hill = ctx.nz_hill.duplicate()
			w.nz_ridge = ctx.nz_ridge.duplicate()
			w.nz_mask = ctx.nz_mask.duplicate()
			w.nz_valley = ctx.nz_valley.duplicate()
			w.nz_plat = ctx.nz_plat.duplicate()
			w.nz_dune = ctx.nz_dune.duplicate()


func raw_height(x: float, z: float) -> float:
	## Raw landform incl. coast shaping (main thread, noise evaluated directly).
	var hq := ctx.raw_height(x, z)
	if bid == 3:
		hq = ctx.coast_shape(hq, coast_dist(x, z), ctx.cliff_noise(x, z))
	return hq


func _fit_rivers() -> void:
	## Give each river a descending water-surface profile that sits in the raw landform.
	for ri in rivers.size():
		var r: Dictionary = rivers[ri]
		var u0: float = r.u0
		var u1: float = r.u1
		var cnt := 48
		var du := (u1 - u0) / (cnt - 1)
		var raw := PackedFloat32Array()
		raw.resize(cnt)
		var v: Vector2 = r.v
		var fl: float = r.floor
		for k in cnt:
			var p := _river_point(r, u0 + du * k)
			var lo := INF
			for s in [-1.0, -0.5, 0.0, 0.5, 1.0]:
				var q: Vector2 = p + v * float(s) * fl
				lo = minf(lo, raw_height(q.x, q.y))
			raw[k] = lo
		var sm := raw.duplicate()
		for _pass in 4:
			var tmp := sm.duplicate()
			for k in cnt:
				tmp[k] = (sm[maxi(k - 1, 0)] + sm[k] * 2.0 + sm[mini(k + 1, cnt - 1)]) * 0.25
			sm = tmp
		var sink := 3.0 if r.wet else 1.5
		if bid == 2:
			sink = 9.0
		for k in cnt:
			sm[k] -= sink
		for k in range(1, cnt):
			sm[k] = minf(sm[k], sm[k - 1] - 0.02)
		if bid == 3:
			for k in cnt:
				var p := _river_point(r, u0 + du * k)
				var cd := coast_dist(p.x, p.y)
				sm[k] = clampf(sm[k], 0.0, 0.2 + clampf(cd, 0.0, 800.0) * 0.02) if cd > -10.0 else -0.5
			for k in range(1, cnt):
				sm[k] = minf(sm[k], sm[k - 1] - 0.005)
		r.prof = sm
		r.pu0 = u0
		r.pdu = du
		if r.trib and ri > 0:
			var main: Dictionary = rivers[0]
			var end_p := _river_point(r, u1)
			var ms := river_surface(main, river_dist(main, end_p.x, end_p.y).y) + 0.05
			var drop := sm[cnt - 1] - ms
			for k in cnt:
				sm[k] -= drop * float(k) / (cnt - 1)
			r.prof = sm


func _fit_pads() -> void:
	for p in pads:
		var c: Vector2 = p.pos
		var acc := 0.0
		for k in 9:
			var a := TAU * k / 9.0
			var q := c + Vector2(cos(a), sin(a)) * float(p.r_in) * 0.3 * float(k % 3)
			acc += raw_height(q.x, q.y)
		var hh := acc / 9.0
		if p.base:
			hh += 3.0
		for r in rivers:
			var rd := river_dist(r, c.x, c.y)
			hh = maxf(hh, river_surface(r, rd.y) + 3.0 + 0.012 * rd.x)
		if bid == 3:
			hh = maxf(hh, 5.0)
		p.h = hh


func flatten_params() -> void:
	nriv = rivers.size()
	rp = PackedFloat32Array()
	rp.resize(nriv * RS)
	rprof = PackedFloat32Array()
	for ri in nriv:
		var r: Dictionary = rivers[ri]
		var b := ri * RS
		var o: Vector2 = r.o
		var u: Vector2 = r.u
		var v: Vector2 = r.v
		rp[b] = o.x
		rp[b + 1] = o.y
		rp[b + 2] = u.x
		rp[b + 3] = u.y
		rp[b + 4] = v.x
		rp[b + 5] = v.y
		for k in 3:
			rp[b + 6 + k] = float(r.amp[k])
			rp[b + 9 + k] = float(r.freq[k])
			rp[b + 12 + k] = float(r.ph[k])
		rp[b + 15] = float(r.u0)
		rp[b + 16] = float(r.u1)
		rp[b + 17] = float(r.pu0)
		rp[b + 18] = float(r.pdu)
		rp[b + 19] = float(r.w)
		rp[b + 20] = float((2 if r.deep else 1) if r.wet else 3)
		var prof: PackedFloat32Array = r.prof
		rp[b + 21] = float(rprof.size())
		rp[b + 22] = float(prof.size())
		rp[b + 23] = float(r.floor)
		rp[b + 24] = float(r.side)
		rp[b + 25] = float(r.depth)
		rprof.append_array(prof)
	cp = PackedFloat32Array()
	if not coast.is_empty():
		cp.resize(15)
		var o: Vector2 = coast.o
		var u: Vector2 = coast.u
		var v: Vector2 = coast.v
		cp[0] = o.x
		cp[1] = o.y
		cp[2] = u.x
		cp[3] = u.y
		cp[4] = v.x
		cp[5] = v.y
		for k in 3:
			cp[6 + k] = float(coast.amp[k])
			cp[9 + k] = float(coast.freq[k])
			cp[12 + k] = float(coast.ph[k])
	npad = pads.size()
	pp = PackedFloat32Array()
	pp.resize(npad * 6)
	for k in npad:
		var p: Dictionary = pads[k]
		var pos: Vector2 = p.pos
		pp[k * 6] = pos.x
		pp[k * 6 + 1] = pos.y
		pp[k * 6 + 2] = float(p.r_in)
		pp[k * 6 + 3] = float(p.r_out)
		pp[k * 6 + 4] = float(p.h)
		pp[k * 6 + 5] = float(p.w)
	fords.clear()
	for c in crossings:
		if c.kind == &"ford":
			fords.append(c)
	nford = fords.size()
	fp = PackedFloat32Array()
	fp.resize(nford * 7)
	for k in nford:
		var f: Dictionary = fords[k]
		var pos: Vector2 = f.pos
		var d: Vector2 = f.dir
		fp[k * 7] = pos.x
		fp[k * 7 + 1] = pos.y
		fp[k * 7 + 2] = d.x
		fp[k * 7 + 3] = d.y
		fp[k * 7 + 4] = float(f.len)
		fp[k * 7 + 5] = float(f.wid)
		fp[k * 7 + 6] = float(f.surf)


# =============================================================================
# Driver: each *_workers() returns objects whose run() the caller executes on
# threads; collect_*() merges their results.
# =============================================================================
func make_tiles() -> void:
	var t0 := Time.get_ticks_usec()
	tile_a = _seamless_tile(TA, seed + 101, 1.0 / 22.0, 4, 0.55)
	tile_b = _seamless_tile(TB, seed + 202, 1.0 / 6.5, 2, 0.5)
	timings["tiles"] = (Time.get_ticks_usec() - t0) / 1000.0


static func _seamless_tile(sz: int, sd: int, freq: float, octaves: int, gain: float) -> PackedFloat32Array:
	var nz := FastNoiseLite.new()
	nz.seed = sd
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.frequency = freq
	nz.fractal_type = FastNoiseLite.FRACTAL_FBM
	nz.fractal_octaves = octaves
	nz.fractal_gain = gain
	var out := PackedFloat32Array()
	out.resize(sz * sz)
	for j in sz:
		for i in sz:
			var u := float(i) / sz
			var v := float(j) / sz
			var a := nz.get_noise_2d(i, j)
			var b := nz.get_noise_2d(i - sz, j)
			var c := nz.get_noise_2d(i, j - sz)
			var d := nz.get_noise_2d(i - sz, j - sz)
			out[j * sz + i] = lerpf(lerpf(a, b, u), lerpf(c, d, u), v) * 1.4
	return out


func raw_workers(count: int) -> Array:
	flatten_params()
	var out: Array = []
	for b in count:
		var w := RawWorker.new()
		_bind(w, true)
		w.j0 = b * rn / count
		w.j1 = (b + 1) * rn / count
		out.append(w)
	return out


func collect_raw(ws: Array) -> void:
	raw8 = PackedFloat32Array()
	cliff8 = PackedFloat32Array()
	for w: RawWorker in ws:
		raw8.append_array(w.out)
		cliff8.append_array(w.out_cliff)
	if bid == 4:
		_marsh_firm_ground()
	_bind(ctx, false)


func coarse_workers(count: int) -> Array:
	_fit_rivers()
	_fit_pads()
	flatten_params()
	var out: Array = []
	for b in count:
		var w := CoarseWorker.new()
		_bind(w, false)
		w.j0 = b * cn / count
		w.j1 = (b + 1) * cn / count
		out.append(w)
	return out


func collect_coarse(ws: Array) -> void:
	ch = PackedFloat32Array()
	c_rd = PackedFloat32Array()
	c_rs = PackedFloat32Array()
	c_rw = PackedFloat32Array()
	c_rk = PackedByteArray()
	c_pad = PackedFloat32Array()
	c_coast = PackedFloat32Array()
	for w: CoarseWorker in ws:
		ch.append_array(w.hh)
		c_rd.append_array(w.rd)
		c_rs.append_array(w.rs)
		c_rw.append_array(w.rw)
		c_rk.append_array(w.rk)
		c_pad.append_array(w.pad)
		c_coast.append_array(w.cst)
	var img := Image.create_from_data(cn, cn, false, Image.FORMAT_RF, ch.to_byte_array())
	var small := maxi(8, cn / 24)
	img.resize(small, small, Image.INTERPOLATE_TRILINEAR)
	img.resize(cn, cn, Image.INTERPOLATE_CUBIC)
	c_blur = img.get_data().to_float32_array()
	_bind(ctx, false)


func tx_workers(count: int) -> Array:
	_bw.resize(16)
	for ph in 4:
		var t := ph * 0.25
		var t2 := t * t
		var t3 := t2 * t
		_bw[ph * 4 + 0] = (1.0 - t) * (1.0 - t) * (1.0 - t) / 6.0
		_bw[ph * 4 + 1] = (3.0 * t3 - 6.0 * t2 + 4.0) / 6.0
		_bw[ph * 4 + 2] = (-3.0 * t3 + 3.0 * t2 + 3.0 * t + 1.0) / 6.0
		_bw[ph * 4 + 3] = t3 / 6.0
	flatten_params()
	_tx_r0 = coff - 1
	var rows := (n - 1) / 4 + 4
	var out: Array = []
	for b in count:
		var w := TxWorker.new()
		_bind(w, false)
		w.r0 = _tx_r0 + b * rows / count
		w.r1 = _tx_r0 + (b + 1) * rows / count
		out.append(w)
	return out


func collect_tx(ws: Array) -> void:
	_tx = PackedFloat32Array()
	for w: TxWorker in ws:
		_tx.append_array(w.out)


func fine_workers(count: int) -> Array:
	var out: Array = []
	for b in count:
		var w := FineWorker.new()
		_bind(w, false)
		w.j0 = b * n / count
		w.j1 = (b + 1) * n / count
		out.append(w)
	return out


func collect_fine(ws: Array) -> void:
	h = PackedFloat32Array()
	var chunks := int(ceil((n - 1) / 128.0))
	chunk_minmax = PackedFloat32Array()
	chunk_minmax.resize(chunks * chunks * 2)
	for c in chunks * chunks:
		chunk_minmax[c * 2] = INF
		chunk_minmax[c * 2 + 1] = -INF
	for w: FineWorker in ws:
		h.append_array(w.out)
		var cj0 := mini(w.j0 >> 7, chunks - 1)
		var cj1 := mini(maxi(w.j1 - 1, 0) >> 7, chunks - 1)
		for cj in range(cj0, cj1 + 1):
			for ci in chunks:
				var idx := (cj * chunks + ci) * 2
				chunk_minmax[idx] = minf(chunk_minmax[idx], w.minmax[ci * 2])
				chunk_minmax[idx + 1] = maxf(chunk_minmax[idx + 1], w.minmax[ci * 2 + 1])
	_tx = PackedFloat32Array()
	_bind(ctx, false)


func ctl_workers(count: int) -> Array:
	var out: Array = []
	for b in count:
		var w := CtlWorker.new()
		_bind(w, false)
		w.b0 = b * m / count
		w.b1 = (b + 1) * m / count
		out.append(w)
	return out


func collect_ctl(ws: Array) -> void:
	ctl_a = PackedByteArray()
	ctl_b = PackedByteArray()
	wmask = PackedByteArray()
	marsh = PackedByteArray()
	speed = PackedByteArray()
	for w: CtlWorker in ws:
		ctl_a.append_array(w.a)
		ctl_b.append_array(w.b)
		wmask.append_array(w.wm)
		marsh.append_array(w.mk)
		speed.append_array(w.sp)


# =============================================================================
# 4. ROADS (A* over the coarse landform)
# =============================================================================
func route_roads() -> void:
	var t0 := Time.get_ticks_usec()
	roads.clear()
	crossings.clear()
	exits.clear()
	var step := 8.0
	var gn := int(size / step) + 1
	var astar := AStarGrid2D.new()
	astar.region = Rect2i(0, 0, gn, gn)
	astar.cell_size = Vector2(step, step)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ALWAYS
	astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.update()
	var weights := PackedFloat32Array()
	weights.resize(gn * gn)
	for gj in gn:
		var z := -half + gj * step
		for gi in gn:
			var x := -half + gi * step
			var ci := coff + gi * 2
			var cj := coff + gj * 2
			var k := cj * cn + ci
			var hc := ch[k]
			var sx := ch[k + 2] - ch[k - 2]
			var sz := ch[k + 2 * cn] - ch[k - 2 * cn]
			var sl := sqrt(sx * sx + sz * sz) / 16.0
			var wgt := 1.0 + pow(sl * 9.0, 2.0)
			var rkind := c_rk[k]
			if (rkind == 1 or rkind == 2) and c_rd[k] < c_rw[k] + 4.0:
				wgt += 14.0 if rkind == 2 else 4.0
			if bid == 3 and hc < 0.8:
				astar.set_point_solid(Vector2i(gi, gj), true)
			wgt += 2.0 * (1.0 - smoothstep(0.0, 60.0, minf(minf(x + half, half - x), minf(z + half, half - z))))
			weights[gj * gn + gi] = wgt
			astar.set_point_weight_scale(Vector2i(gi, gj), wgt)
	var to_cell := func(p: Vector2) -> Vector2i:
		return Vector2i(clampi(roundi((p.x + half) / step), 0, gn - 1), clampi(roundi((p.y + half) / step), 0, gn - 1))
	var ax := base_axis()
	var perp := Vector2(-ax.y, ax.x)
	var ea := _edge_point(perp.rotated(rng.randf_range(-0.35, 0.35)))
	var eb := _edge_point(-perp.rotated(rng.randf_range(-0.35, 0.35)))
	if bid == 3:
		var v: Vector2 = coast.v
		ea = _inland_edge(_edge_point((ax + v * 0.25).normalized()))
		eb = _inland_edge(_edge_point((-ax + v * 0.25).normalized()))
	exits = [ea, eb]
	var chain: Array = []
	for v in villages:
		chain.append(v.pos)
	var trade_dir := (eb - ea).normalized()
	chain.sort_custom(func(a: Vector2, b: Vector2) -> bool: return (a - ea).dot(trade_dir) < (b - ea).dot(trade_dir))
	chain.push_front(ea)
	chain.push_back(eb)
	var legs: Array = []
	for k in chain.size() - 1:
		legs.append([chain[k], chain[k + 1], 3.0, true])
	for s in slots:
		var sp: Vector3 = s.pos
		var bp := Vector2(sp.x, sp.z)
		var best: Vector2 = chain[1] if chain.size() > 2 else Vector2.ZERO
		var bd := INF
		for v in villages:
			var d := bp.distance_to(v.pos)
			if d < bd:
				bd = d
				best = v.pos
		legs.append([bp, best, 2.6, false])
		# supply road from the back of each base to the nearest map edge
		var ep := _edge_point(bp.normalized().rotated(rng.randf_range(-0.3, 0.3)))
		if bid == 3:
			ep = _inland_edge(ep)
		legs.append([bp, ep, 2.2, false])
	for leg in legs:
		var a: Vector2 = leg[0]
		var b: Vector2 = leg[1]
		var ids: Array[Vector2i] = astar.get_id_path(to_cell.call(a), to_cell.call(b), true)
		if ids.size() < 2:
			continue
		var pts := PackedVector2Array()
		pts.append(a)
		for c in ids:
			pts.append(Vector2(-half + c.x * step, -half + c.y * step))
		pts.append(b)
		for c in ids:
			astar.set_point_weight_scale(c, maxf(0.35, weights[c.y * gn + c.x] * 0.3))
		pts = _smooth_path(pts)
		roads.append({"pts": pts, "hs": _grade_road(pts), "w": float(leg[2]), "main": bool(leg[3])})
	_find_crossings()
	timings["roads"] = (Time.get_ticks_usec() - t0) / 1000.0


func _edge_point(dir: Vector2) -> Vector2:
	var d := dir.normalized()
	return d * ((half - 2.0) / maxf(absf(d.x), absf(d.y)))


func _inland_edge(p: Vector2) -> Vector2:
	## Slide an edge point along the edge until it is comfortably inland.
	if coast.is_empty():
		return p
	var q := p
	var v: Vector2 = coast.v
	for k in 40:
		if coast_dist(q.x, q.y) > 140.0:
			return q
		q = _edge_point(q.normalized() + v * 0.1)
	return q


func _smooth_path(pts: PackedVector2Array) -> PackedVector2Array:
	var out := pts
	for _it in 3:
		var nxt := PackedVector2Array()
		nxt.append(out[0])
		for k in out.size() - 1:
			nxt.append(out[k].lerp(out[k + 1], 0.25))
			nxt.append(out[k].lerp(out[k + 1], 0.75))
		nxt.append(out[out.size() - 1])
		out = nxt
	for _it in 8:
		var nxt := out.duplicate()
		for k in range(1, out.size() - 1):
			nxt[k] = out[k - 1] * 0.25 + out[k] * 0.5 + out[k + 1] * 0.25
		out = nxt
	var res := PackedVector2Array()
	res.append(out[0])
	var acc := 0.0
	for k in range(1, out.size()):
		var a := out[k - 1]
		var b := out[k]
		var seg := a.distance_to(b)
		if seg < 1e-4:
			continue
		var t := 4.0 - acc
		while t <= seg:
			res.append(a.lerp(b, t / seg))
			t += 4.0
		acc = seg - (t - 4.0)
	if res[res.size() - 1].distance_to(out[out.size() - 1]) > 1.0:
		res.append(out[out.size() - 1])
	return res


func _grade_road(pts: PackedVector2Array) -> PackedFloat32Array:
	var cnt := pts.size()
	var th := PackedFloat32Array()
	th.resize(cnt)
	for k in cnt:
		th[k] = coarse_h(pts[k].x, pts[k].y)
	var hs := th.duplicate()
	for _pass in 3:
		var tmp := hs.duplicate()
		for k in cnt:
			var acc := 0.0
			var wsum := 0.0
			for o in range(-5, 6):
				var wt := 1.0 - absf(o) / 6.0
				acc += hs[clampi(k + o, 0, cnt - 1)] * wt
				wsum += wt
			tmp[k] = acc / wsum
		hs = tmp
	for k in cnt:
		hs[k] = clampf(hs[k], th[k] - 1.6, th[k] + 0.9)
		var ri := coarse_river(pts[k].x, pts[k].y)
		if (ri.w == 1.0 or ri.w == 2.0) and ri.x < ri.z + 6.0:
			hs[k] = maxf(hs[k], ri.y + 0.9)
		if bid == 3:
			hs[k] = maxf(hs[k], 1.0)
	return hs


func _find_crossings() -> void:
	crossings.clear()
	var used := {}
	for ri in rivers.size():
		var r: Dictionary = rivers[ri]
		if not r.wet:
			continue
		var bridged := false
		for rd in roads:
			var pts: PackedVector2Array = rd.pts
			var inside := false
			var k0 := 0
			for k in pts.size():
				var dd := river_dist(r, pts[k].x, pts[k].y)
				var win := dd.x < river_width(r, dd.y) + 3.0
				if win and not inside:
					inside = true
					k0 = k
				elif not win and inside:
					inside = false
					var p := pts[(k0 + k) / 2]
					var key := Vector2i(roundi(p.x / 40.0), roundi(p.y / 40.0))
					if used.has(key):
						continue
					used[key] = true
					var dd2 := river_dist(r, p.x, p.y)
					var tangent := river_tangent(r, dd2.y)
					var dir := Vector2(-tangent.y, tangent.x)
					var road_dir := (pts[mini(k + 1, pts.size() - 1)] - pts[maxi(k0 - 1, 0)]).normalized()
					if dir.dot(road_dir) < 0.0:
						dir = -dir
					var surf := river_surface(r, dd2.y)
					var wid := river_width(r, dd2.y)
					var kind := &"ford"
					if not r.deep or (not bridged and bool(rd.main)):
						kind = &"bridge"
						if r.deep:
							bridged = true
					crossings.append({"pos": p, "dir": dir, "kind": kind, "len": wid * 2.0 + 10.0,
						"wid": 9.0 if kind == &"ford" else 7.0, "deck": surf + 1.25, "river": ri, "surf": surf})
		# extra fords on deep rivers for tactical options
		if r.deep:
			var extra := 2 if size >= 1900.0 else 1
			for e in extra:
				for _t in 30:
					var lu := rng.randf_range(-half * 0.8, half * 0.8)
					var p := _river_point(r, lu)
					if absf(p.x) > half - 120.0 or absf(p.y) > half - 120.0:
						continue
					var ok := true
					for c in crossings:
						if (c.pos as Vector2).distance_to(p) < 260.0:
							ok = false
					if not ok:
						continue
					var tangent := river_tangent(r, lu)
					var surf := river_surface(r, lu)
					crossings.append({"pos": p, "dir": Vector2(-tangent.y, tangent.x), "kind": &"ford",
						"len": river_width(r, lu) * 2.0 + 10.0, "wid": 12.0, "deck": surf + 1.25, "river": ri, "surf": surf})
					break


func coarse_h(x: float, z: float) -> float:
	return _coarse_sample(ch, x, z)


func _coarse_sample(arr: PackedFloat32Array, x: float, z: float) -> float:
	var fx := clampf((x - c0) / COARSE, 0.0, cn - 1.001)
	var fz := clampf((z - c0) / COARSE, 0.0, cn - 1.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var tz := fz - j
	var k := j * cn + i
	return lerpf(lerpf(arr[k], arr[k + 1], tx), lerpf(arr[k + cn], arr[k + cn + 1], tx), tz)


func coarse_river(x: float, z: float) -> Vector4:
	## (distance, surface, half width, kind) of the nearest river (kind from the nearest coarse cell).
	var fx := clampf((x - c0) / COARSE, 0.0, cn - 1.001)
	var fz := clampf((z - c0) / COARSE, 0.0, cn - 1.001)
	var k := int(roundf(fz)) * cn + int(roundf(fx))
	return Vector4(_coarse_sample(c_rd, x, z), _coarse_sample(c_rs, x, z), _coarse_sample(c_rw, x, z), float(c_rk[k]))


func rasterize_roads() -> void:
	var t0 := Time.get_ticks_usec()
	var total := cn * cn
	c_road = PackedFloat32Array()
	c_road.resize(total)
	c_road.fill(BIG)
	c_roadh = PackedFloat32Array()
	c_roadh.resize(total)
	c_roadw = PackedFloat32Array()
	c_roadw.resize(total)
	for rd in roads:
		var pts: PackedVector2Array = rd.pts
		var hs: PackedFloat32Array = rd.hs
		var rw: float = rd.w
		var reach := rw + 14.0
		for k in pts.size() - 1:
			var a := pts[k]
			var b := pts[k + 1]
			var ab := b - a
			var l2 := maxf(ab.length_squared(), 1e-6)
			var i0 := maxi(0, int(floor((minf(a.x, b.x) - reach - c0) / COARSE)))
			var i1 := mini(cn - 1, int(ceil((maxf(a.x, b.x) + reach - c0) / COARSE)))
			var j0 := maxi(0, int(floor((minf(a.y, b.y) - reach - c0) / COARSE)))
			var j1 := mini(cn - 1, int(ceil((maxf(a.y, b.y) + reach - c0) / COARSE)))
			var h0 := hs[k]
			var h1 := hs[k + 1]
			for j in range(j0, j1 + 1):
				var z := c0 + j * COARSE
				for i in range(i0, i1 + 1):
					var x := c0 + i * COARSE
					var t := clampf(((x - a.x) * ab.x + (z - a.y) * ab.y) / l2, 0.0, 1.0)
					var px := a.x + ab.x * t - x
					var pz := a.y + ab.y * t - z
					var d := sqrt(px * px + pz * pz)
					var idx := j * cn + i
					if d < c_road[idx]:
						c_road[idx] = d
						c_roadh[idx] = lerpf(h0, h1, t)
						c_roadw[idx] = rw
	timings["road_raster"] = (Time.get_ticks_usec() - t0) / 1000.0


## Mark a rotated rectangle as farmland in the control maps (angle stored for furrows).
func paint_field(center: Vector2, sz: Vector2, yaw: float, strength := 1.0) -> void:
	var r := sz.length() * 0.5 + 2.0
	var a0 := maxi(0, int((center.x - r + half) / CTL))
	var a1 := mini(m - 1, int((center.x + r + half) / CTL) + 1)
	var b0 := maxi(0, int((center.y - r + half) / CTL))
	var b1 := mini(m - 1, int((center.y + r + half) / CTL) + 1)
	var cs := cos(yaw)
	var sn := sin(yaw)
	var ang := int(fposmod(yaw, PI) / PI * 255.0)
	for b in range(b0, b1 + 1):
		for a in range(a0, a1 + 1):
			var x := -half + a * CTL - center.x
			var z := -half + b * CTL - center.y
			var lx := x * cs - z * sn
			var lz := x * sn + z * cs
			var t := clampf(minf(sz.x * 0.5 - absf(lx), sz.y * 0.5 - absf(lz)) / 1.5 + 0.5, 0.0, 1.0) * strength
			if t <= 0.0:
				continue
			var k := b * m + a
			if wmask[k] != 0:
				continue
			var nv := int(t * 255.0)
			if nv > ctl_a[k * 4 + 1]:
				ctl_a[k * 4 + 1] = nv
				if t > 0.5 and not speed.is_empty():
					speed[k] = mini(speed[k], 234)
				ctl_a[k * 4] = int(ctl_a[k * 4] * (1.0 - t))
				ctl_b[k * 4] = ang
				ctl_b[k * 4 + 1] = int(ctl_b[k * 4 + 1] * (1.0 - t))


# =============================================================================
# Queries (main thread)
# =============================================================================
func height_at(x: float, z: float) -> float:
	## Exact surface of the rendered LOD0 mesh: two triangles per 1 m quad,
	## split along the (i+1, j) - (i, j+1) diagonal.
	var fx := clampf(x + half, 0.0, n - 1.0001)
	var fz := clampf(z + half, 0.0, n - 1.0001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var tz := fz - j
	var k := j * n + i
	var hb := h[k + 1]
	var hc := h[k + n]
	if tx + tz <= 1.0:
		var ha := h[k]
		return ha + (hb - ha) * tx + (hc - ha) * tz
	var hd := h[k + n + 1]
	return hd + (hc - hd) * (1.0 - tx) + (hb - hd) * (1.0 - tz)


func ctl_index(x: float, z: float) -> int:
	var a := clampi(roundi((x + half) / CTL), 0, m - 1)
	var b := clampi(roundi((z + half) / CTL), 0, m - 1)
	return b * m + a


# =============================================================================
# marsh biome helpers
# =============================================================================
func _marsh_firm_ground() -> void:
	## Keep the start areas, villages and the resource sites (vegetation.gd KIT / EXPANSIONS
	## and the contested middle) on firm, buildable ground: the swamp goes between and
	## around them. Works on the 8 m swamp field (cliff8) before any height is shaped.
	var Veg = load("res://world/veg/vegetation.gd")
	var firm: Array = []   ## [Vector2 centre, radius]
	var a: Vector3 = slots[0].pos
	var b: Vector3 = slots[1].pos
	var to_b := Vector2(b.x - a.x, b.z - a.z).normalized()
	for s in slots:
		firm.append([Vector2(s.pos.x, s.pos.z), 250.0])
	for v in villages:
		firm.append([v.pos, float(v.r) + 55.0])
	var sc := clampf(size / 1536.0, 0.62, 1.3)
	for tbl in [[Veg.KIT, 1.0], [Veg.EXPANSIONS, sc]]:
		for e in tbl[0]:
			for side in 2:
				var base: Vector3 = slots[side].pos
				var dir := to_b if side == 0 else -to_b
				firm.append([Vector2(base.x, base.z) + dir.rotated(float(e[1])) * float(e[2]) * float(tbl[1]), float(e[5]) + 30.0])
	# the contested middle ground (vegetation._contested): firm patches either side of the centre
	var perp := Vector2(-to_b.y, to_b.x)
	for off in [perp * 150.0 + to_b * 30.0, perp * -240.0 + to_b * 60.0, perp * 320.0 - to_b * 40.0, perp * 70.0 * sc,
			perp * -150.0 * sc - to_b * 60.0 * sc, (perp * 380.0 + to_b * 100.0) * sc, (perp * -360.0 + to_b * 120.0) * sc]:
		for side in [1.0, -1.0]:
			firm.append([off * side, 55.0])
	for f in firm:
		var c: Vector2 = f[0]
		var r: float = f[1]
		var i0 := maxi(0, int((c.x - r - 60.0 - c0) / 8.0))
		var i1 := mini(rn - 1, int((c.x + r + 60.0 - c0) / 8.0) + 1)
		var j0 := maxi(0, int((c.y - r - 60.0 - c0) / 8.0))
		var j1 := mini(rn - 1, int((c.y + r + 60.0 - c0) / 8.0) + 1)
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				var d := Vector2(c0 + i * 8.0, c0 + j * 8.0).distance_to(c)
				if d < r + 60.0:
					var k := j * rn + i
					cliff8[k] *= smoothstep(r, r + 60.0, d)
