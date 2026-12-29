extends EconomyApi
## RTS layer for The Last Crusade (contract: core/api/economy_api.gd, ARCHITECTURE.md).
## Owns buildings (placement, construction, collision, nav, gates, damage, fire, collapse
## hand-off), workers (rts/workers.gd), production / population / towers / auras
## (rts/production.gd), battle setup for every mode (rts/battle_start.gd), the strategic
## AI (rts/ai.gd for conquest, rts/ai_battle.gd for field and siege) and victory.
## Process priority -20 (before the sim). Budget: <= 1 ms per frame amortised.

const Visuals := preload("res://rts/visuals.gd")
const Workers := preload("res://rts/workers.gd")
const Production := preload("res://rts/production.gd")
const BattleStart := preload("res://rts/battle_start.gd")
const ResourceSpawner := preload("res://rts/resource_spawner.gd")
const FallbackSiege := preload("res://rts/fallback_siege.gd")
const ConquestAi := preload("res://rts/ai.gd")
const BattleAi := preload("res://rts/ai_battle.gd")

## Population: Defs "pop" values are multiplied by POP_SCALE (pop counts men at army_scale 1).
## Defs already carry the full values (doubled at integration), so the UI can show them as is.
const POP_SCALE := 1.0
const POP_MAX := 1000
## Build range: a new building must be within this many metres of one of your buildings
## (by the role of that building). Camps and towers may go twice as far.
const BUILD_REACH := {&"keep": 130.0, &"camp": 55.0, &"tower": 50.0, &"farm": 45.0}
const BUILD_REACH_DEFAULT := 75.0
## Fire: fraction of max hp lost per second at full fire (times flammability).
const FIRE_DPS := 0.012
const FIRE_SPREAD_GAP := 10.0
## A single fire arrow lights a building only now and then: chance per arrow x flammability
## (tents and thatch ~25%, timber ~20%, a stone keep's roof and hoardings ~5%, walls never).
const FIRE_ARROW_CATCH := 0.25
## Construction speed exponent for several builders (n^k).
const BUILDER_EXP := 0.75

var vis       ## rts/visuals.gd
var work      ## rts/workers.gd
var prod      ## rts/production.gd
var res_spawn ## rts/resource_spawner.gd
var fallback  ## rts/fallback_siege.gd
var brains: Array = []

var sites: Array[Building] = []      ## under construction
var gates: Array[Building] = []
var burning: Array[Building] = []
var dropoffs := {}                   ## faction -> Array[Building] (complete, with "dropoff")
var difficulty_of := {}              ## faction -> int
var gather_bonus := {}               ## faction -> float multiplier (AI handicap/cheat)
var build_bonus := {}                ## faction -> float multiplier
var fallback_hit := false            ## set while the siege fallback applies damage

var _rgrid := {}                     ## Vector2i -> Array[ResourceNode] (natural resources)
var _rgrid_t := -100.0
const RCELL := 24.0
var _slow_t := 0.0
var _victory_t := 0.0
var _fire_t := 0.0
var _gate_t := 0.0
var _log_t := 0.0
var _log_every := 60.0
var _cpu_acc := 0.0
var _cpu_frames := 0
var _cpu_peak := 0.0
var _cpu_part: Array[int] = [0, 0, 0, 0, 0]   ## usec: sites, workers, production, fire/gates/fallback, ai
var _cpu_game_t := 0.0
var _routed_t := {}                  ## faction -> time since the army is broken (field/siege)
var _setup_done := false
var bodies: Node3D
var fields: Node3D
var siege_info := {}                 ## siege mode: {defender, attacker, town, radius, camp, gates, walls}


func start() -> void:
	process_priority = -20
	bodies = Node3D.new()
	bodies.name = "Bodies"
	add_child(bodies)
	fields = Node3D.new()
	fields.name = "Fields"
	add_child(fields)
	vis = Visuals.new(self)
	work = Workers.new(self)
	prod = Production.new(self)
	res_spawn = ResourceSpawner.new(self)
	fallback = FallbackSiege.new(self)
	Game.soldier_spawned.connect(_on_soldier_spawned)
	Game.soldier_died.connect(_on_soldier_died)
	Game.soldier_removed.connect(_on_soldier_removed)
	Game.projectile_impact.connect(_on_projectile_impact)
	Game.resource_depleted.connect(_on_resource_depleted)
	Game.battle_ended.connect(_on_battle_ended)
	if Game.args.has("timescale"):
		Game.time_scale = maxf(0.05, float(Game.arg("timescale")))
	if Game.args.has("bench"):
		_log_every = 30.0


# ===========================================================================
# Battle setup
# ===========================================================================
func setup_battle(setup: BattleSetup) -> void:
	if Game.args.has("timescale"):
		Game.time_scale = maxf(0.05, float(Game.arg("timescale")))
	for f in Game.factions:
		var side: Dictionary = setup.sides[f.id] if f.id < setup.sides.size() else {}
		var d: int = int(side.get("difficulty", setup.difficulty))
		difficulty_of[f.id] = d
		gather_bonus[f.id] = 1.0
		build_bonus[f.id] = 1.0
		dropoffs[f.id] = []
	_preload_assets()
	BattleStart.new(self).run(setup)
	for f in Game.factions:
		if f.is_ai:
			if setup.mode == &"conquest":
				brains.append(ConquestAi.new(self, f))
			else:
				brains.append(BattleAi.new(self, f))
	_recount_pop()
	_setup_done = true
	_log(true)


## Start threaded loads of every building/prop scene the battle can use, so the first
## barracks or farm placed mid-game does not hitch the frame.
func _preload_assets() -> void:
	var paths := {}
	for f in Game.factions:
		for k in Defs.buildings_of(f.culture):
			var p := Defs.building_path(k)
			if p != "":
				paths[p] = true
			for part in Defs.building(k).get("parts", []):
				paths[Defs.prop_path(part[0])] = true
	for pr in [&"Timber", &"Tools", &"Ladder", &"Hay", &"Wagon", &"Crates", &"Barrels", &"Jars", &"Well", &"Fountain",
			&"TrainingTarget", &"Spears", &"Trough", &"Ammunition", &"Ore", &"Rock", &"Cypress", &"Palm"]:
		paths[Defs.prop_path(pr)] = true
	for p in paths:
		if ResourceLoader.exists(p):
			ResourceLoader.load_threaded_request(p)


var _scenes := {}


## Cached PackedScene (collects the threaded preload when there is one).
func scene(path: String) -> PackedScene:
	if _scenes.has(path):
		return _scenes[path]
	var ps: PackedScene = null
	var st := ResourceLoader.load_threaded_get_status(path)
	if st == ResourceLoader.THREAD_LOAD_LOADED or st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		ps = ResourceLoader.load_threaded_get(path) as PackedScene
	if ps == null and ResourceLoader.exists(path):
		ps = load(path) as PackedScene
	_scenes[path] = ps
	return ps


# ===========================================================================
# Main loop
# ===========================================================================
func _process(delta: float) -> void:
	var dt := Game.step(delta)
	if dt <= 0.0 or not _setup_done:
		return
	var t0 := Time.get_ticks_usec()
	_tick_sites(dt)
	var t1 := Time.get_ticks_usec()
	work.tick(dt)
	var t2 := Time.get_ticks_usec()
	prod.tick(dt)
	var t3 := Time.get_ticks_usec()
	_fire_t += dt
	if _fire_t >= 0.5:
		_tick_fire(_fire_t)
		_fire_t = 0.0
	_gate_t += dt
	if _gate_t >= 0.3:
		_tick_gates(_gate_t)
		_gate_t = 0.0
	fallback.tick(dt)
	var t4 := Time.get_ticks_usec()
	for brain in brains:
		brain.tick(dt)
	var t5 := Time.get_ticks_usec()
	_cpu_part[0] += t1 - t0
	_cpu_part[1] += t2 - t1
	_cpu_part[2] += t3 - t2
	_cpu_part[3] += t4 - t3
	_cpu_part[4] += t5 - t4
	_cpu_game_t += dt
	_slow_t += dt
	if _slow_t >= 0.5:
		_slow_t = 0.0
		_recount_pop()
		_prune()
	_victory_t += dt
	if _victory_t >= 1.0:
		_check_victory(_victory_t)
		_victory_t = 0.0
	if Game.time - _rgrid_t > 15.0:
		_rebuild_rgrid()
	var us := float(Time.get_ticks_usec() - t0)
	_cpu_acc += us
	_cpu_frames += 1
	_cpu_peak = maxf(_cpu_peak, us)
	_log_t += dt
	if _log_t >= _log_every:
		_log_t = 0.0
		_log(false)


func _tick_sites(dt: float) -> void:
	var i := sites.size() - 1
	while i >= 0:
		var b := sites[i]
		i -= 1
		if not b.alive or b.complete:
			continue
		var n := 0
		for s in b.builders:
			if s.alive and s.job.get("k", &"") == &"build" and s.job.get("ph", -1) == 1 and s.job.get("b") == b:
				n += 1
		if n == 0 and not b.user.get("rts.autobuild", false):
			continue
		var t: float = maxf(1.0, float(b.def().get("time", 30.0)))
		var rate := (pow(float(maxi(n, 1)), BUILDER_EXP) / t) * float(build_bonus.get(b.faction, 1.0))
		var dp := minf(rate * dt, 1.0 - b.progress)
		b.progress += dp
		b.hp = minf(b.max_hp, b.hp + dp * b.max_hp * 0.9)
		vis.update_site(b)
		if b.progress >= 0.999:
			_complete(b)


# ===========================================================================
# Placement and validation
# ===========================================================================
## Footprint used for overlap tests (farms reserve their field).
func footprint(type: StringName) -> Vector2:
	var d := Defs.building(type)
	var sz: Vector2 = d.get("size", Vector2(8, 8))
	if d.has("farm"):
		var fld: Vector2 = d.farm.get("field", sz)
		return Vector2(maxf(sz.x, fld.x), maxf(sz.y, fld.y))
	return sz


func is_wall_kit(type: StringName) -> bool:
	var d := Defs.building(type)
	return d.get("role", &"") in [&"wall", &"gate", &"tower"] and d.has("prop")


## Why a building cannot go here ("" = it can). Includes the cost check.
func placement_reason(type: StringName, faction: int, pos: Vector3, yaw: float) -> String:
	var r := spot_reason(type, faction, pos, yaw)
	if r != "":
		return r
	return cost_reason(Defs.building(type).get("cost", {}), faction)


## Spot-only validation (no cost). margin = extra spacing to other buildings (AI uses 3-5 m).
func spot_reason(type: StringName, faction: int, pos: Vector3, yaw: float, margin := 0.0, check_range := true) -> String:
	var d := Defs.building(type)
	if d.is_empty():
		return "Unknown building"
	var f := Game.faction(faction)
	if f and d.get("culture", &"any") != &"any" and d.culture != f.culture:
		return "Not available to the %s" % f.cdef().get("short", f.name)
	if f and d.has("limit") and count_of(type, faction) >= int(d.limit):
		return "Limit reached (%d)" % int(d.limit)
	var fp := footprint(type)
	if not Game.terrain.in_bounds(pos, fp.length() * 0.5 + 8.0):
		return "Too close to the edge of the map"
	if not Game.terrain.can_build(pos, d.get("size", Vector2(8, 8)), yaw):
		return "Ground too steep or wet"
	if d.has("farm") and not Game.terrain.can_build(pos, fp * 0.8, yaw):
		return "Fields need flatter ground"
	var ov := overlapping(type, pos, yaw, margin)
	if not ov.is_empty():
		if d.get("role", &"") == &"gate" and d.has("prop") and _all_own_walls(ov, faction):
			pass   # a gate may replace wall segments
		else:
			return "Blocked by another building"
	if _resource_blocks(type, pos, yaw):
		return "Blocked by trees or rocks"
	if check_range and f and not in_build_range(type, faction, pos):
		return "Too far from your buildings"
	return ""


func cost_reason(cost: Dictionary, faction: int) -> String:
	var f := Game.faction(faction)
	if f == null:
		return "No faction"
	for k in cost:
		var have: float = f.resources.get(k, 0.0)
		if have < float(cost[k]):
			return "Need %d more %s" % [int(ceil(float(cost[k]) - have)), Defs.RESOURCE_NAMES.get(k, String(k)).to_lower()]
	return ""


func can_place(type: StringName, faction: int, pos: Vector3, yaw: float) -> bool:
	return spot_reason(type, faction, pos, yaw) == ""


func overlapping(type: StringName, pos: Vector3, yaw: float, margin := 0.0) -> Array[Building]:
	var out: Array[Building] = []
	var fp := footprint(type)
	var kit := is_wall_kit(type)
	for b in buildings:
		if not b.alive:
			continue
		var other := footprint(b.type)
		if b.user.has("rts.len"):
			other.x = b.size.x
		var m := margin
		var shrink := 0.0
		var b_kit := is_wall_kit(b.type)
		if kit and b_kit:
			m = 0.0
			shrink = 0.9          # wall pieces may touch / overlap slightly
		elif kit or b_kit:
			m = minf(margin, 1.0)
		var r := (fp.length() + other.length()) * 0.5 + m
		if absf(b.pos.x - pos.x) > r or absf(b.pos.z - pos.z) > r:
			continue
		var sa := fp + Vector2(m, m) - Vector2(shrink, shrink)
		var sb := other - Vector2(shrink, shrink)
		if _obb_overlap(pos, sa, yaw, b.pos, sb, b.yaw):
			out.append(b)
	return out


static func _obb_overlap(pa: Vector3, sa: Vector2, ya: float, pb: Vector3, sb: Vector2, yb: float) -> bool:
	var ax := Vector2(cos(ya), -sin(ya))
	var az := Vector2(sin(ya), cos(ya))
	var bx := Vector2(cos(yb), -sin(yb))
	var bz := Vector2(sin(yb), cos(yb))
	var d := Vector2(pb.x - pa.x, pb.z - pa.z)
	var ha := sa * 0.5
	var hb := sb * 0.5
	for n in [ax, az, bx, bz]:
		var ra := ha.x * absf(ax.dot(n)) + ha.y * absf(az.dot(n))
		var rb := hb.x * absf(bx.dot(n)) + hb.y * absf(bz.dot(n))
		if absf(d.dot(n)) > ra + rb:
			return false
	return true


func _all_own_walls(arr: Array[Building], faction: int) -> bool:
	for b in arr:
		if b.faction != faction or b.role() != &"wall":
			return false
	return true


func _resource_blocks(type: StringName, pos: Vector3, yaw: float) -> bool:
	var fp := footprint(type)
	var inv := Basis(Vector3.UP, yaw).inverse()
	for r: ResourceNode in nodes_near(pos, fp.length() * 0.5 + 3.0):
		if r.source in [&"farm", &"sheep", &"fish"]:
			continue
		var l := inv * (r.pos - pos)
		if absf(l.x) <= fp.x * 0.5 + r.radius * 0.6 and absf(l.z) <= fp.y * 0.5 + r.radius * 0.6:
			return true
	return false


func in_build_range(type: StringName, faction: int, pos: Vector3) -> bool:
	var role: StringName = Defs.building(type).get("role", &"")
	var mult := 4.0 if role == &"camp" else (2.0 if role in [&"tower", &"wall", &"gate"] else 1.0)
	var any := false
	for b in buildings:
		if not b.alive or b.faction != faction or b.role() in [&"wall", &"gate"]:
			continue
		any = true
		var reach: float = BUILD_REACH.get(b.role(), BUILD_REACH_DEFAULT)
		if b.role() == &"tower" and b.def().has("prop"):
			reach = 30.0
		if flat(b.pos, pos) <= reach * mult:
			return true
	return not any   # a faction with no buildings at all may build anywhere


func count_of(type: StringName, faction: int) -> int:
	var n := 0
	for b in buildings:
		if b.alive and b.faction == faction and b.type == type:
			n += 1
	return n


func count_role(role: StringName, faction: int, complete_only := false) -> int:
	var n := 0
	for b in buildings:
		if b.alive and b.faction == faction and b.role() == role and (b.complete or not complete_only):
			n += 1
	return n


## Place a building. instant = fully built (map setup); otherwise a construction site
## that workers raise. Does NOT charge the cost (the caller spends first, or use try_build).
func place(type: StringName, faction: int, pos: Vector3, yaw := 0.0, instant := false) -> Building:
	return place_ex(type, faction, pos, yaw, instant, -1.0)


## As place(); seg_len > 0 overrides the length (local x) of a wall-kit piece.
func place_ex(type: StringName, faction: int, pos: Vector3, yaw: float, instant: bool, seg_len: float) -> Building:
	var d := Defs.building(type)
	if d.is_empty():
		push_warning("rts: unknown building %s" % type)
		return null
	# A gate dropped on a wall replaces the wall segments under it.
	if d.get("role", &"") == &"gate" and d.has("prop"):
		for w in overlapping(type, pos, yaw, 0.0):
			if w.faction == faction and w.role() == &"wall":
				remove_silently(w)
	var fp := footprint(type)
	Game.terrain.flatten(pos, fp, yaw)
	var b := Building.new()
	_bid += 1
	b.id = _bid
	b.type = type
	b.faction = faction
	b.pos = Game.terrain.ground(pos)
	b.yaw = yaw
	b.size = d.get("size", Vector2(8, 8))
	if seg_len > 0.0:
		b.size.x = seg_len
		b.user["rts.len"] = seg_len
	b.height = d.get("height", 8.0)
	b.max_hp = d.get("hp", 1000.0)
	b.hp = b.max_hp if instant else maxf(1.0, b.max_hp * 0.1)
	b.progress = 1.0 if instant else 0.0
	b.complete = false
	b.user["rts.fuel"] = 1.0
	b.user["rts.placed_t"] = Game.time
	Game.terrain.clear_area(b.pos, fp.length() * 0.5)
	vis.make(b, instant)
	_block_nav(b)
	buildings.append(b)
	if b.role() == &"gate":
		gates.append(b)
	Game.building_placed.emit(b)
	if instant:
		_complete(b)
	else:
		sites.append(b)
	return b


## Drag-built walls: 6 m segments from a to b (snaps to nearby wall ends/towers).
## Blocked spots are skipped unless instant. Does not charge the cost.
func place_wall(type: StringName, faction: int, from: Vector3, to: Vector3, instant := false) -> Array[Building]:
	var out: Array[Building] = []
	for e in wall_plan(type, faction, from, to):
		if not instant and e.reason != "":
			continue
		var b := place_ex(type, faction, e.pos, e.yaw, instant, e.len)
		if b:
			out.append(b)
	return out


## Segment layout for a wall drag (UI ghosts): [{pos, yaw, len, reason}]
func wall_plan(type: StringName, faction: int, from: Vector3, to: Vector3) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seg: float = Defs.building(type).get("segment", 6.0)
	from = _snap_wall_end(from, faction)
	to = _snap_wall_end(to, faction)
	var d := to - from
	d.y = 0.0
	var count := maxi(1, int(round(d.length() / seg)))
	var yaw := atan2(d.x, d.z) + PI * 0.5
	var seg_l := maxf(seg * 0.5, d.length() / count) if d.length() > 0.5 else seg
	for i in count:
		var p := from + d * ((i + 0.5) / count)
		var reason := spot_reason(type, faction, p, yaw)
		out.append({"pos": p, "yaw": yaw, "len": seg_l + 0.15, "reason": reason})
	return out


func _snap_wall_end(p: Vector3, faction: int) -> Vector3:
	var best := p
	var bd := 4.0
	for b in buildings:
		if not b.alive or b.faction != faction or not is_wall_kit(b.type):
			continue
		var cands: Array[Vector3] = []
		if b.role() == &"tower":
			cands.append(b.pos)
		else:
			var ax := b.basis() * Vector3(b.size.x * 0.5, 0, 0)
			cands.append(b.pos + ax)
			cands.append(b.pos - ax)
		for c in cands:
			var dd := flat(c, p)
			if dd < bd:
				bd = dd
				best = c
	return best


## Validate, spend and place; optionally send workers. Returns null (and says why) on failure.
func try_build(type: StringName, faction: int, pos: Vector3, yaw: float, workers: Array = []) -> Building:
	var why := placement_reason(type, faction, pos, yaw)
	var f := Game.faction(faction)
	if why != "":
		if f and f.is_player:
			Game.say(why, faction, pos, &"error")
		return null
	if not f.spend(Defs.building(type).get("cost", {})):
		return null
	var b := place(type, faction, pos, yaw, false)
	if b and not workers.is_empty():
		assign_build(workers, b)
	return b


## Validate, spend per segment and place a wall line. Returns the placed segments.
func try_build_wall(type: StringName, faction: int, from: Vector3, to: Vector3, workers: Array = []) -> Array[Building]:
	var out: Array[Building] = []
	var f := Game.faction(faction)
	if f == null:
		return out
	var cost: Dictionary = Defs.building(type).get("cost", {})
	for e in wall_plan(type, faction, from, to):
		if e.reason != "" or not f.spend(cost):
			continue
		var b := place_ex(type, faction, e.pos, e.yaw, false, e.len)
		if b:
			out.append(b)
	if not out.is_empty() and not workers.is_empty():
		work.assign_wall(workers, out)
	return out


## Remove a building without collapse/ruin (gate replacing a wall, cancelled site).
func remove_silently(b: Building) -> void:
	if not b.alive:
		return
	b.alive = false
	_unblock_nav(b)
	work.on_building_lost(b)
	vis.on_removed(b)
	if b.node:
		b.node.queue_free()
		b.node = null
	sites.erase(b)
	gates.erase(b)


## Cancel a construction site: refund 75% of the cost.
func cancel_site(b: Building) -> void:
	if b == null or not b.alive or b.complete:
		return
	var f := Game.faction(b.faction)
	if f:
		var cost: Dictionary = b.def().get("cost", {})
		for k in cost:
			f.add(k, float(cost[k]) * 0.75 * (1.0 - b.progress * 0.5))
	remove_silently(b)


# ===========================================================================
# Nav
# ===========================================================================
func nav_size(b: Building) -> Vector2:
	match b.role():
		&"wall":
			return Vector2(b.size.x, maxf(b.size.y, 4.6))
		&"gate":
			return Vector2(b.size.x, maxf(b.size.y, 4.6))
	return b.size


func _block_nav(b: Building) -> void:
	if Game.nav == null:
		return
	if b.role() == &"gate":
		Game.nav.set_gate(b.pos, nav_size(b), b.yaw, b.faction)
		b.user["rts.nav"] = &"gate"
	else:
		Game.nav.block_rect(b.pos, nav_size(b), b.yaw)
		b.user["rts.nav"] = &"block"


func _unblock_nav(b: Building) -> void:
	if Game.nav == null or not b.user.has("rts.nav"):
		return
	if b.user["rts.nav"] == &"gate":
		Game.nav.set_gate(b.pos, nav_size(b), b.yaw, -1)
	else:
		Game.nav.unblock_rect(b.pos, nav_size(b), b.yaw)
	b.user.erase("rts.nav")


func _rubble_nav(b: Building) -> void:
	## Rubble of walls stays passable but slow (weight 3).
	if Game.nav == null:
		return
	var inv := b.basis().inverse()
	var ex := b.size.x * 0.5 + 1.0
	var ez := maxf(b.size.y, 4.0) * 0.5 + 1.0
	var r := Vector2(ex, ez).length()
	var lo: Vector2i = Game.nav.to_cell(b.pos - Vector3(r, 0, r))
	var hi: Vector2i = Game.nav.to_cell(b.pos + Vector3(r, 0, r))
	for cz in range(lo.y, hi.y + 1):
		for cx in range(lo.x, hi.x + 1):
			var c := Vector2i(cx, cz)
			var l := inv * (Game.nav.cell_center(c) - Vector3(b.pos.x, 0, b.pos.z))
			if absf(l.x) <= ex and absf(l.z) <= ez:
				for g in Game.nav.grids:
					if not g.is_point_solid(c):
						g.set_point_weight_scale(c, 3.0)
				if Game.sim and Game.sim.get(&"grid"):
					Game.sim.grid.set_ground_rect(Game.nav.cell_center(c), 1.0, 0.6)   # soldiers wade through it slower too


# ===========================================================================
# Completion
# ===========================================================================
func _complete(b: Building) -> void:
	if b.complete or not b.alive:
		return
	b.complete = true
	b.progress = 1.0
	sites.erase(b)
	vis.finish(b)
	var d := b.def()
	var f := Game.faction(b.faction)
	if d.has("farm"):
		_make_farm_node(b)
	if d.has("dropoff") and dropoffs.has(b.faction):
		dropoffs[b.faction].append(b)
	if f and b.role() == &"keep" and (f.keep == null or not f.keep.alive):
		f.keep = b
	if d.has("tower"):
		b.attack_cooldown = randf() * 2.0
	_recount_pop()
	Game.building_completed.emit(b)
	if f and f.is_player and Game.running and not b.is_wall():
		Game.say("%s completed" % d.get("name", String(b.type)), b.faction, b.pos, &"info")
	work.on_building_complete(b)


func _make_farm_node(b: Building) -> void:
	var fd: Dictionary = b.def().farm
	var fld: Vector2 = fd.get("field", Vector2(26, 18))
	var r := ResourceNode.new()
	r.id = 900000 + b.id
	r.kind = &"food"
	r.source = &"farm"
	r.pos = b.pos
	r.radius = fld.length() * 0.5
	r.amount = 1.0e9
	r.max_amount = 1.0e9
	r.infinite = true
	r.owner_faction = b.faction
	r.user["rts.farm"] = b
	Game.resource_nodes.append(r)
	b.user["rts.farm_node"] = r
	b.user["rts.farmers"] = []
	vis.make_farmland(b)


# ===========================================================================
# Damage, fire and destruction
# ===========================================================================
## Kind multipliers against buildings (after the sim's own vs_building factors).
## Per damage kind. Engine shots arrive pre-multiplied by the unit's `vs_building` (sim), so
## boulders/stones are tempered here: 2 trebuchets need ~2 min per wall breach and ~5 min for
## a keep (8000 hp, armour 20) instead of seconds.
const KIND_MULT := {&"arrow": 0.1, &"blade": 0.5, &"pierce": 0.5, &"blunt": 0.7, &"chop": 0.8,
	&"bolt": 0.6, &"crush": 1.0, &"trample": 0.0, &"fire": 0.5, &"boulder": 0.4, &"stone": 0.5}


const HAND_KINDS: Array[StringName] = [&"blade", &"pierce", &"blunt", &"chop"]
const MASONRY_HAND_MULT := 0.15
const MASONRY_RAM_MULT := 0.8


func _is_masonry(b: Building) -> bool:
	if b.def().has("flammable"):
		return float(b.def().flammable) < 0.3
	return b.role() in [&"keep", &"wall", &"tower", &"gate"] and b.type != &"Palisade" or float(b.def().get("armor", 0.0)) >= 20.0


func damage_building(b: Building, amount: float, pos: Vector3, kind: StringName = &"crush", attacker_faction := -1) -> void:
	if b == null or not b.alive or amount <= 0.0:
		return
	if attacker_faction >= 0 and attacker_faction == b.faction:
		return
	var arm := float(b.def().get("armor", 0.0))
	if kind == &"crush":
		arm *= 0.5
	var mult: float = KIND_MULT.get(kind, 1.0)
	if kind == &"fire":
		ignite(b, amount * 0.02, attacker_faction)
		mult *= flammability(b)
	elif kind == &"fire_arrow":
		mult = KIND_MULT[&"fire"] * flammability(b)
		if randf() < FIRE_ARROW_CATCH * flammability(b):
			ignite(b, 0.12, attacker_faction)
	elif kind in HAND_KINDS and _is_masonry(b):
		# swords and axes barely scratch masonry: a keep falls to engines, rams and fire,
		# or to a long storm by a big army (~7 min for 300 men on an 8000 hp keep)
		mult *= MASONRY_HAND_MULT
	elif kind == &"crush" and b.role() != &"gate" and _is_masonry(b):
		# rams are built for gates; against solid masonry they are slower (2 rams: ~2 min/keep)
		mult *= MASONRY_RAM_MULT
	var dealt := amount * mult * 20.0 / (20.0 + arm)
	if not fallback_hit:
		b.user["rts.ext_hit"] = Game.time
	b.user["rts.hit_t"] = Game.time
	b.user["rts.hit_by"] = attacker_faction
	if dealt <= 0.0:
		return
	if b.role() == &"keep":
		# telemetry: what brings keeps down (printed when one falls)
		var by: Dictionary = b.user.get("rts.dmg_kinds", {})
		by[kind] = float(by.get(kind, 0.0)) + dealt
		b.user["rts.dmg_kinds"] = by
	_apply_damage(b, dealt, pos, kind)


func _apply_damage(b: Building, dealt: float, pos: Vector3, kind: StringName) -> void:
	b.hp -= dealt
	Game.building_damaged.emit(b, dealt, pos, kind)
	if not b.alive:
		return
	if b.complete:
		var ratio := b.hp / b.max_hp
		var stage := 0 if ratio > 0.66 else (1 if ratio > 0.33 else 2)
		if stage != b.damage_stage and b.hp > 0.0:
			b.damage_stage = stage
			Game.building_stage_changed.emit(b, stage)
			vis.on_stage(b, stage)
			if stage == 2 and kind == &"crush" and randf() < 0.25 * flammability(b):
				ignite(b, 0.15)
	if b.hp <= 0.0:
		destroy_building(b)


func repair_stage(b: Building) -> void:
	if not b.complete:
		return
	var ratio := b.hp / b.max_hp
	var stage := 0 if ratio > 0.66 else (1 if ratio > 0.33 else 2)
	if stage < b.damage_stage:
		b.damage_stage = stage
		Game.building_stage_changed.emit(b, stage)
		vis.on_stage(b, stage)


func flammability(b: Building) -> float:
	var d := b.def()
	if d.has("flammable"):
		return float(d.flammable)
	if b.type == &"Palisade":
		return 1.2
	match b.role():
		&"camp", &"farm":
			return 1.0
		&"house":
			return 0.9 if float(d.get("armor", 0.0)) < 8.0 else 0.6
		&"barracks", &"range", &"stable", &"workshop":
			return 0.75
		&"temple", &"wonder":
			return 0.35
		&"keep":
			return 0.25
		&"tower":
			return 0.1 if d.has("prop") else 0.3
		&"gate":
			return 0.45
		&"wall":
			return 0.0
	return 0.6


## How big a fire a building can hold: timber and thatch burn whole (1.0); stone keeps,
## towers and temples only burn their roofs, floors and hoardings (0.3-0.6).
func fire_cap(b: Building) -> float:
	return clampf(0.25 + flammability(b) * 1.1, 0.3, 1.0)


func ignite(b: Building, amount: float, _by_faction := -1) -> void:
	if b == null or not b.alive:
		return
	var fl := flammability(b)
	if fl <= 0.0 or amount <= 0.0:
		return
	var was := b.fire
	b.fire = clampf(b.fire + amount * fl, 0.0, fire_cap(b))
	if was <= 0.0 and b.fire > 0.0 and b not in burning:
		burning.append(b)
		b.user["rts.fire_vis"] = 0.0
		var top := b.pos + Vector3.UP * b.height * 0.55
		Game.audio.play(&"fire_ignite", top)
		b.user["rts.fire_id"] = Game.fx.start_fire(top, maxf(b.size.x, b.size.y) * 0.45, b.fire, -1.0, b.node)
		b.user["rts.fire_snd"] = Game.audio.loop(&"fire_loop", top)
		var f := Game.faction(b.faction)
		if f and f.is_player:
			Game.say("%s is on fire!" % b.def().get("name", String(b.type)), b.faction, b.pos, &"alert")


func _stop_fire(b: Building) -> void:
	if b.user.has("rts.fire_id"):
		Game.fx.stop_fire(int(b.user["rts.fire_id"]))
		b.user.erase("rts.fire_id")
	if b.user.has("rts.fire_snd"):
		Game.audio.stop_loop(int(b.user["rts.fire_snd"]))
		b.user.erase("rts.fire_snd")
	burning.erase(b)


func _tick_fire(dt: float) -> void:
	var i := burning.size() - 1
	while i >= 0:
		var b := burning[i]
		i -= 1
		if not b.alive:
			burning.erase(b)
			continue
		var fl := flammability(b)
		var fuel: float = b.user.get("rts.fuel", 1.0)
		fuel = maxf(0.0, fuel - b.fire * dt * 0.009)
		b.user["rts.fuel"] = fuel
		var douse := 0
		for s in b.builders:
			if s.alive and s.job.get("b") == b and s.job.get("ph", -1) == 1:
				douse += 1
		if douse > 0:
			b.fire -= 0.035 * douse * dt
		elif fuel <= 0.0:
			b.fire -= 0.03 * dt
		elif b.fire < 0.12:
			b.fire -= 0.015 * dt
		else:
			b.fire = minf(fire_cap(b), b.fire + 0.035 * fl * dt)
		if b.fire <= 0.0:
			b.fire = 0.0
			_stop_fire(b)
			continue
		var dmg := b.fire * FIRE_DPS * b.max_hp * fl * dt
		_apply_damage(b, dmg, b.pos + Vector3.UP * b.height * 0.5, &"fire")
		if not b.alive:
			continue
		var shown: float = b.user.get("rts.fire_vis", 0.0)
		if absf(shown - b.fire) > 0.06 and b.user.has("rts.fire_id"):
			Game.fx.set_fire(int(b.user["rts.fire_id"]), b.fire)
			b.user["rts.fire_vis"] = b.fire
		# spread to neighbours
		if b.fire > 0.45:
			for nb in buildings:
				if nb == b or not nb.alive or nb.fire > 0.3:
					continue
				if absf(nb.pos.x - b.pos.x) > 40.0 or absf(nb.pos.z - b.pos.z) > 40.0:
					continue
				var gap := flat(nb.pos, b.pos) - (nb.radius() + b.radius()) * 0.72
				if gap > FIRE_SPREAD_GAP:
					continue
				var chance := b.fire * flammability(nb) * 0.06 * dt * (1.0 - maxf(0.0, gap) / FIRE_SPREAD_GAP * 0.6)
				if randf() < chance:
					ignite(nb, 0.22)


func destroy_building(b: Building) -> void:
	if b == null or not b.alive:
		return
	b.alive = false
	b.hp = 0.0
	b.damage_stage = 3
	if b.role() == &"keep":
		print("RTS keep F%d %s destroyed at t=%.0f, damage by kind %s" % [b.faction, b.type, Game.time, str(b.user.get("rts.dmg_kinds", {}))])
	sites.erase(b)
	gates.erase(b)
	_unblock_nav(b)
	if b.role() != &"camp" and b.role() != &"farm":
		_rubble_nav(b)       # rubble: walkable but slow (walls, towers, houses alike)
	if b.user.has("rts.fire_id") or b.user.has("rts.fire_snd"):
		_stop_fire(b)
	burning.erase(b)
	work.on_building_lost(b)
	prod.on_building_lost(b)
	vis.on_destroyed(b)
	if b.user.has("rts.farm_node"):
		var r: ResourceNode = b.user["rts.farm_node"]
		r.alive = false
		Game.resource_nodes.erase(r)
	if dropoffs.has(b.faction):
		dropoffs[b.faction].erase(b)
	var f := Game.faction(b.faction)
	if f:
		f.stats["buildings_lost"] = int(f.stats.get("buildings_lost", 0)) + 1
	Game.building_destroyed.emit(b)
	Game.fx.collapse(b)     # fx owns b.node from here (animates, ruin for walls, frees)
	_recount_pop()
	if f and f.keep == b:
		_keep_lost(f)


func _keep_lost(f: Faction) -> void:
	f.keep = null
	for k in buildings:
		if k.alive and k.complete and k.faction == f.id and k.role() == &"keep":
			f.keep = k
			Game.say("The seat of the %s moves to another keep" % f.cdef().get("short", f.name), f.id, k.pos, &"alert")
			return
	Game.say("The keep of the %s has fallen!" % f.cdef().get("short", f.name), f.id, f.start_pos, &"alert")
	_check_victory(0.0)


# ===========================================================================
# Victory
# ===========================================================================
func _check_victory(dt: float) -> void:
	if not Game.running or Game.setup == null:
		return
	var mode := Game.setup.mode
	var alive: Array[Faction] = []
	for f in Game.factions:
		if f.alive and _defeated(f, mode, dt):
			f.alive = false
			Game.say("The %s are defeated" % f.cdef().get("short", f.name), f.id, f.start_pos, &"alert")
		if f.alive:
			alive.append(f)
	if alive.size() == 1:
		print("RTS_VICTORY winner=%d (%s) mode=%s time=%.0f" % [alive[0].id, alive[0].culture, mode, Game.time])
		Game.end_battle(alive[0].id)
	elif alive.is_empty():
		Game.end_battle(-1)


func _defeated(f: Faction, mode: StringName, dt: float) -> bool:
	var had_keep: bool = f.user.get("rts.had_keep", false)
	if f.keep and f.keep.alive:
		f.user["rts.had_keep"] = true
		had_keep = true
	if mode == &"conquest":
		if Game.setup.victory == &"rout":
			return army_broken(f.id, false) and work.of(f.id).is_empty()
		if had_keep:
			return f.keep == null or not f.keep.alive
		return buildings_of(f.id).is_empty() and Game.sim.soldiers_of(f.id).is_empty()
	# field and siege: the side whose army is broken for 8 s loses; a defender loses its keep
	if had_keep and (f.keep == null or not f.keep.alive):
		return true
	if had_keep and mode == &"siege":
		# defenders with a standing keep lose only when nobody is left to hold it
		return Game.sim.soldiers_of(f.id).is_empty()
	if army_broken(f.id, mode == &"siege"):
		_routed_t[f.id] = float(_routed_t.get(f.id, 0.0)) + dt
	else:
		_routed_t[f.id] = 0.0
	return float(_routed_t.get(f.id, 0.0)) >= 8.0


## True if the faction has no fighting regiment left (dead, routing or shattered).
func army_broken(fid: int, count_engines := true) -> bool:
	for r in Game.sim.regiments:
		if r.faction != fid or r.alive_count() == 0:
			continue
		if r.routing or r.shattered:
			continue
		if r.role() == &"siege" and not count_engines:
			continue
		if r.role() == &"worker":
			continue
		return false
	if count_engines:
		for e in Game.sim.engines:
			if e.alive and e.faction == fid and e.crew and e.crew.alive_count() > 0:
				return false
	return true


func _on_battle_ended(winner: int) -> void:
	_log(false)
	print("RTS_END winner=%d time=%.0f (%.1f min)" % [winner, Game.time, Game.time / 60.0])


# ===========================================================================
# Production (delegates to rts/production.gd)
# ===========================================================================
func queue_unit(b: Building, unit: StringName) -> bool:
	return prod.queue_unit(b, unit)


func cancel_unit(b: Building, index: int) -> void:
	prod.cancel(b, index)


func research(b: Building, upgrade: StringName) -> bool:
	return prod.research(b, upgrade)


func queue_reason(b: Building, unit: StringName) -> String:
	return prod.queue_reason(b, unit)


func research_reason(b: Building, upgrade: StringName) -> String:
	return prod.research_reason(b, upgrade)


func trainable_at(b: Building) -> Array[StringName]:
	var out: Array[StringName] = []
	if b == null:
		return out
	for u in b.def().get("trains", []):
		out.append(u)
	return out


func researchable_at(b: Building) -> Array[StringName]:
	var out: Array[StringName] = []
	if b == null:
		return out
	for u in b.def().get("upgrades", []):
		out.append(u)
	return out


func buildable_for(faction: int) -> Array[StringName]:
	var out: Array[StringName] = []
	var f := Game.faction(faction)
	if f == null:
		return out
	for k in Defs.buildings_of(f.culture):
		out.append(k)
	return out


func pop_of(unit: StringName) -> int:
	var d := Defs.unit(unit)
	if d.has("pop"):
		return int(d.pop)
	return maxi(1, int(d.get("size", 1)))


func unit_count(unit: StringName, faction: int) -> int:
	## Living regiments of this type plus queued ones (for Defs "limit").
	var n := 0
	for r in Game.sim.regiments:
		if r.faction == faction and r.type == unit and not r.is_dead():
			n += 1
	if Defs.unit(unit).get("role", &"") == &"worker":
		n = work.of(faction).size()
	for b in buildings:
		if b.alive and b.faction == faction:
			for e in b.queue:
				if e.get("unit", &"") == unit:
					n += 1
	return n


func pop_max() -> int:
	return POP_MAX


## Morale bonus from buildings with an "aura" around pos (sim may call this via has_method).
func morale_aura(pos: Vector3, faction: int) -> float:
	return prod.morale_aura(pos, faction)


func set_rally(b: Building, pos: Vector3) -> void:
	b.rally = pos
	b.has_rally = true


# ===========================================================================
# Workers (delegates to rts/workers.gd)
# ===========================================================================
func assign_gather(workers: Array, node: ResourceNode) -> void:
	work.assign_gather(workers, node)


func assign_build(workers: Array, b: Building) -> void:
	work.assign_build(workers, b)


func assign_garrison(workers: Array, b: Building) -> void:
	work.assign_garrison(workers, b)


func idle_workers(faction: int) -> Array[Soldier]:
	return work.idle_of(faction)


func workers_of(faction: int) -> Array[Soldier]:
	return work.of(faction)


## Human-readable job of a worker for tooltips ("Gathering wood", "Building Barracks" ...).
func worker_status(s: Soldier) -> String:
	return work.status(s)


func ungarrison(b: Building) -> void:
	work.release_garrison(b)


func deposit(faction: int, kind: StringName, amount: float) -> void:
	var f := Game.faction(faction)
	if f == null or amount <= 0.0:
		return
	f.add(kind, amount)
	f.stats["gathered"] = float(f.stats.get("gathered", 0.0)) + amount


func gather_mult(s: Soldier) -> float:
	var m: float = gather_bonus.get(s.faction, 1.0)
	m *= prod.gather_aura(s)
	return m


func nearest_dropoff(faction: int, kind: StringName, pos: Vector3) -> Building:
	var best: Building = null
	var bd := INF
	for b: Building in dropoffs.get(faction, []):
		if not b.alive or not b.complete or kind not in b.def().get("dropoff", []):
			continue
		var d := flat(b.closest_point(pos), pos)
		if d < bd:
			bd = d
			best = b
	return best


func drop_point(b: Building, from: Vector3) -> Vector3:
	var c := b.closest_point(from)
	var out := c - b.pos
	out.y = 0.0
	if out.length() < 0.1:
		out = b.basis() * Vector3(0, 0, 1)
	return c + out.normalized() * 1.4


## Front door of a building (spawn point, local +Z).
func exit_point(b: Building, extra := 3.5) -> Vector3:
	var p := b.pos + b.basis() * Vector3(0, 0, b.size.y * 0.5 + extra)
	if Game.nav and not Game.nav.is_walkable(p, b.faction):
		p = Game.nav.nearest_walkable(p, b.faction, 30.0)
	return Game.terrain.ground(p)


func needs_work(b: Building) -> bool:
	return b.alive and (not b.complete or b.hp < b.max_hp - 1.0 or b.fire > 0.0)


func nearest_site(faction: int, pos: Vector3, radius: float) -> Building:
	var best: Building = null
	var bd := radius
	for b in buildings:
		if b.faction != faction or not needs_work(b):
			continue
		if b.complete and b.hp > b.max_hp * 0.9 and b.fire <= 0.0:
			continue
		var d := flat(b.closest_point(pos), pos)
		if d < bd:
			bd = d
			best = b
	return best


# ===========================================================================
# Resources
# ===========================================================================
func _rebuild_rgrid() -> void:
	_rgrid_t = Game.time
	_rgrid.clear()
	for r in Game.resource_nodes:
		if not r.alive or r.source == &"farm":
			continue
		var k := Vector2i(floori(r.pos.x / RCELL), floori(r.pos.z / RCELL))
		if _rgrid.has(k):
			_rgrid[k].append(r)
		else:
			_rgrid[k] = [r]


func nodes_near(pos: Vector3, radius: float) -> Array:
	if _rgrid.is_empty() and not Game.resource_nodes.is_empty():
		_rebuild_rgrid()
	var out := []
	var rr := int(ceil(radius / RCELL))
	var c := Vector2i(floori(pos.x / RCELL), floori(pos.z / RCELL))
	for dz in range(-rr, rr + 1):
		for dx in range(-rr, rr + 1):
			var k := c + Vector2i(dx, dz)
			if _rgrid.has(k):
				for r: ResourceNode in _rgrid[k]:
					if r.alive:
						out.append(r)
	return out


## Nearest natural resource of a kind (farms excluded), preferring nodes with few gatherers.
func nearest_resource(kind: StringName, pos: Vector3, radius: float, avoid_crowd := true) -> ResourceNode:
	var best: ResourceNode = null
	var bs := INF
	var r2 := radius
	var step := minf(radius, 48.0)
	while true:
		for r: ResourceNode in nodes_near(pos, step):
			if r.kind != kind or not r.alive or r.source == &"farm":
				continue
			var d := flat(r.pos, pos)
			if d > step:
				continue
			var score := d + (float(r.gatherers) * 7.0 if avoid_crowd else 0.0)
			if score < bs:
				bs = score
				best = r
		if best or step >= r2:
			break
		step = minf(r2, step * 2.2)
	return best


func resource_at(pos: Vector3, radius := 3.0) -> ResourceNode:
	var best: ResourceNode = null
	var bd := radius * radius
	for r in Game.resource_nodes:
		if not r.alive:
			continue
		var d := Vector2(r.pos.x - pos.x, r.pos.z - pos.z).length_squared()
		if r.source == &"farm":
			var b: Building = r.user.get("rts.farm")
			if b and b.alive:
				var fld: Vector2 = b.def().farm.get("field", Vector2(26, 18))
				var l := b.to_local(pos)
				if absf(l.x) <= fld.x * 0.5 and absf(l.z) <= fld.y * 0.5 and not b.contains(pos):
					return r
			continue
		if d < bd + r.radius * r.radius:
			bd = d
			best = r
	return best


## Total remaining amount per kind within radius (natural nodes).
func resources_near(pos: Vector3, radius: float) -> Dictionary:
	var out := {&"food": 0.0, &"wood": 0.0, &"stone": 0.0, &"gold": 0.0}
	for r: ResourceNode in nodes_near(pos, radius):
		if flat(r.pos, pos) <= radius:
			out[r.kind] = float(out.get(r.kind, 0.0)) + r.amount
	return out


func _on_resource_depleted(node: ResourceNode) -> void:
	res_spawn.on_depleted(node)


# ===========================================================================
# Signals
# ===========================================================================
func _on_soldier_spawned(s: Soldier) -> void:
	if s.role == &"worker" and s.faction >= 0:
		work.add(s)
	prod.apply_upgrades(s)


func _on_soldier_died(s: Soldier, _killer: Soldier, _dir: Vector3, _kind: StringName) -> void:
	if s.role == &"worker":
		work.remove(s)
	var f := Game.faction(s.faction)
	if f:
		f.stats["losses"] = int(f.stats.get("losses", 0)) + 1
	if _killer:
		var kf := Game.faction(_killer.faction)
		if kf:
			kf.stats["kills"] = int(kf.stats.get("kills", 0)) + 1


func _on_soldier_removed(s: Soldier) -> void:
	if s.role == &"worker":
		work.remove(s)


func _on_projectile_impact(kind: StringName, pos: Vector3, radius: float, faction: int, _surface: StringName) -> void:
	var amount := 0.0
	match kind:
		&"fire", &"naphtha", &"carcass":
			amount = 0.4
		&"fire_arrow":
			amount = 0.06
		_:
			return
	if radius <= 0.5:
		# a fire arrow: direct hits are rolled in damage_building (&"fire_arrow"); one that
		# lands beside a building lights the grass (fx wildfire), and the grass the building
		return
	for b in buildings:
		if not b.alive or b.faction == faction:
			continue
		if absf(b.pos.x - pos.x) > 30.0 or absf(b.pos.z - pos.z) > 30.0:
			continue
		if b.contains(pos, maxf(radius, 1.5) + 1.0):
			ignite(b, amount, faction)


# ===========================================================================
# Gates (doors open for friendly troops, nav open for the owner only)
# ===========================================================================
func _tick_gates(dt: float) -> void:
	for b in gates:
		if not b.alive or not b.complete:
			continue
		var want := false
		var near := Game.sim.query(b.pos, 11.0)
		for s in near:
			if s.faction == b.faction and s.alive:
				want = true
				break
		b.gate_open = want
		vis.animate_gate(b, dt)


# ===========================================================================
# Population
# ===========================================================================
func _recount_pop() -> void:
	var scale := Game.setup.army_scale if Game.setup else 1.0
	var mode := Game.setup.mode if Game.setup else &"conquest"
	for f in Game.factions:
		var men := float(work.of(f.id).size())
		for r in Game.sim.regiments:
			if r.faction != f.id:
				continue
			var n := r.alive_count()
			if n <= 0:
				continue
			var role := r.role()
			if role == &"siege" or Defs.unit(r.type).get("size", 1) <= 1:
				men += float(n)
			else:
				men += float(n) / maxf(0.1, scale)
		var queued := 0
		var cap := 0.0
		for b in buildings:
			if not b.alive or b.faction != f.id:
				continue
			for e in b.queue:
				if e.has("unit"):
					queued += pop_of(e.unit)
			if b.complete:
				cap += float(b.def().get("pop", 0)) * POP_SCALE
		f.pop = int(ceil(men - 0.01)) + queued
		if mode == &"conquest":
			f.pop_cap = mini(POP_MAX, int(cap))
		else:
			f.pop_cap = maxi(int(cap), 99999)


# ===========================================================================
# Utilities
# ===========================================================================
static func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _prune() -> void:
	var i := buildings.size() - 1
	while i >= 0:
		if not buildings[i].alive:
			buildings.remove_at(i)
		i -= 1


func brain_of(fid: int):
	for br in brains:
		if br.fid == fid:
			return br
	return null


func _log(first: bool) -> void:
	var line := "ECON t=%d" % int(Game.time)
	for f in Game.factions:
		var c: Dictionary = work.counts(f.id)
		var regs := 0
		var men := 0
		for r in Game.sim.regiments:
			if r.faction == f.id and r.alive_count() > 0:
				regs += 1
				men += r.alive_count()
		var nb := 0
		var ns := 0
		for b in buildings:
			if b.alive and b.faction == f.id:
				if b.complete:
					nb += 1
				else:
					ns += 1
		line += " | F%d %s res f%d w%d s%d g%d pop %d/%d wk %d(f%d w%d s%d g%d b%d i%d) bld %d+%d regs %d men %d keep %s" % [
			f.id, String(f.culture).substr(0, 4), int(f.resources.get(&"food", 0)), int(f.resources.get(&"wood", 0)),
			int(f.resources.get(&"stone", 0)), int(f.resources.get(&"gold", 0)), f.pop, f.pop_cap,
			work.of(f.id).size(), c.get(&"food", 0), c.get(&"wood", 0), c.get(&"stone", 0), c.get(&"gold", 0),
			c.get(&"build", 0), c.get(&"idle", 0), nb, ns, regs, men,
			("%d%%" % int(100.0 * f.keep.hp / f.keep.max_hp)) if (f.keep and f.keep.alive) else "-"]
	if _cpu_frames > 0:
		var gs := maxf(0.001, _cpu_game_t)
		line += " | cpu %.3f ms/frame (peak %.2f) %.2f ms/game-s [sites %.2f work %.2f prod %.2f misc %.2f ai %.2f]" % [
			_cpu_acc / _cpu_frames / 1000.0, _cpu_peak / 1000.0, _cpu_acc / 1000.0 / gs,
			_cpu_part[0] / 1000.0 / gs, _cpu_part[1] / 1000.0 / gs, _cpu_part[2] / 1000.0 / gs,
			_cpu_part[3] / 1000.0 / gs, _cpu_part[4] / 1000.0 / gs]
		_cpu_acc = 0.0
		_cpu_frames = 0
		_cpu_peak = 0.0
		_cpu_part = [0, 0, 0, 0, 0]
		_cpu_game_t = 0.0
	print(line)
	if not first:
		for f in Game.factions:
			var types := {}
			for b in buildings:
				if b.alive and b.faction == f.id and not b.is_wall():
					var key := String(b.type) + ("" if b.complete else "*")
					types[key] = int(types.get(key, 0)) + 1
			var regs := {}
			for r in Game.sim.regiments:
				if r.faction == f.id and r.alive_count() > 0:
					regs[String(r.type)] = int(regs.get(String(r.type), 0)) + 1
			print("  F%d buildings %s" % [f.id, str(types)])
			print("  F%d army %s kills=%d losses=%d gathered=%d" % [f.id, str(regs), int(f.stats.get("kills", 0)),
				int(f.stats.get("losses", 0)), int(f.stats.get("gathered", 0))])
		for br in brains:
			print(br.describe())
