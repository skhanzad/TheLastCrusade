extends RefCounted
## Morale per regiment (2 Hz): casualties (total and recent rate), flank/rear blows,
## charges received, generals (alive & near / fallen), hero and building auras, fatigue,
## local odds, horse fear of camels, winning/losing nearby. Waver -> rout (flee home,
## can be cut down) -> rally if not shattered. Healers and healing buildings (1 Hz).

const Unit = preload("res://sim/unit.gd")
const Troop = preload("res://sim/troop.gd")

const ROUT_AT := 0.15
const RALLY_AT := 0.42

var sim
var _t := 0.0
var _heal_t := 0.0
var _general_dead := {}        ## faction -> time the general fell


func _init(s) -> void:
	sim = s
	Game.regiment_destroyed.connect(_on_destroyed)


func _on_destroyed(r: Regiment) -> void:
	var t := r as Troop
	if t and t.is_general and not t.fled:
		_general_dead[r.faction] = Game.time
		Game.say("%s has fallen!" % r.name, r.faction, r.center, &"general_dead")
		# army-wide shock
		for o: Troop in sim.regiments:
			if o.faction == r.faction:
				o.shock = minf(0.6, o.shock + 0.25)


func step(dt: float, now: float) -> void:
	_t += dt
	_heal_t += dt
	sim._process_burning(dt)
	if _heal_t >= 1.0:
		_heal(_heal_t)
		_heal_t = 0.0
	if _t < 0.5:
		return
	var tick := _t
	_t = 0.0
	var regs: Array[Regiment] = sim.regiments
	# collect auras (heroes/generals) once
	var auras := []
	for r: Troop in regs:
		var a: Dictionary = r.def().get("aura", {})
		if not a.is_empty() and r.alive.size() > 0 and not r.routing:
			auras.append([r.faction, r.center, float(a.get("radius", 40.0)), float(a.get("morale", 0.1)), r.is_general])
	if Game.economy:
		for b: Building in Game.economy.buildings:
			if b.alive and b.complete:
				var ba: Dictionary = b.def().get("aura", {})
				if not ba.is_empty():
					auras.append([b.faction, b.pos, float(ba.get("radius", 60.0)), float(ba.get("morale", 0.1)), false])
	var camels := []
	for r: Troop in regs:
		if r.camel and r.alive.size() > 0:
			camels.append(r)
	for r: Troop in regs:
		if r.alive.is_empty() or r.is_siege and r.siege_engine:
			continue
		_update(r, tick, now, auras, camels)


func _update(r: Troop, dt: float, now: float, auras: Array, camels: Array) -> void:
	var disc := clampf(r.discipline, 0.5, 1.8)
	var target := 0.78 + 0.12 * (disc - 1.0)
	var strength := r.strength()
	target -= (1.0 - strength) * 0.55
	target -= r.recent_loss * 2.2
	target -= minf(0.35, r.flank_hits * 0.025)
	target -= r.shock
	target -= r.fatigue * 0.18
	# auras / generals
	var best_aura := 0.0
	var gen_near := false
	for a in auras:
		if a[0] != r.faction:
			continue
		var d: float = r.center.distance_to(a[1])
		if d <= a[2]:
			best_aura = maxf(best_aura, a[3])
			if a[4]:
				gen_near = true
	target += best_aura
	if gen_near:
		target += 0.05
	if _general_dead.has(r.faction):
		var since: float = now - _general_dead[r.faction]
		target -= 0.18 if since < 60.0 else 0.08
	# local odds within 40 m
	var friends := float(r.alive.size())
	var foes := 0.0
	var foes_routing := 0
	var near_any := false
	for f: Troop in r.foes:
		var d := r.center.distance_to(f.center)
		if d < 45.0 + f.radius:
			near_any = true
			if f.routing:
				foes_routing += 1
			else:
				foes += f.alive.size() * (2.5 if f.is_cav else 1.0)
	if near_any:
		for o: Troop in sim.regiments:
			if o != r and o.faction == r.faction and not o.routing and o.center.distance_to(r.center) < 45.0 + o.radius:
				friends += o.alive.size() * (2.5 if o.is_cav else 1.0)
		var ratio := foes / maxf(1.0, friends)
		if ratio > 1.3:
			target -= minf(0.25, (ratio - 1.3) * 0.12)
		target += minf(0.12, foes_routing * 0.06)
	# camels terrify horses
	r.user["sim.fear"] = false
	if r.horse:
		for c: Troop in camels:
			if Game.enemies(c.faction, r.faction) and c.center.distance_to(r.center) < 38.0 + c.radius:
				target -= 0.28
				r.user["sim.fear"] = true
				break
	if r.engaged:
		target -= 0.04
	if r.is_hero:
		target += 0.1
	target = clampf(target, 0.0, 1.0)
	# move toward the target: falls fast, recovers slowly; discipline resists
	var rate_down := 0.09 / disc
	var rate_up := 0.03 * disc
	if target < r.morale:
		r.morale = maxf(target, r.morale - rate_down * dt)
	else:
		r.morale = minf(target, r.morale + rate_up * dt)
	# shock from horrific losses (half the unit gone inside a few seconds)
	if r.recent_loss > 0.35 and not r.routing:
		r.morale = minf(r.morale, ROUT_AT - 0.01)
	if not r.routing:
		if r.morale < ROUT_AT:
			_rout(r, now)
	else:
		_routing(r, dt, now, near_any)


func _rout(r: Troop, now: float) -> void:
	r.routing = true
	r.rout_t = now
	r.routs += 1
	r.mode = Troop.R_ROUT
	r.braced = false
	if r.routs >= 2 or r.strength() < 0.3:
		r.shattered = true
	var st: Dictionary = sim.stats.get(r.faction, {})
	st["routs"] = st.get("routs", 0) + 1
	for s: Unit in r.alive:
		sim.end_charge(s)
		s.braced = false
	Game.regiment_routing.emit(r)
	Game.say("%s %s!" % [r.name, "are shattered" if r.shattered else "are routing"], r.faction, r.center, &"rout")


func _routing(r: Troop, dt: float, now: float, enemy_near: bool) -> void:
	if r.shattered:
		return
	if not enemy_near:
		r.morale = minf(1.0, r.morale + 0.04 * dt * r.discipline)
	if now - r.rout_t > 10.0 and r.morale >= RALLY_AT and not enemy_near:
		sim.regs.rally(r)
		r.morale = maxf(r.morale, RALLY_AT)
		var st: Dictionary = sim.stats.get(r.faction, {})
		st["rallies"] = st.get("rallies", 0) + 1
		Game.regiment_rallied.emit(r)
		Game.say("%s rally!" % r.name, r.faction, r.center, &"rally")


func _heal(dt: float) -> void:
	for r: Troop in sim.regiments:
		var h: Dictionary = r.def().get("heal", {})
		if h.is_empty() or r.alive.is_empty() or r.routing:
			continue
		var rate := float(h.get("rate", 1.0)) * dt * clampf(r.strength() * 1.5, 0.3, 1.0)
		var rad := float(h.get("radius", 20.0))
		for s in sim.query(r.center, rad, r.faction):
			if s.hp < s.max_hp and s.hp > 0.0:
				s.hp = minf(s.max_hp, s.hp + rate)
				s.blood = maxf(0.0, s.blood - 0.01 * dt)
	if Game.economy == null:
		return
	for b: Building in Game.economy.buildings:
		if not b.alive or not b.complete:
			continue
		var bh: Dictionary = b.def().get("heal", {})
		if bh.is_empty():
			continue
		var rate2 := float(bh.get("rate", 1.0)) * dt
		for s in sim.query(b.pos, float(bh.get("radius", 30.0)), b.faction):
			if s.hp < s.max_hp:
				s.hp = minf(s.max_hp, s.hp + rate2)
