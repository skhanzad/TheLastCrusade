extends RefCounted
## Army-level AI for field battles and sieges (no base building). Thinks every 2 s.
##  field:   deploy -> advance in line (missiles ahead, cavalry on the wings) -> engage
##           (foot and missiles attack, cavalry hits the enemy missiles/flank once the lines
##           are locked, general held back until the enemy wavers) -> retreat when broken.
##  siege attacker: bombard (engines on a breach section and towers, ram on the gate, siege
##           tower on a wall, foot waits out of bow range) -> assault through the first breach
##           -> storm the keep.
##  siege defender: missiles hold the walls, foot holds the gate, horse sallies against
##           exposed engines, workers repair walls and gates, barracks keep training.
## Engagements are handed to the sim's tactics via Game.sim.ai_command.

const AiConquest := preload("res://rts/ai.gd")
const BattleStart := preload("res://rts/battle_start.gd")

var eco
var f: Faction
var fid := 0
var diff := 1
var enemy: Faction
var phase := &"deploy"
var _t := 1.0
var _t0 := 0.0
var _init_power := 0.0
var _engage_t := -1.0
var _sally: Array = []
var _sally_t := -100.0
var _breach_pos := Vector3.INF
var _repair_t := 0.0
var _role := &"field"
var info := {}


func _init(e, faction: Faction) -> void:
	eco = e
	f = faction
	fid = f.id
	diff = clampi(int(eco.difficulty_of.get(fid, 1)), 0, 3)
	for o in Game.factions:
		if o.id != fid:
			enemy = o
			break
	_t0 = Game.time
	_t = 2.0 + 0.3 * fid
	info = eco.siege_info
	if Game.setup.mode == &"siege":
		_role = &"defender" if int(info.get("defender", -1)) == fid else &"attacker"
		phase = &"hold" if _role == &"defender" else &"bombard"


func tick(dt: float) -> void:
	if not f.alive:
		return
	_t -= dt
	if _t > 0.0:
		return
	_t = 2.0
	match _role:
		&"defender":
			_defender()
		&"attacker":
			_attacker()
		_:
			if _sim_general():
				phase = &"sim-general"
				return
			_field()


func _sim_general() -> bool:
	## The real sim ships a field general (sim/tactics.gd) that runs AI armies in field mode;
	## when it is active this brain stands aside so the two never fight over orders.
	var tac = Game.sim.get("tactics") if Game.sim else null
	if tac == null:
		return false
	var gens = tac.get("generals")
	return tac.get("field") == true and gens is Dictionary and (gens as Dictionary).has(fid)


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------
func _mine() -> Array[Regiment]:
	var out: Array[Regiment] = []
	for r in Game.sim.regiments:
		if r.faction == fid and r.alive_count() > 0 and not r.shattered:
			out.append(r)
	return out


func _foes() -> Array[Regiment]:
	var out: Array[Regiment] = []
	for r in Game.sim.regiments:
		if Game.enemies(r.faction, fid) and r.alive_count() > 0 and not r.routing:
			out.append(r)
	return out


func _power(regs: Array) -> float:
	var p := 0.0
	for r: Regiment in regs:
		p += AiConquest.reg_power(r)
	return p


func _center(regs: Array) -> Vector3:
	var c := Vector3.ZERO
	var w := 0.0
	for r: Regiment in regs:
		var k := AiConquest.reg_power(r) + 0.1
		c += r.center * k
		w += k
	return c / w if w > 0.0 else f.start_pos


func _group(r: Regiment) -> StringName:
	return BattleStart.classify(r.type)


## Issue ai_command only when the goal or target changed (or after `every` seconds),
## so the sim's tactics are not reset every think.
func _cmd(regs: Array, goal: StringName, pos: Vector3, every := 12.0) -> void:
	var todo: Array = []
	for r: Regiment in regs:
		var g: StringName = r.user.get("ai.goal", &"")
		var p: Vector3 = r.user.get("ai.pos", Vector3.INF)
		var t: float = r.user.get("ai.t", -100.0)
		if g != goal or p == Vector3.INF or eco.flat(p, pos) > 35.0 or Game.time - t > every:
			r.user["ai.goal"] = goal
			r.user["ai.pos"] = pos
			r.user["ai.t"] = Game.time
			todo.append(r)
	if not todo.is_empty():
		Game.sim.ai_command(fid, todo, goal, pos)


func _attack_building(regs: Array, b: Building) -> void:
	var todo: Array = []
	for r: Regiment in regs:
		if r.order_building != b or r.order != Regiment.Order.ATTACK:
			r.user["ai.goal"] = &"building"
			r.user["ai.t"] = Game.time
			todo.append(r)
	if not todo.is_empty():
		Game.sim.order_attack_building(todo, b)


func _move(regs: Array, pos: Vector3, yaw: float, run := false) -> void:
	var todo: Array = []
	for r: Regiment in regs:
		var p: Vector3 = r.user.get("ai.pos", Vector3.INF)
		if r.user.get("ai.goal", &"") != &"move" or p == Vector3.INF or eco.flat(p, pos) > 20.0:
			r.user["ai.goal"] = &"move"
			r.user["ai.pos"] = pos
			r.user["ai.t"] = Game.time
			todo.append(r)
	if not todo.is_empty():
		Game.sim.order_move(todo, pos, yaw, -1.0, run)


# ---------------------------------------------------------------------------
# Field battle
# ---------------------------------------------------------------------------
func _field() -> void:
	var mine := _mine()
	var foes := _foes()
	if mine.is_empty() or foes.is_empty():
		return
	var my_pw := _power(mine)
	if _init_power <= 0.0:
		_init_power = my_pw
	var ec := _center(foes)
	var groups := {}
	for r in mine:
		var g := _group(r)
		if not groups.has(g):
			groups[g] = []
		groups[g].append(r)
	var inf: Array = groups.get(&"infantry", [])
	var mc := _center(inf if not inf.is_empty() else mine)
	var dir := ec - mc
	dir.y = 0.0
	var dist := dir.length()
	dir = dir / maxf(1.0, dist)
	var yaw := atan2(dir.x, dir.z)
	var en_pw := _power(foes)
	if phase != &"retreat" and my_pw < _init_power * 0.22 and en_pw > my_pw * 2.0:
		phase = &"retreat"
		_cmd(mine, &"retreat", Game.terrain.ground(f.start_pos - dir * 250.0), 30.0)
		return
	match phase:
		&"deploy":
			if Game.time - _t0 > 5.0:
				phase = &"advance"
		&"advance":
			if dist > 230.0:
				var step := minf(90.0, dist - 200.0)
				var front := mc + dir * step
				var side := Vector3(dir.z, 0, -dir.x)
				_move(inf, Game.terrain.ground(front), yaw)
				_move(groups.get(&"ranged", []), Game.terrain.ground(front + dir * 28.0), yaw)
				var cav: Array = groups.get(&"cavalry", []) + groups.get(&"skirmish", [])
				var w := 0.0
				for r: Regiment in inf:
					w += r.files * r.spacing + 4.0
				var left: Array = []
				var right: Array = []
				for i in cav.size():
					(left if i % 2 == 0 else right).append(cav[i])
				_move(left, Game.terrain.ground(front + side * (w * 0.5 + 40.0)), yaw)
				_move(right, Game.terrain.ground(front - side * (w * 0.5 + 40.0)), yaw)
				_move(groups.get(&"support", []) + groups.get(&"general", []), Game.terrain.ground(front - dir * 50.0), yaw)
				_move(groups.get(&"siege", []), Game.terrain.ground(front - dir * 70.0), yaw)
			else:
				phase = &"engage"
				_engage_t = Game.time
		&"engage":
			_cmd(groups.get(&"ranged", []), &"attack", ec)
			_cmd(inf, &"attack", ec)
			_cmd(groups.get(&"siege", []), &"attack", ec, 20.0)
			_cmd(groups.get(&"skirmish", []), &"attack", ec)
			var locked := false
			for r: Regiment in inf:
				if r.engaged:
					locked = true
					break
			var cav2: Array = groups.get(&"cavalry", [])
			if locked or Game.time - _engage_t > 30.0:
				# hit their missiles first, else the flank of their line
				var tr: Array = []
				for e in foes:
					if e.role() == &"ranged" or (e.role() == &"siege"):
						tr.append(e)
				var tgt := _center(tr) if not tr.is_empty() else ec + Vector3(dir.z, 0, -dir.x) * 60.0
				_cmd(cav2, &"attack", tgt)
			else:
				_cmd(cav2, &"hold", mc + Vector3(dir.z, 0, -dir.x) * 70.0)
			var gen: Array = groups.get(&"general", [])
			if en_pw < my_pw * 0.7 or Game.time - _engage_t > 120.0:
				_cmd(gen, &"attack", ec)
			else:
				_cmd(gen, &"defend", mc - dir * 40.0)
			_move(groups.get(&"support", []), Game.terrain.ground(mc - dir * 30.0), yaw)
		&"retreat":
			pass


# ---------------------------------------------------------------------------
# Siege: attacker
# ---------------------------------------------------------------------------
func _attacker() -> void:
	var mine := _mine()
	if mine.is_empty() or info.is_empty():
		return
	var town: Vector3 = info.town
	var R: float = info.radius
	var camp: Vector3 = info.camp
	var gates: Array = []
	for g: Building in info.get("gates", []):
		if g.alive:
			gates.append(g)
	var main_gate: Building = gates[0] if not gates.is_empty() else null
	var groups := {}
	for r in mine:
		var g := _group(r)
		if not groups.has(g):
			groups[g] = []
		groups[g].append(r)
	var dir := town - camp
	dir.y = 0.0
	dir = dir.normalized()
	var yaw := atan2(dir.x, dir.z)
	var foot: Array = groups.get(&"infantry", []) + groups.get(&"support", [])
	var horse: Array = groups.get(&"cavalry", []) + groups.get(&"skirmish", [])
	var bows: Array = groups.get(&"ranged", [])
	var gen: Array = groups.get(&"general", [])
	var engines: Array = groups.get(&"siege", [])
	# breach detection
	if _breach_pos == Vector3.INF:
		for g in info.get("gates", []):
			if not g.alive:
				_breach_pos = g.pos
		for w in info.get("walls", []):
			if not w.alive:
				_breach_pos = w.pos
				break
		for e in Game.sim.engines:
			if e.alive and e.faction == fid and e.docked:
				_breach_pos = e.pos
	var keep: Building = enemy.keep if enemy and enemy.keep and enemy.keep.alive else null
	match phase:
		&"bombard":
			_bombard(engines, main_gate, keep)
			var wait := Game.terrain.ground(town - dir * (R + 175.0))
			_move(foot + gen, wait, yaw)
			_move(horse, Game.terrain.ground(wait - dir * 25.0 + Vector3(dir.z, 0, -dir.x) * 90.0), yaw)
			_move(bows, Game.terrain.ground(town - dir * (R + 150.0)), yaw)
			if _breach_pos != Vector3.INF or Game.time - _t0 > 480.0:
				phase = &"assault"
				Game.say("The besiegers storm the walls!", fid, town, &"alert")
		&"assault":
			var tgt := _breach_pos if _breach_pos != Vector3.INF else (main_gate.pos if main_gate else town)
			_bombard(engines, main_gate, keep)
			if main_gate and _breach_pos == Vector3.INF:
				_attack_building(foot, main_gate)
			else:
				_cmd(foot, &"attack", tgt)
			_cmd(bows, &"attack", tgt)
			_cmd(horse, &"attack", tgt, 15.0)
			_cmd(gen, &"attack", tgt, 15.0)
			var inside := 0
			for r: Regiment in foot:
				if eco.flat(r.center, town) < R - 8.0:
					inside += 1
			if inside >= 2:
				phase = &"storm"
		&"storm":
			_bombard(engines, null, keep)
			if keep:
				_attack_building(foot, keep)
				_cmd(bows + horse + gen, &"attack", keep.pos)
			else:
				_cmd(mine, &"attack", town)


func _bombard(engines: Array, gate: Building, keep: Building) -> void:
	if engines.is_empty() or enemy == null:
		return
	var walls: Array = []
	for w in info.get("walls", []):
		if w.alive:
			walls.append(w)
	var camp: Vector3 = info.camp
	# breach section: the wall piece nearest the camp; towers next to it; then the keep
	var breach: Building = null
	var bd := INF
	for w: Building in walls:
		var d: float = eco.flat(w.pos, camp)
		if d < bd:
			bd = d
			breach = w
	var tower: Building = null
	var td := INF
	for b: Building in eco.buildings_of(enemy.id):
		if b.role() == &"tower" and b.complete:
			var d2: float = eco.flat(b.pos, camp)
			if d2 < td:
				td = d2
				tower = b
	var i := 0
	for r: Regiment in engines:
		var tb: Building = null
		match r.type:
			&"BatteringRam":
				tb = gate if gate else (breach if breach else keep)
			&"SiegeTower":
				tb = breach if breach else keep
			&"Trebuchet":
				tb = breach if (breach and _breach_pos == Vector3.INF) else (keep if keep else tower)
			&"Mangonel", &"Ballista":
				tb = tower if (tower and i % 2 == 0) else (breach if breach else keep)
			_:
				tb = keep
		i += 1
		if tb:
			_attack_building([r], tb)


# ---------------------------------------------------------------------------
# Siege: defender
# ---------------------------------------------------------------------------
func _defender() -> void:
	var mine := _mine()
	if info.is_empty():
		return
	var town: Vector3 = info.town
	var R: float = info.radius
	var camp: Vector3 = info.camp
	var dir := camp - town
	dir.y = 0.0
	dir = dir.normalized()
	var groups := {}
	for r in mine:
		var g := _group(r)
		if not groups.has(g):
			groups[g] = []
		groups[g].append(r)
	var foes := _foes()
	# where is the danger? breach > nearest enemy foot inside reach > main gate
	var gate_pos := town + dir * R
	var hot := gate_pos
	for g in info.get("gates", []):
		if not g.alive:
			hot = g.pos
	for w in info.get("walls", []):
		if not w.alive:
			hot = w.pos
			break
	var inside: Array = []
	for e in foes:
		if eco.flat(e.center, town) < R + 10.0 and e.role() != &"siege":
			inside.append(e)
	if not inside.is_empty():
		hot = _center(inside)
	var foot: Array = groups.get(&"infantry", [])
	var bows: Array = groups.get(&"ranged", [])
	var gen: Array = groups.get(&"general", []) + groups.get(&"support", [])
	_cmd(foot, &"defend", Game.terrain.ground(town.lerp(hot, 0.8)), 15.0)
	if inside.is_empty():
		_cmd(bows, &"hold", Game.terrain.ground(town.lerp(hot, 0.85)), 30.0)
	else:
		_cmd(bows, &"attack", hot, 10.0)
	_cmd(gen, &"defend", Game.terrain.ground(town.lerp(hot, 0.4)), 20.0)
	_cmd(groups.get(&"siege", []), &"attack", camp.lerp(town, 0.5), 25.0)
	# cavalry sallies against exposed engines
	var horse: Array = groups.get(&"cavalry", []) + groups.get(&"skirmish", [])
	var exposed: Regiment = null
	for e in foes:
		if e.role() != &"siege" or eco.flat(e.center, town) > R + 280.0:
			continue
		var guarded := false
		for o in foes:
			if o.role() != &"siege" and eco.flat(o.center, e.center) < 90.0:
				guarded = true
				break
		if not guarded:
			exposed = e
			break
	if exposed and not horse.is_empty() and Game.time - _sally_t > 60.0:
		_sally_t = Game.time
		Game.sim.order_attack(horse, exposed)
		for r: Regiment in horse:
			r.user["ai.goal"] = &"sally"
	elif Game.time - _sally_t > 75.0:
		_cmd(horse, &"defend", Game.terrain.ground(town - dir * 20.0), 20.0)
	_repairs()
	_train_defenders()


func _repairs() -> void:
	_repair_t -= 2.0
	if _repair_t > 0.0:
		return
	_repair_t = 6.0
	var ws: Array[Soldier] = eco.work.of(fid)
	var busy := 0
	for s in ws:
		if s.job.get("k") == &"build":
			busy += 1
	for b: Building in eco.buildings_of(fid):
		if busy >= 6:
			break
		if not b.complete or b.hp > b.max_hp * 0.85 and b.fire <= 0.0:
			continue
		var foe: Soldier = Game.sim.nearest_enemy(b.pos, fid, 22.0)
		if foe and foe.role != &"worker":
			continue
		if b.builders.size() >= 2:
			continue
		for s in ws:
			if s.job.get("k") in [&"idle", &"gather", &"move"]:
				eco.work.build(s, b)
				busy += 1
				break


func _train_defenders() -> void:
	for b: Building in eco.buildings_of(fid):
		if not b.complete or b.queue.size() >= 1 or b.role() == &"keep":
			continue
		for u in b.def().get("trains", []):
			if Defs.unit(u).get("role", &"") in [&"worker", &"siege"]:
				continue
			if eco.queue_reason(b, u) == "":
				eco.queue_unit(b, u)
				break


func describe() -> String:
	return "AI F%d %s battle role=%s phase=%s regs=%d power=%d breach=%s" % [fid, f.culture, _role, phase,
		_mine().size(), int(_power(_mine())), str(_breach_pos != Vector3.INF)]
