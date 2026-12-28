extends RefCounted
## Worker behaviour (soldiers with role &"worker"). Jobs live in s.job (economy-owned):
##   k: &"idle" &"gather" &"farm" &"build" &"flee" &"garrison" &"move"
##   ph: GO (walking to the work spot), WORK (working), BACK (carrying to a drop-off), WAIT
## Each worker is updated about every VISIT seconds (staggered round-robin), so the cost
## is flat regardless of frame rate. Movement goes through Game.sim.move_soldier; while
## working the worker is in Soldier.State.WORK playing the Work clip.

const CARRY := 12.0
const VISIT := 0.25
## Gather rates (units per second per worker) by ResourceNode.source. Farms use Defs farm.rate.
const RATES := {&"berries": 0.7, &"sheep": 0.9, &"fish": 0.6, &"tree": 0.66, &"rock": 0.52, &"gold": 0.52}
## Trips longer than this are jogged (workers walk short hops).
const JOG_DIST := 22.0
const RATE_DEFAULT := 0.5
## Repair speed relative to construction speed.
const REPAIR_FACTOR := 0.5
const REPAIR_UNDER_FIRE := 0.3   ## masons cannot patch a wall that is being battered right now
const FLEE_RADIUS := 13.0
const SHELTER_CAP := 24

enum { GO, WORK, BACK, WAIT }

var eco
var list: Array[Soldier] = []
var _rr := 0


func _init(e) -> void:
	eco = e


# ---------------------------------------------------------------------------
# Registry and queries
# ---------------------------------------------------------------------------
func add(s: Soldier) -> void:
	if s in list:
		return
	list.append(s)
	if s.job.is_empty():
		set_idle(s, 2.0)


func remove(s: Soldier) -> void:
	if s not in list:
		return
	_leave(s)
	list.erase(s)


func of(fid: int) -> Array[Soldier]:
	var out: Array[Soldier] = []
	for s in list:
		if s.alive and s.faction == fid:
			out.append(s)
	return out


func idle_of(fid: int) -> Array[Soldier]:
	var out: Array[Soldier] = []
	for s in list:
		if s.alive and s.faction == fid and s.job.get("k", &"idle") == &"idle":
			out.append(s)
	return out


## Resource kind a worker contributes to (&"food" ... ), or &"build" &"idle" &"flee".
func activity(s: Soldier) -> StringName:
	var k: StringName = s.job.get("k", &"idle")
	match k:
		&"gather":
			return s.job.get("res", &"food")
		&"farm":
			return &"food"
		&"build":
			return &"build"
		&"flee", &"garrison":
			return &"flee"
		&"move":
			return &"idle"
	return &"idle"


func counts(fid: int) -> Dictionary:
	var c := {&"food": 0, &"wood": 0, &"stone": 0, &"gold": 0, &"build": 0, &"idle": 0, &"flee": 0}
	for s in list:
		if s.alive and s.faction == fid:
			var a := activity(s)
			c[a] = int(c.get(a, 0)) + 1
	return c


func status(s: Soldier) -> String:
	var j := s.job
	match j.get("k", &"idle"):
		&"gather":
			var what: String = Defs.RESOURCE_NAMES.get(j.get("res", &"food"), "food")
			return ("Carrying %s" if j.get("ph", 0) == BACK else "Gathering %s") % what.to_lower()
		&"farm":
			return "Farming"
		&"build":
			var b: Building = j.get("b")
			if b and b.alive:
				return ("Repairing %s" if b.complete else "Building %s") % b.def().get("name", String(b.type))
			return "Building"
		&"flee":
			return "Fleeing"
		&"garrison":
			return "Sheltering"
		&"move":
			return "Moving"
	return "Idle"


# ---------------------------------------------------------------------------
# Orders
# ---------------------------------------------------------------------------
func assign_gather(workers: Array, node: ResourceNode) -> void:
	if node == null:
		return
	for s: Soldier in workers:
		if not s.alive or s.role != &"worker":
			continue
		if node.source == &"farm":
			var fb: Building = node.user.get("rts.farm")
			if fb and fb.alive and fb.faction == s.faction and farm(s, fb):
				continue
			var other := _free_farm(s.faction, node.pos)
			if other and farm(s, other):
				continue
			continue
		gather(s, node)


func assign_build(workers: Array, b: Building) -> void:
	if b == null or not b.alive:
		return
	var i := 0
	for s: Soldier in workers:
		if not s.alive or s.role != &"worker" or s.faction != b.faction:
			continue
		build(s, b, i)
		i += 1


func assign_wall(workers: Array, segs: Array[Building]) -> void:
	## Spread workers along a fresh wall line; each moves on to the next segment when done.
	if segs.is_empty():
		return
	var i := 0
	for s: Soldier in workers:
		if not s.alive or s.role != &"worker":
			continue
		build(s, segs[(i * segs.size()) / maxi(1, workers.size())], i)
		i += 1


func assign_garrison(workers: Array, b: Building) -> void:
	for s: Soldier in workers:
		if s.alive and s.role == &"worker" and s.faction == b.faction:
			_flee_to(s, b)


func set_idle(s: Soldier, delay := 3.0) -> void:
	_leave(s)
	s.job = {"k": &"idle", "ph": WAIT, "t0": Game.time + delay, "last": Game.time, "chk": 0.0}
	s.state = Soldier.State.IDLE
	if s.has_goal and not s.embodied:
		Game.sim.stop_soldier(s)
	if s.anim == &"Work":
		s.play(&"Idle")


func gather(s: Soldier, node: ResourceNode) -> void:
	if node == null or not node.alive:
		return
	var carry_kind := s.carry_type
	_leave(s)
	s.job = {"k": &"gather", "res": node.kind, "node": node, "last": Game.time, "chk": 0.0, "tries": 0}
	if carry_kind != &"" and carry_kind != node.kind:
		s.carry_amount = 0.0
	if s.carry_amount >= CARRY * 0.6 and carry_kind == node.kind:
		_return(s)
		return
	_go(s, _node_spot(node, s))


## Gather the nearest resource of a kind around `near`. Returns false if none in reach.
func gather_kind(s: Soldier, kind: StringName, near: Vector3, radius := 220.0) -> bool:
	if kind == &"food":
		var fb := _free_farm(s.faction, near)
		var natural: ResourceNode = eco.nearest_resource(&"food", near, minf(radius, 90.0))
		if natural == null or (fb and fb.pos.distance_to(near) < natural.pos.distance_to(near) + 25.0):
			if fb and farm(s, fb):
				return true
		if natural:
			gather(s, natural)
			return true
		return false
	var node: ResourceNode = eco.nearest_resource(kind, near, radius)
	if node == null:
		return false
	gather(s, node)
	return true


func farm(s: Soldier, b: Building) -> bool:
	var slot := _farm_slot(b, s)
	if slot < 0:
		return false
	_leave(s)
	var node: ResourceNode = b.user.get("rts.farm_node")
	s.job = {"k": &"farm", "res": &"food", "b": b, "node": node, "slot": slot, "last": Game.time, "chk": 0.0, "tries": 0}
	var farmers: Array = b.user.get("rts.farmers", [])
	farmers.append(s)
	b.user["rts.farmers"] = farmers
	if s.carry_type != &"food":
		s.carry_amount = 0.0
	_go(s, _farm_spot(b, slot, 0))
	return true


func build(s: Soldier, b: Building, index := -1) -> void:
	if b == null or not b.alive:
		return
	var prev := _resumable(s)
	_leave(s)
	if index < 0:
		index = b.builders.size()
	s.job = {"k": &"build", "b": b, "slot": index, "last": Game.time, "chk": 0.0, "tries": 0, "prev": prev}
	if s not in b.builders:
		b.builders.append(s)
	_go(s, _build_spot(b, index, s))


func _resumable(s: Soldier) -> Dictionary:
	var j := s.job
	var k: StringName = j.get("k", &"idle")
	if k in [&"gather", &"farm"]:
		return {"k": k, "node": j.get("node"), "b": j.get("b"), "res": j.get("res", &"food")}
	if k == &"build":
		return j.get("prev", {})
	if k in [&"flee", &"garrison"]:
		return j.get("prev", {})
	return {}


func _resume(s: Soldier, prev: Dictionary) -> void:
	var k: StringName = prev.get("k", &"")
	if k == &"farm":
		var b: Building = prev.get("b")
		if b and b.alive and farm(s, b):
			return
	elif k == &"gather":
		var node: ResourceNode = prev.get("node")
		if node and node.alive:
			gather(s, node)
			return
		if gather_kind(s, prev.get("res", &"food"), s.pos, 60.0):
			return
	elif k == &"build":
		var b2: Building = prev.get("b")
		if b2 and eco.needs_work(b2):
			build(s, b2)
			return
	set_idle(s, 1.5)


# ---------------------------------------------------------------------------
# Building events
# ---------------------------------------------------------------------------
func on_building_complete(b: Building) -> void:
	for s in b.builders.duplicate():
		if s.alive and s.job.get("b") == b and s.job.get("k") == &"build":
			_after_build(s, b)


func on_building_lost(b: Building) -> void:
	for s in b.builders.duplicate():
		if s.alive and s.job.get("b") == b:
			_resume(s, s.job.get("prev", {}))
	b.builders.clear()
	var farmers: Array = b.user.get("rts.farmers", [])
	for s: Soldier in farmers.duplicate():
		if s.alive and s.job.get("b") == b:
			set_idle(s, 1.0)
	release_garrison(b)
	for s in list:
		if s.alive and s.job.get("drop") == b:
			s.job.erase("drop")
			if s.job.get("ph", -1) == BACK:
				_return(s)


func release_garrison(b: Building) -> void:
	## Everyone inside walks (or stumbles) out: sheltered workers resume their jobs, garrisoned
	## regiments (UI Order.GARRISON, filled by the sim) are handed back to the sim.
	var troops: Array = []
	for s: Soldier in b.garrison.duplicate():
		if s in list:
			_eject(s, b)
		elif s.alive:
			var r: Regiment = s.regiment
			if r and r not in troops:
				troops.append(r)
			elif r == null:
				_hide(s, false)
				s.pos = eco.exit_point(b, 2.0 + randf() * 3.0)
	b.garrison.clear()
	for r: Regiment in troops:
		var regs_mod = Game.sim.get("regs")
		if regs_mod and regs_mod.has_method("ungarrison"):
			regs_mod.ungarrison(r)
		else:
			r.user.erase("sim.garrison")
			for s: Soldier in r.alive_soldiers():
				if s.state == Soldier.State.GARRISON:
					_hide(s, false)
					s.pos = eco.exit_point(b, 2.0 + randf() * 4.0)
		r.order = Regiment.Order.NONE


func _eject(s: Soldier, b: Building) -> void:
	b.garrison.erase(s)
	if not s.alive:
		return
	_hide(s, false)
	s.pos = eco.exit_point(b, 2.0 + randf() * 3.0)
	var prev: Dictionary = s.job.get("prev", {})
	_resume(s, prev)


func _after_build(s: Soldier, b: Building) -> void:
	var prev: Dictionary = s.job.get("prev", {})
	b.builders.erase(s)
	var d := b.def()
	if d.has("farm") and b.alive and b.complete and farm(s, b):
		return
	if d.get("role", &"") == &"camp":
		for kind in d.get("dropoff", []):
			if gather_kind(s, kind, b.pos, 45.0):
				return
	# AoE-style: walk on to the nearest unfinished/damaged building within 60 m
	var next: Building = eco.nearest_site(s.faction, s.pos, 60.0)
	if next and next != b:
		s.job["prev"] = prev
		build(s, next)
		s.job["prev"] = prev
		return
	if not prev.is_empty():
		_resume(s, prev)
		return
	set_idle(s, 1.0)


# ---------------------------------------------------------------------------
# Update loop
# ---------------------------------------------------------------------------
func tick(dt: float) -> void:
	var n := list.size()
	if n == 0:
		return
	var count := mini(n, maxi(1, int(ceil(float(n) * dt / VISIT))))
	for _k in count:
		if _rr >= list.size():
			_rr = 0
			if list.is_empty():
				return
		var s := list[_rr]
		_rr += 1
		if not s.alive:
			remove(s)
			continue
		var last: float = s.job.get("last", Game.time)
		var sdt := clampf(Game.time - last, 0.0, 2.0)
		s.job["last"] = Game.time
		if s.embodied:
			continue
		_update(s, sdt)


func _update(s: Soldier, dt: float) -> void:
	var j := s.job
	var k: StringName = j.get("k", &"idle")
	# player/sim moved the worker: respect it
	if k not in [&"move", &"flee", &"garrison"] and _manual_move(s, j):
		_leave(s)
		s.job = {"k": &"move", "ph": GO, "dst": s.goal, "last": Game.time, "t0": Game.time, "chk": 0.0}
		s.state = Soldier.State.MOVE
		return
	# danger check about once a second
	j["chk"] = float(j.get("chk", 0.0)) - dt
	if j.chk <= 0.0:
		j["chk"] = 1.0
		if k not in [&"flee", &"garrison"] and _in_danger(s):
			_flee(s)
			return
	match k:
		&"gather":
			_upd_gather(s, j, dt)
		&"farm":
			_upd_farm(s, j, dt)
		&"build":
			_upd_build(s, j, dt)
		&"flee":
			_upd_flee(s, j, dt)
		&"garrison":
			_upd_garrison(s, j, dt)
		&"move":
			if not s.has_goal or eco.flat(s.pos, s.goal) < 2.0 or Game.time - float(j.get("t0", 0.0)) > 120.0:
				set_idle(s, 8.0)
		_:
			_upd_idle(s, j)


func _manual_move(s: Soldier, j: Dictionary) -> bool:
	if not s.has_goal:
		return false
	var ph: int = j.get("ph", WAIT)
	if ph == WORK or ph == WAIT:
		return eco.flat(s.goal, s.pos) > 3.0
	if j.has("dst"):
		return eco.flat(s.goal, j.dst) > 5.0
	return false


func _upd_idle(s: Soldier, j: Dictionary) -> void:
	if Game.time < float(j.get("t0", 0.0)):
		return
	var f := Game.faction(s.faction)
	var reach := 22.0
	var b: Building = eco.nearest_site(s.faction, s.pos, 35.0)
	if b:
		build(s, b)
		return
	var best: ResourceNode = null
	var bd := reach
	for r: ResourceNode in eco.nodes_near(s.pos, reach):
		var d: float = eco.flat(r.pos, s.pos)
		if d < bd and r.source != &"farm":
			bd = d
			best = r
	if best:
		gather(s, best)
		return
	var fb := _free_farm(s.faction, s.pos)
	if fb and eco.flat(fb.pos, s.pos) < 40.0 and farm(s, fb):
		return
	j["t0"] = Game.time + (10.0 if f and f.is_ai else 6.0)


# --- gather -----------------------------------------------------------------
func _upd_gather(s: Soldier, j: Dictionary, dt: float) -> void:
	var node: ResourceNode = j.get("node")
	match int(j.get("ph", GO)):
		GO:
			if node == null or not node.alive:
				_retarget(s)
				return
			if _arrived(s, j):
				_begin_work(s, node.pos)
				node.gatherers += 1
				j["on"] = true
				if node.source == &"sheep" and not node.user.get("slain", false):
					node.user["slain"] = true
					var sheep: Node3D = node.user.get("rts.node")
					if sheep and is_instance_valid(sheep):
						sheep.rotation.z = PI * 0.5
						sheep.position.y += 0.25
						var ap := sheep.find_child("AnimationPlayer", true, false) as AnimationPlayer
						if ap:
							ap.pause()
		WORK:
			if node == null or not node.alive:
				_leave_node(s)
				if s.carry_amount >= 2.0:
					_return(s)
				else:
					_retarget(s)
				return
			_keep_working(s, node.pos)
			var rate: float = RATES.get(node.source, RATE_DEFAULT) * eco.gather_mult(s)
			var got := node.take(rate * dt)
			s.carry_amount += got
			s.carry_type = node.kind
			if s.carry_amount >= CARRY or not node.alive:
				_leave_node(s)
				_return(s)
		BACK:
			_upd_back(s, j)
		WAIT:
			if Game.time >= float(j.get("t0", 0.0)):
				_return(s)


func _upd_back(s: Soldier, j: Dictionary) -> void:
	var drop: Building = j.get("drop")
	if drop == null or not drop.alive:
		_return(s)
		return
	if drop.contains(s.pos, 4.5) or _arrived(s, j):
		eco.deposit(s.faction, s.carry_type, s.carry_amount)
		s.carry_amount = 0.0
		var k: StringName = j.get("k", &"gather")
		if k == &"farm":
			var b: Building = j.get("b")
			if b and b.alive:
				_go(s, _farm_spot(b, int(j.get("slot", 0)), int(Game.time)))
			else:
				set_idle(s, 1.0)
			return
		var node: ResourceNode = j.get("node")
		if node and node.alive:
			_go(s, _node_spot(node, s))
		else:
			_retarget(s)


func _return(s: Soldier) -> void:
	var j := s.job
	var kind: StringName = s.carry_type if s.carry_type != &"" else j.get("res", &"food")
	var drop: Building = eco.nearest_dropoff(s.faction, kind, s.pos)
	if drop == null:
		j["ph"] = WAIT
		j["t0"] = Game.time + 8.0
		s.state = Soldier.State.IDLE
		s.play(&"Idle")
		return
	j["drop"] = drop
	_go(s, eco.drop_point(drop, s.pos), BACK)


func _retarget(s: Soldier) -> void:
	var j := s.job
	var kind: StringName = j.get("res", &"wood")
	var old: ResourceNode = j.get("node")
	var near := old.pos if old else s.pos
	var node: ResourceNode = eco.nearest_resource(kind, near, 70.0)
	if node == null:
		node = eco.nearest_resource(kind, s.pos, 160.0)
	if node == null:
		if s.carry_amount > 0.5:
			_return(s)
			j["k"] = &"gather"
			j["node"] = null
			return
		set_idle(s, 2.0)
		return
	j["node"] = node
	j["tries"] = 0
	_go(s, _node_spot(node, s))


# --- farm --------------------------------------------------------------------
func _upd_farm(s: Soldier, j: Dictionary, dt: float) -> void:
	var b: Building = j.get("b")
	if b == null or not b.alive or not b.complete:
		set_idle(s, 1.0)
		return
	match int(j.get("ph", GO)):
		GO:
			if _arrived(s, j):
				_begin_work(s, s.pos + Vector3(sin(float(s.uid)), 0, cos(float(s.uid))))
		WORK:
			_keep_working(s, Vector3.INF)
			var rate: float = float(b.def().farm.get("rate", 0.55)) * eco.gather_mult(s)
			s.carry_amount += rate * dt
			s.carry_type = &"food"
			if s.carry_amount >= CARRY:
				_return(s)
		BACK:
			_upd_back(s, j)
		WAIT:
			if Game.time >= float(j.get("t0", 0.0)):
				_return(s)


func _farm_slot(b: Building, s: Soldier) -> int:
	if not b.alive or not b.complete or not b.def().has("farm"):
		return -1
	var cap: int = int(b.def().farm.get("workers", 4))
	var farmers: Array = b.user.get("rts.farmers", [])
	for i in range(farmers.size() - 1, -1, -1):
		var o: Soldier = farmers[i]
		if not o.alive or o.job.get("b") != b or o.job.get("k") != &"farm":
			farmers.remove_at(i)
	b.user["rts.farmers"] = farmers
	if s in farmers:
		return int(s.job.get("slot", 0))
	if farmers.size() >= cap:
		return -1
	var used := {}
	for o: Soldier in farmers:
		used[int(o.job.get("slot", 0))] = true
	for i in cap:
		if not used.has(i):
			return i
	return -1


func farm_free_slots(b: Building) -> int:
	if not b.alive or not b.complete or not b.def().has("farm"):
		return 0
	var cap: int = int(b.def().farm.get("workers", 4))
	var n := 0
	for o: Soldier in b.user.get("rts.farmers", []):
		if o.alive and o.job.get("b") == b and o.job.get("k") == &"farm":
			n += 1
	return maxi(0, cap - n)


func _free_farm(fid: int, near: Vector3) -> Building:
	var best: Building = null
	var bd := INF
	for b: Building in eco.buildings:
		if b.alive and b.complete and b.faction == fid and b.def().has("farm") and farm_free_slots(b) > 0:
			var d: float = eco.flat(b.pos, near)
			if d < bd:
				bd = d
				best = b
	return best


func _farm_spot(b: Building, slot: int, cycle: int) -> Vector3:
	var fld: Vector2 = b.def().farm.get("field", Vector2(26, 18))
	var hx := b.size.x * 0.5 + 2.0
	var hz := b.size.y * 0.5 + 1.8
	# four plots: left/right/back/front-ish, each farmer wanders along its plot
	var u := float((cycle * 7 + slot * 3) % 5) / 4.0 - 0.5
	var l: Vector3
	match slot % 4:
		0:
			l = Vector3(-(hx + (fld.x * 0.5 - hx) * 0.5), 0, u * fld.y * 0.7)
		1:
			l = Vector3(hx + (fld.x * 0.5 - hx) * 0.5, 0, u * fld.y * 0.7)
		2:
			l = Vector3(u * fld.x * 0.7, 0, -(hz + (fld.y * 0.5 - hz) * 0.5))
		_:
			l = Vector3(u * fld.x * 0.4 + fld.x * 0.25, 0, hz + (fld.y * 0.5 - hz) * 0.5)
	return b.pos + b.basis() * l


# --- build / repair ----------------------------------------------------------
func _upd_build(s: Soldier, j: Dictionary, dt: float) -> void:
	var b: Building = j.get("b")
	if b == null or not b.alive:
		_resume(s, j.get("prev", {}))
		return
	if not eco.needs_work(b):
		_after_build(s, b)
		return
	match int(j.get("ph", GO)):
		GO:
			if b.contains(s.pos, 4.5) or _arrived(s, j):
				_begin_work(s, b.pos)
				if s not in b.builders:
					b.builders.append(s)
		WORK:
			_keep_working(s, b.pos)
			if b.complete:
				var t: float = maxf(5.0, float(b.def().get("time", 30.0)))
				var heal := b.max_hp / t * REPAIR_FACTOR * dt
				if Game.time - float(b.user.get("rts.hit_t", -100.0)) < 8.0:
					heal *= REPAIR_UNDER_FIRE
				var f := Game.faction(b.faction)
				# repairs cost 20% of the building cost pro rata (wood and stone only)
				var cost: Dictionary = b.def().get("cost", {})
				var pay := {}
				for rk in [&"wood", &"stone"]:
					if cost.has(rk):
						pay[rk] = float(cost[rk]) * 0.2 * heal / b.max_hp
				if f and not pay.is_empty() and not f.can_afford(pay):
					heal *= 0.25
				elif f and not pay.is_empty():
					for rk in pay:
						f.resources[rk] -= pay[rk]
				b.hp = minf(b.max_hp, b.hp + heal)
				eco.repair_stage(b)
		_:
			j["ph"] = GO
			_go(s, _build_spot(b, int(j.get("slot", 0)), s))


func _build_spot(b: Building, index: int, s: Soldier) -> Vector3:
	var hx := b.size.x * 0.5 + 1.0
	var hz := b.size.y * 0.5 + 1.0
	var per := 4.0 * (hx + hz)
	# start at the side facing the worker, spread builders around the footprint
	var l := b.to_local(s.pos)
	var start := 0.0
	if absf(l.x) * hz > absf(l.z) * hx:
		start = 0.0 if l.x > 0 else 0.5
	else:
		start = 0.25 if l.z > 0 else 0.75
	var t := fposmod(start + float(index) * 0.137, 1.0) * per
	var p: Vector3
	if t < 2.0 * hz:
		p = Vector3(hx, 0, -hz + t)
	elif t < 2.0 * hz + 2.0 * hx:
		p = Vector3(hx - (t - 2.0 * hz), 0, hz)
	elif t < 4.0 * hz + 2.0 * hx:
		p = Vector3(-hx, 0, hz - (t - 2.0 * hz - 2.0 * hx))
	else:
		p = Vector3(-hx + (t - 4.0 * hz - 2.0 * hx), 0, -hz)
	return b.pos + b.basis() * p


# --- flee / garrison ---------------------------------------------------------
func _in_danger(s: Soldier) -> bool:
	var foe: Soldier = Game.sim.nearest_enemy(s.pos, s.faction, FLEE_RADIUS)
	return foe != null and foe.alive and foe.role not in [&"worker", &"civilian"]


func _flee(s: Soldier) -> void:
	var shelter := _shelter(s)
	if shelter:
		_flee_to(s, shelter)
		return
	var prev := _resumable(s)
	_leave(s)
	var foe: Soldier = Game.sim.nearest_enemy(s.pos, s.faction, FLEE_RADIUS * 2.0)
	var away := (s.pos - foe.pos) if foe else Vector3(1, 0, 0)
	away.y = 0.0
	var f := Game.faction(s.faction)
	var home := f.start_pos if f else s.pos
	var dir := (away.normalized() * 0.6 + (home - s.pos).normalized() * 0.4).normalized()
	s.job = {"k": &"flee", "ph": WAIT, "prev": prev, "t0": Game.time + 12.0, "last": Game.time, "chk": 0.0}
	var dst: Vector3 = Game.terrain.clamp_to_map(s.pos + dir * 35.0, 10.0)
	s.job["dst"] = dst
	s.state = Soldier.State.MOVE
	Game.sim.move_soldier(s, dst, true)


func _flee_to(s: Soldier, b: Building) -> void:
	var prev := _resumable(s)
	_leave(s)
	s.job = {"k": &"flee", "ph": GO, "b": b, "prev": prev, "last": Game.time, "chk": 0.0, "tries": 0}
	_go(s, eco.drop_point(b, s.pos), GO, true)


func _shelter(s: Soldier) -> Building:
	var best: Building = null
	var bd := 140.0
	for b: Building in eco.buildings:
		if not b.alive or not b.complete or b.faction != s.faction:
			continue
		if b.role() != &"keep" and not (b.role() == &"tower" and not b.def().has("prop")):
			continue
		if b.garrison.size() >= SHELTER_CAP:
			continue
		var d: float = eco.flat(b.pos, s.pos)
		if d < bd:
			bd = d
			best = b
	return best


func _upd_flee(s: Soldier, j: Dictionary, _dt: float) -> void:
	var b: Building = j.get("b")
	if int(j.get("ph", GO)) == WAIT:
		if Game.time >= float(j.get("t0", 0.0)) or (not s.has_goal and not _in_danger(s)):
			if _in_danger(s):
				_flee(s)
			else:
				_resume(s, j.get("prev", {}))
		return
	if b == null or not b.alive:
		_flee(s)
		return
	if b.contains(s.pos, 6.0) or _arrived(s, j):
		Game.sim.stop_soldier(s)
		_hide(s, true)
		s.pos = Game.terrain.ground(b.pos)
		if s not in b.garrison:
			b.garrison.append(s)
		s.job = {"k": &"garrison", "ph": WORK, "b": b, "prev": j.get("prev", {}), "calm": 0.0, "last": Game.time, "chk": 0.0}


func _upd_garrison(s: Soldier, j: Dictionary, dt: float) -> void:
	var b: Building = j.get("b")
	if b == null or not b.alive:
		_hide(s, false)
		set_idle(s, 1.0)
		return
	var foe: Soldier = Game.sim.nearest_enemy(b.pos, s.faction, b.radius() + 30.0)
	if foe and foe.role not in [&"worker", &"civilian"]:
		j["calm"] = 0.0
		return
	j["calm"] = float(j.get("calm", 0.0)) + dt
	if j.calm >= 8.0:
		_eject(s, b)


const SIM_M_HIDDEN := 6   ## sim/sim.gd Unit modes (only used when the real sim is present)
const SIM_M_IDLE := 8


func _hide(s: Soldier, hidden: bool) -> void:
	## Sheltered workers are invisible and untargetable; the real sim keys that off `mode`.
	s.visible = not hidden
	s.state = Soldier.State.GARRISON if hidden else Soldier.State.IDLE
	if "mode" in s:
		var m: int = s.get("mode")
		if hidden:
			s.set("mode", SIM_M_HIDDEN)
		elif m == SIM_M_HIDDEN:
			s.set("mode", SIM_M_IDLE)


# ---------------------------------------------------------------------------
# Movement helpers
# ---------------------------------------------------------------------------
func _go(s: Soldier, dst: Vector3, ph := GO, run := false) -> void:
	var j := s.job
	dst = Game.terrain.ground(dst)
	j["dst"] = dst
	j["ph"] = ph
	j["t0"] = Game.time
	var dist: float = eco.flat(s.pos, dst)
	if dist > JOG_DIST:
		run = true
	var spd := maxf(0.6, s.speed_run if run else s.speed_walk)
	j["eta"] = Game.time + dist / spd * 2.2 + 8.0
	s.state = Soldier.State.MOVE
	if dist > 0.9:
		Game.sim.move_soldier(s, dst, run)
	elif s.has_goal:
		Game.sim.stop_soldier(s)


func _arrived(s: Soldier, j: Dictionary) -> bool:
	var dst: Vector3 = j.get("dst", s.pos)
	var d: float = eco.flat(s.pos, dst)
	if d < 1.6:
		return true
	if not s.has_goal and d < 7.0:
		return true
	if Game.time > float(j.get("eta", INF)):
		if d < 9.0:
			return true
		var tries := int(j.get("tries", 0)) + 1
		j["tries"] = tries
		if tries >= 3:
			_give_up(s)
			return false
		_go(s, dst, int(j.get("ph", GO)), j.get("k") == &"flee")
		j["tries"] = tries
	elif not s.has_goal and d >= 7.0:
		# the sim dropped the goal before arrival (blocked): re-issue
		Game.sim.move_soldier(s, dst, false)
	return false


func _give_up(s: Soldier) -> void:
	var j := s.job
	match j.get("k", &"idle"):
		&"gather":
			var node: ResourceNode = j.get("node")
			if node:
				j["node"] = null
				var alt: ResourceNode = eco.nearest_resource(j.get("res", &"wood"), s.pos, 60.0)
				if alt and alt != node:
					gather(s, alt)
					return
			set_idle(s, 3.0)
		_:
			set_idle(s, 3.0)


func _begin_work(s: Soldier, face: Vector3) -> void:
	var j := s.job
	j["ph"] = WORK
	j["tries"] = 0
	if s.has_goal:
		Game.sim.stop_soldier(s)
	s.state = Soldier.State.WORK
	if face != Vector3.INF:
		var to := face - s.pos
		if Vector2(to.x, to.z).length() > 0.2:
			s.yaw = atan2(to.x, to.z)
	s.play(&"Work", randf_range(0.9, 1.1))


func _keep_working(s: Soldier, face: Vector3) -> void:
	if s.state != Soldier.State.WORK:
		s.state = Soldier.State.WORK
	if s.anim != &"Work":
		s.play(&"Work")
	if face != Vector3.INF:
		var to := face - s.pos
		if Vector2(to.x, to.z).length() > 0.2:
			s.yaw = atan2(to.x, to.z)


func _node_spot(node: ResourceNode, s: Soldier) -> Vector3:
	var a := float(s.uid % 8) * TAU / 8.0 + float(node.id % 5) * 0.4
	var r := node.radius + 0.65
	var to := s.pos - node.pos
	to.y = 0.0
	if to.length() > 0.5 and node.gatherers == 0:
		return node.pos + to.normalized() * r
	return node.pos + Vector3(sin(a), 0, cos(a)) * r


func _leave_node(s: Soldier) -> void:
	var j := s.job
	if j.get("on", false):
		var node: ResourceNode = j.get("node")
		if node:
			node.gatherers = maxi(0, node.gatherers - 1)
		j["on"] = false


func _leave(s: Soldier) -> void:
	## Release whatever the worker was holding (node slot, builder slot, farm slot, garrison).
	var j := s.job
	if j.is_empty():
		return
	_leave_node(s)
	var b: Building = j.get("b")
	if b:
		b.builders.erase(s)
		var farmers: Array = b.user.get("rts.farmers", [])
		farmers.erase(s)
		if s in b.garrison:
			b.garrison.erase(s)
			_hide(s, false)
	if s.state == Soldier.State.WORK or s.state == Soldier.State.GARRISON:
		s.state = Soldier.State.IDLE
