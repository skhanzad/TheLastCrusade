extends RefCounted
## Production and building services: training queues, research (forge upgrades), tower
## and keep archery, income buildings, healing auras, hearth smoke, the Wali gather aura
## and faction upgrades applied to existing and future soldiers.

const QUEUE_MAX := 5
const SERVICE_DT := 1.0
const TOWER_ARROW_SPEED := 55.0
## Extra arrows from workers sheltering in a keep/tower: one per this many workers.
const GARRISON_PER_ARROW := 3
const GARRISON_MAX_ARROWS := 5

var eco
var train_bonus := {}        ## faction -> training speed multiplier
var _svc_t := 0.0
var _smoke_t := 0.0
var _aura_t := -10.0
var _auras := {}             ## faction -> Array[[pos, radius, bonus]]


func _init(e) -> void:
	eco = e


# ---------------------------------------------------------------------------
# Queues
# ---------------------------------------------------------------------------
func queue_reason(b: Building, unit: StringName) -> String:
	if b == null or not b.alive:
		return "Building lost"
	if not b.complete:
		return "Still under construction"
	var d := Defs.unit(unit)
	if d.is_empty():
		return "Unknown unit"
	if unit not in b.def().get("trains", []):
		return "Not trained here"
	var f := Game.faction(b.faction)
	if f == null:
		return "No faction"
	if b.queue.size() >= QUEUE_MAX:
		return "Queue full"
	if d.has("limit") and eco.unit_count(unit, f.id) >= int(d.limit):
		return "Only %d allowed" % int(d.limit)
	var pop: int = eco.pop_of(unit)
	if f.pop + pop > f.pop_cap:
		return "Population limit reached" if f.pop_cap >= eco.pop_max() else "Need more houses"
	return eco.cost_reason(d.get("cost", {}), f.id)


func queue_unit(b: Building, unit: StringName) -> bool:
	if queue_reason(b, unit) != "":
		return false
	var f := Game.faction(b.faction)
	var d := Defs.unit(unit)
	if not f.spend(d.get("cost", {})):
		return false
	b.queue.append({"unit": unit, "t": 0.0, "total": float(d.get("time", 30.0))})
	f.pop += eco.pop_of(unit)
	return true


func cancel(b: Building, index: int) -> void:
	if b == null or index < 0 or index >= b.queue.size():
		return
	var e: Dictionary = b.queue[index]
	b.queue.remove_at(index)
	var f := Game.faction(b.faction)
	if f == null:
		return
	var cost: Dictionary = {}
	if e.has("unit"):
		cost = Defs.unit(e.unit).get("cost", {})
		f.pop = maxi(0, f.pop - eco.pop_of(e.unit))
	elif e.has("upgrade"):
		cost = Defs.UPGRADES.get(e.upgrade, {}).get("cost", {})
		f.upgrades.erase(String(e.upgrade) + ".busy")
	for k in cost:
		f.add(k, float(cost[k]))


func research_reason(b: Building, up: StringName) -> String:
	if b == null or not b.alive or not b.complete:
		return "Building not ready"
	if up not in b.def().get("upgrades", []):
		return "Not researched here"
	var f := Game.faction(b.faction)
	if f.upgrades.has(up):
		return "Already researched"
	if f.upgrades.has(String(up) + ".busy"):
		return "Already in progress"
	if b.queue.size() >= QUEUE_MAX:
		return "Queue full"
	return eco.cost_reason(Defs.UPGRADES.get(up, {}).get("cost", {}), f.id)


func research(b: Building, up: StringName) -> bool:
	if research_reason(b, up) != "":
		return false
	var f := Game.faction(b.faction)
	var d: Dictionary = Defs.UPGRADES[up]
	if not f.spend(d.get("cost", {})):
		return false
	f.upgrades[String(up) + ".busy"] = true
	b.queue.append({"upgrade": up, "t": 0.0, "total": float(d.get("time", 60.0))})
	return true


func on_building_lost(b: Building) -> void:
	var f := Game.faction(b.faction)
	for e in b.queue:
		if e.has("upgrade") and f:
			f.upgrades.erase(String(e.upgrade) + ".busy")
	b.queue.clear()


# ---------------------------------------------------------------------------
# Tick
# ---------------------------------------------------------------------------
func tick(dt: float) -> void:
	for b: Building in eco.buildings:
		if not b.alive or not b.complete:
			continue
		if not b.queue.is_empty():
			_advance_queue(b, dt)
		if b.def().has("tower"):
			_tower(b, dt)
	_svc_t += dt
	if _svc_t >= SERVICE_DT:
		_services(_svc_t)
		_svc_t = 0.0


func _advance_queue(b: Building, dt: float) -> void:
	var e: Dictionary = b.queue[0]
	var mult: float = train_bonus.get(b.faction, 1.0)
	if b.damage_stage >= 2:
		mult *= 0.6
	e["t"] = float(e.t) + dt * mult
	if float(e.t) < float(e.total):
		return
	b.queue.pop_front()
	if e.has("upgrade"):
		_finish_upgrade(b, e.upgrade)
	else:
		_spawn(b, e.unit)


func _spawn(b: Building, unit: StringName) -> void:
	var d := Defs.unit(unit)
	var f := Game.faction(b.faction)
	var fwd := b.basis() * Vector3(0, 0, 1)
	var yaw := b.yaw
	if d.get("role", &"") == &"worker":
		var model: StringName = &""
		var alts: Array = d.get("alt_models", [])
		if not alts.is_empty() and randi() % 3 == 0:
			model = alts[randi() % alts.size()]
		var p: Vector3 = eco.exit_point(b, 2.0 + randf() * 2.0) + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2))
		var s: Soldier = Game.sim.spawn_soldier(unit, b.faction, p, yaw, null, model)
		if s == null:
			return
		var node: ResourceNode = null
		if b.has_rally:
			node = eco.resource_at(b.rally, 3.0)
		if node:
			eco.work.assign_gather([s], node)
		elif b.has_rally:
			Game.sim.move_soldier(s, b.rally)
		if f and f.is_player:
			Game.audio.play_ui(&"ui_train", -8.0)
		return
	var files: int = int(d.get("files", 10))
	var size: int = Defs.regiment_size(unit, Game.setup.army_scale if Game.setup else 1.0)
	var ranks := int(ceil(float(size) / maxf(1.0, float(files))))
	var depth := float(ranks) * float(d.get("spacing", 1.25)) * 1.15 + 3.0
	var at: Vector3 = eco.exit_point(b, 3.0 + depth)
	var r: Regiment = Game.sim.spawn_regiment(unit, b.faction, at, yaw)
	if r == null:
		return
	var dest := b.rally if b.has_rally else at + fwd * 18.0
	var dyaw := atan2(dest.x - at.x, dest.z - at.z) if eco.flat(dest, at) > 3.0 else yaw
	Game.sim.order_move([r], dest, dyaw)
	Game.unit_trained.emit(r, b)
	if f and f.is_player:
		Game.say("%s ready" % d.get("name", String(unit)), b.faction, at, &"info")


# ---------------------------------------------------------------------------
# Upgrades
# ---------------------------------------------------------------------------
func _finish_upgrade(b: Building, up: StringName) -> void:
	var f := Game.faction(b.faction)
	if f == null:
		return
	var d: Dictionary = Defs.UPGRADES.get(up, {})
	f.upgrades.erase(String(up) + ".busy")
	f.upgrades[up] = 1
	f.upgrades[&"attack"] = float(f.upgrades.get(&"attack", 0.0)) + float(d.get("attack", 0.0))
	f.upgrades[&"armor"] = float(f.upgrades.get(&"armor", 0.0)) + float(d.get("armor", 0.0))
	for s in Game.sim.soldiers:
		if s.faction == f.id:
			apply_upgrades(s)
	if f.is_player:
		Game.say("%s researched" % d.get("name", String(up)), f.id, b.pos, &"info")


func apply_upgrades(s: Soldier) -> void:
	if s.faction < 0 or s.role in [&"worker", &"civilian", &"siege"]:
		return
	var f := Game.faction(s.faction)
	if f == null or f.upgrades.is_empty():
		return
	var att: float = f.upgrades.get(&"attack", 0.0)
	var arm: float = f.upgrades.get(&"armor", 0.0)
	var had_att: float = s.user.get("rts.upg_att", 0.0)
	var had_arm: float = s.user.get("rts.upg_arm", 0.0)
	if att != had_att:
		s.attack += att - had_att
		if s.missile_damage > 0.0:
			s.missile_damage += (att - had_att) * 0.5
		s.user["rts.upg_att"] = att
	if arm != had_arm:
		s.armor += arm - had_arm
		s.user["rts.upg_arm"] = arm


# ---------------------------------------------------------------------------
# Towers and keeps shoot at enemies in range
# ---------------------------------------------------------------------------
func _tower(b: Building, dt: float) -> void:
	b.attack_cooldown -= dt
	if b.attack_cooldown > 0.0 or b.damage_stage >= 3:
		return
	var td: Dictionary = b.def().tower
	var rng: float = float(td.get("range", 120.0))
	var reload: float = float(td.get("reload", 2.0))
	var foes: Array[Soldier] = Game.sim.query_enemies(b.pos, rng, b.faction)
	if foes.is_empty():
		b.attack_cooldown = 0.6
		return
	b.attack_cooldown = reload * randf_range(0.9, 1.1)
	var arrows: int = int(td.get("arrows", 2))
	arrows += mini(GARRISON_MAX_ARROWS, b.garrison.size() / GARRISON_PER_ARROW)
	if b.damage_stage == 2:
		arrows = maxi(1, arrows - 1)
	var dmg: float = float(td.get("damage", 10.0))
	var top := b.pos + Vector3.UP * b.height * 0.86
	# prefer targets that matter: siege crews, then the closest
	foes.sort_custom(func(x: Soldier, y: Soldier) -> bool:
		var px := 0.0 if x.role == &"siege" else 1.0
		var py := 0.0 if y.role == &"siege" else 1.0
		if px != py:
			return px < py
		return x.pos.distance_squared_to(b.pos) < y.pos.distance_squared_to(b.pos))
	var n := mini(foes.size(), 6)
	for i in arrows:
		var t: Soldier = foes[(i * 3 + randi() % 2) % n]
		var off := Vector3(randf_range(-0.3, 0.3) * b.size.x, 0, randf_range(-0.3, 0.3) * b.size.y)
		var from := top + b.basis() * off
		var flight := from.distance_to(t.pos) / TOWER_ARROW_SPEED
		var aim := t.pos + t.vel * flight + Vector3.UP * (1.9 if t.is_mounted() else 1.1)
		aim += Vector3(randf_range(-1.2, 1.2), 0, randf_range(-1.2, 1.2)) * (flight * 0.6)
		Game.sim.fire_projectile(&"arrow", from, aim, b.faction, dmg, null, 0.0, false)


# ---------------------------------------------------------------------------
# Services once a second: income, healing, hearth smoke, auras
# ---------------------------------------------------------------------------
func _services(dt: float) -> void:
	_smoke_t += dt
	var smoke := _smoke_t >= 20.0
	if smoke:
		_smoke_t = 0.0
	for b: Building in eco.buildings:
		if not b.alive or not b.complete:
			continue
		var d := b.def()
		if d.has("income"):
			var f := Game.faction(b.faction)
			if f:
				for k in d.income:
					f.add(k, float(d.income[k]) * dt)
		if d.has("heal"):
			var rate: float = float(d.heal.get("rate", 1.0))
			for s in Game.sim.query(b.pos, float(d.heal.get("radius", 30.0)), b.faction):
				if s.alive and s.hp < s.max_hp and s.role != &"siege":
					s.hp = minf(s.max_hp, s.hp + rate * dt)
		if smoke and b.fire <= 0.0 and b.role() in [&"house", &"keep", &"workshop"]:
			var chimney := b.pos + b.basis() * Vector3(b.size.x * 0.22, 0, -b.size.y * 0.18) + Vector3.UP * b.height * 0.95
			Game.fx.smoke(chimney, 0.7 if b.role() == &"house" else 1.1, 24.0)
	if Game.time - _aura_t > 2.0:
		_rebuild_auras()


func _rebuild_auras() -> void:
	_aura_t = Game.time
	_auras.clear()
	for r in Game.sim.regiments:
		var d := Defs.unit(r.type)
		if not d.has("gather_aura"):
			continue
		for s in r.soldiers:
			if s.alive:
				var arr: Array = _auras.get(r.faction, [])
				arr.append([s.pos, float(d.gather_aura.get("radius", 60.0)), float(d.gather_aura.get("bonus", 0.25))])
				_auras[r.faction] = arr
				break


## Gather speed multiplier from aura units (Wali) near the worker.
func gather_aura(s: Soldier) -> float:
	var arr: Array = _auras.get(s.faction, [])
	if arr.is_empty():
		return 1.0
	var best := 0.0
	for a in arr:
		var p: Vector3 = a[0]
		if Vector2(p.x - s.pos.x, p.z - s.pos.z).length() <= float(a[1]):
			best = maxf(best, float(a[2]))
	return 1.0 + best


## Morale bonus from buildings with "aura" near a position (for the sim's morale model).
func morale_aura(pos: Vector3, faction: int) -> float:
	var best := 0.0
	for b: Building in eco.buildings:
		if not b.alive or not b.complete or b.faction != faction:
			continue
		var d := b.def()
		if d.has("aura") and d.aura.has("morale"):
			if Vector2(b.pos.x - pos.x, b.pos.z - pos.z).length() <= float(d.aura.get("radius", 40.0)):
				best = maxf(best, float(d.aura.morale))
	return best
