extends TerrainApi
## World module entry (see world/README.md).
## Generates the battlefield (gen/terrain_gen.gd, multi-threaded), renders it
## (render/*), places vegetation + resource nodes (veg/*), water, villages and ambient
## life (life/*), runs the sky/day cycle/weather (render/atmosphere.gd), and answers the
## TerrainApi queries from the exact heightfield.

const Gen = preload("res://world/gen/terrain_gen.gd")
const TerrainRender = preload("res://world/render/terrain_render.gd")
const Atmosphere = preload("res://world/render/atmosphere.gd")

var gen: Gen                  ## terrain generator (heights, control maps, features)
var render                    ## terrain_render.gd
var atmosphere                ## atmosphere.gd
var water                     ## render/water.gd
var vegetation                ## veg/vegetation.gd
var life                      ## life/life.gd
var wildlife                  ## life/wildlife.gd (wading birds, ducks, insects)
var landmarks                 ## life/landmarks.gd (ruins, calvaries, gibbets, battle remains)
var quality := 2              ## 0 low .. 3 ultra
var timings := {}
var bridges: Array = []       ## {c: Vector2, d: Vector2 (along the deck), hl, hw, deck}
var _bridge_box := Rect2()
var _hmin := 0.0
var _hmax := 100.0
var _recent_impacts: Array = []   ## [pos, kind, time] for crater/burn decisions
var _setup: BattleSetup

const LOAD_A := 0.05
const LOAD_B := 0.45


# =============================================================================
# build
# =============================================================================
func build(setup: BattleSetup) -> void:
	var t_all := Time.get_ticks_msec()
	_setup = setup
	quality = clampi(int(Game.arg("quality", "2")), 0, 3)
	gen = Gen.new()
	gen.setup(setup.seed, setup.biome, setup.map_size)
	setup.map_size = gen.size
	map_size = gen.size
	biome = gen.biome
	water_level = gen.water_level
	_progress("Shaping the land", 0.0)
	_preload_assets()
	var t0 := Time.get_ticks_msec()
	gen.plan()
	gen.make_tiles()
	await _run(gen.raw_workers(mini(6, gen.threads)))
	gen.collect_raw(_last)
	_progress("Carving valleys", 0.12)
	await _run(gen.coarse_workers(gen.threads))
	gen.collect_coarse(_last)
	gen.route_roads()
	gen.rasterize_roads()
	_progress("Laying roads", 0.25)
	await _run(gen.tx_workers(gen.threads))
	gen.collect_tx(_last)
	await _run(gen.fine_workers(gen.threads))
	gen.collect_fine(_last)
	await _run(gen.ctl_workers(gen.threads))
	gen.collect_ctl(_last)
	timings["generate"] = Time.get_ticks_msec() - t0
	_make_bridges()
	_hmin = INF
	_hmax = -INF
	for k in range(0, gen.chunk_minmax.size(), 2):
		_hmin = minf(_hmin, gen.chunk_minmax[k])
		_hmax = maxf(_hmax, gen.chunk_minmax[k + 1])
	_progress("Painting fields", 0.4)
	await get_tree().process_frame
	# villages paint fields into the control maps before textures are created
	t0 = Time.get_ticks_msec()
	var Life = _opt("res://world/life/life.gd")
	if Life:
		life = Life.new()
		life.name = "Life"
		add_child(life)
		life.plan(self)
	timings["villages_plan"] = Time.get_ticks_msec() - t0

	_progress("Raising the earth", 0.5)
	await get_tree().process_frame
	t0 = Time.get_ticks_msec()
	render = TerrainRender.new()
	add_child(render)
	render.build(gen, quality)
	timings["render"] = Time.get_ticks_msec() - t0
	timings["render_detail"] = render.timings

	t0 = Time.get_ticks_msec()
	atmosphere = Atmosphere.new()
	add_child(atmosphere)
	atmosphere.build(setup, gen.bid, quality)
	sun = atmosphere.sun
	environment = atmosphere.world_env
	timings["atmosphere"] = Time.get_ticks_msec() - t0

	_progress("Filling the rivers", 0.65)
	await get_tree().process_frame
	t0 = Time.get_ticks_msec()
	var Water = _opt("res://world/render/water.gd")
	if Water:
		water = Water.new()
		add_child(water)
		water.build(self)
	timings["water"] = Time.get_ticks_msec() - t0
	t0 = Time.get_ticks_msec()
	atmosphere.build_post(self)
	timings["atmo_post"] = Time.get_ticks_msec() - t0

	_progress("Planting groves", 0.75)
	await get_tree().process_frame
	t0 = Time.get_ticks_msec()
	var Veg = _opt("res://world/veg/vegetation.gd")
	if Veg:
		vegetation = Veg.new()
		add_child(vegetation)
		await vegetation.build(self)
	timings["vegetation"] = Time.get_ticks_msec() - t0

	t0 = Time.get_ticks_msec()
	if life:
		await life.build()
	timings["life"] = Time.get_ticks_msec() - t0
	t0 = Time.get_ticks_msec()
	var Wild = _opt("res://world/life/wildlife.gd")
	if Wild:
		wildlife = Wild.new()
		wildlife.name = "Wildlife"
		add_child(wildlife)
		wildlife.build(self)
	timings["wildlife"] = Time.get_ticks_msec() - t0
	t0 = Time.get_ticks_msec()
	var Marks = _opt("res://world/life/landmarks.gd")
	if Marks:
		landmarks = Marks.new()
		landmarks.name = "Landmarks"
		add_child(landmarks)
		landmarks.build(self)
	timings["landmarks"] = Time.get_ticks_msec() - t0

	_connect_signals()
	_built = true
	_progress("", 1.0)
	timings["total"] = Time.get_ticks_msec() - t_all
	if Game.flag("wverify"):
		_dev_verify_bakes()
	print("WORLD %s %dm seed=%d: %s gen=%s" % [biome, int(map_size), setup.seed, timings, gen.timings])
	print("WORLD slots=%s villages=%s bridges=%d" % [start_slots().map(func(s): return s.pos.snapped(Vector3.ONE)), gen.villages.map(func(v): return v.pos.snapped(Vector2.ONE)), bridges.size()])


const PRELOAD := ["res://assets/props/Cypress.glb", "res://assets/props/Palm.glb", "res://assets/props/Rock.glb",
	"res://assets/props/Bridge.glb", "res://assets/props/Well.glb", "res://assets/props/Wagon.glb", "res://assets/props/Hay.glb",
	"res://assets/props/Jars.glb", "res://assets/props/Trough.glb", "res://assets/props/Crates.glb", "res://assets/props/Barrels.glb",
	"res://assets/props/CaravanTent.glb", "res://assets/animals/Sheep.glb", "res://assets/animals/Goat.glb",
	"res://assets/generated/props/OliveTree_A.glb", "res://assets/generated/props/OliveTree_B.glb",
	"res://assets/generated/props/Shrub_A.glb", "res://assets/generated/props/Shrub_B.glb",
	"res://assets/generated/props/DesertBoulder_A.glb", "res://assets/generated/props/DesertBoulder_B.glb",
	"res://assets/generated/props/DatePalm_A.glb", "res://assets/generated/props/DatePalm_B.glb",
	"res://assets/generated/props/Reeds_A.glb", "res://assets/generated/props/LevantHouse_A.glb",
	"res://assets/generated/props/LevantHouse_B.glb", "res://assets/generated/props/MudBrickHouse.glb",
	"res://assets/generated/props/VillageWell.glb", "res://assets/generated/props/MarketStall.glb",
	"res://assets/generated/props/Watermill.glb"]


func _preload_assets() -> void:
	## Start background loads now; later load() calls pick up the finished resources.
	for p in PRELOAD:
		if ResourceLoader.exists(p):
			ResourceLoader.load_threaded_request(p, "", true)


const OPT_SCRIPTS := ["res://world/life/life.gd", "res://world/render/water.gd", "res://world/veg/vegetation.gd",
	"res://world/life/wildlife.gd", "res://world/life/landmarks.gd"]
var _warm: Array = []


## Setup perf: compile this module's optional scripts up front. GDScript compiles one script
## at a time engine-wide, so once these are done the battle can compile the other modules
## on loader threads while build() runs without build() waiting on that lock.
func warm_scripts() -> void:
	for p in OPT_SCRIPTS:
		var s = _opt(p)
		if s:
			_warm.append(s)


func _opt(path: String):
	if ResourceLoader.exists(path):
		var s = load(path)
		if s is Script and s.can_instantiate():
			return s
	return null


func _progress(stage: String, f: float) -> void:
	Game.loading_progress.emit(stage, lerpf(LOAD_A, LOAD_B, f) if f < 1.0 else LOAD_B)


var _last: Array = []


func _run(ws: Array) -> void:
	## Run worker objects on threads; keep the main loop (loading screen) alive.
	var ts: Array[Thread] = []
	for w in ws:
		var t := Thread.new()
		t.start(w.run)
		ts.append(t)
	var busy := true
	while busy:
		busy = false
		for t in ts:
			if t.is_alive():
				busy = true
				break
		if busy:
			await get_tree().process_frame
	for t in ts:
		t.wait_to_finish()
	_last = ws


func _make_bridges() -> void:
	bridges.clear()
	var box := Rect2()
	for c in gen.crossings:
		if c.kind != &"bridge":
			continue
		var d: Vector2 = c.dir
		var b := {"c": c.pos, "d": d.normalized(), "hl": float(c.len) * 0.5, "hw": float(c.wid) * 0.5 + 0.5,
			"deck": float(c.deck), "surf": float(c.surf)}
		bridges.append(b)
		var r := Rect2(c.pos - Vector2(b.hl, b.hl), Vector2(b.hl, b.hl) * 2.0)
		box = r if box.size == Vector2.ZERO else box.merge(r)
	_bridge_box = box


func _connect_signals() -> void:
	if not Game.projectile_impact.is_connected(_on_impact):
		Game.projectile_impact.connect(_on_impact)
	if not Game.resource_depleted.is_connected(_on_depleted):
		Game.resource_depleted.connect(_on_depleted)
	if not Game.battle_started.is_connected(_on_battle_started):
		Game.battle_started.connect(_on_battle_started)
	if not Game.soldier_died.is_connected(_on_soldier_died):
		Game.soldier_died.connect(_on_soldier_died)
	if not Game.building_destroyed.is_connected(_on_building_destroyed):
		Game.building_destroyed.connect(_on_building_destroyed)


# =============================================================================
# queries
# =============================================================================
func _bridge_at(x: float, z: float) -> int:
	if bridges.is_empty() or not _bridge_box.has_point(Vector2(x, z)):
		return -1
	for i in bridges.size():
		var b: Dictionary = bridges[i]
		var o: Vector2 = Vector2(x, z) - (b.c as Vector2)
		var d: Vector2 = b.d
		if absf(o.dot(d)) <= b.hl and absf(o.x * d.y - o.y * d.x) <= b.hw:
			return i
	return -1


func height(x: float, z: float) -> float:
	if gen == null or gen.h.is_empty():
		return super.height(x, z)
	var hh: float = gen.height_at(x, z)
	if not bridges.is_empty() and _bridge_box.has_point(Vector2(x, z)):
		var bi := _bridge_at(x, z)
		if bi >= 0:
			return maxf(hh, bridges[bi].deck)
	return hh


func normal(x: float, z: float) -> Vector3:
	if gen == null:
		return super.normal(x, z)
	if _bridge_at(x, z) >= 0:
		return Vector3.UP
	return Vector3(gen.height_at(x - 1.0, z) - gen.height_at(x + 1.0, z), 2.0,
		gen.height_at(x, z - 1.0) - gen.height_at(x, z + 1.0)).normalized()


func slope(x: float, z: float) -> float:
	return 1.0 - normal(x, z).y


func _wm(x: float, z: float) -> int:
	if absf(x) > gen.half or absf(z) > gen.half:
		return 0
	return gen.wmask[gen.ctl_index(x, z)]


func is_water(x: float, z: float) -> bool:
	## Deep (impassable) water only; shallow streams and fords are wadeable.
	if gen == null:
		return super.is_water(x, z)
	if absf(x) > gen.half or absf(z) > gen.half:
		return gen.water_level > -500.0 and gen.coarse_h(x, z) < gen.water_level - 0.85
	if _wm(x, z) != 2:
		return false
	return _bridge_at(x, z) < 0


func water_surface(x: float, z: float) -> float:
	## Water surface height at (x, z) or -INF if dry.
	if gen == null:
		return -INF
	var s := -INF
	if gen.water_level > -500.0:
		s = gen.water_level
	var r: Vector4 = gen.coarse_river(x, z)
	if (r.w == 1.0 or r.w == 2.0) and r.x < r.z + 6.0:
		s = maxf(s, r.y)
	return s


func water_depth(x: float, z: float) -> float:
	if gen == null:
		return super.water_depth(x, z)
	if _bridge_at(x, z) >= 0:
		return 0.0
	var wm := _wm(x, z)
	if wm == 0 and absf(x) <= gen.half and absf(z) <= gen.half:
		return 0.0
	var s := water_surface(x, z)
	if s == -INF:
		return 0.0
	return maxf(0.0, s - gen.height_at(x, z))


func surface(x: float, z: float) -> StringName:
	if gen == null:
		return super.surface(x, z)
	if absf(x) > gen.half or absf(z) > gen.half:
		return &"dry"
	if _bridge_at(x, z) >= 0:
		return &"road"
	var k: int = gen.ctl_index(x, z)
	if gen.wmask[k] != 0:
		return &"water"
	var road: int = gen.ctl_a[k * 4]
	var field: int = gen.ctl_a[k * 4 + 1]
	var wet: int = gen.ctl_a[k * 4 + 2]
	var burn: int = gen.ctl_a[k * 4 + 3]
	var rock: int = gen.ctl_b[k * 4 + 1]
	var sand: int = gen.ctl_b[k * 4 + 2]
	if road > 128:
		return &"road"
	if burn > 150:
		return &"dirt"
	if field > 128:
		return &"field"
	if rock > 140 or slope(x, z) > 0.45:
		return &"rock"
	if wet > 225 and gen.bid != 1:
		return &"mud"
	if sand > 128:
		return &"sand"
	if gen.bid == 1:
		return &"dirt" if wet < 120 else &"dry"
	return &"grass" if wet > 120 else &"dry"


## Fuel load 0..1 for the fire module (TerrainApi.fuel) from the control maps: the surface
## class sets the base (cured hill grass and garrigue 0.9, ripe crops 0.8, green sward 0.55),
## moisture damps it (valley sward by water, wet meadows and reed beds smoulder rather than
## run; marsh mud and water none) and ground that already burnt has little left.
func fuel(x: float, z: float) -> float:
	var f := super.fuel(x, z)
	if gen == null or f <= 0.0 or absf(x) > gen.half or absf(z) > gen.half:
		return f
	var k: int = gen.ctl_index(x, z)
	var wet: float = gen.ctl_a[k * 4 + 2] / 255.0
	var burnt: float = gen.ctl_a[k * 4 + 3] / 255.0
	f *= 1.0 - 0.75 * smoothstep(0.45, 0.9, wet)
	return f * (1.0 - 0.85 * smoothstep(0.15, 0.6, burnt))


## Full-resolution ground speed from the control-map speed bytes (gen.speed, 2 m cells,
## computed on the control worker threads): wading by depth (1 - 0.7 d, min 0.3), mud 0.55,
## sand 0.85, fields 0.92; roads, causeways, fords and bridges firm. Deep water stays
## impassable through is_water().
func bake_ground_speed(n: int, half: float, cell: float) -> PackedByteArray:
	if gen == null or gen.speed.size() != gen.m * gen.m:
		return super.bake_ground_speed(n, half, cell)
	var t0 := Time.get_ticks_usec()
	var m: int = gen.m
	var sp: PackedByteArray = gen.speed
	var idx := PackedInt32Array()
	idx.resize(n)
	for c in n:
		idx[c] = clampi(roundi((-half + (c + 0.5) * cell + gen.half) / gen.CTL), 0, m - 1)
	var out := PackedByteArray()
	out.resize(n * n)
	var slow := 0
	for cz in n:
		var r := idx[cz] * m
		var row := cz * n
		for cx in n:
			var v := sp[r + idx[cx]]
			out[row + cx] = v
			if v < 240:
				slow += 1
	# bridges are firm whatever flows below
	if not bridges.is_empty():
		var c0 := clampi(int((_bridge_box.position.x + half) / cell), 0, n - 1)
		var c1 := clampi(int((_bridge_box.end.x + half) / cell) + 1, 0, n - 1)
		var r0 := clampi(int((_bridge_box.position.y + half) / cell), 0, n - 1)
		var r1 := clampi(int((_bridge_box.end.y + half) / cell) + 1, 0, n - 1)
		for cz in range(r0, r1 + 1):
			for cx in range(c0, c1 + 1):
				if out[cz * n + cx] < 255 and _bridge_at(-half + (cx + 0.5) * cell, -half + (cz + 0.5) * cell) >= 0:
					out[cz * n + cx] = 255
	print("WORLD ground speed bake %dx%d %.1f ms (%.1f%% slow)" % [n, n, (Time.get_ticks_usec() - t0) / 1000.0, 100.0 * slow / maxf(1.0, n * n)])
	return out


## Perf (setup): `cnt` x `cnt` heights at (-half + i*step, -half + j*step), rows along z,
## read straight from the heightfield. Same values as height() (bridge decks included).
## Empty when the samples do not land on the 1 m height grid (callers fall back to height()).
func bake_heights(cnt: int, half: float, step: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if gen == null or gen.h.is_empty() or not _on_grid(-half, step):
		return out
	var t0 := Time.get_ticks_usec()
	var hh: PackedFloat32Array = gen.h
	var fn: int = gen.n
	var o0 := roundi(gen.half - half)
	var st := roundi(step)
	var col := PackedInt32Array()
	col.resize(cnt)
	for i in cnt:
		col[i] = clampi(o0 + i * st, 0, fn - 1)
	out.resize(cnt * cnt)
	for j in cnt:
		var src := col[j] * fn
		var row := j * cnt
		for i in cnt:
			out[row + i] = hh[src + col[i]]
	for r in _bridge_rects():
		# samples near a bridge take the deck height (as height() does)
		for j in range(maxi(0, ceili((r.position.y + half) / step)), mini(cnt - 1, floori((r.end.y + half) / step)) + 1):
			for i in range(maxi(0, ceili((r.position.x + half) / step)), mini(cnt - 1, floori((r.end.x + half) / step)) + 1):
				out[j * cnt + i] = height(-half + i * step, -half + j * step)
	print("WORLD height bake %dx%d %.1f ms" % [cnt, cnt, (Time.get_ticks_usec() - t0) / 1000.0])
	return out


## Perf (setup): nav-cell samples at cell centres (-half + (c + 0.5)*cell), rows along z:
## [slope (PackedFloat32Array, as slope()), deep water (PackedByteArray, as is_water())].
## Empty when the cell centres do not land on the 1 m height grid.
func bake_nav(cnt: int, half: float, cell: float) -> Array:
	if gen == null or gen.h.is_empty() or gen.wmask.is_empty() or not _on_grid(-half + cell * 0.5, cell):
		return []
	var t0 := Time.get_ticks_usec()
	var hh: PackedFloat32Array = gen.h
	var wm: PackedByteArray = gen.wmask
	var fn: int = gen.n
	var gm: int = gen.m
	var o0 := roundi(gen.half - half + cell * 0.5)
	var st := roundi(cell)
	var c := PackedInt32Array()     ## fine-grid index of each cell centre
	var cl := PackedInt32Array()    ## ... and of its -1 m / +1 m neighbours (clamped like height_at)
	var cr := PackedInt32Array()
	var cw := PackedInt32Array()    ## control-grid index (ctl_index)
	c.resize(cnt)
	cl.resize(cnt)
	cr.resize(cnt)
	cw.resize(cnt)
	var cmax := fn - 1
	for i in cnt:
		var f := o0 + i * st
		c[i] = clampi(f, 0, cmax)
		cl[i] = clampi(f - 1, 0, cmax)
		cr[i] = clampi(f + 1, 0, cmax)
		cw[i] = clampi(roundi(f / gen.CTL), 0, gm - 1)
	var slope_out := PackedFloat32Array()
	slope_out.resize(cnt * cnt)
	var water_out := PackedByteArray()
	water_out.resize(cnt * cnt)
	for j in cnt:
		var rz := c[j] * fn
		var rl := cl[j] * fn
		var rr := cr[j] * fn
		var rw := cw[j] * gm
		var row := j * cnt
		for i in cnt:
			var ci := c[i]
			var dx := hh[rz + cl[i]] - hh[rz + cr[i]]
			var dz := hh[rl + ci] - hh[rr + ci]
			slope_out[row + i] = 1.0 - 2.0 / sqrt(dx * dx + 4.0 + dz * dz)
			if wm[rw + cw[i]] == 2:
				water_out[row + i] = 1
	for r in _bridge_rects():
		for j in range(maxi(0, ceili((r.position.y + half) / cell - 0.5)), mini(cnt - 1, floori((r.end.y + half) / cell - 0.5)) + 1):
			for i in range(maxi(0, ceili((r.position.x + half) / cell - 0.5)), mini(cnt - 1, floori((r.end.x + half) / cell - 0.5)) + 1):
				var x := -half + (i + 0.5) * cell
				var z := -half + (j + 0.5) * cell
				slope_out[j * cnt + i] = slope(x, z)
				water_out[j * cnt + i] = 1 if is_water(x, z) else 0
	print("WORLD nav bake %dx%d %.1f ms" % [cnt, cnt, (Time.get_ticks_usec() - t0) / 1000.0])
	return [slope_out, water_out]


func _dev_verify_bakes() -> void:
	## Dev (--wverify): the bulk bakes must match the per-sample queries exactly.
	var hn := int(ceil(map_size * 0.5)) + 1
	var hb := bake_heights(hn, map_size * 0.5, 2.0)
	var worst := 0.0
	for j in hn:
		for i in hn:
			worst = maxf(worst, absf(hb[j * hn + i] - height(-map_size * 0.5 + i * 2.0, -map_size * 0.5 + j * 2.0)))
	var nn := int(ceil(map_size / 4.0))
	var nb := bake_nav(nn, map_size * 0.5, 4.0)
	var ws := 0.0
	var wbad := 0
	for j in nn:
		for i in nn:
			var x := -map_size * 0.5 + (i + 0.5) * 4.0
			var z := -map_size * 0.5 + (j + 0.5) * 4.0
			ws = maxf(ws, absf((nb[0] as PackedFloat32Array)[j * nn + i] - slope(x, z)))
			if ((nb[1] as PackedByteArray)[j * nn + i] != 0) != is_water(x, z):
				wbad += 1
	print("WORLD verify bakes: height max err %.5f m, slope max err %.6f, water mismatches %d, bridges %d" % [worst, ws, wbad, bridges.size()])


func _bridge_rects() -> Array[Rect2]:
	## One square per bridge that holds every point _bridge_at() can match.
	var out: Array[Rect2] = []
	for b: Dictionary in bridges:
		var r := Vector2(float(b.hl), float(b.hw)).length() + 0.01
		out.append(Rect2((b.c as Vector2) - Vector2(r, r), Vector2(r, r) * 2.0))
	return out


func _on_grid(first: float, step: float) -> bool:
	## True when first + k*step lands on whole metres of the heightfield for every k.
	var o := first + gen.half
	return absf(o - roundf(o)) < 1e-4 and absf(step - roundf(step)) < 1e-4 and step >= 1.0 and gen.size + 1 == gen.n


func pick(origin: Vector3, dir: Vector3, max_dist := 6000.0) -> Vector3:
	if gen == null:
		return super.pick(origin, dir, max_dist)
	dir = dir.normalized()
	var t := 0.0
	# skip the empty air above the highest terrain
	if origin.y > _hmax + 1.0:
		if dir.y >= -1e-5:
			return Vector3.INF
		t = (origin.y - _hmax - 1.0) / -dir.y
	var prev_t := t
	var p := origin + dir * t
	var prev_gap := p.y - height(p.x, p.z)
	if prev_gap < 0.0:
		return ground(p)
	while t < max_dist:
		var step := clampf(prev_gap * 0.6, 0.25, 30.0)
		t = minf(t + step, max_dist)
		p = origin + dir * t
		var gap := p.y - height(p.x, p.z)
		if gap <= 0.0:
			var lo := prev_t
			var hi := t
			for _i in 22:
				var mid := (lo + hi) * 0.5
				var q := origin + dir * mid
				if q.y - height(q.x, q.z) <= 0.0:
					hi = mid
				else:
					lo = mid
			var hit := origin + dir * hi
			return Vector3(hit.x, height(hit.x, hit.z), hit.z)
		if p.y < _hmin - 2.0 and dir.y < 0.0:
			break
		prev_t = t
		prev_gap = gap
		if t >= max_dist:
			break
	return Vector3.INF


func start_slots() -> Array:
	if gen == null:
		return super.start_slots()
	var out := []
	for s in gen.slots:
		var p: Vector3 = s.pos
		out.append({"pos": ground(p), "yaw": float(s.yaw)})
	return out


func can_build(center: Vector3, size: Vector2, yaw: float) -> bool:
	if gen == null:
		return super.can_build(center, size, yaw)
	if not in_bounds(center, size.length() * 0.5 + 6.0):
		return false
	var b := Basis(Vector3.UP, yaw)
	var nx := clampi(int(size.x / 3.0) + 2, 3, 9)
	var nz := clampi(int(size.y / 3.0) + 2, 3, 9)
	var lo := INF
	var hi := -INF
	for a in nx:
		for c in nz:
			var p: Vector3 = center + b * Vector3(size.x * (float(a) / (nx - 1) - 0.5), 0, size.y * (float(c) / (nz - 1) - 0.5))
			if _wm(p.x, p.z) != 0 or _bridge_at(p.x, p.z) >= 0:
				return false
			var h: float = gen.height_at(p.x, p.z)
			lo = minf(lo, h)
			hi = maxf(hi, h)
	var lim := clampf(maxf(size.x, size.y) * 0.16, 1.6, 4.5)
	if hi - lo > lim:
		return false
	if life and life.blocks(center, size, yaw):
		return false
	if landmarks and landmarks.blocks(center, size, yaw):
		return false
	return true


func flatten(center: Vector3, size: Vector2, yaw: float) -> void:
	## Level the footprint to its mean height with a 3 m soft shoulder; updates the
	## render height texture, collision and vegetation consistently.
	if gen == null:
		return
	var b := Basis(Vector3.UP, yaw)
	var acc := 0.0
	var cnt := 0
	for a in 3:
		for c in 3:
			var p: Vector3 = center + b * Vector3(size.x * (a * 0.5 - 0.5) * 0.8, 0, size.y * (c * 0.5 - 0.5) * 0.8)
			acc += gen.height_at(p.x, p.z)
			cnt += 1
	var target: float = gen.height_at(center.x, center.z) * 0.5 + acc / cnt * 0.5
	_level(center, size, yaw, target, 3.0)


func _level(center: Vector3, size: Vector2, yaw: float, target: float, shoulder: float) -> void:
	var hx := size.x * 0.5
	var hz := size.y * 0.5
	var reach := Vector2(hx, hz).length() + shoulder + 1.0
	var n: int = gen.n
	var i0 := clampi(int(center.x + gen.half - reach), 0, n - 1)
	var i1 := clampi(int(center.x + gen.half + reach) + 1, 0, n - 1)
	var j0 := clampi(int(center.z + gen.half - reach), 0, n - 1)
	var j1 := clampi(int(center.z + gen.half + reach) + 1, 0, n - 1)
	var cs := cos(yaw)
	var sn := sin(yaw)
	for j in range(j0, j1 + 1):
		var z := -gen.half + j - center.z
		for i in range(i0, i1 + 1):
			var x := -gen.half + i - center.x
			# local footprint coords (Basis(UP, yaw) rotates local x to (cos, 0, -sin))
			var lx := x * cs - z * sn
			var lz := x * sn + z * cs
			var dx := maxf(absf(lx) - hx, 0.0)
			var dz := maxf(absf(lz) - hz, 0.0)
			var d := sqrt(dx * dx + dz * dz)
			if d >= shoulder:
				continue
			var w := 1.0 - smoothstep(0.0, shoulder, d)
			var k := j * n + i
			gen.h[k] = lerpf(gen.h[k], target, w)
	render.heights_changed(i0, j0, i1, j1)
	if vegetation:
		vegetation.ground_changed(Rect2(center.x - reach, center.z - reach, reach * 2.0, reach * 2.0))


func clear_area(center: Vector3, radius: float) -> void:
	if vegetation:
		vegetation.clear_area(center, radius)


func scorch(pos: Vector3, radius: float) -> void:
	## Burn mark (control-map burn channel). Boulder/stone impacts reported through
	## Game.projectile_impact just before also get a crater.
	if gen == null or radius <= 0.0:
		return
	var crater := false
	var now := Game.time
	for e in _recent_impacts:
		if (e[0] as Vector3).distance_to(pos) < maxf(2.0, radius) and now - float(e[2]) < 0.6 and e[1] in [&"boulder", &"stone"]:
			crater = true
	if crater:
		_crater(pos, radius)
	_burn(pos, radius * (1.0 if not crater else 0.8), 0.55 if crater else 1.0)


func _burn(pos: Vector3, radius: float, strength: float) -> void:
	var r := radius * 1.25 + 1.0
	var m: int = gen.m
	var a0 := clampi(int((pos.x - r + gen.half) / gen.CTL), 0, m - 1)
	var a1 := clampi(int((pos.x + r + gen.half) / gen.CTL) + 1, 0, m - 1)
	var b0 := clampi(int((pos.z - r + gen.half) / gen.CTL), 0, m - 1)
	var b1 := clampi(int((pos.z + r + gen.half) / gen.CTL) + 1, 0, m - 1)
	var seed_v := int(pos.x * 7.0 + pos.z * 13.0)
	for b in range(b0, b1 + 1):
		for a in range(a0, a1 + 1):
			var x := -gen.half + a * gen.CTL - pos.x
			var z := -gen.half + b * gen.CTL - pos.z
			var ang := atan2(z, x)
			var rr := r * (0.8 + 0.2 * sin(ang * 3.0 + seed_v) + 0.1 * sin(ang * 7.0 + seed_v * 0.3))
			var d := sqrt(x * x + z * z)
			if d > rr:
				continue
			var v := (1.0 - smoothstep(rr * 0.35, rr, d)) * strength
			var k := (b * m + a) * 4 + 3
			gen.ctl_a[k] = maxi(gen.ctl_a[k], int(v * 255.0))
	render.ctl_changed(1)
	if vegetation:
		vegetation.burn_area(pos, radius)


func _crater(pos: Vector3, radius: float) -> void:
	var r := clampf(radius * 0.9, 1.0, 6.0)
	var depth := clampf(radius * 0.22, 0.25, 1.3)
	var n: int = gen.n
	var i0 := clampi(int(pos.x + gen.half - r * 1.6), 0, n - 1)
	var i1 := clampi(int(pos.x + gen.half + r * 1.6) + 1, 0, n - 1)
	var j0 := clampi(int(pos.z + gen.half - r * 1.6), 0, n - 1)
	var j1 := clampi(int(pos.z + gen.half + r * 1.6) + 1, 0, n - 1)
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			var x := -gen.half + i - pos.x
			var z := -gen.half + j - pos.z
			var d := sqrt(x * x + z * z) / r
			if d > 1.6:
				continue
			var k := j * n + i
			if gen.wmask[gen.ctl_index(-gen.half + i, -gen.half + j)] != 0:
				continue
			# bowl + raised rim
			var bowl := -depth * (1.0 - d * d) if d < 1.0 else 0.0
			var rim := depth * 0.35 * exp(-pow((d - 1.05) * 4.0, 2.0))
			gen.h[k] += bowl + rim
	render.heights_changed(i0, j0, i1, j1)
	if vegetation:
		vegetation.ground_changed(Rect2(pos.x - r * 1.6, pos.z - r * 1.6, r * 3.2, r * 3.2))


# =============================================================================
# extras for other modules (not in the TerrainApi contract)
# =============================================================================
## Current time of day 0..1 (0 midnight, 0.5 noon).
func time_of_day() -> float:
	return atmosphere.tod if atmosphere else 0.5


## Set the clock to hours (0..24); a running day cycle continues from there.
func set_time_of_day(hours: float) -> void:
	if atmosphere == null:
		return
	var t := fposmod(hours / 24.0, 1.0)
	atmosphere.time_of_day = fposmod(atmosphere.time_of_day + t - atmosphere.tod, 1.0)
	atmosphere.tod = t


func waders() -> Array:
	return wildlife.waders if wildlife else []


func wildlife_spots() -> PackedVector3Array:
	return wildlife.spots if wildlife else PackedVector3Array()


func is_night() -> bool:
	return atmosphere.is_night() if atmosphere else false


func set_weather(w: StringName) -> void:
	if atmosphere:
		atmosphere.set_weather(w)


## 0 low .. 3 ultra: grass density, shadow/SSIL/volumetrics, LOD distances.
func set_quality(q: int) -> void:
	quality = clampi(q, 0, 3)
	if atmosphere:
		atmosphere.env.ssil_enabled = quality >= 2
		atmosphere.env.volumetric_fog_enabled = quality >= 2
	if vegetation:
		vegetation.set_quality(quality)


## Village houses, wells and landmark ruins as nav obstacles (TerrainApi.obstacles).
func obstacles() -> Array:
	var out := []
	if landmarks:
		out.append_array(landmarks.obstacles)
	if life == null:
		return out
	for h in life.houses:
		var sz: Vector3 = h.size
		out.append({"pos": h.pos, "size": Vector2(sz.x, sz.z), "yaw": float(h.yaw)})
	return out


## Living resource nodes within `radius` (world-placed and others).
func nodes_near(p: Vector3, radius: float, kind: StringName = &"") -> Array:
	var out := []
	var r2 := radius * radius
	for r in Game.resource_nodes:
		if r.alive and (kind == &"" or r.kind == kind):
			var dx: float = r.pos.x - p.x
			var dz: float = r.pos.z - p.z
			if dx * dx + dz * dz <= r2:
				out.append(r)
	return out


# =============================================================================
# events
# =============================================================================
func _on_impact(kind: StringName, pos: Vector3, radius: float, _faction: int, surf: StringName) -> void:
	if kind in [&"boulder", &"stone"] and radius >= 1.5 and surf != &"water":
		_recent_impacts.append([pos, kind, Game.time])
		if _recent_impacts.size() > 16:
			_recent_impacts.pop_front()


func _on_depleted(node: ResourceNode) -> void:
	if vegetation:
		vegetation.node_depleted(node)
	if life:
		life.node_depleted(node)


func _on_battle_started(_s: BattleSetup) -> void:
	if life:
		life.start()


func _on_soldier_died(s: Soldier, _killer: Soldier, _dir: Vector3, _kind: StringName) -> void:
	if life:
		life.soldier_died(s)


func _on_building_destroyed(b: Building) -> void:
	_burn(b.pos, maxf(b.size.x, b.size.y) * 0.55, 0.7)


var _dev_cam: Camera3D
var _built := false


func _process(_delta: float) -> void:
	if _recent_impacts.size() > 0 and Game.time - float(_recent_impacts[0][2]) > 2.0:
		_recent_impacts.pop_front()
	if Game.args.has("wcam") and _built:
		_dev_camera()
	if (Game.args.has("woff") or Game.args.has("wmask")) and _built:
		_dev_off()
	if Game.args.has("wgpu") and _built:
		_dev_gpu()
	if Game.args.has("wab") and _built and Game.running:
		_dev_ab(_delta)
	elif Game.args.has("wfeat") and _built:
		# dev: --wfeat feature=0|1 holds one --wab feature fixed (before/after screenshots)
		var kv := Game.arg("wfeat").split("=")
		_dev_ab_apply(kv[0], kv.size() < 2 or kv[1] != "0")


var _gpu_acc := Vector3.ZERO   ## dev --wgpu: summed GPU ms, CPU ms, frames


func _dev_gpu() -> void:
	## Dev: print the viewport's measured GPU/CPU render time once a second (--wgpu).
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	_gpu_acc += Vector3(RenderingServer.viewport_get_measured_render_time_gpu(vp),
		RenderingServer.viewport_get_measured_render_time_cpu(vp), 1.0)
	if _gpu_acc.z >= Engine.get_frames_per_second() and _gpu_acc.z > 10.0:
		var cam := get_viewport().get_camera_3d()
		var above := cam.global_position.y - height(cam.global_position.x, cam.global_position.z) if cam else 0.0
		var V := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE
		var S := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW
		var DC := RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME
		var PR := RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME
		var OB := RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME
		print("WGPU gpu_ms=%.2f cpu_ms=%.2f cam_above=%.0f vis dc=%d prims=%.1fM obj=%d | shadow dc=%d prims=%.1fM obj=%d" % [
			_gpu_acc.x / _gpu_acc.z, _gpu_acc.y / _gpu_acc.z, above,
			RenderingServer.viewport_get_render_info(vp, V, DC), RenderingServer.viewport_get_render_info(vp, V, PR) / 1e6,
			RenderingServer.viewport_get_render_info(vp, V, OB),
			RenderingServer.viewport_get_render_info(vp, S, DC), RenderingServer.viewport_get_render_info(vp, S, PR) / 1e6,
			RenderingServer.viewport_get_render_info(vp, S, OB)])
		_gpu_acc = Vector3.ZERO
		var rd := RenderingServer.get_rendering_device()
		if rd and Game.flag("wpasses") and rd.get_captured_timestamps_count() > 1:
			# per-pass GPU times from the renderer's timestamps (when the build captures them)
			var parts := []
			var nts := rd.get_captured_timestamps_count()
			for i in range(1, nts):
				var dt := (rd.get_captured_timestamp_gpu_time(i) - rd.get_captured_timestamp_gpu_time(i - 1)) / 1000.0
				if dt > 0.15:
					parts.append("%s %.2f" % [rd.get_captured_timestamp_name(i - 1), dt])
			print("WPASSES n=%d: %s" % [nts, ", ".join(parts)])


var _ab := {"t": 0.0, "on": true, "acc": [Vector2.ZERO, Vector2.ZERO], "n": 0, "skip": 0}


func _dev_ab(delta: float) -> void:
	## Dev perf A/B in one process (--wab <feature> [--wgpu]): flips the feature every 2 s and
	## averages the viewport GPU time per state, so a shared GPU skews both states alike.
	## Features: grasscull, shadows, unitshadows, units, cover, cover:<layer>, ssao, ssil, vfog, glow, msaa.
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	var st: bool = _ab.on
	_ab.skip = int(_ab.skip) - 1
	if int(_ab.skip) < 0:
		var acc: Array = _ab.acc
		acc[0 if st else 1] += Vector2(RenderingServer.viewport_get_measured_render_time_gpu(vp), 1.0)
	_ab.t = float(_ab.t) + delta
	if float(_ab.t) < 2.0:
		return
	_ab.t = 0.0
	_ab.on = not st
	_ab.skip = 6   # let the switch settle (pipelines, buffers) before measuring again
	_ab.n = int(_ab.n) + 1
	_dev_ab_apply(String(Game.arg("wab")), _ab.on)
	if int(_ab.n) % 10 == 0:
		var a: Vector2 = _ab.acc[0]
		var b: Vector2 = _ab.acc[1]
		print("WAB %s on=%.2f ms off=%.2f ms (frames %d/%d)" % [Game.arg("wab"), a.x / maxf(1.0, a.y), b.x / maxf(1.0, b.y), int(a.y), int(b.y)])


func _dev_ab_apply(f: String, on: bool) -> void:
	match f:
		"grasscull":
			if vegetation:
				for c in vegetation.covers:
					((c[0] as MultiMeshInstance3D).multimesh.mesh.surface_get_material(0) as ShaderMaterial).set_shader_parameter(&"perf_cull", on)
		"shadows":
			atmosphere.sun.shadow_enabled = on
		"unitshadows":
			atmosphere.sun.shadow_caster_mask = 0xFFFFF if on else 0xFFFFF & ~2
		"cover":
			if vegetation:
				for c in vegetation.covers:
					_dev_cover_mask(c[0], on)
		"ssao":
			atmosphere.env.ssao_enabled = on
		"ssil":
			atmosphere.env.ssil_enabled = on
		"vfog":
			atmosphere.env.volumetric_fog_enabled = on
		"glow":
			atmosphere.env.glow_enabled = on
		"msaa":
			get_viewport().msaa_3d = Viewport.MSAA_2X if on else Viewport.MSAA_DISABLED
		"units":
			var cam := get_viewport().get_camera_3d()
			if cam:
				cam.set_cull_mask_value(2, on)
		_:
			# one ground-cover layer: cover:grass, cover:grassmid, cover:forbs, cover:pebbles, cover:reeds
			if f.begins_with("cover:") and vegetation:
				for c in vegetation.covers:
					if String((c[0] as Node).name).to_lower() == f.substr(6):
						_dev_cover_mask(c[0], on)


func _dev_cover_mask(layer: MultiMeshInstance3D, on: bool) -> void:
	## A cover layer node and its tiles (children) in or out of the camera's layer 4.
	layer.set_layer_mask_value(4, on)
	for ch in layer.get_children():
		if ch is MultiMeshInstance3D:
			(ch as MultiMeshInstance3D).set_layer_mask_value(4, on)


func _dev_off() -> void:
	## Dev/perf bisecting: --woff grass,grassmid,forbs,pebbles,reeds,landmarks,wildlife,post,water
	## hides those world layers (applied every frame since vegetation toggles its covers).
	var off := Game.arg("woff").split(",", false)
	if vegetation:
		for c in vegetation.covers.duplicate():
			if String((c[0] as Node).name).to_lower() in off:
				(c[0] as Node3D).visible = false
				vegetation.covers.erase(c)   # vegetation would re-show it by camera height
				if c[0] == vegetation._reeds:
					vegetation._reeds = null
	for pair in [["landmarks", landmarks], ["wildlife", wildlife], ["water", water]]:
		if pair[0] in off and pair[1]:
			(pair[1] as Node3D).visible = false
	if "post" in off and atmosphere and atmosphere._post:
		atmosphere._post.visible = false
	if atmosphere:
		# render-feature bisecting (perf): shadows, ssao, ssil, vfog, glow, fog
		if "shadows" in off:
			atmosphere.sun.shadow_enabled = false
		var e: Environment = atmosphere.env
		if "ssao" in off: e.ssao_enabled = false
		if "ssil" in off: e.ssil_enabled = false
		if "vfog" in off: e.volumetric_fog_enabled = false
		if "glow" in off: e.glow_enabled = false
		if "fog" in off: e.fog_enabled = false
		if "msaa" in off: get_viewport().msaa_3d = Viewport.MSAA_DISABLED
		if "fxaa" in off: get_viewport().screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		# --wmask cam_mask,sun_mask (render layer bits: 1 world, 2 units, 4 effects, 8 vegetation)
		var mk := Game.arg("wmask").split(",", false)
		if mk.size() == 2:
			var cam := get_viewport().get_camera_3d()
			if cam:
				cam.cull_mask = int(mk[0])
			atmosphere.sun.shadow_caster_mask = int(mk[1])


func _dev_camera() -> void:
	## Dev/screenshot camera: --wcam px,py,pz,tx,ty,tz (independent of the UI module).
	if _dev_cam == null:
		var v := Game.arg("wcam").split_floats(",")
		if v.size() < 6:
			return
		_dev_cam = Camera3D.new()
		_dev_cam.far = 6000.0
		_dev_cam.fov = 55.0
		add_child(_dev_cam)
		var rel := 1.0 if Game.flag("wcamrel") else 0.0
		if Game.flag("wcamwater"):
			# dev: move camera and target together so the target is the nearest shallow-water edge
			var best := Vector2(v[3], v[5])
			var bd := INF
			for j in range(-200, 201, 2):
				for i in range(-200, 201, 2):
					var q := Vector2(v[3] + i * 2.0, v[5] + j * 2.0)
					if absf(q.x) > gen.half - 20.0 or absf(q.y) > gen.half - 20.0:
						continue
					var k: int = gen.ctl_index(q.x, q.y)
					if gen.wmask[k] == 1 and gen.wmask[gen.ctl_index(q.x - 6.0, q.y)] == 0:
						var d := q.distance_squared_to(Vector2(v[3], v[5]))
						if d < bd:
							bd = d
							best = q
			v[0] += best.x - v[3]
			v[2] += best.y - v[5]
			v[3] = best.x
			v[5] = best.y
			print("WORLD wcamwater target %s" % best)
		_dev_cam.global_position = Vector3(v[0], v[1] + rel * height(v[0], v[2]), v[2])
		_dev_cam.look_at(Vector3(v[3], v[4] + rel * height(v[3], v[5]), v[5]))
		if Game.flag("wnear") and vegetation:
			# dev: nearest item of each species to the camera target (for framing close-ups)
			var t := Vector3(v[3], 0, v[5])
			for sp in vegetation.species.keys():
				var best := -1
				var bd := INF
				for i in vegetation.it_pos.size():
					if vegetation.it_sp[i] == sp:
						var d: float = Vector2(vegetation.it_pos[i].x - t.x, vegetation.it_pos[i].z - t.z).length()
						if d < bd:
							bd = d
							best = i
				if best >= 0:
					print("WORLD near sp%d at %s (%.0f m)" % [sp, vegetation.it_pos[best], bd])
	if not _dev_cam.current:
		_dev_cam.current = true
