class_name EconomyApi
extends Node3D
## CONTRACT for the RTS layer (res://rts/economy.gd must `extends EconomyApi`).
## Owns: buildings (placement, construction, HP, damage stages, destruction, collision,
## nav blocking), workers (gather/build/repair), production queues, population,
## upgrades, tower/keep arrow fire, victory check, and the AI opponents
## (economy + army command, using the SimApi order methods).
## This base: places start keeps + workers (conquest) or armies (field), instant buildings.

var buildings: Array[Building] = []
var _bid := 0


func start() -> void:
	process_priority = -20


## Spawn the starting state for the battle mode (called once after terrain/nav/sim exist).
func setup_battle(setup: BattleSetup) -> void:
	var slots := Game.terrain.start_slots()
	for f in Game.factions:
		var slot: Dictionary = slots[f.id % slots.size()]
		f.start_pos = slot.pos
		f.start_yaw = slot.yaw
		var side: Dictionary = setup.sides[f.id]
		var cul: Dictionary = Defs.CULTURES[f.culture]
		var fwd := Vector3(sin(slot.yaw), 0, cos(slot.yaw))
		if setup.mode == &"conquest":
			var keep := place(cul.keep, f.id, slot.pos, slot.yaw, true)
			f.keep = keep
			for i in 6:
				var p: Vector3 = slot.pos + fwd * 14.0 + Vector3(randf_range(-6, 6), 0, randf_range(-6, 6))
				var w := Game.sim.spawn_soldier(cul.worker, f.id, p, slot.yaw)
				var alts: Array = Defs.unit(cul.worker).get("alt_models", [])
				if i % 3 == 2 and alts:
					w.model = alts[0]
			Game.sim.spawn_regiment(cul.general, f.id, slot.pos + fwd * 30.0, slot.yaw)
		else:
			var army: Array = side.get("army", [])
			var right := Basis(Vector3.UP, slot.yaw) * Vector3.LEFT
			var row := {&"infantry": 0, &"ranged": 1, &"cavalry": 2, &"siege": 3, &"hero": 2, &"support": 3}
			var counts := {}
			for e in army:
				for k in int(e.count):
					var d := Defs.unit(e.unit)
					var r: int = row.get(d.get("role", &"infantry"), 0)
					var col: int = counts.get(r, 0)
					counts[r] = col + 1
					var off := (col - 3.5) * 22.0
					var depth := [0.0, 22.0, -30.0, -55.0][r] as float
					var p: Vector3 = slot.pos + fwd * (60.0 + depth) + right * off
					Game.sim.spawn_regiment(e.unit, f.id, p, slot.yaw)
		f.pop_cap = 200 if setup.mode == &"conquest" else 99999


func can_place(type: StringName, _faction: int, pos: Vector3, yaw: float) -> bool:
	var d := Defs.building(type)
	if d.is_empty():
		return false
	if not Game.terrain.can_build(pos, d.size, yaw):
		return false
	for b in buildings:
		if b.alive and b.pos.distance_to(pos) < (b.radius() + d.size.length() * 0.5) * 0.85:
			return false
	return true


## Why a building cannot go here ("" = it can). UI shows this on the placement ghost.
func placement_reason(type: StringName, faction: int, pos: Vector3, yaw: float) -> String:
	if not can_place(type, faction, pos, yaw):
		return "Cannot build here"
	var f := Game.faction(faction)
	if f != null and not f.can_afford(Defs.building(type).get("cost", {})):
		return "Not enough resources"
	return ""


## Place a building. instant = fully built (map setup); otherwise a construction site
## that workers must raise. Does NOT charge the cost (the caller spends first).
func place(type: StringName, faction: int, pos: Vector3, yaw := 0.0, instant := false) -> Building:
	var d := Defs.building(type)
	var b := Building.new()
	_bid += 1
	b.id = _bid
	b.type = type
	b.faction = faction
	b.pos = Game.terrain.ground(pos)
	b.yaw = yaw
	b.size = d.get("size", Vector2(8, 8))
	b.height = d.get("height", 8.0)
	b.max_hp = d.get("hp", 1000.0)
	b.hp = b.max_hp if instant else 1.0
	b.progress = 1.0 if instant else 0.0
	b.complete = instant
	var path := Defs.building_path(type)
	if path != "" and ResourceLoader.exists(path):
		b.node = (load(path) as PackedScene).instantiate()
	else:
		b.node = Node3D.new()
		for part in d.get("parts", []):
			var pp := Defs.prop_path(part[0])
			if ResourceLoader.exists(pp):
				var n: Node3D = (load(pp) as PackedScene).instantiate()
				n.position = part[1]
				n.rotation.y = part[2]
				b.node.add_child(n)
	add_child(b.node)
	b.node.global_position = b.pos
	b.node.rotation.y = yaw
	if Game.nav:
		Game.nav.block_rect(b.pos, b.size, yaw)
	Game.terrain.clear_area(b.pos, b.radius())
	buildings.append(b)
	Game.building_placed.emit(b)
	if instant:
		Game.building_completed.emit(b)
		var f := Game.faction(faction)
		if f:
			f.pop_cap += int(d.get("pop", 0))
	return b


## Drag-built walls: segments from a to b. Returns the placed segments.
func place_wall(type: StringName, faction: int, from: Vector3, to: Vector3, instant := false) -> Array[Building]:
	var out: Array[Building] = []
	var seg: float = Defs.building(type).get("segment", 6.0)
	var d := to - from
	d.y = 0
	var count := maxi(1, int(round(d.length() / seg)))
	var yaw := atan2(d.x, d.z) + PI * 0.5
	for i in count:
		var p := from + d * ((i + 0.5) / count)
		out.append(place(type, faction, p, yaw, instant))
	return out


func damage_building(b: Building, amount: float, pos: Vector3, kind: StringName = &"crush", _attacker_faction := -1) -> void:
	if not b.alive:
		return
	var dealt := amount * 20.0 / (20.0 + float(b.def().get("armor", 0.0)))
	b.hp -= dealt
	Game.building_damaged.emit(b, dealt, pos, kind)
	var stage := 0 if b.hp > b.max_hp * 0.66 else (1 if b.hp > b.max_hp * 0.33 else 2)
	if stage != b.damage_stage:
		b.damage_stage = stage
		Game.building_stage_changed.emit(b, stage)
	if b.hp <= 0.0:
		destroy_building(b)


func destroy_building(b: Building) -> void:
	if not b.alive:
		return
	b.alive = false
	b.damage_stage = 3
	if Game.nav:
		Game.nav.unblock_rect(b.pos, b.size, b.yaw)
	Game.building_destroyed.emit(b)
	Game.fx.collapse(b)   # fx owns b.node from here (animates, frees)
	var f := Game.faction(b.faction)
	if f and f.keep == b:
		Game.end_battle(1 - b.faction)


## Queue a regiment/worker for training. Spends the cost. Returns false if refused.
func queue_unit(b: Building, unit: StringName) -> bool:
	var f := Game.faction(b.faction)
	var d := Defs.unit(unit)
	if f == null or not b.complete or not f.spend(d.get("cost", {})):
		return false
	b.queue.append({"unit": unit, "t": 0.0, "total": d.get("time", 30.0)})
	return true


func cancel_unit(b: Building, index: int) -> void:
	if index < 0 or index >= b.queue.size():
		return
	var e: Dictionary = b.queue[index]
	b.queue.remove_at(index)
	var f := Game.faction(b.faction)
	var cost: Dictionary = Defs.unit(e.unit).get("cost", {})
	for k in cost:
		f.add(k, cost[k])


func research(_b: Building, _upgrade: StringName) -> bool:
	return false


func assign_gather(_workers: Array, _node: ResourceNode) -> void:
	pass


func assign_build(_workers: Array, _b: Building) -> void:
	pass


func set_rally(b: Building, pos: Vector3) -> void:
	b.rally = pos
	b.has_rally = true


func building_at(pos: Vector3) -> Building:
	for b in buildings:
		if b.alive and b.contains(pos, 0.5):
			return b
	return null


func buildings_of(faction: int) -> Array[Building]:
	var out: Array[Building] = []
	for b in buildings:
		if b.alive and b.faction == faction:
			out.append(b)
	return out


func resource_at(pos: Vector3, radius := 3.0) -> ResourceNode:
	var best: ResourceNode = null
	var bd := radius * radius
	for r in Game.resource_nodes:
		if not r.alive:
			continue
		var d := Vector2(r.pos.x - pos.x, r.pos.z - pos.z).length_squared()
		if d < bd + r.radius * r.radius:
			bd = d
			best = r
	return best
