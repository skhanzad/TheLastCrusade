extends RefCounted
## Tactical AI.
##  * ai_command(faction, regs, goal, pos): per-regiment goals for the RTS strategic AI
##    (&"attack", &"defend", &"hold", &"retreat"), re-evaluated ~1 Hz: infantry close and
##    fight, archers shoot from behind and withdraw from melee, cavalry hunt archers/engines,
##    hit rears, cycle-charge and pursue, horse archers skirmish, engines bombard buildings
##    first, rams go for gates, towers for walls with an assault regiment following.
##  * FIELD GENERAL: runs whole battles for every AI faction in field mode (and --autoplay):
##    deploy a line (infantry centre, archers in front, cavalry wings, general in reserve),
##    advance, bombard, archers withdraw, infantry engage, cavalry flank, reserves commit,
##    routers are pursued. Also declares the winner of a field battle when one army is gone.

const Unit = preload("res://sim/unit.gd")
const Troop = preload("res://sim/troop.gd")

enum { DEPLOY, ADVANCE, BOMBARD, ENGAGE }

var sim
var field := false
var generals := {}            ## faction -> Dictionary
var _acc := 0.0
var _cur := 0
var _victory_t := {}
var _fielded := {}      ## faction -> most men it had in regiments (victory threshold base)
var _gen_t := 0.0


func _init(s) -> void:
	sim = s


func on_battle_started() -> void:
	field = Game.setup != null and Game.setup.mode == &"field"
	if not field:
		return
	for f in Game.factions:
		if f.is_ai:
			generals[f.id] = {"phase": DEPLOY, "t": 0.0, "phase_t": 0.0, "fwd": Vector3.FORWARD,
				"right": Vector3.RIGHT, "line": Vector3.ZERO, "last_adv": -100.0, "reserve_committed": false}
			for r: Troop in sim.regiments:
				if r.faction == f.id:
					r.ai_goal = &"field"
	for fid in generals:
		_deploy(fid)


# =============================================================================
# Public: ai_command
# =============================================================================
func command(faction: int, regs: Array, goal: StringName, pos: Vector3) -> void:
	if field and generals.has(faction) and goal != &"retreat":
		return   # the field general runs this army; only a retreat call overrides it
	for r in regs:
		var t := r as Troop
		if t == null or t.faction != faction or not (t in sim.regiments):
			continue
		t.ai_goal = goal
		t.ai_pos = pos
		t.ai_t = 0.0
		t.ai_state = 0
		t.user.erase("ai.last")
		match goal:
			&"retreat":
				_issue_move(t, pos, _yaw_to(t.center, pos), true)
			&"hold":
				_issue_halt(t)
			_:
				_ai_tick(t, Game.time)


# =============================================================================
# Step
# =============================================================================
func step(dt: float, now: float) -> void:
	var regs: Array[Regiment] = sim.regiments
	_acc += regs.size() * 1.0 * dt
	var count := mini(int(_acc), regs.size())
	_acc -= count
	for _k in count:
		if _cur >= regs.size():
			_cur = 0
			if regs.is_empty():
				break
		var r: Troop = regs[_cur]
		_cur += 1
		if r.ai_goal != &"" and r.ai_goal != &"field":
			_ai_tick(r, now)
	_gen_t += dt
	if _gen_t >= 1.0:
		_gen_t = 0.0
		for fid in generals:
			_general(fid, now)
		if field:
			_check_victory(now)


# =============================================================================
# Order helpers (only re-issue when something changed)
# =============================================================================
func _same(r: Troop, key: Array) -> bool:
	var last: Variant = r.user.get("ai.last", null)
	if last is Array and last == key:
		return true
	r.user["ai.last"] = key
	return false


func _issue_move(r: Troop, pos: Vector3, yaw: float, run := false, force := false) -> void:
	var key := [Regiment.Order.MOVE, Vector3i(int(pos.x / 6.0), 0, int(pos.z / 6.0)), run]
	if not force and _same(r, key) and (r.order == Regiment.Order.MOVE or r.center.distance_to(pos) < 12.0):
		return
	r.user["ai.last"] = key
	sim._ai_issuing = true
	sim.order_move([r], pos, yaw, -1.0, run)
	sim._ai_issuing = false


func _issue_attack(r: Troop, t: Regiment, run := true) -> void:
	if t == null:
		return
	var key := [Regiment.Order.ATTACK, t.get_instance_id()]
	if _same(r, key) and r.order_regiment == t:
		return
	sim._ai_issuing = true
	sim.order_attack([r], t, run)
	sim._ai_issuing = false


func _issue_building(r: Troop, b: Building) -> void:
	if b == null:
		return
	var key := [Regiment.Order.ASSAULT, b.get_instance_id()]
	if _same(r, key) and r.order_building == b:
		return
	sim._ai_issuing = true
	sim.order_attack_building([r], b)
	sim._ai_issuing = false


func _issue_follow(r: Troop, t: Regiment) -> void:
	var key := [Regiment.Order.FOLLOW, t.get_instance_id()]
	if _same(r, key) and r.order == Regiment.Order.FOLLOW:
		return
	r.set_order(Regiment.Order.FOLLOW, t.center, 0.0, t)
	sim.regs.on_new_order(r)


func _issue_halt(r: Troop) -> void:
	if _same(r, [Regiment.Order.NONE]):
		return
	sim._ai_issuing = true
	sim.order_halt([r])
	sim._ai_issuing = false


func _yaw_to(a: Vector3, b: Vector3) -> float:
	return atan2(b.x - a.x, b.z - a.z)


func _enemy_regs(faction: int) -> Array:
	var out := []
	for o: Troop in sim.regiments:
		if Game.enemies(o.faction, faction) and (o.alive.size() > 0 or (o.siege_engine and o.siege_engine.alive)):
			out.append(o)
	return out


func _nearest(r: Troop, list: Array, max_d: float, filter := Callable()) -> Troop:
	var best: Troop = null
	var bd := max_d * max_d
	for o: Troop in list:
		if filter.is_valid() and not filter.call(o):
			continue
		var d2 := r.center.distance_squared_to(o.center)
		if d2 < bd:
			bd = d2
			best = o
	return best


func _ammo(r: Troop) -> int:
	return int(r.user.get("sim.ammo", 1))


# =============================================================================
# Per-regiment AI goal (RTS strategic AI and field-general helpers)
# =============================================================================
func _ai_tick(r: Troop, now: float) -> void:
	if r.routing or r.crossing or (r.alive.is_empty() and r.siege_engine == null):
		return
	var goal := r.ai_goal
	if goal == &"retreat":
		if r.order == Regiment.Order.NONE:
			r.ai_goal = &"hold"
		return
	if goal == &"hold":
		return
	if r.siege_engine:
		_ai_siege(r, now)
		return
	var foes := _enemy_regs(r.faction)
	var area := r.ai_pos
	var area_r := 95.0 if goal == &"defend" else 140.0
	match _kind(r):
		&"support":
			_ai_support(r)
		&"ranged":
			_ai_ranged(r, foes, goal, area, area_r, now)
		&"skirm":
			_ai_skirm(r, foes, goal, area, area_r)
		&"cav":
			_ai_cav(r, foes, goal, area, area_r, now)
		_:
			_ai_inf(r, foes, goal, area, area_r, now)


func _kind(r: Troop) -> StringName:
	if r.role_s == &"support" or (r.role_s == &"hero" and not r.is_cav):
		return &"support"
	if r.is_cav and r.is_skirm and _ammo(r) > 0:
		return &"skirm"
	if r.is_cav and r.is_ranged and r.camel and _ammo(r) > 0:
		return &"skirm"
	if r.is_cav:
		return &"cav"
	if r.is_ranged and _ammo(r) > 0:
		return &"ranged"
	return &"inf"


func _in_area(o: Troop, area: Vector3, area_r: float, r: Troop, reach: float) -> bool:
	return o.center.distance_to(area) < area_r or o.center.distance_to(r.center) < reach


func _ai_inf(r: Troop, foes: Array, goal: StringName, area: Vector3, area_r: float, _now: float) -> void:
	if r.mode == Troop.R_MELEE and r.target_reg and not r.target_reg.routing:
		return
	var reach := 110.0 if goal == &"attack" else 60.0
	var t := _nearest(r, foes, 400.0, func(o: Troop) -> bool: return not o.routing and _in_area(o, area, area_r, r, reach))
	if t == null:
		t = _nearest(r, foes, 45.0, func(o: Troop) -> bool: return true)
	if t:
		_issue_attack(r, t, r.center.distance_to(t.center) < 50.0)
		return
	if goal == &"attack":
		var b := _building_near(r.faction, area, 120.0, r.center)
		if b:
			_issue_building(r, b)
			return
	if r.center.distance_to(area) > (25.0 if goal == &"defend" else 15.0):
		_issue_move(r, area, _yaw_to(r.center, area))


func _ai_ranged(r: Troop, foes: Array, goal: StringName, area: Vector3, area_r: float, _now: float) -> void:
	# melee threat close by: fall back towards home
	var threat := _nearest(r, foes, 35.0 + r.radius, func(o: Troop) -> bool: return not o.routing and not o.is_ranged and not o.engaged)
	if threat and r.ai_state != 2:
		var away := r.center - threat.center
		away.y = 0.0
		var dest: Vector3 = Game.terrain.clamp_to_map(r.center + away.normalized() * 45.0, 20.0)
		r.ai_state = 2
		r.ai_state_t = Game.time
		_issue_move(r, dest, _yaw_to(dest, threat.center), true, true)
		return
	if r.ai_state == 2:
		if Game.time - r.ai_state_t < 8.0 and r.order == Regiment.Order.MOVE:
			return
		r.ai_state = 0
	var t := _nearest(r, foes, r.mrange + 60.0, func(o: Troop) -> bool: return not o.routing and _in_area(o, area, area_r + 60.0, r, r.mrange + 40.0))
	if t:
		_issue_attack(r, t)
		return
	if goal == &"attack":
		var b := _building_near(r.faction, area, 140.0, r.center)
		if b:
			_issue_building(r, b)
			return
	if r.center.distance_to(area) > 25.0:
		_issue_move(r, area, _yaw_to(r.center, area))


func _ai_skirm(r: Troop, foes: Array, _goal: StringName, area: Vector3, area_r: float) -> void:
	var t := _nearest(r, foes, 260.0, func(o: Troop) -> bool: return not o.routing and not o.is_cav and _in_area(o, area, area_r + 120.0, r, 220.0))
	if t == null:
		t = _nearest(r, foes, 200.0, func(o: Troop) -> bool: return not o.routing)
	if t:
		r.stance = Regiment.Stance.SKIRMISH
		_issue_attack(r, t, false)
	elif r.center.distance_to(area) > 30.0:
		_issue_move(r, area, _yaw_to(r.center, area))


func _ai_cav(r: Troop, foes: Array, goal: StringName, area: Vector3, area_r: float, now: float) -> void:
	# cycle charge: after a grinding melee, pull back and hit again
	if r.ai_state == 1:
		if r.order == Regiment.Order.NONE or now - r.ai_state_t > 14.0:
			r.ai_state = 0
			r.user.erase("ai.last")
			var back: Troop = r.user.get("ai.cycle_target", null)
			if back and back in sim.regiments and not back.routing and back.alive.size() > 0:
				_issue_attack(r, back)
				return
		else:
			return
	if r.mode == Troop.R_MELEE and r.melee_t > 9.0 and now - r.charge_started > 10.0 and r.target_reg:
		var tg: Troop = r.target_reg
		if not tg.routing and not tg.is_cav and r.strength() > 0.4:
			var away := r.center - tg.center
			away.y = 0.0
			away = away.normalized() if away.length() > 0.1 else -Vector3(sin(r.ayaw), 0, cos(r.ayaw))
			var dest: Vector3 = Game.terrain.clamp_to_map(tg.center + away * 75.0, 20.0)
			r.ai_state = 1
			r.ai_state_t = now
			r.user["ai.cycle_target"] = tg
			_issue_move(r, dest, _yaw_to(dest, tg.center), true, true)
			return
	if r.mode == Troop.R_MELEE or r.mode == Troop.R_CHARGE:
		return
	var t := _cav_target(r, foes, area, area_r if goal != &"field" else 400.0)
	if t:
		_issue_attack(r, t)
	elif r.center.distance_to(area) > 30.0:
		_issue_move(r, area, _yaw_to(r.center, area))


func _cav_target(r: Troop, foes: Array, area: Vector3, area_r: float) -> Troop:
	var best: Troop = null
	var bs := INF
	var fear: bool = r.user.get("sim.fear", false)
	for o: Troop in foes:
		var d := r.center.distance_to(o.center)
		if d > 300.0 or (o.center.distance_to(area) > area_r and d > 120.0):
			continue
		var sc := d
		if o.routing:
			sc *= 0.5        # ride down the fleeing
		elif o.is_ranged and not o.is_cav:
			sc *= 0.45       # archers are prey
		elif o.siege_engine:
			sc *= 0.5
		elif o.engaged and not o.is_cav:
			# hit engaged infantry from behind
			var fw := Vector3(sin(o.ayaw), 0, cos(o.ayaw))
			var from := (r.center - o.center).normalized()
			sc *= 0.6 if from.dot(fw) < 0.0 else 1.1
		elif o.is_spear:
			sc *= 3.0        # never charge a spear wall
		if r.horse and o.camel:
			sc *= 2.5
		if fear and o.camel:
			continue
		if sc < bs:
			bs = sc
			best = o
	return best


func _ai_support(r: Troop) -> void:
	var best: Troop = null
	var bs := -1.0
	for o: Troop in sim.regiments:
		if o.faction != r.faction or o == r or o.is_cav or o.is_siege or o.alive.is_empty() or o.role_s == &"support":
			continue
		var sc := float(o.alive.size()) - o.center.distance_to(r.center) * 0.1
		if o.engaged:
			sc += 20.0
		if sc > bs:
			bs = sc
			best = o
	if best:
		_issue_follow(r, best)


func _building_near(faction: int, area: Vector3, radius: float, from: Vector3) -> Building:
	if Game.economy == null:
		return null
	var best: Building = null
	var bd := INF
	for b: Building in Game.economy.buildings:
		if not b.alive or not Game.enemies(b.faction, faction):
			continue
		if b.pos.distance_to(area) > radius:
			continue
		var w := 1.0
		var role := b.role()
		if role == &"gate":
			w = 0.6
		elif role == &"keep":
			w = 0.8
		var d := b.pos.distance_to(from) * w
		if d < bd:
			bd = d
			best = b
	return best


func _ai_siege(r: Troop, _now: float) -> void:
	var e := r.siege_engine
	if e == null or not e.alive:
		return
	match e.type:
		&"BatteringRam":
			var g := _gate_near(r.faction, r.ai_pos, 160.0, e.pos)
			if g:
				_issue_building(r, g)
		&"SiegeTower":
			var w := _wall_near(r.faction, r.ai_pos, 160.0, e.pos)
			if w:
				_issue_building(r, w)
				# an infantry regiment follows the tower to storm the wall
				if not r.user.has("ai.escort") or not (r.user["ai.escort"] in sim.regiments):
					var best: Troop = null
					var bd := INF
					for o: Troop in sim.regiments:
						if o.faction == r.faction and not o.is_cav and not o.is_ranged and not o.is_siege and o.alive.size() > 8 \
								and o.ai_goal != &"" and o.role_s == &"infantry" and not o.crossing:
							var d := o.center.distance_to(e.pos)
							if d < bd:
								bd = d
								best = o
					if best:
						r.user["ai.escort"] = best
						best.ai_goal = &"escort"
						_issue_follow(best, r)
		_:
			# stone throwers and ballistae: move within range of the goal and fire at will
			var rng: float = e.def().get("missile", {}).get("range", 200.0)
			var b := _building_near(r.faction, r.ai_pos, 200.0, e.pos)
			if b and e.type != &"Ballista":
				_issue_building(r, b)
			elif e.pos.distance_to(r.ai_pos) > rng * 0.8:
				var dir := (r.ai_pos - e.pos).normalized()
				_issue_move(r, r.ai_pos - dir * rng * 0.7, atan2(dir.x, dir.z))
			elif r.order != Regiment.Order.NONE and r.order != Regiment.Order.MOVE:
				pass


func _gate_near(faction: int, area: Vector3, radius: float, from: Vector3) -> Building:
	if Game.economy == null:
		return null
	var best: Building = null
	var bd := INF
	for b: Building in Game.economy.buildings:
		if b.alive and Game.enemies(b.faction, faction) and b.role() == &"gate" and b.pos.distance_to(area) < radius:
			var d := b.pos.distance_to(from)
			if d < bd:
				bd = d
				best = b
	return best if best else _wall_near(faction, area, radius, from)


func _wall_near(faction: int, area: Vector3, radius: float, from: Vector3) -> Building:
	if Game.economy == null:
		return null
	var best: Building = null
	var bd := INF
	for b: Building in Game.economy.buildings:
		if b.alive and Game.enemies(b.faction, faction) and b.role() == &"wall" and b.pos.distance_to(area) < radius:
			var d := b.pos.distance_to(from)
			if d < bd:
				bd = d
				best = b
	return best


# =============================================================================
# Field general
# =============================================================================
func _army(fid: int) -> Array:
	var out := []
	for r: Troop in sim.regiments:
		if r.faction == fid and (r.alive.size() > 0 or r.siege_engine):
			out.append(r)
	return out


func _centroid(list: Array, skip_routing := true) -> Vector3:
	var c := Vector3.ZERO
	var n := 0.0
	for r: Troop in list:
		if skip_routing and r.routing:
			continue
		var w := float(maxi(1, r.alive.size()))
		c += r.center * w
		n += w
	return c / n if n > 0.0 else Vector3.ZERO


func _deploy(fid: int) -> void:
	var g: Dictionary = generals[fid]
	var mine := _army(fid)
	var foes := []
	for o: Troop in sim.regiments:
		if Game.enemies(o.faction, fid):
			foes.append(o)
	if mine.is_empty() or foes.is_empty():
		return
	var c := _centroid(mine)
	var e := _centroid(foes)
	var fwd := e - c
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right := Vector3(fwd.z, 0, -fwd.x)
	g.fwd = fwd
	g.right = right
	g.line = c
	var yaw := atan2(fwd.x, fwd.z)
	g.yaw = yaw
	var inf := []
	var ranged := []
	var cav := []
	var skirm := []
	var reserve := []
	var support := []
	var siege := []
	for r: Troop in mine:
		if r.siege_engine:
			siege.append(r)
		elif r.is_general:
			reserve.append(r)
		elif _kind(r) == &"support":
			support.append(r)
		elif _kind(r) == &"skirm":
			skirm.append(r)
		elif r.is_cav:
			cav.append(r)
		elif r.is_ranged:
			ranged.append(r)
		else:
			inf.append(r)
	# keep one solid infantry regiment back as a reserve when the line is long
	if inf.size() >= 8:
		inf.sort_custom(func(a: Troop, b: Troop) -> bool: return a.discipline > b.discipline)
		reserve.append(inf.pop_front())
	# spears on the outside of the centre, heavy foot in the middle
	inf.sort_custom(func(a: Troop, b: Troop) -> bool: return (1 if a.is_spear else 0) < (1 if b.is_spear else 0))
	var ordered := []
	for k in inf.size():
		if k % 2 == 0:
			ordered.push_front(inf[k])
		else:
			ordered.push_back(inf[k])
	inf = ordered
	var slots := {}
	var line_w := 0.0
	for r: Troop in inf:
		line_w += r.files * r.spacing + 4.0
	var x := -line_w * 0.5
	for r: Troop in inf:
		var w: float = r.files * r.spacing + 4.0
		slots[r] = [x + w * 0.5, 0.0]
		r.ai_role = &"line"
		x += w
	var rw := 0.0
	for r: Troop in ranged:
		rw += r.files * r.spacing * 1.3 + 6.0
	x = -rw * 0.5
	for r: Troop in ranged:
		var w: float = r.files * r.spacing * 1.3 + 6.0
		slots[r] = [x + w * 0.5, 28.0]
		r.ai_role = &"ranged"
		r.loose = true
		r.slots_dirty = true
		x += w
	var half := maxf(line_w, rw) * 0.5
	for k in cav.size():
		var left := k % 2 == 0
		var r: Troop = cav[k]
		var col := k / 2
		var off: float = half + 30.0 + col * (r.files * r.spacing + 8.0)
		slots[r] = [-off if left else off, 6.0]
		r.ai_role = &"wing_l" if left else &"wing_r"
	for k in skirm.size():
		var left := k % 2 == 1
		var r: Troop = skirm[k]
		var col := k / 2
		var off: float = half + 70.0 + col * 40.0
		slots[r] = [-off if left else off, 40.0]
		r.ai_role = &"skirm"
	for k in reserve.size():
		var r: Troop = reserve[k]
		slots[r] = [(k - (reserve.size() - 1) * 0.5) * 30.0, -45.0]
		r.ai_role = &"reserve"
	for k in support.size():
		var r: Troop = support[k]
		slots[r] = [(k - (support.size() - 1) * 0.5) * 25.0, -22.0]
		r.ai_role = &"support"
	for k in siege.size():
		var r: Troop = siege[k]
		slots[r] = [(k - (siege.size() - 1) * 0.5) * 30.0, -70.0]
		r.ai_role = &"siege"
	g.slots = slots
	g.phase = DEPLOY
	g.phase_t = Game.time
	_place_line(fid, c, true)


func _place_line(fid: int, center: Vector3, deploy := false) -> void:
	var g: Dictionary = generals[fid]
	var fwd: Vector3 = g.fwd
	var right: Vector3 = g.right
	var yaw: float = g.yaw
	g.line = center
	for r: Troop in g.slots:
		if not (r in sim.regiments) or r.routing:
			continue
		if not deploy and r.ai_role != &"line" and r.ai_role != &"ranged" and r.ai_role != &"reserve" \
				and r.ai_role != &"support" and r.ai_role != &"siege" and r.ai_role != &"wing_l" and r.ai_role != &"wing_r":
			continue
		if r.mode == Troop.R_MELEE or r.mode == Troop.R_CHARGE:
			continue
		if r.ai_role == &"siege" and not deploy:
			continue
		var s: Array = g.slots[r]
		var p: Vector3 = center + right * float(s[0]) + fwd * float(s[1])
		p = Game.terrain.clamp_to_map(p, 25.0)
		if Game.nav and not Game.nav.is_walkable(p, fid):
			p = Game.nav.nearest_walkable(p, fid, 40.0)
		_issue_move(r, p, yaw, false, deploy)


var _mine_cache: Array = []
var _attackers := {}            ## target regiment -> number of our regiments on it
var _line_c := Vector3.ZERO
var _line_n := 0
var _protect: Array = []        ## our archers/engines (for raider checks)


func _general(fid: int, now: float) -> void:
	var g: Dictionary = generals[fid]
	var mine := _army(fid)
	_mine_cache = mine
	_attackers.clear()
	_protect.clear()
	_line_c = Vector3.ZERO
	_line_n = 0
	for m: Troop in mine:
		if m.target_reg:
			_attackers[m.target_reg] = int(_attackers.get(m.target_reg, 0)) + 1
		elif m.order_regiment:
			_attackers[m.order_regiment] = int(_attackers.get(m.order_regiment, 0)) + 1
		if m.ai_role == &"line" and not m.routing:
			_line_c += m.center
			_line_n += 1
		if (m.ai_role == &"ranged" or m.siege_engine) and not m.routing:
			_protect.append(m)
	if _line_n > 0:
		_line_c /= _line_n
	var foes := []
	for o: Troop in sim.regiments:
		if Game.enemies(o.faction, fid) and (o.alive.size() > 0 or o.siege_engine):
			foes.append(o)
	if mine.is_empty() or foes.is_empty():
		return
	var e := _centroid(foes)
	var fwd: Vector3 = g.fwd
	# where is the enemy's front line along our axis?
	var line: Vector3 = g.line
	var enemy_front := INF
	var nearest_foe_d := INF
	for o: Troop in foes:
		if o.routing:
			continue
		var along := (o.center - line).dot(fwd)
		enemy_front = minf(enemy_front, along - o.depth * 0.5)
	for r: Troop in mine:
		if r.routing:
			continue
		for o: Troop in r.foes:
			nearest_foe_d = minf(nearest_foe_d, sim.regs.edge_dist(r, o))
	var arch_range := 140.0
	for r: Troop in mine:
		if r.ai_role == &"ranged":
			arch_range = minf(arch_range, r.mrange)
	var since: float = now - float(g.phase_t)
	match int(g.phase):
		DEPLOY:
			if since > 10.0:
				g.phase = ADVANCE
				g.phase_t = now
		ADVANCE:
			# walk the whole line forward until the archers are in range
			var gap := enemy_front - 28.0     # archers stand 28 m ahead of the line
			if gap <= arch_range * 0.85 or nearest_foe_d < 80.0:
				for r: Troop in mine:
					r.quick = false
				g.phase = BOMBARD
				g.phase_t = now
				_halt_line(fid, g)
			elif now - float(g.last_adv) > 6.0:
				g.last_adv = now
				var far := gap > arch_range + 150.0
				for r: Troop in mine:
					if r.ai_role != &"siege":
						r.quick = far
				var step := minf(50.0, gap - arch_range * 0.8)
				# re-aim the axis at the enemy as both armies move
				var to := e - line
				to.y = 0.0
				if to.length() > 50.0:
					var nf := to.normalized()
					if nf.dot(fwd) > 0.9:
						g.fwd = nf
						g.right = Vector3(nf.z, 0, -nf.x)
						g.yaw = atan2(nf.x, nf.z)
				_place_line(fid, line + Vector3(g.fwd) * maxf(step, 10.0))
		BOMBARD:
			var threat := false
			for r: Troop in mine:
				if r.ai_role == &"ranged" or r.ai_role == &"line":
					for o: Troop in r.foes:
						if not o.is_ranged and not o.routing and sim.regs.edge_dist(r, o) < 55.0:
							threat = true
			var out_of_arrows := true
			for r: Troop in mine:
				if r.ai_role == &"ranged" and _ammo(r) > 0:
					out_of_arrows = false
			if threat or since > 55.0 or out_of_arrows:
				g.phase = ENGAGE
				g.phase_t = now
				_withdraw_archers(fid, g)
	# continuous behaviour per role
	for r: Troop in mine:
		if r.routing or r.crossing:
			continue
		match r.ai_role:
			&"line":
				if int(g.phase) == ENGAGE:
					_field_infantry(r, foes, fid, now)
				elif nearest_foe_d < 25.0 and r.foe_d < 20.0:
					_field_infantry(r, foes, fid, now)
			&"ranged":
				if _ammo(r) <= 0:
					r.ai_role = &"line"
				elif int(g.phase) == ENGAGE:
					_ai_ranged(r, foes, &"field", e, 600.0, now)
				elif r.foe_d < 35.0:
					_ai_ranged(r, foes, &"field", e, 600.0, now)
			&"wing_l", &"wing_r":
				_field_cavalry(r, foes, fid, g, now)
			&"skirm":
				if int(g.phase) != DEPLOY:
					_ai_skirm(r, foes, &"field", e, 900.0)
			&"reserve":
				_field_reserve(r, foes, fid, g, now)
			&"support":
				_ai_support(r)
			&"siege":
				pass   # engines fire at will from where they stand
			&"pursue":
				_ai_cav(r, foes, &"field", e, 900.0, now)
			_:
				if int(g.phase) == ENGAGE:
					_field_infantry(r, foes, fid, now)


func _halt_line(fid: int, g: Dictionary) -> void:
	for r: Troop in _army(fid):
		if r.ai_role == &"line" or r.ai_role == &"ranged" or r.ai_role == &"reserve" or r.ai_role == &"support":
			if r.order == Regiment.Order.MOVE and r.mode == Troop.R_FORM:
				_issue_halt(r)


func _withdraw_archers(fid: int, g: Dictionary) -> void:
	var fwd: Vector3 = g.fwd
	for r: Troop in _army(fid):
		if r.ai_role != &"ranged" or r.routing:
			continue
		# pass back through the line and keep shooting over it
		var s: Array = g.slots.get(r, [0.0, 0.0])
		var line_c: Vector3 = _line_c if _line_n > 0 else g.line
		var dest: Vector3 = line_c + Vector3(g.right) * float(s[0]) * 0.8 - fwd * 22.0
		r.ai_state = 3
		_issue_move(r, dest, float(g.yaw), true, true)


func _field_infantry(r: Troop, foes: Array, fid: int, _now: float) -> void:
	if r.mode == Troop.R_MELEE and r.target_reg and not r.target_reg.routing and r.target_reg.alive.size() > 0:
		return
	# the enemy regiment most "opposite" us (closest, preferring infantry that is not routing)
	var best: Troop = null
	var bs := INF
	for o: Troop in foes:
		if o.alive.is_empty():
			continue
		var d := r.center.distance_to(o.center)
		var sc := d
		if o.routing:
			sc = d * 2.5 + 60.0
			if d > 60.0:
				continue
		if o.is_cav and not o.engaged:
			sc *= 1.6
		if o.siege_engine:
			sc *= 1.3
		var attackers: int = _attackers.get(o, 0)
		if r.target_reg == o or r.order_regiment == o:
			attackers -= 1
		sc *= 1.0 + maxi(0, attackers) * 0.25
		if sc < bs:
			bs = sc
			best = o
	if best:
		_issue_attack(r, best, r.center.distance_to(best.center) < 60.0)


func _field_cavalry(r: Troop, foes: Array, fid: int, g: Dictionary, now: float) -> void:
	var phase := int(g.phase)
	# protect our archers/line from enemy cavalry at any time
	var raider: Troop = null
	for o: Troop in foes:
		if o.is_cav and not o.routing and not o.is_skirm:
			for m: Troop in _protect:
				if o.center.distance_to(m.center) < 60.0:
					raider = o
					break
		if raider:
			break
	if raider and r.mode != Troop.R_MELEE and r.mode != Troop.R_CHARGE and not (r.horse and raider.camel):
		_issue_attack(r, raider)
		return
	if phase == DEPLOY or phase == ADVANCE:
		return
	if phase == BOMBARD and now - float(g.phase_t) < 15.0:
		return
	# flanking: ride wide around the enemy end, then charge rear/archers/engines
	if r.ai_state == 0 and r.mode == Troop.R_FORM and r.order != Regiment.Order.ATTACK:
		var e := _centroid(foes)
		var side := -1.0 if r.ai_role == &"wing_l" else 1.0
		var right: Vector3 = g.right
		var fwd: Vector3 = g.fwd
		var spread := 0.0
		for o: Troop in foes:
			spread = maxf(spread, absf((o.center - e).dot(right)))
		var flank: Vector3 = e + right * side * (spread + 70.0) - fwd * 10.0
		flank = Game.terrain.clamp_to_map(flank, 30.0)
		r.ai_state = 4
		r.ai_state_t = now
		_issue_move(r, flank, atan2(-right.x * side, -right.z * side), true, true)
		return
	if r.ai_state == 4:
		if r.order == Regiment.Order.MOVE and now - r.ai_state_t < 35.0:
			return
		r.ai_state = 5
	r.ai_role = &"pursue" if r.ai_state == 5 else r.ai_role
	_ai_cav(r, foes, &"field", _centroid(foes), 900.0, now)


func _field_reserve(r: Troop, foes: Array, fid: int, g: Dictionary, now: float) -> void:
	var threat := _nearest(r, foes, 70.0, func(o: Troop) -> bool: return not o.routing)
	if threat:
		if r.is_cav:
			_ai_cav(r, foes, &"field", r.center, 120.0, now)
		else:
			_issue_attack(r, threat)
		return
	var committed: bool = g.get("reserve_committed", false)
	var since: float = now - float(g.phase_t)
	if int(g.phase) == ENGAGE and (since > 50.0 or committed):
		g.reserve_committed = true
		# hit the enemy regiment that is giving our line the most trouble, or a wavering one
		var best: Troop = null
		var bs := INF
		for o: Troop in foes:
			if o.routing or o.alive.is_empty():
				continue
			var sc := o.morale * 100.0 + r.center.distance_to(o.center) * 0.3
			if o.engaged:
				sc -= 20.0
			if sc < bs:
				bs = sc
				best = o
		if best:
			if r.is_cav:
				_issue_attack(r, best)
			else:
				_issue_attack(r, best, r.center.distance_to(best.center) < 60.0)
		return
	# otherwise trail the line
	var s: Array = g.slots.get(r, [0.0, -45.0])
	var line_c := _line_c
	var n := _line_n
	if n > 0 and r.order != Regiment.Order.ATTACK:
		var dest: Vector3 = line_c + Vector3(g.right) * float(s[0]) + Vector3(g.fwd) * float(s[1])
		if dest.distance_to(r.center) > 25.0:
			_issue_move(r, dest, float(g.yaw))


func _check_victory(now: float) -> void:
	## A side whose standing (not routing) men fall under 15% of what it fielded, or under 20%
	## of the enemy's standing men, has lost the field; held for 8 s, the battle ends.
	if not Game.running:
		return
	var standing := {}
	var total := {}
	for f in Game.factions:
		standing[f.id] = 0
		total[f.id] = 0
	for r: Troop in sim.regiments:
		if r.alive.is_empty() or r.faction < 0:
			continue
		total[r.faction] = total.get(r.faction, 0) + r.alive.size()
		if r.routing or (r.siege_engine and r.alive.size() < 2):
			continue
		standing[r.faction] = standing.get(r.faction, 0) + r.alive.size()
	for fid in total:
		_fielded[fid] = maxi(int(_fielded.get(fid, 0)), int(total[fid]))
	var unbroken := []
	var sides := 0
	for fid in standing:
		if int(_fielded.get(fid, 0)) <= 0:
			continue
		sides += 1
		var best_other := 0
		for o in standing:
			if o != fid and Game.enemies(fid, o):
				best_other = maxi(best_other, int(standing[o]))
		var st: int = standing[fid]
		if st > 0 and st >= 0.15 * float(_fielded[fid]) and st >= 0.2 * best_other:
			unbroken.append(fid)
	if sides >= 2 and unbroken.size() == 1:
		var w: int = unbroken[0]
		if not _victory_t.has(w):
			_victory_t.clear()
			_victory_t[w] = now
		elif now - float(_victory_t[w]) > 8.0:
			Game.say("%s win the field!" % Game.factions[w].name, w, Vector3.INF, &"victory")
			for s in sim.soldiers:
				if s.faction == w and s.mount == &"" and (s as Unit).mode == Unit.M_FORM and randf() < 0.5:
					s.play(&"Cheer", randf_range(0.9, 1.1))
			Game.end_battle(w)
	else:
		_victory_t.clear()
