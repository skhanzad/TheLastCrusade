extends RefCounted
## Regiment layer: executes orders (move/attack/charge/hold/fire/assault/follow/garrison),
## moves the formation anchor along nav paths (wheeling, waiting for stragglers), assigns
## formation slots (men step up into the front rank as it thins), switches combat modes
## (formation -> melee, cavalry charges, skirmish, volleys) and keeps live state current.
## Full logic at 10 Hz per regiment (staggered); anchors advance every frame.

const Unit = preload("res://sim/unit.gd")
const Troop = preload("res://sim/troop.gd")

const REG_HZ := 10.0
const WHEEL_INF := 0.55
const WHEEL_CAV := 0.9

var sim
var _cur := 0
var _acc := 0.0
var _prox_t := 0.0


func _init(s) -> void:
	sim = s


func step(dt: float, now: float) -> void:
	var regs: Array[Regiment] = sim.regiments
	for r: Troop in regs:
		_advance_anchor(r, dt)
		if r.alive.size() > 0:
			r.center += r.cvel * dt
	_prox_t -= dt
	if _prox_t <= 0.0:
		_prox_t = 0.4
		_update_proximity()
	_acc += regs.size() * REG_HZ * dt
	var count := mini(int(_acc), regs.size())
	_acc -= count
	for _k in count:
		if _cur >= regs.size():
			_cur = 0
			if regs.is_empty():
				return
		var r: Troop = regs[_cur]
		_cur += 1
		_tick(r, now)


# =============================================================================
# Slots
# =============================================================================
func rebuild_slots(r: Troop) -> void:
	var list: Array[Soldier] = []
	for s in r.alive:
		var u := s as Unit
		if u and u.mode != Unit.M_HIDDEN and u.mode != Unit.M_CREW:
			list.append(u)
	list.sort_custom(func(a: Unit, b: Unit) -> bool: return a.slot_i < b.slot_i)
	var n := list.size()
	var f := clampi(r.files, 1, maxi(1, n))
	r.files_eff = f
	var sp := r.spacing * (1.7 if r.loose else 1.0)
	var rsp := r.rank_spacing * (1.4 if r.loose else 1.0)
	r.slot_map.resize(n)
	if r.user.get("ui.formation", &"") == &"wedge":
		_wedge_slots(r, list, sp, rsp)
		return
	var ranks := int(ceil(float(n) / f))
	for k in n:
		var u: Unit = list[k]
		var file := k % f
		var rank := k / f
		var in_rank := f if rank < ranks - 1 else n - (ranks - 1) * f
		u.slot = Vector2((file - (in_rank - 1) * 0.5) * sp, -rank * rsp)
		u.slot_i = k
		u.rank = rank
		r.slot_map[k] = u
	r.width = f * sp
	r.depth = maxf(1.0, ranks * rsp)
	r.slots_dirty = false


## Wedge (cuneus): a filled triangle, the point leading. Rank k holds k + 1 men.
func _wedge_slots(r: Troop, list: Array[Soldier], sp: float, rsp: float) -> void:
	var n := list.size()
	var rank := 0
	var start := 0
	var widest := 1
	while start < n:
		var in_rank := mini(rank + 1, n - start)
		widest = maxi(widest, in_rank)
		for i in in_rank:
			var u: Unit = list[start + i]
			u.slot = Vector2((i - (in_rank - 1) * 0.5) * sp, -rank * rsp * 0.8)
			u.slot_i = start + i
			u.rank = rank
			r.slot_map[start + i] = u
		start += in_rank
		rank += 1
	r.files_eff = widest
	r.width = widest * sp
	r.depth = maxf(1.0, rank * rsp * 0.8)
	r.slots_dirty = false


## Formation preset from the command UI: &"line", &"column", &"wedge", &"loose" or &""
## (plain block). files < 1 keeps the current width.
func set_formation(r: Regiment, kind: StringName, files := -1) -> void:
	var t := r as Troop
	if t == null:
		return
	if kind == &"wedge":
		t.user["ui.formation"] = &"wedge"
	else:
		t.user.erase("ui.formation")
	if files > 0:
		t.files = clampi(files, 1, maxi(1, t.alive.size()))
	t.slots_dirty = true
	for s: Unit in t.alive:
		s.steer_t = 0.0


func _slot_vec(r: Troop, k: int) -> Vector2:
	var f := maxi(1, r.files_eff)
	var sp := r.spacing * (1.7 if r.loose else 1.0)
	var rsp := r.rank_spacing * (1.4 if r.loose else 1.0)
	return Vector2((k % f - (f - 1) * 0.5) * sp, -(k / f) * rsp)


func on_member_died(r: Troop, s: Unit) -> void:
	if s == null:
		return
	if r.leader == s:
		r.leader = r.alive[0] if r.alive.size() > 0 else null
	var k := s.slot_i
	if k < 0 or k >= r.slot_map.size() or r.slot_map[k] != s or r.user.has("ui.formation"):
		r.slots_dirty = true
		return
	r.slot_map[k] = null
	var f := maxi(1, r.files_eff)
	var j := k + f
	while j < r.slot_map.size():
		var m: Unit = r.slot_map[j]
		if m == null:
			break
		r.slot_map[j - f] = m
		r.slot_map[j] = null
		m.slot_i = j - f
		m.rank = (j - f) / f
		m.slot = _slot_vec(r, j - f)
		j += f
	# compact when the formation gets ragged
	var holes := 0
	for x in r.slot_map:
		if x == null:
			holes += 1
	if holes > maxi(2, r.slot_map.size() / 5):
		r.slots_dirty = true


func on_soldier_arrived(_s: Unit) -> void:
	pass


# =============================================================================
# Orders
# =============================================================================
func on_new_order(r: Troop) -> void:
	for s: Unit in r.alive:
		s.steer_t = 0.0    # wake settled men at once
	r.path = PackedVector3Array()
	r.path_i = 0
	r.path_goal = Vector3.INF
	r.arrived = false
	r.fire_target = null
	r.fire_building = null
	var same_target: bool = r.order_regiment != null and r.order_regiment == r.target_reg and r.mode == Troop.R_MELEE
	if not same_target:
		r.target_reg = null
		if r.mode != Troop.R_ROUT:
			r.mode = Troop.R_FORM
		for s: Unit in r.alive:
			if s.mode == Unit.M_FIGHT or s.mode == Unit.M_CHARGE or s.mode == Unit.M_BUILDING:
				sim.end_charge(s)
				sim._set_target(s, null)
				s.mode = Unit.M_FORM
				s.strike_building = null
				s.target_engine = null
	if r.order == Regiment.Order.MOVE:
		r.anchor_moving = true
	r.withdraw_until = 0.0


func _march_to(r: Troop, dest: Vector3, final_yaw: float, repath_dist := 6.0) -> void:
	## Path the anchor (front centre) to dest; anchors advance every frame in _advance_anchor.
	var need: bool = r.path_goal == Vector3.INF or Vector2(dest.x - r.path_goal.x, dest.z - r.path_goal.z).length() > repath_dist
	if need:
		var p: PackedVector3Array = Game.nav.find_path(r.anchor, dest, r.faction) if Game.nav else PackedVector3Array()
		if p.is_empty():
			p = PackedVector3Array([r.anchor, dest])
		r.path = p
		r.path_i = 1
		r.path_goal = dest
		r.arrived = false
	r.user["sim.final_yaw"] = final_yaw
	r.anchor_moving = r.path_i < r.path.size()


## A MOVE with waypoints painted by the player (path brush, flank route): the command UI
## stores r.user["ui.vias"] = [{"pos": order destination, "pts": PackedVector3Array}].
## The entry whose pos is this order's destination is consumed; the anchor follows the
## waypoints (nav-pathed leg by leg, so walls and deep water are still avoided).
func _march_via(r: Troop) -> void:
	var vias: Array = r.user["ui.vias"]
	var pts := PackedVector3Array()
	for i in vias.size():
		var e: Dictionary = vias[i]
		if (e.pos as Vector3).is_equal_approx(r.order_pos):
			pts = e.pts
			vias.remove_at(i)
			break
	if vias.is_empty():
		r.user.erase("ui.vias")
	if pts.is_empty():
		return
	var path := PackedVector3Array([r.anchor])
	var from := r.anchor
	pts.append(r.order_pos)
	for p in pts:
		var leg: PackedVector3Array = Game.nav.find_path(from, p, r.faction) if Game.nav else PackedVector3Array()
		if leg.size() < 2:
			leg = PackedVector3Array([from, p])
		for j in range(1, leg.size()):
			path.append(leg[j])
		from = p
	r.path = path
	r.path_i = 1
	r.path_goal = r.order_pos
	r.arrived = false
	r.anchor_moving = true


func _hold(r: Troop) -> void:
	r.anchor_moving = false
	r.path = PackedVector3Array()
	r.path_i = 0
	r.path_goal = Vector3.INF
	r.cvel = Vector3.ZERO


func _advance_anchor(r: Troop, dt: float) -> void:
	var cav := r.is_cav
	var wheel := (WHEEL_CAV if cav else WHEEL_INF) * (1.6 if r.alive.size() < 12 else 1.0)
	if not r.anchor_moving or r.path_i >= r.path.size():
		if r.anchor_moving:
			r.anchor_moving = false
			r.arrived = true
		r.cvel = Vector3.ZERO
		var fy: float = r.user.get("sim.final_yaw", r.ayaw)
		var dy := wrapf(fy - r.ayaw, -PI, PI)
		if absf(dy) > 0.001:
			if absf(dy) > 2.4 and r.mode == Troop.R_FORM:
				r.ayaw = fy   # about face: men re-form on the new front
			else:
				r.ayaw += clampf(dy, -wheel * dt, wheel * dt)
			r.basis = Basis(Vector3.UP, r.ayaw)
		return
	var wp := r.path[r.path_i]
	var tx := wp.x - r.anchor.x
	var tz := wp.z - r.anchor.z
	var d := sqrt(tx * tx + tz * tz)
	if d < 0.05:
		r.path_i += 1
		return
	var want := atan2(tx, tz)
	var dy := wrapf(want - r.ayaw, -PI, PI)
	if absf(dy) > 2.0 and r.mode == Troop.R_FORM:
		r.ayaw = want
		dy = 0.0
	else:
		r.ayaw += clampf(dy, -wheel * 1.5 * dt, wheel * 1.5 * dt)
	r.basis = Basis(Vector3.UP, r.ayaw)
	var spd := r.speed
	if absf(dy) > 0.5 and d > 3.0 and not cav:
		spd *= 0.35
	if r.avg_err > 3.5:
		spd *= 0.55
	if r.avg_err > 7.0:
		spd *= 0.2
	var g: float = sim.grid.ground(r.anchor.x, r.anchor.z)
	if g < 0.98:
		spd *= g * (0.55 + 0.45 * g) if cav else g
	r.user["sim.ground"] = g
	var stp := spd * dt
	if stp >= d:
		r.anchor = Vector3(wp.x, r.anchor.y, wp.z)
		r.path_i += 1
	else:
		r.anchor.x += tx / d * stp
		r.anchor.z += tz / d * stp
	r.cvel = Vector3(tx / d * spd, 0.0, tz / d * spd)
	r.anchor.y = sim.grid.height(r.anchor.x, r.anchor.z)


# =============================================================================
# Proximity (2.5 Hz): enemy regiments near each regiment
# =============================================================================
func _update_proximity() -> void:
	var regs: Array[Regiment] = sim.regiments
	var n := regs.size()
	for r: Troop in regs:
		r.foes.clear()
		r.foe_d = INF
	for a in n:
		var ra: Troop = regs[a]
		if ra.alive.is_empty() and ra.siege_engine == null:
			continue
		for b in range(a + 1, n):
			var rb: Troop = regs[b]
			if ra.faction == rb.faction or ra.faction < 0 or rb.faction < 0:
				continue
			if rb.alive.is_empty() and rb.siege_engine == null:
				continue
			var dx := ra.center.x - rb.center.x
			var dz := ra.center.z - rb.center.z
			var d := sqrt(dx * dx + dz * dz) - ra.radius - rb.radius
			if d < 90.0:
				ra.foes.append(rb)
				rb.foes.append(ra)
				ra.foe_d = minf(ra.foe_d, d)
				rb.foe_d = minf(rb.foe_d, d)
	for r: Troop in regs:
		if r.foes.size() > 1:
			var c := r.center
			r.foes.sort_custom(func(x: Troop, y: Troop) -> bool: return c.distance_squared_to(x.center) < c.distance_squared_to(y.center))
		r.near_enemy = r.foe_d < 14.0


func edge_dist(a: Troop, b: Regiment) -> float:
	var tb := b as Troop
	var rb := tb.radius if tb else 8.0
	return a.center.distance_to(b.center) - a.radius - rb


# =============================================================================
# Per-regiment tick
# =============================================================================
func _tick(r: Troop, now: float) -> void:
	var last: float = r.user.get("sim.tick", now - 0.1)
	var dt := clampf(now - last, 0.0, 0.5)
	r.user["sim.tick"] = now
	_update_live(r, dt)
	if r.siege_engine:
		return   # sim/siege.gd drives crews
	if r.alive.is_empty():
		return
	if r.slots_dirty:
		rebuild_slots(r)
	if r.routing:
		_tick_rout(r, now)
		return
	if r.mode == Troop.R_ROUT:
		r.mode = Troop.R_FORM
	if r.is_skirm and r.is_ranged and _has_ammo(r) and r.stance == Regiment.Stance.SKIRMISH:
		if _tick_skirmish(r, now):
			_ranged_fire(r, now)
			return
	_tick_order(r, now)
	if r.is_ranged and r.mode != Troop.R_MELEE and r.mode != Troop.R_CHARGE:
		_ranged_fire(r, now)
	if r.is_spear:
		_update_brace(r, now)


func _update_live(r: Troop, dt: float) -> void:
	var n := 0
	var cx := 0.0
	var cz := 0.0
	var cy := 0.0
	var fighting := 0
	var ammo := 0
	var minspd := 99.0
	var errs: PackedFloat32Array = sim._err
	var err_acc := 0.0
	var err_n := 0
	var i := r.alive.size() - 1
	while i >= 0:
		var s: Unit = r.alive[i]
		if not s.alive:
			r.alive.remove_at(i)
			r.slots_dirty = true
			i -= 1
			continue
		var md := s.mode
		if md != Unit.M_HIDDEN:
			var sp: Vector3 = s.pos
			cx += sp.x
			cy += sp.y
			cz += sp.z
			n += 1
		if md == Unit.M_FIGHT or md == Unit.M_BUILDING:
			fighting += 1
		elif md == Unit.M_FORM and s.idx >= 0:
			err_acc += errs[s.idx]
			err_n += 1
		ammo += s.ammo
		minspd = minf(minspd, s.speed_run if r.run else s.speed_walk)
		i -= 1
	if n > 0:
		var c := Vector3(cx / n, cy / n, cz / n)
		r.center = c
	elif r.siege_engine:
		r.center = r.siege_engine.pos
	r.facing = r.ayaw
	r.engaged = fighting > 0 or r.mode == Troop.R_MELEE and r.foe_d < 6.0
	if r.engaged:
		r.melee_t += dt
	else:
		r.melee_t = maxf(0.0, r.melee_t - dt * 2.0)
	r.user["sim.ammo"] = ammo
	r.user["sim.fighting"] = fighting
	var ranks := ceilf(float(maxi(1, r.slot_map.size())) / maxi(1, r.files_eff))
	r.width = maxi(1, r.files_eff) * r.spacing * (1.7 if r.loose else 1.0)
	r.depth = maxf(1.0, ranks * r.rank_spacing * (1.4 if r.loose else 1.0))
	r.radius = sqrt(r.width * r.width * 0.25 + r.depth * r.depth * 0.25) + 1.0
	if err_n > 0:
		r.avg_err = err_acc / err_n
	if r.mode == Troop.R_MELEE:
		r.avg_err = 0.0
	# march speed: slowest man, fatigue
	var base := r.runv if (r.run and r.is_cav) else (minspd if minspd < 99.0 else r.walk)
	if r.is_cav and not r.run:
		base = r.walk * (1.6 if r.quick else 1.0)
	elif r.quick and not r.run:
		base = minf(base * 1.55, r.runv * 0.75)
	r.speed = base * (1.0 - 0.25 * r.fatigue)
	# fatigue
	var moving := r.anchor_moving
	var df := -0.012
	if fighting > 0:
		df = 0.006 * clampf(float(fighting) / maxf(1.0, r.alive.size()) * 2.0, 0.3, 1.0)
	elif moving and r.run:
		df = 0.006 if r.is_cav else 0.009
	elif moving:
		df = 0.0025 if r.quick else 0.0008
	if moving:
		# slogging through mud or water tires men (and horses) quickly
		var g: float = r.user.get("sim.ground", 1.0)
		if g < 0.8:   # mud and wading only; sand (0.85) just slows the march
			df += (1.0 - g) * (0.012 if r.is_cav else 0.008)
	if df > 0.0:
		df *= r.tire   # units round 4: weight class endurance (Defs "stamina")
	r.fatigue = clampf(r.fatigue + df * dt, 0.0, 1.0)
	# decay morale inputs
	r.recent_loss *= exp(-dt / 12.0)
	r.flank_hits *= exp(-dt / 6.0)
	r.shock *= exp(-dt / 4.0)


func _has_ammo(r: Troop) -> bool:
	return int(r.user.get("sim.ammo", 1)) > 0


func _target_ok(t: Regiment) -> bool:
	if t == null:
		return false
	var tt := t as Troop
	if tt == null:
		return false
	if not (t in sim.regiments):
		return false
	return tt.alive.size() > 0 or (t.siege_engine != null and t.siege_engine.alive)


func _tick_order(r: Troop, now: float) -> void:
	var o := r.order
	var tgt: Troop = r.order_regiment
	if (o == Regiment.Order.ATTACK or o == Regiment.Order.CHARGE or o == Regiment.Order.FIRE_AT or o == Regiment.Order.FOLLOW) \
			and r.order_building == null and not _target_ok(tgt):
		_order_done(r)
		o = r.order
		tgt = r.order_regiment
	if r.order_building and not r.order_building.alive:
		_order_done(r)
		o = r.order
		tgt = r.order_regiment
	match o:
		Regiment.Order.NONE, Regiment.Order.HOLD:
			_do_hold(r, now)
		Regiment.Order.MOVE:
			_do_move(r, now)
		Regiment.Order.ATTACK, Regiment.Order.CHARGE:
			if r.order_building:
				_do_assault(r, r.order_building, now)
			elif tgt:
				_do_attack(r, tgt, now)
		Regiment.Order.FIRE_AT:
			if r.order_building:
				_do_assault(r, r.order_building, now)
			elif tgt:
				_do_attack(r, tgt, now)
		Regiment.Order.ASSAULT:
			if r.order_building:
				_do_assault(r, r.order_building, now)
			else:
				_do_hold(r, now)
		Regiment.Order.FOLLOW:
			_do_follow(r, tgt, now)
		Regiment.Order.GARRISON:
			_do_garrison(r, now)


func _order_done(r: Troop) -> void:
	if not r.next_order():
		r.order = Regiment.Order.NONE
		r.order_pos = r.anchor
		r.order_yaw = r.ayaw
		r.order_regiment = null
		r.order_building = null
	on_new_order(r)


# ----------------------------------------------------------------------------- hold
func _do_hold(r: Troop, now: float) -> void:
	if r.mode == Troop.R_MELEE or r.mode == Troop.R_CHARGE:
		if _continue_melee(r, now):
			return
	if r.mode == Troop.R_ASSAULT:
		r.mode = Troop.R_FORM
	if r.anchor_moving and r.order == Regiment.Order.NONE and r.order_pos.distance_to(r.anchor) > 1.0:
		_march_to(r, r.order_pos, r.order_yaw)
	elif not r.anchor_moving:
		r.user["sim.final_yaw"] = r.order_yaw if r.order != Regiment.Order.NONE else r.user.get("sim.final_yaw", r.ayaw)
	# aggressive stance: engage enemies that come close
	if r.order == Regiment.Order.NONE and r.stance == Regiment.Stance.AGGRESSIVE and r.foes.size() > 0 \
			and r.role_s != &"support" and not (r.is_ranged and _has_ammo(r)):
		var f: Troop = r.foes[0]
		var d := edge_dist(r, f)
		var reach := 14.0 if r.is_cav else 9.0
		if d < reach and not f.routing:
			_engage(r, f, now)
			return
	if r.mode != Troop.R_FIRE:
		r.mode = Troop.R_FORM


# ----------------------------------------------------------------------------- move
func _do_move(r: Troop, now: float) -> void:
	if r.mode == Troop.R_MELEE or r.mode == Troop.R_CHARGE:
		r.mode = Troop.R_FORM
	if r.mode != Troop.R_FIRE:
		r.mode = Troop.R_FORM
	if r.path_goal == Vector3.INF and r.user.has("ui.vias"):
		_march_via(r)
	_march_to(r, r.order_pos, r.order_yaw, 2.0)
	if r.arrived or (not r.anchor_moving and r.path_i >= r.path.size()):
		var fy: float = r.order_yaw
		if absf(wrapf(fy - r.ayaw, -PI, PI)) < 0.15 or r.avg_err < 2.5:
			var pos := r.order_pos
			var yaw := r.order_yaw
			if not r.next_order():
				r.order = Regiment.Order.NONE
				r.order_pos = pos
				r.order_yaw = yaw
				r.user["sim.final_yaw"] = yaw
			on_new_order(r)
			if r.order == Regiment.Order.NONE:
				r.anchor_moving = false


# ----------------------------------------------------------------------------- attack
func _do_attack(r: Troop, tgt: Troop, now: float) -> void:
	var d := edge_dist(r, tgt)
	var dir := tgt.center - r.center
	dir.y = 0.0
	var dl := dir.length()
	dir = dir / dl if dl > 0.01 else Vector3(sin(r.ayaw), 0, cos(r.ayaw))
	# missile troops shoot instead of closing (unless out of arrows or ordered to charge)
	if r.is_ranged and _has_ammo(r) and r.order != Regiment.Order.CHARGE and (r.order == Regiment.Order.FIRE_AT or not r.is_cav or r.is_skirm):
		var rng := r.mrange * 0.9
		var dc := r.center.distance_to(tgt.center)
		if dc > rng:
			var dest := tgt.center - dir * (rng * 0.92)
			_march_to(r, dest, atan2(dir.x, dir.z), 10.0)
			if r.mode != Troop.R_FIRE or not r.is_cav:
				r.mode = Troop.R_FORM
		else:
			if r.anchor_moving and not r.is_cav:
				_hold(r)
			r.user["sim.final_yaw"] = atan2(dir.x, dir.z)
			r.fire_target = tgt
			r.mode = Troop.R_FIRE
		return
	if r.mode == Troop.R_MELEE or r.mode == Troop.R_CHARGE:
		if r.target_reg != tgt and r.mode == Troop.R_MELEE and d < 6.0:
			r.target_reg = tgt
		_continue_melee(r, now)
		return
	if r.is_cav:
		if d < 75.0 and now - r.charge_started > 12.0 and not (tgt.is_spear and tgt.braced and _frontal(tgt, r) and r.ai_goal != &""):
			_start_charge(r, tgt, now)
			return
		if d < 8.0:
			_engage(r, tgt, now)
			return
		var dest := tgt.center - dir * (tgt.depth * 0.5 + 2.0)
		_march_to(r, dest, atan2(dir.x, dir.z), 8.0)
		r.mode = Troop.R_FORM
		return
	# infantry: march in formation, run the last 35 m, crash into melee
	if d < 7.0:
		_engage(r, tgt, now)
		return
	var front := tgt.center - dir * (tgt.depth * 0.5 + 1.0)
	_march_to(r, front, atan2(dir.x, dir.z), 6.0 if d < 60.0 else 15.0)
	r.mode = Troop.R_FORM
	if d < 35.0:
		r.run = true


func _frontal(tgt: Troop, from: Troop) -> bool:
	var to := from.center - tgt.center
	var f := Vector3(sin(tgt.ayaw), 0, cos(tgt.ayaw))
	return to.normalized().dot(f) > 0.35


func _engage(r: Troop, tgt: Troop, now: float) -> void:
	if r.mode != Troop.R_MELEE:
		r.melee_t = 0.0
		# running into contact gives the charge bonus to the first blows
		if r.cvel.length() > 2.0 or r.run:
			for s: Unit in r.alive:
				if s.rank <= 1:
					s.charge_t = now
	r.mode = Troop.R_MELEE
	r.target_reg = tgt
	r.engaged_t = now
	_hold(r)


func _continue_melee(r: Troop, now: float) -> bool:
	## Keep the melee going: retarget, keep the contact line. Returns false when over.
	var tgt: Troop = r.target_reg
	if r.mode == Troop.R_CHARGE:
		var charging := 0
		for s: Unit in r.alive:
			if s.mode == Unit.M_CHARGE:
				charging += 1
		if charging > 0 and now - r.charge_started < 7.0:
			return true
		r.mode = Troop.R_MELEE
		r.melee_t = 0.0
	if not _target_ok(tgt) or (tgt.routing and not r.is_cav and edge_dist(r, tgt) > 12.0):
		tgt = null
		for f: Troop in r.foes:
			if f.routing and not r.is_cav:
				continue
			if edge_dist(r, f) < 16.0:
				tgt = f
				break
		r.target_reg = tgt
	if tgt == null:
		var fighting: int = r.user.get("sim.fighting", 0)
		if fighting == 0:
			r.mode = Troop.R_FORM
			if r.order == Regiment.Order.NONE or r.order == Regiment.Order.HOLD:
				r.order_pos = r.anchor
			return false
		return true
	# contact line: front centre just short of the enemy's nearest edge
	var dir := tgt.center - r.center
	dir.y = 0.0
	var dl := dir.length()
	if dl > 0.5:
		dir /= dl
		var contact := tgt.center - dir * (tgt.depth * 0.5 + 0.9)
		if r.is_cav:
			contact = tgt.center
		var mv := contact - r.anchor
		mv.y = 0.0
		var ml := mv.length()
		var lim := maxf(0.5, r.walk * 0.25)
		if ml > lim:
			mv = mv / ml * lim
		r.anchor += mv
		r.anchor.y = sim.grid.height(r.anchor.x, r.anchor.z)
		var want := atan2(dir.x, dir.z)
		r.ayaw += clampf(wrapf(want - r.ayaw, -PI, PI), -0.12, 0.12)
		r.basis = Basis(Vector3.UP, r.ayaw)
		r.user["sim.final_yaw"] = r.ayaw
	r.anchor_moving = false
	r.cvel = Vector3.ZERO
	return true


func _start_charge(r: Troop, tgt: Troop, now: float) -> void:
	r.mode = Troop.R_CHARGE
	r.target_reg = tgt
	r.charge_started = now
	r.charge_impacted = false
	r.run = true
	_hold(r)
	var dir := tgt.center - r.center
	dir.y = 0.0
	dir = dir.normalized()
	var n := r.alive.size()
	var m := tgt.alive.size()
	if m == 0 and tgt.siege_engine:
		# charge an abandoned engine: ride at it, crews/engine handled in melee
		_engage(r, tgt, now)
		return
	for i in n:
		var s: Unit = r.alive[i]
		if s.mode == Unit.M_HIDDEN:
			continue
		var t: Soldier = tgt.alive[mini(m - 1, (i * m) / maxi(1, n))]
		sim.start_charge(s, t, t.pos + dir * 25.0)
	if Game.audio:
		Game.audio.play(&"horse_gallop", r.center, 3.0)
		var cul := Game.faction(r.faction).culture if Game.faction(r.faction) else &"crusader"
		Game.audio.play(&"war_cry_crusader" if cul == &"crusader" else &"war_cry_sultanate", r.center)


# ----------------------------------------------------------------------------- assault buildings
func _do_assault(r: Troop, b: Building, now: float) -> void:
	if b == null or not b.alive:
		_order_done(r)
		return
	if r.mode == Troop.R_MELEE:
		if _continue_melee(r, now):
			return
	var cp := b.closest_point(r.center)
	var d := Vector2(cp.x - r.center.x, cp.z - r.center.z).length()
	if r.is_ranged and _has_ammo(r):
		var rng := r.mrange * 0.85
		if d > rng:
			var dir := (cp - r.center).normalized()
			_march_to(r, cp - dir * rng * 0.9, atan2(dir.x, dir.z), 10.0)
			r.mode = Troop.R_FORM
		else:
			_hold(r)
			r.fire_building = b
			r.mode = Troop.R_FIRE
			r.user["sim.final_yaw"] = atan2(cp.x - r.center.x, cp.z - r.center.z)
		return
	if d > 14.0:
		var dir := (cp - r.center)
		dir.y = 0.0
		dir = dir.normalized()
		_march_to(r, cp - dir * 3.0, atan2(dir.x, dir.z), 6.0)
		r.mode = Troop.R_FORM
		return
	_hold(r)
	r.mode = Troop.R_ASSAULT
	for s: Unit in r.alive:
		if s.mode == Unit.M_FORM or (s.mode == Unit.M_BUILDING and s.strike_building != b):
			sim.attack_building(s, b)


# ----------------------------------------------------------------------------- follow / garrison
func _do_follow(r: Troop, tgt: Troop, now: float) -> void:
	if tgt == null:
		_do_hold(r, now)
		return
	if r.mode == Troop.R_MELEE and _continue_melee(r, now):
		return
	var fy := tgt.ayaw
	var fwd := Vector3(sin(fy), 0, cos(fy))
	var dest := tgt.center - fwd * ((tgt.depth * 0.5) + r.depth * 0.2 + 6.0)
	if tgt.siege_engine:
		dest = tgt.siege_engine.pos - Vector3(sin(tgt.siege_engine.yaw), 0, cos(tgt.siege_engine.yaw)) * 9.0
		fy = tgt.siege_engine.yaw
	if dest.distance_to(r.anchor) > 4.0:
		r.run = tgt.run
		_march_to(r, dest, fy, 5.0)
	r.mode = Troop.R_FORM


func _do_garrison(r: Troop, now: float) -> void:
	var b := r.order_building
	if b == null or not b.alive:
		_order_done(r)
		return
	var cp := b.closest_point(r.center)
	if cp.distance_to(r.center) > 6.0 + r.depth:
		var dir := (cp - r.center).normalized()
		_march_to(r, cp - dir * 1.5, atan2(dir.x, dir.z), 4.0)
		return
	for s: Unit in r.alive:
		if s.mode != Unit.M_HIDDEN:
			s.mode = Unit.M_HIDDEN
			s.visible = false
			sim.freeze(s)
			s.state = Soldier.State.GARRISON
			s.pos = b.pos
			if not b.garrison.has(s):
				b.garrison.append(s)
	r.order = Regiment.Order.NONE
	r.user["sim.garrison"] = b


func ungarrison(r: Troop) -> void:
	var b: Building = r.user.get("sim.garrison", null)
	r.user.erase("sim.garrison")
	for s: Unit in r.alive:
		if s.mode == Unit.M_HIDDEN:
			s.mode = Unit.M_FORM
			s.visible = true
			s.state = Soldier.State.IDLE
			if b:
				b.garrison.erase(s)
				var out := b.pos + b.basis() * Vector3(0, 0, b.size.y * 0.5 + 2.0)
				s.pos = sim._ground(out + Vector3(randf_range(-3, 3), 0, randf_range(0, 3)))
	r.anchor = r.center


# ----------------------------------------------------------------------------- ranged
func _ranged_fire(r: Troop, now: float) -> void:
	if not _has_ammo(r):
		if r.mode == Troop.R_FIRE:
			r.mode = Troop.R_FORM
		return
	var ordered := r.order == Regiment.Order.FIRE_AT or r.order == Regiment.Order.ATTACK
	if not r.fire_at_will and not ordered:
		if r.mode == Troop.R_FIRE:
			r.mode = Troop.R_FORM
		return
	var moving_shot := r.is_cav and not r.marc
	if r.anchor_moving and not moving_shot:
		return
	var tgt: Troop = null
	var b: Building = r.fire_building
	if ordered and r.order_regiment and _target_ok(r.order_regiment):
		var ot: Troop = r.order_regiment
		if r.center.distance_to(ot.center) <= r.mrange:
			tgt = ot
	if tgt == null and b == null and (r.fire_at_will or ordered):
		tgt = _pick_missile_target(r)
		if tgt == null and r.order_building == null:
			b = _pick_building_target(r)
	if tgt == null and b == null:
		if r.mode == Troop.R_FIRE:
			r.mode = Troop.R_FORM
		r.fire_target = null
		return
	if r.mode != Troop.R_SKIRMISH:
		r.mode = Troop.R_FIRE
	r.fire_target = tgt
	if b:
		r.fire_building = b
	if now < r.volley_t:
		return
	var count := 0
	var targets: Array[Soldier] = []
	if tgt:
		targets = tgt.alive
	var engine: SiegeEngine = null
	if tgt and targets.is_empty() and tgt.siege_engine and tgt.siege_engine.alive:
		engine = tgt.siege_engine
	var volley := not moving_shot
	for s: Unit in r.alive:
		if s.ammo <= 0 or s.mode != Unit.M_FORM:
			continue
		var delay := randf_range(0.0, 0.7) if volley else randf_range(0.0, r.mreload * 0.9)
		var t: Soldier = null
		if targets.size() > 0:
			t = targets[randi() % targets.size()]
			var tu := t as Unit
			if tu and tu.mode == Unit.M_HIDDEN:
				t = null
		var ok: bool = sim.schedule_shot(s, delay, t, b if t == null and engine == null else null, engine)
		if ok:
			count += 1
	r.volley_t = now + r.mreload * randf_range(0.95, 1.15) + (0.0 if moving_shot else 0.6)
	if count > 0:
		var to := tgt.center if tgt else (b.pos if b else r.center)
		var kind: StringName = r.def().get("missile", {}).get("kind", &"arrow")
		Game.missile_fired.emit(kind, r.center, to, r.faction, count)


func _pick_missile_target(r: Troop) -> Troop:
	var best: Troop = null
	var bs := INF
	var rng2 := r.mrange * r.mrange
	for o: Troop in sim.regiments:
		if not Game.enemies(o.faction, r.faction):
			continue
		if o.alive.is_empty() and o.siege_engine == null:
			continue
		var d2 := r.center.distance_squared_to(o.center)
		if d2 > rng2:
			continue
		var sc := d2
		if o.engaged:
			sc *= 3.0 if r.marc else 6.0     # avoid shooting into a melee with friends
		if o.routing:
			sc *= 4.0
		if o.is_cav:
			sc *= 0.8
		if o.alive.is_empty():
			sc *= 2.0
		if sc < bs:
			bs = sc
			best = o
	return best


func _pick_building_target(r: Troop) -> Building:
	if Game.economy == null:
		return null
	if r.ai_goal == &"" and r.order != Regiment.Order.ATTACK:
		return null
	var best: Building = null
	var bd := r.mrange * r.mrange * 0.8
	for b: Building in Game.economy.buildings:
		if not b.alive or not Game.enemies(b.faction, r.faction):
			continue
		var d2 := r.center.distance_squared_to(b.pos)
		if d2 < bd:
			bd = d2
			best = b
	return best


# ----------------------------------------------------------------------------- skirmish
func _tick_skirmish(r: Troop, now: float) -> bool:
	## Horse archers keep their distance, circle and flee from melee. Returns true when
	## the skirmish logic owns the regiment this tick.
	var threat: Troop = null
	var td := INF
	for f: Troop in r.foes:
		if f.routing:
			continue
		var d := edge_dist(r, f)
		var dangerous := not f.is_ranged or f.is_cav
		if dangerous and d < td:
			td = d
			threat = f
	var panic := 22.0 if not (threat and threat.is_cav) else 40.0
	if threat and td < panic:
		var away := r.center - threat.center
		away.y = 0.0
		away = away.normalized() if away.length() > 0.1 else -Vector3(sin(r.ayaw), 0, cos(r.ayaw))
		var tang := Vector3(-away.z, 0, away.x)
		if (r.id % 2) == 0:
			tang = -tang
		var dest := r.center + (away * 0.8 + tang * 0.6).normalized() * 70.0
		dest = Game.terrain.clamp_to_map(dest, 30.0)
		r.run = true
		_march_to(r, dest, atan2(away.x, away.z), 25.0)
		r.mode = Troop.R_SKIRMISH
		for s: Unit in r.alive:
			if s.mode == Unit.M_FIGHT:
				sim._set_target(s, null)
				s.mode = Unit.M_FORM
		return true
	var tgt: Troop = r.order_regiment if _target_ok(r.order_regiment) else null
	if tgt and (r.order == Regiment.Order.ATTACK or r.order == Regiment.Order.FIRE_AT):
		var dc := r.center.distance_to(tgt.center)
		var dir := (tgt.center - r.center)
		dir.y = 0.0
		dir = dir.normalized()
		if dc > r.mrange * 0.85:
			r.run = true
			_march_to(r, tgt.center - dir * r.mrange * 0.7, atan2(dir.x, dir.z), 20.0)
		elif dc < r.mrange * 0.45:
			_march_to(r, tgt.center - dir * r.mrange * 0.7, atan2(dir.x, dir.z), 15.0)
		else:
			# circle the target (cantabrian ride)
			var ang := atan2(r.center.x - tgt.center.x, r.center.z - tgt.center.z) + (0.35 if r.id % 2 == 0 else -0.35)
			var dest := tgt.center + Vector3(sin(ang), 0, cos(ang)) * dc
			if not r.anchor_moving or r.path_goal.distance_to(dest) > 25.0:
				r.run = false
				_march_to(r, dest, atan2(dir.x, dir.z), 20.0)
		r.mode = Troop.R_SKIRMISH
		return true
	if r.mode == Troop.R_SKIRMISH and (r.order == Regiment.Order.NONE or r.order == Regiment.Order.HOLD):
		if r.arrived or not r.anchor_moving:
			r.mode = Troop.R_FORM
			r.order_pos = r.anchor
			r.order_yaw = r.ayaw
	return r.mode == Troop.R_SKIRMISH


# ----------------------------------------------------------------------------- brace
func _update_brace(r: Troop, now: float) -> void:
	var want := false
	if r.mode == Troop.R_FORM and not r.anchor_moving and not r.routing:
		var fw := Vector3(sin(r.ayaw), 0, cos(r.ayaw))
		for f: Troop in r.foes:
			if not f.is_cav or f.routing:
				continue
			var to := f.center - r.center
			to.y = 0.0
			var d := to.length()
			if d > 85.0:
				continue
			if to.normalized().dot(fw) < 0.3:
				continue
			var closing := -f.cvel.dot(to / maxf(0.1, d)) > 1.0 or f.mode == Troop.R_CHARGE or d < 30.0
			if closing:
				want = true
				break
	if want == r.braced:
		return
	r.braced = want
	for s: Unit in r.alive:
		s.braced = want and s.rank <= 2
		if not want and s.anim == &"Brace":
			s.play(&"Idle")


# ----------------------------------------------------------------------------- rout
func flee_point(r: Troop, s: Unit) -> Vector3:
	var home := r.ai_home
	var f := Game.faction(r.faction)
	if f:
		home = f.start_pos
	var threat := Vector3.INF
	if r.foes.size() > 0:
		threat = (r.foes[0] as Troop).center
	var dir := home - r.center
	dir.y = 0.0
	if threat != Vector3.INF:
		var away := r.center - threat
		away.y = 0.0
		dir = dir.normalized() * 0.6 + away.normalized() * 0.4
	dir = dir.normalized() if dir.length() > 0.01 else Vector3.BACK
	var dist := 160.0 if not r.shattered else 700.0
	var p := r.center + dir * dist + Vector3(randf_range(-15, 15), 0, randf_range(-15, 15))
	if s:
		p += Vector3(s.slot.x, 0, 0)
	return Game.terrain.clamp_to_map(p, 12.0) if Game.terrain else p


func _tick_rout(r: Troop, now: float) -> void:
	r.mode = Troop.R_ROUT
	r.anchor = r.center
	r.anchor_moving = false
	var far := true
	for f: Troop in r.foes:
		if edge_dist(r, f) < 25.0:
			far = false
			break
	for s: Unit in r.alive:
		if s.mode != Unit.M_FLEE and s.mode != Unit.M_HIDDEN:
			sim._set_target(s, null)
			sim.end_charge(s)
			s.mode = Unit.M_FLEE
			s.flee_to = flee_point(r, s)
		elif s.mode == Unit.M_FLEE and Vector2(s.flee_to.x - s.pos.x, s.flee_to.z - s.pos.z).length() < 8.0:
			if r.shattered and far and now - r.rout_t > 8.0:
				# off the field for good
				var st: Dictionary = sim.stats.get(r.faction, {})
				st["fled"] = st.get("fled", 0) + 1
				sim.remove_soldier(s)
			else:
				s.flee_to = flee_point(r, s)
	if r.alive.is_empty() and r in sim.regiments:
		r.fled = true
		sim._destroy_regiment(r)


func rally(r: Troop) -> void:
	r.routing = false
	r.mode = Troop.R_FORM
	r.anchor = r.center
	r.order = Regiment.Order.NONE
	r.order_pos = r.center
	var f := Game.faction(r.faction)
	var yaw := r.ayaw
	if r.foes.size() > 0:
		var t := (r.foes[0] as Troop).center - r.center
		yaw = atan2(t.x, t.z)
	elif f:
		yaw = f.start_yaw
	r.ayaw = yaw
	r.order_yaw = yaw
	r.basis = Basis(Vector3.UP, yaw)
	r.user["sim.final_yaw"] = yaw
	r.slots_dirty = true
	for s: Unit in r.alive:
		if s.mode == Unit.M_FLEE:
			s.mode = Unit.M_FORM
