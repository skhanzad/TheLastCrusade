extends RefCounted
## Strategic AI for one faction in conquest mode (also drives the player's side under
## --autoplay). Thinks in staggered slices (at most one slice per frame):
##   economy  (1.5 s): train workers, allocate them by need, staff construction and repairs
##   build    (2 s):   wish list - houses before the cap, drop-off camps by far resources,
##                    farms when wild food runs out, military buildings by a culture build
##                    order, workshop, temple, towers when threatened (hard+), walls (brutal)
##   train    (2 s):   regiments by culture weights x counters of what it has scouted,
##                    siege engines, general, forge upgrades
##   strategy (2 s):   threat detection and base defence (recalls waves), attack waves
##                    (gather -> march -> engage -> siege -> retreat when beaten)
##   scout    (5 s):   records enemy regiments/walls seen, sends a light horse to look
## Engagements are handed to the sim's tactics via Game.sim.ai_command.

const DIFF := [
	{"name": "easy", "workers": 30, "attack_t": 720.0, "wave_regs": 4.0, "counter": false, "towers": 0, "walls": false,
		"workshop_t": 900.0, "trebs": 1, "keep_wave": 2, "upgrade_t": 1100.0, "guard": 2, "total_war_t": 2400.0},
	{"name": "normal", "workers": 50, "attack_t": 420.0, "wave_regs": 4.0, "counter": true, "towers": 0, "walls": false,
		"workshop_t": 560.0, "trebs": 1, "keep_wave": 2, "upgrade_t": 720.0, "guard": 1, "total_war_t": 1500.0},
	{"name": "hard", "workers": 60, "attack_t": 380.0, "wave_regs": 4.5, "counter": true, "towers": 2, "walls": false,
		"workshop_t": 480.0, "trebs": 2, "keep_wave": 1, "upgrade_t": 600.0, "guard": 1, "total_war_t": 1350.0},
	{"name": "brutal", "workers": 70, "attack_t": 340.0, "wave_regs": 4.5, "counter": true, "towers": 3, "walls": true,
		"workshop_t": 420.0, "trebs": 2, "keep_wave": 1, "upgrade_t": 540.0, "guard": 1, "total_war_t": 1200.0},
]
## Base appetite for each regiment type (scaled by counters and balance).
const WEIGHTS := {
	&"Spearmen": 2.4, &"MenAtArms": 2.4, &"Axemen": 1.8, &"Archers": 2.2, &"Knights": 1.8, &"Sergeants": 1.3,
	&"BaronsHousehold": 0.8, &"DukesLances": 0.7, &"Monks": 0.6, &"Bishop": 0.5,
	&"Pilgrims": 1.2, &"DismountedKnights": 1.0, &"HospitallerSergeants": 1.0, &"MaroniteArchers": 1.2,
	&"Crossbowmen": 1.4, &"ArmenianJavelins": 0.8, &"FrankishKnights": 1.4, &"Hospitallers": 1.0, &"Turcopoles": 1.2,
	&"Ahdath": 2.4, &"Ghilman": 2.4, &"Jandariya": 1.6, &"Bowmen": 2.2, &"Mamluks": 1.8, &"HorseArchers": 2.0,
	&"CamelArchers": 1.2, &"CamelRiders": 1.2, &"EmirsAskar": 0.7, &"Physicians": 0.6, &"Qadi": 0.5, &"Wali": 0.0,
	&"Mutatawwia": 1.2, &"Daylami": 1.4, &"ArabArchers": 1.2, &"GhulamArchers": 1.2, &"SyrianCrossbowmen": 1.0,
	&"Naffatun": 0.8, &"KurdishCavalry": 1.4, &"TawashiLancers": 0.8, &"BedouinLancers": 1.2,
}
## Personalities (picked per AI from the battle seed, or `--ai-style rush|boom|balanced`):
## multipliers on the difficulty table so two AIs rarely play the same game.
const STYLES := {
	&"balanced": {"workers": 1.0, "attack_t": 1.0, "wave_regs": 1.0, "trebs": 0},
	&"rush": {"workers": 0.85, "attack_t": 0.7, "wave_regs": 0.75, "trebs": 0},
	&"boom": {"workers": 1.2, "attack_t": 1.4, "wave_regs": 1.6, "trebs": 1},
}
const MARCH_EVERY := 5.0
const WAVE_RETREAT := 0.35

var eco
var f: Faction
var fid := 0
var diff := 1
var P: Dictionary
var kit := {}
var houses: Array[StringName] = []
var enemy: Faction

var _t := [0.2, 0.6, 1.0, 1.4, 3.0]   # economy, build, train, strategy, scout
var reserve := {}
var staging := Vector3.ZERO
var seen := {}               # enemy regiment id -> type
var enemy_walls := false
var under_attack_t := -1000.0
var threat_pos := Vector3.ZERO
var threat_power := 0.0
var waves: Array = []
var wave_count := 0
var siege_train: Array = []
var last_camp_t := -100.0
var scout_reg: Regiment
var scout_t := 0.0
var scout_pt := Vector3.ZERO
var exhausted := {}          # kind -> time until which it is considered exhausted
var fortified := false
var _home_t := 0.0
var _reinf_t := 0.0
var tac := false
var column := {}                 # flanking siege column (engines + escort) once the war drags on
var _column_n := 0
var _column_t := 0.0
var _last_launch_t := 0.0
var _siege_wait_t0 := -1.0
var style := &"balanced"
var _train_flip := false
var _siege_res := {}
var _siege_res_t := 0.0
var _engine_wait := false
var _column_push := false
var _siege_wait_t := -1.0
var _last_log := ""
var _frac := {}
var _frac_t := -100.0
var _mil_cost := {}
var _mil_cost_t := -100.0
var _last_wish: Array = []
var _spot_fail := {}         # building type -> game time until which spot search is skipped
var _base_r := 80.0


func _init(e, faction: Faction) -> void:
	eco = e
	f = faction
	fid = f.id
	diff = clampi(int(eco.difficulty_of.get(fid, 1)), 0, 3)
	P = (DIFF[diff] as Dictionary).duplicate()
	_pick_style()
	_resolve_kit()
	for o in Game.factions:
		if o.id != fid:
			enemy = o
			break
	var to_enemy := _enemy_dir()
	staging = Game.terrain.ground(f.start_pos + to_enemy * 70.0)
	# the real sim has a per-regiment tactical layer (sim/tactics.gd) behind ai_command:
	# waves then hand it "attack towards here" goals instead of raw move orders
	tac = Game.sim != null and Game.sim.get("tactics") != null
	for i in _t.size():
		_t[i] += randf() * 0.5 + 0.13 * fid


func _pick_style() -> void:
	var forced: String = Game.arg("ai-style", "")
	if STYLES.has(StringName(forced)):
		style = StringName(forced)
	else:
		# one roll per battle, offset by faction: rival AIs always play different styles
		var rng := RandomNumberGenerator.new()
		rng.seed = int(Game.setup.seed if Game.setup else 1187) * 31 + 7
		style = [&"balanced", &"rush", &"boom"][(rng.randi() + fid) % 3]
	var m: Dictionary = STYLES[style]
	P.workers = int(round(float(P.workers) * float(m.workers)))
	P.attack_t = float(P.attack_t) * float(m.attack_t)
	P.wave_regs = float(P.wave_regs) * float(m.wave_regs)
	P.trebs = int(P.trebs) + int(m.trebs)


func _resolve_kit() -> void:
	var cd := f.cdef()
	kit[&"keep"] = cd.get("keep", &"")
	kit[&"worker"] = cd.get("worker", &"")
	kit[&"general"] = cd.get("general", &"")
	kit[&"wall"] = cd.get("wall", &"")
	kit[&"tower_kit"] = cd.get("tower", &"")
	kit[&"gate"] = cd.get("gate", &"")
	var hs: Array = []
	for k in Defs.buildings_of(f.culture):
		var d := Defs.building(k)
		var role: StringName = d.get("role", &"")
		var own: bool = d.get("culture", &"any") == f.culture
		match role:
			&"house":
				hs.append(k)
			&"farm", &"barracks", &"range", &"stable", &"workshop", &"wonder":
				if own or not kit.has(role):
					kit[role] = k
			&"temple":
				if d.has("heal"):
					kit[&"temple"] = k
				else:
					kit[&"temple2"] = k
			&"tower":
				if d.has("model"):
					kit[&"tower"] = k
			&"camp":
				var drops: Array = d.get("dropoff", [])
				if &"wood" in drops:
					kit[&"lumber"] = k
				else:
					kit[&"mine"] = k
	hs.sort_custom(func(a, b) -> bool: return int(Defs.building(a).get("pop", 0)) < int(Defs.building(b).get("pop", 0)))
	for h in hs:
		houses.append(h)


func _enemy_dir() -> Vector3:
	var target := enemy.start_pos if enemy else Vector3.ZERO
	var d := target - f.start_pos
	d.y = 0.0
	return d.normalized() if d.length() > 1.0 else Vector3(0, 0, 1)


# ===========================================================================
# Tick
# ===========================================================================
func tick(dt: float) -> void:
	if not f.alive:
		return
	for i in _t.size():
		_t[i] -= dt
	if _t[0] <= 0.0:
		_t[0] = 1.5
		_economy()
	elif _t[1] <= 0.0:
		_t[1] = 2.0
		_build()
	elif _t[2] <= 0.0:
		_t[2] = 2.0
		_train()
	elif _t[3] <= 0.0:
		_t[3] = 2.0
		_strategy()
	elif _t[4] <= 0.0:
		_t[4] = 5.0
		_scout()


func keep_pos() -> Vector3:
	return f.keep.pos if f.keep and f.keep.alive else f.start_pos


# ===========================================================================
# Economy: workers
# ===========================================================================
func _economy() -> void:
	var ws: Array[Soldier] = eco.work.of(fid)
	# --- train workers ---------------------------------------------------
	var queued := 0
	for b: Building in eco.buildings_of(fid):
		for e in b.queue:
			if e.get("unit", &"") == kit[&"worker"]:
				queued += 1
	var target: int = P.workers
	if Game.time < 120.0:
		target = mini(target, 16)
	elif Game.time > 600.0 and float(f.resources.get(&"wood", 0.0)) < 400.0:
		# wood is what armies, houses and engines all burn: grow the woodcutter force mid-game
		target = int(round(float(target) * 1.2))
	if ws.size() + queued < target:
		for b: Building in eco.buildings_of(fid):
			if b.role() == &"keep" and b.complete and b.queue.size() < 2:
				var cost: Dictionary = Defs.unit(kit[&"worker"]).get("cost", {})
				if _affordable(cost, threat_power > 0.0):
					eco.queue_unit(b, kit[&"worker"])
				break
	# --- builders and repairs -----------------------------------------------
	_staff_sites(ws)
	# --- allocation ----------------------------------------------------------
	var c: Dictionary = eco.work.counts(fid)
	var gatherers := 0
	for k in Defs.RESOURCES:
		gatherers += int(c.get(k, 0))
	var avail := gatherers + int(c.get(&"idle", 0))
	var frac := _fractions()
	var want := {}
	for k in Defs.RESOURCES:
		want[k] = frac[k] * avail
	var idle: Array[Soldier] = eco.work.idle_of(fid)
	for s in idle:
		var k := _most_needed(want, c)
		if k == &"":
			break
		if _assign(s, k):
			c[k] = int(c.get(k, 0)) + 1
		else:
			exhausted[k] = Game.time + 30.0
	# rebalance: move at most two workers from the biggest surplus to the biggest deficit
	for _i in 2:
		var need := _most_needed(want, c)
		if need == &"":
			break
		var deficit: float = float(want[need]) - float(c.get(need, 0))
		var surplus_k := &""
		var surplus := 1.5
		for k in Defs.RESOURCES:
			var sp: float = float(c.get(k, 0)) - float(want[k])
			if sp > surplus:
				surplus = sp
				surplus_k = k
		if surplus_k == &"" or deficit < 1.5:
			break
		var mover := _pick_mover(ws, surplus_k)
		if mover == null or not _assign(mover, need):
			break
		c[surplus_k] = int(c[surplus_k]) - 1
		c[need] = int(c.get(need, 0)) + 1


func _fractions() -> Dictionary:
	## Blend of a time-based baseline and what the AI actually wants to buy soon
	## (workers, its wish list, a few regiments of its usual mix, siege engines) minus stock.
	if Game.time - _frac_t < 3.0 and not _frac.is_empty():
		return _frac
	_frac_t = Game.time
	var t := Game.time
	var base := {}
	if t < 200.0:
		base = {&"food": 0.5, &"wood": 0.42, &"gold": 0.04, &"stone": 0.04}
	elif t < 480.0:
		base = {&"food": 0.42, &"wood": 0.38, &"gold": 0.14, &"stone": 0.06}
	else:
		base = {&"food": 0.38, &"wood": 0.34, &"gold": 0.22, &"stone": 0.06}
	var demand := {&"food": 150.0, &"wood": 150.0, &"stone": 40.0, &"gold": 80.0}
	var ws_n: int = eco.work.of(fid).size()
	demand[&"food"] += 50.0 * clampi(int(P.workers) - ws_n, 0, 16)
	for it in _last_wish:
		var cost: Dictionary = Defs.building(it.type).get("cost", {})
		for k in cost:
			demand[k] = float(demand.get(k, 0.0)) + float(cost[k])
	var mc := _military_cost()
	var regs_wanted := 3.0 if t > 240.0 else 1.0
	for k in mc:
		demand[k] = float(demand.get(k, 0.0)) + float(mc[k]) * regs_wanted
	for u in _siege_wanted():
		var cost2: Dictionary = Defs.unit(u).get("cost", {})
		for k in cost2:
			demand[k] = float(demand.get(k, 0.0)) + float(cost2[k])
	var need := {}
	var total := 0.0
	for k in base:
		var n := maxf(0.0, float(demand.get(k, 0.0)) - float(f.resources.get(k, 0.0))) + 60.0
		need[k] = n
		total += n
	var fr := {}
	var sum := 0.0
	for k in base:
		var v: float = 0.45 * float(base[k]) + 0.55 * float(need[k]) / total
		# the resource the build/army reserve is waiting for gets extra hands
		if reserve.has(k) and float(f.resources.get(k, 0.0)) < float(reserve[k]):
			v *= 1.35
		if float(f.resources.get(k, 0.0)) > 1200.0:
			v *= 0.3
		if float(exhausted.get(k, -1.0)) > Game.time:
			v = 0.0
		fr[k] = v
		sum += v
	for k in fr:
		fr[k] = float(fr[k]) / maxf(0.001, sum)
	# never pour workers into a resource that is already banked: the excess goes to food
	# (farms never run out) or stays home
	var excess := 0.0
	for k in fr:
		var stock: float = float(f.resources.get(k, 0.0))
		var cap := 1.0
		if stock > 1600.0:
			cap = 0.0
		elif stock > 900.0:
			cap = 0.04 if k != &"stone" else 0.0
		elif stock > 600.0:
			cap = 0.1 if k != &"stone" else 0.03
		if float(fr[k]) > cap:
			excess += float(fr[k]) - cap
			fr[k] = cap
	if excess > 0.0 and float(exhausted.get(&"food", -1.0)) <= Game.time and float(f.resources.get(&"food", 0.0)) < 2000.0:
		fr[&"food"] = float(fr[&"food"]) + excess
	_frac = fr
	return fr


func _military_cost() -> Dictionary:
	if Game.time - _mil_cost_t < 10.0 and not _mil_cost.is_empty():
		return _mil_cost
	_mil_cost_t = Game.time
	var acc := {}
	var wsum := 0.0
	for b: Building in eco.buildings_of(fid):
		if not b.complete or b.role() in [&"keep", &"workshop"]:
			continue
		for u in b.def().get("trains", []):
			var d := Defs.unit(u)
			if d.get("role", &"") in [&"worker", &"siege"] or d.get("general", false):
				continue
			var w: float = float(WEIGHTS.get(u, 1.0))
			wsum += w
			var cost: Dictionary = d.get("cost", {})
			for k in cost:
				acc[k] = float(acc.get(k, 0.0)) + float(cost[k]) * w
	if wsum <= 0.0:
		_mil_cost = {&"food": 200.0, &"wood": 120.0}
	else:
		for k in acc:
			acc[k] = float(acc[k]) / wsum
		_mil_cost = acc
	return _mil_cost


func _siege_wanted() -> Array[StringName]:
	var out: Array[StringName] = []
	if eco.count_role(&"workshop", fid, true) == 0:
		return out
	for b: Building in eco.buildings_of(fid):
		if b.complete and b.role() == &"workshop":
			for u in b.def().get("trains", []):
				if _siege_weight(u) > 0.0:
					out.append(u)
			break
	return out


func _most_needed(want: Dictionary, c: Dictionary) -> StringName:
	var best := &""
	var bd := -INF
	for k in Defs.RESOURCES:
		if float(exhausted.get(k, -1.0)) > Game.time:
			continue
		var d: float = float(want[k]) - float(c.get(k, 0))
		if d > bd:
			bd = d
			best = k
	return best if bd > -0.5 else &""


func _assign(s: Soldier, kind: StringName) -> bool:
	var anchor := _anchor_for(kind)
	if eco.work.gather_kind(s, kind, anchor, 260.0):
		return true
	# nothing near any drop-off: long trips to the nearest patch (an expansion camp follows)
	return kind != &"food" and eco.work.gather_kind(s, kind, keep_pos(), 700.0)


func _anchor_for(kind: StringName) -> Vector3:
	## Gather near the drop-off of that kind which has the most left around it.
	var best := keep_pos()
	var best_amt := -1.0
	for b: Building in eco.dropoffs.get(fid, []):
		if not b.alive or kind not in b.def().get("dropoff", []):
			continue
		if kind == &"food" and b.role() == &"farm":
			continue
		var amt: float = float(eco.resources_near(b.pos, 45.0).get(kind, 0.0))
		if b.role() == &"camp":
			amt *= 1.5
		if amt > best_amt:
			best_amt = amt
			best = b.pos
	return best


func _pick_mover(ws: Array[Soldier], kind: StringName) -> Soldier:
	for s in ws:
		if eco.work.activity(s) == kind and s.job.get("k") == &"gather" and s.carry_amount < 4.0:
			return s
	for s in ws:
		if eco.work.activity(s) == kind and s.carry_amount < 4.0:
			return s
	return null


func _staff_sites(ws: Array[Soldier]) -> void:
	var repairers := 0
	for b: Building in eco.buildings_of(fid):
		if not eco.needs_work(b):
			continue
		var want := 0
		if not b.complete:
			var cost: Dictionary = b.def().get("cost", {})
			var total := 0.0
			for k in cost:
				total += float(cost[k])
			want = 1 + (1 if total > 260.0 else 0) + (1 if total > 700.0 else 0)
			if b.is_wall():
				want = 1
		else:
			if b.fire > 0.15:
				want = 2
			elif b.hp < b.max_hp * 0.7 and repairers < 4:
				var foe: Soldier = Game.sim.nearest_enemy(b.pos, fid, b.radius() + 30.0)
				if foe == null or foe.role == &"worker":
					want = 2 if b.role() in [&"keep", &"gate", &"tower"] else 1
			repairers += want
		if want <= 0:
			continue
		var have := 0
		for s in b.builders:
			if s.alive and s.job.get("b") == b:
				have += 1
		var n := want - have
		while n > 0:
			var s := _nearest_free_worker(ws, b.pos)
			if s == null:
				break
			eco.work.build(s, b)
			n -= 1


func _nearest_free_worker(ws: Array[Soldier], pos: Vector3) -> Soldier:
	var best: Soldier = null
	var bd := 320.0
	for s in ws:
		var k: StringName = s.job.get("k", &"idle")
		if k in [&"build", &"flee", &"garrison", &"move"]:
			continue
		if k == &"farm" and Game.time > 60.0:
			continue
		var d: float = eco.flat(s.pos, pos)
		if k == &"idle":
			d *= 0.5
		if d < bd:
			bd = d
			best = s
	return best


# ===========================================================================
# Build
# ===========================================================================
func _engine_pending() -> bool:
	## The first engine of the train outranks every building but the ones that keep the economy
	## and the barracks running: a workshop stands, nothing is queued there and no engine lives.
	if Game.time < float(P.workshop_t):
		return false
	var has_ws := false
	for b: Building in eco.buildings_of(fid):
		if b.role() == &"workshop" and b.complete:
			has_ws = true
			for e in b.queue:
				if Defs.unit(e.get("unit", &"")).get("role", &"") == &"siege":
					return false
	if not has_ws:
		return false
	for r in Game.sim.regiments:
		if r.faction == fid and r.siege_engine and r.siege_engine.alive:
			return false
	return true


func _build() -> void:
	reserve = _siege_res.duplicate() if Game.time < _siege_res_t else {}
	var siege_hold: bool = not reserve.is_empty() and _engine_pending()
	var ws_n: int = eco.work.of(fid).size()
	var sites := 0
	for b: Building in eco.buildings_of(fid):
		if not b.complete:
			sites += 1
	var max_sites := clampi(1 + ws_n / 12, 1, 4)
	if sites >= max_sites:
		return
	var wish := _wishlist(ws_n)
	_last_wish = wish
	for it in wish:
		var type: StringName = it.type
		if type == &"":
			continue
		if float(_spot_fail.get(type, -1.0)) > Game.time:
			continue
		var d := Defs.building(type)
		if d.has("limit") and eco.count_of(type, fid) >= int(d.limit):
			continue
		var cost: Dictionary = d.get("cost", {})
		var imp: bool = it.get("important", false)
		if siege_hold and imp:
			# only what keeps men gathering and regiments fitting may jump the engine
			var rl: StringName = d.get("role", &"")
			imp = rl in [&"camp", &"farm"] or (rl == &"house" and f.pop_cap - f.pop < 36)
		if not _affordable(cost, imp):
			if imp:
				var keep_res := reserve
				reserve = cost.duplicate()
				if siege_hold:
					for k in keep_res:
						reserve[k] = maxf(float(reserve.get(k, 0.0)), float(keep_res[k]))
				return
			continue
		var p := _site_for(type, it)
		if p == Vector3.INF:
			_spot_fail[type] = Game.time + (60.0 if d.get("role", &"") == &"camp" else 20.0)
			continue
		if not f.spend(cost):
			continue
		var b: Building = eco.place(type, fid, p, _yaw_for(type, p))
		if b:
			if d.get("role", &"") == &"camp":
				last_camp_t = Game.time
			elif d.get("role", &"") == &"workshop":
				_ev("places %s %d m from the keep" % [type, int(eco.flat(p, keep_pos()))])
			var ws: Array[Soldier] = eco.work.of(fid)
			for i in (2 if float(cost.get(&"wood", 0.0)) + float(cost.get(&"stone", 0.0)) > 250.0 else 1):
				var s := _nearest_free_worker(ws, p)
				if s:
					eco.work.build(s, b)
			return


func _wishlist(ws_n: int) -> Array:
	var t := Game.time
	var items: Array = []
	var mil := 0
	var house_sites := 0
	for b: Building in eco.buildings_of(fid):
		if b.role() in [&"barracks", &"range", &"stable", &"workshop"]:
			mil += 1
		if b.role() == &"house" and not b.complete:
			house_sites += 1
	# --- houses before the cap --------------------------------------------
	var room := f.pop_cap - f.pop
	var margin := 8 + mil * 14 + (10 if t > 600.0 else 0)
	var house_item := {}
	if f.pop_cap < eco.pop_max() and room < margin and house_sites < (1 if ws_n < 25 else 2) and not houses.is_empty():
		var h: StringName = houses[0]
		if houses.size() > 1 and t > 420.0 and f.can_afford(Defs.building(houses[-1]).get("cost", {})):
			h = houses[-1]
		house_item = {"type": h, "where": &"home", "important": true}
	# a house jumps the queue only when the next regiment would not fit
	if not house_item.is_empty() and room < 36:
		items.append(house_item)
		house_item = {}
	# --- camps by far resources ---------------------------------------------
	var camp := _camp_need()
	if not camp.is_empty():
		items.append(camp)
	# --- farms --------------------------------------------------------------
	if _need_farm(ws_n):
		items.append({"type": kit.get(&"farm", &""), "where": &"farm", "important": ws_n > 14})
	# --- military build order -----------------------------------------------
	if ws_n >= 9 or t > 150.0:
		_ensure(items, &"barracks", 1, true)
	if ws_n >= 14 or t > 260.0:
		_ensure(items, &"range", 1, true)
	if t > float(P.workshop_t) or (enemy_walls and t > 400.0):
		_ensure(items, &"workshop", 1, true)
	if ws_n >= 19 and t > 300.0:
		_ensure(items, &"stable", 1, true)
	if ws_n >= 26 and t > 560.0:
		_ensure(items, &"barracks", 2, false)
	if ws_n >= 30 and t > 680.0:
		_ensure(items, &"stable" if f.culture == &"sultanate" else &"range", 2, false)
	if not house_item.is_empty():
		items.append(house_item)
	if t > 760.0:
		_ensure(items, &"temple", 1, false)
	if int(P.towers) > 0 and (t - under_attack_t < 300.0 or t > 900.0):
		_ensure(items, &"tower", int(P.towers), true, &"front")
	# banked stone has no better use than towers covering the approach (wood cost is small)
	var stone_bank: float = float(f.resources.get(&"stone", 0.0))
	if t > 600.0 and stone_bank > 700.0:
		_ensure(items, &"tower", maxi(int(P.towers), mini(3, 1 + int((stone_bank - 700.0) / 400.0))), false, &"front")
	if t > 1300.0 and float(f.resources.get(&"stone", 0.0)) > 700.0:
		_ensure(items, &"wonder", 1, false)
	if f.culture == &"sultanate" and t > 900.0 and houses.size() > 1 and eco.count_of(houses[-1], fid) == 0:
		items.append({"type": houses[-1], "where": &"home", "important": false})
	if P.walls and not fortified and t > 600.0 and t - under_attack_t < 600.0:
		_fortify()
	return items


func _ensure(items: Array, role: StringName, n: int, important: bool, where: StringName = &"home") -> void:
	var type: StringName = kit.get(role, &"")
	if type == &"":
		return
	if eco.count_of(type, fid) < n:
		items.append({"type": type, "where": where, "important": important})


func _camp_need() -> Dictionary:
	## A camp goes next to a *fresh grove / vein* that gatherers actually work (or must
	## move to), never between two groves, and the number of camps is capped by the
	## workers of that kind.
	if Game.time - last_camp_t < 40.0:
		return {}
	var kp := keep_pos()
	var counts: Dictionary = eco.work.counts(fid)
	for kind in [&"wood", &"gold", &"stone"]:
		var type: StringName = kit.get(&"lumber" if kind == &"wood" else &"mine", &"")
		if type == &"":
			continue
		if _camps_for(kind) >= _camp_cap(kind, int(counts.get(kind, 0))):
			continue
		var anchor := _camp_anchor(kind, kp)
		if anchor != Vector3.INF:
			return {"type": type, "where": &"camp", "anchor": anchor, "important": true, "kind": kind}
	return {}


func _camp_cap(kind: StringName, workers: int) -> int:
	if kind == &"wood":
		return clampi(2 + workers / 7, 2, 6)
	return clampi(1 + workers / 6, 1, 4)


func _camps_for(kind: StringName) -> int:
	var n := 0
	for b: Building in eco.buildings_of(fid):
		if b.role() == &"camp" and kind in b.def().get("dropoff", []):
			n += 1
	return n


func _camp_anchor(kind: StringName, kp: Vector3) -> Vector3:
	# 1) the worst-served cluster of nodes our gatherers are working
	var worst: ResourceNode = null
	var wd := 42.0
	for s: Soldier in eco.work.of(fid):
		if s.job.get("k") != &"gather" or s.job.get("res") != kind:
			continue
		var node: ResourceNode = s.job.get("node")
		if node == null or not node.alive:
			continue
		var drop: Building = eco.nearest_dropoff(fid, kind, node.pos)
		var d: float = 999.0 if drop == null else eco.flat(drop.closest_point(node.pos), node.pos)
		if d > wd:
			wd = d
			worst = node
	if worst:
		var a := _grove_center(kind, worst.pos)
		if a != Vector3.INF:
			return worst.pos   # the grove edge our men already work, not its dense middle
	# 2) the stock near the drop-offs is running dry: the nearest rich grove without a camp
	var near: float = float(eco.resources_near(kp, 150.0).get(kind, 0.0))
	var dried := float(exhausted.get(kind, -1.0)) > Game.time or near < 400.0
	if dried:
		return _nearest_rich_site(kind, kp, 560.0)
	return Vector3.INF


var _site_cache := {}


func _nearest_rich_site(kind: StringName, kp: Vector3, radius: float) -> Vector3:
	## The nearest grove / vein / quarry rich enough for a camp (>= 400 within 30 m) and not
	## served yet - remote expansion sites included, lone trees and stray rocks skipped.
	var cached: Array = _site_cache.get(kind, [])
	if not cached.is_empty() and Game.time - float(cached[0]) < 20.0:
		return cached[1]
	var cands: Array = []
	for r: ResourceNode in eco.nodes_near(kp, radius):
		if r.kind == kind and r.alive and r.source != &"farm":
			var d: float = eco.flat(r.pos, kp)
			if d <= radius:
				cands.append([d, r])
	cands.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var best := Vector3.INF
	var step: int = maxi(1, cands.size() / 30)
	var i := 0
	while i < cands.size():
		var gc := _grove_center(kind, (cands[i][1] as ResourceNode).pos)
		if gc != Vector3.INF:
			best = gc
			break
		i += step
	_site_cache[kind] = [Game.time, best]
	return best


func _grove_center(kind: StringName, at: Vector3) -> Vector3:
	## Centre of the resources of `kind` within 30 m of `at`, if rich enough and not served.
	var amt := 0.0
	var c := Vector3.ZERO
	for r: ResourceNode in eco.nodes_near(at, 30.0):
		if r.kind != kind or not r.alive or r.source == &"farm" or eco.flat(r.pos, at) > 30.0:
			continue
		var a: float = minf(r.amount, 2000.0)
		amt += a
		c += r.pos * a
	if amt < (400.0 if kind == &"wood" else 400.0):
		return Vector3.INF
	c /= amt
	for b: Building in eco.buildings_of(fid):
		if kind in b.def().get("dropoff", []) and eco.flat(b.closest_point(c), c) < 38.0:
			return Vector3.INF
	return c


func _need_farm(ws_n: int) -> bool:
	var farm: StringName = kit.get(&"farm", &"")
	if farm == &"":
		return false
	var farms: int = eco.count_of(farm, fid)
	if farms >= 14:
		return false
	var natural: float = float(eco.resources_near(keep_pos(), 120.0).get(&"food", 0.0))
	var frac := _fractions()
	var food_workers: float = float(frac[&"food"]) * ws_n
	var wild_cap := 0.0 if natural < 150.0 else (4.0 if natural < 500.0 else 8.0)
	var cap := float(farms * 4) + wild_cap
	return cap < food_workers - 1.0 and (ws_n >= 10 or natural < 150.0)


func _site_for(type: StringName, it: Dictionary) -> Vector3:
	var d := Defs.building(type)
	var role: StringName = d.get("role", &"")
	var away := -_enemy_dir()
	var kp := keep_pos()
	match it.get("where", &"home"):
		&"camp":
			return _find_spot(type, it.get("anchor", kp), 6.0, 46.0, kp - it.get("anchor", kp), 2.0)
		&"farm":
			return _find_spot(type, kp, 34.0, 140.0, away, 3.0)
		&"front":
			return _find_spot(type, kp + _enemy_dir() * 55.0, 0.0, 40.0, _enemy_dir(), 3.0)
	if role == &"workshop":
		# engines are wide: the siege works stands on the enemy-facing edge with room around it
		return _find_spot(type, kp, 45.0, 150.0, _enemy_dir().rotated(Vector3.UP, -0.5 * (1 if fid % 2 == 0 else -1)), 10.0)
	if role in [&"barracks", &"range", &"stable"]:
		return _find_spot(type, kp, 26.0, 120.0, _enemy_dir().rotated(Vector3.UP, 0.7 * (1 if fid % 2 == 0 else -1)), 4.0)
	return _find_spot(type, kp, 24.0, 130.0, away.rotated(Vector3.UP, 0.9), 4.0)


func _yaw_for(_type: StringName, _p: Vector3) -> float:
	return f.start_yaw


func _find_spot(type: StringName, anchor: Vector3, rmin: float, rmax: float, pref: Vector3, margin: float) -> Vector3:
	var yaw := f.start_yaw
	var a0 := atan2(pref.x, pref.z) if pref.length() > 0.01 else 0.0
	var r := rmin
	var tries := 0
	if rmin <= 0.0:
		if eco.spot_reason(type, fid, anchor, yaw, margin) == "":
			return Game.terrain.ground(anchor)
		r = 8.0
	while r <= rmax and tries < 110:
		var steps := maxi(6, int(TAU * r / 13.0))
		for i in steps:
			var k := (i + 1) / 2 * (1 if i % 2 == 0 else -1)
			var a := a0 + float(k) * TAU / steps
			var p: Vector3 = Game.terrain.ground(anchor + Vector3(sin(a), 0, cos(a)) * r)
			tries += 1
			if not _clear_of_workshops(type, p):
				continue
			if eco.spot_reason(type, fid, p, yaw, margin) == "":
				return p
		r += 9.0
	return Vector3.INF


func _test_engine_hp(r: Regiment) -> void:
	## Balance experiments only: `--test-ram-hp N` gives new rams N hp (Defs is not ours to edit).
	var args := OS.get_cmdline_user_args()
	var i := args.find("--test-ram-hp")
	if i < 0 or i + 1 >= args.size() or r.type != &"BatteringRam" or r.siege_engine == null:
		return
	var e: SiegeEngine = r.siege_engine
	if e.user.has("ai.test_hp"):
		return
	e.user["ai.test_hp"] = true
	var hp := float(args[i + 1])
	e.hp = hp * e.hp / maxf(1.0, e.max_hp)
	e.max_hp = hp


func _ev(msg: String) -> void:
	print("AIEV F%d t=%d %s" % [fid, int(Game.time), msg])


var _eng_watch := {}


func _unstick_engines(regs: Array[Regiment]) -> void:
	## The sim drives an engine in a straight line between nav waypoints (4 m cells) and simply
	## stops when the next 2 m sim cell is a building, so a path grazing a corner strands it
	## for good. Watch for that and splice a clear detour point into its path.
	var g = Game.sim.get("grid")
	if g == null:
		return
	for r in regs:
		var e: SiegeEngine = r.siege_engine
		if e == null or not e.alive:
			continue
		var id := e.get_instance_id()
		var bl: float = float(e.user.get("sim.blocked", 0.0))
		var w: Dictionary = _eng_watch.get(id, {})
		if w.is_empty() or eco.flat(e.pos, w.p) > 2.5:
			_eng_watch[id] = {"b": bl, "p": e.pos, "n": 0}
			continue
		var tries: int = int(w.get("n", 0))
		_eng_watch[id] = {"b": bl, "p": w.p, "n": tries}
		if bl - float(w.b) < 0.8:
			continue
		_eng_watch[id]["n"] = tries + 1
		if tries >= 6:
			# wedged on a cell corner for 12+ s: the crew heave it onto the nearest free cell centre
			var half: float = g.half
			var c0 := Vector2i(int((e.pos.x + half) * 0.5), int((e.pos.z + half) * 0.5))
			var best := Vector3.INF
			var bd := INF
			for dz in range(-2, 3):
				for dx in range(-2, 3):
					var cc := c0 + Vector2i(dx, dz)
					if cc.x < 0 or cc.y < 0 or cc.x >= g.n or cc.y >= g.n or g.block[cc.y * g.n + cc.x] != 0:
						continue
					var q := Vector3(-half + (cc.x + 0.5) * 2.0, e.pos.y, -half + (cc.y + 0.5) * 2.0)
					var dq: float = eco.flat(q, e.pos)
					if dq < bd:
						bd = dq
						best = q
			if best != Vector3.INF:
				e.pos = Vector3(best.x, g.height(best.x, best.z), best.z)
				_eng_watch[id] = {"b": bl, "p": e.pos, "n": 0}
				_nudged += 1
			continue
		var path: PackedVector3Array = e.user.get("sim.path", PackedVector3Array())
		var pi: int = int(e.user.get("sim.path_i", 0))
		if pi >= path.size():
			continue
		# goal: where the remaining route leaves a 60 m box around the engine
		var rad := 60.0
		var goal: Vector3 = path[path.size() - 1]
		var rest := path.size()
		var prev: Vector3 = e.pos
		for j in range(pi, path.size()):
			var q: Vector3 = path[j]
			if eco.flat(q, e.pos) > rad - 8.0:
				var tt := 1.0
				var seg: float = eco.flat(prev, q)
				if seg > 0.1:
					# the point on prev->q that is rad - 8 from the engine (coarse search)
					for k in range(1, 11):
						if eco.flat(prev.lerp(q, float(k) / 10.0), e.pos) > rad - 8.0:
							tt = float(k) / 10.0
							break
				goal = prev.lerp(q, tt)
				rest = j if tt < 0.99 else j + 1
				break
			prev = q
		var lp := _local_path(g, e.pos, goal, rad)
		if lp.size() < 2:
			continue
		var np := PackedVector3Array([e.pos])
		for k in range(1, lp.size()):
			np.append(lp[k])
		for j in range(rest, path.size()):
			np.append(path[j])
		e.user["sim.path"] = np
		e.user["sim.path_i"] = 1
		_unstuck += 1


var _unstuck := 0
var _nudged := 0


func _grid_clear(g, a: Vector3, b: Vector3, wide := 0.0) -> bool:
	## Every 2 m sim cell the engine's centre would cross on a->b is free (sampled every
	## 0.25 m; `wide` also checks two parallel lines that far to each side - an engine
	## swings off the line while it turns).
	var d: float = eco.flat(a, b)
	var n: int = maxi(1, int(d / 0.25))
	var side := Vector3.ZERO
	if wide > 0.0 and d > 0.01:
		side = Vector3(b.z - a.z, 0.0, a.x - b.x) / d * wide
	var blk: PackedByteArray = g.block
	for i in range(1, n + 1):
		var p: Vector3 = a.lerp(b, float(i) / float(n))
		if blk[g.cell_of(p.x, p.z)] != 0:
			return false
		if wide > 0.0 and i < n:
			var p1: Vector3 = p + side
			var p2: Vector3 = p - side
			if blk[g.cell_of(p1.x, p1.z)] != 0 or blk[g.cell_of(p2.x, p2.z)] != 0:
				return false
	return true


func _local_path(g, from: Vector3, goal: Vector3, rad: float) -> PackedVector3Array:
	## A* over the sim's own 2 m blocker grid in a box around the engine (the nav grid is 4 m
	## and lets paths graze building corners the sim then refuses to cross).
	var half: float = g.half
	var n: int = g.n
	var cx0 := clampi(int((from.x - rad + half) * 0.5), 0, n - 1)
	var cz0 := clampi(int((from.z - rad + half) * 0.5), 0, n - 1)
	var cx1 := clampi(int((from.x + rad + half) * 0.5), 0, n - 1)
	var cz1 := clampi(int((from.z + rad + half) * 0.5), 0, n - 1)
	var a := AStarGrid2D.new()
	a.region = Rect2i(cx0, cz0, cx1 - cx0 + 1, cz1 - cz0 + 1)
	a.cell_size = Vector2(1, 1)
	a.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	a.update()
	var blk: PackedByteArray = g.block
	for cz in range(cz0, cz1 + 1):
		var row := cz * n
		for cx in range(cx0, cx1 + 1):
			if blk[row + cx] != 0:
				a.set_point_solid(Vector2i(cx, cz))
	var sc := Vector2i(clampi(int((from.x + half) * 0.5), cx0, cx1), clampi(int((from.z + half) * 0.5), cz0, cz1))
	a.set_point_solid(sc, false)
	var tc := Vector2i(clampi(int((goal.x + half) * 0.5), cx0, cx1), clampi(int((goal.z + half) * 0.5), cz0, cz1))
	if a.is_point_solid(tc):
		var found := false
		for r in range(1, 12):
			for dz in range(-r, r + 1):
				for dx in range(-r, r + 1):
					if absi(dx) != r and absi(dz) != r:
						continue
					var q := tc + Vector2i(dx, dz)
					if a.region.has_point(q) and not a.is_point_solid(q):
						tc = q
						found = true
						break
				if found:
					break
			if found:
				break
		if not found:
			return PackedVector3Array()
	var ids: Array[Vector2i] = a.get_id_path(sc, tc, true)
	if ids.size() < 2:
		return PackedVector3Array()
	var pts := PackedVector3Array()
	for c in ids:
		pts.append(Vector3(-half + (c.x + 0.5) * 2.0, 0.0, -half + (c.y + 0.5) * 2.0))
	# string-pull on the sim grid
	var out := PackedVector3Array([from])
	var anchor: Vector3 = from
	for i in range(1, pts.size()):
		if not _grid_clear(g, anchor, pts[i], 0.6):
			anchor = pts[i - 1]
			out.append(anchor)
	out.append(pts[pts.size() - 1])
	return out


func _clear_of_workshops(type: StringName, p: Vector3) -> bool:
	## Keep a wide apron around the siege works so engines can roll out.
	if Defs.building(type).get("role", &"") == &"workshop":
		return true
	for b: Building in eco.buildings_of(fid):
		if b.role() == &"workshop" and eco.flat(b.pos, p) < b.radius() + 18.0:
			return false
	return true


func _fortify() -> void:
	## Brutal: a stone wall arc with a gate and towers across the approach from the enemy.
	fortified = true
	var wall: StringName = kit.get(&"wall", &"")
	var gate: StringName = kit.get(&"gate", &"")
	var tower: StringName = kit.get(&"tower_kit", &"")
	if wall == &"" or gate == &"":
		return
	var kp := keep_pos()
	var dir := _enemy_dir()
	var R := 92.0
	var a0 := atan2(dir.x, dir.z)
	var pts: Array[Vector3] = []
	for i in 7:
		var a := a0 + (float(i) - 3.0) * 0.26
		pts.append(Game.terrain.ground(kp + Vector3(sin(a), 0, cos(a)) * R))
	var cost_w: Dictionary = Defs.building(wall).get("cost", {})
	for i in pts.size() - 1:
		for e in eco.wall_plan(wall, fid, pts[i], pts[i + 1]):
			if e.reason == "" and f.spend(cost_w):
				eco.place_ex(wall, fid, e.pos, e.yaw, false, e.len)
	if tower != &"":
		for p in [pts[0], pts[-1]]:
			if eco.spot_reason(tower, fid, p, 0.0) == "" and f.spend(Defs.building(tower).get("cost", {})):
				eco.place(tower, fid, p, a0)
	var gp: Vector3 = (pts[3] + pts[2]) * 0.5
	var gd := pts[3] - pts[2]
	var gyaw := atan2(gd.x, gd.z) + PI * 0.5
	if f.spend(Defs.building(gate).get("cost", {})):
		eco.place(gate, fid, gp, gyaw)


# ===========================================================================
# Train
# ===========================================================================
func _train() -> void:
	var ws_n: int = eco.work.of(fid).size()
	var threatened := threat_power > 0.0
	# the siege works itself is saved for like the first engine
	if Game.time > float(P.workshop_t) and eco.count_role(&"workshop", fid) == 0:
		_engine_wait = true
	elif _engine_wait and not _engine_pending():
		_engine_wait = false
	var econ_first: bool = ws_n < mini(int(P.workers) / 2, 14) and Game.time < 240.0 and not threatened
	_train_flip = not _train_flip
	var blds: Array = eco.buildings_of(fid).duplicate()
	blds.sort_custom(func(a: Building, b: Building) -> bool: return a.role() == &"workshop" and b.role() != &"workshop")
	for b: Building in blds:
		if not b.complete or b.def().get("trains", []).is_empty():
			continue
		if not b.has_rally and b.role() != &"keep":
			eco.set_rally(b, staging)
		if b.role() == &"keep":
			_train_general(b)
			continue
		if b.queue.size() >= 2 or (econ_first and b.queue.size() >= 1):
			continue
		var u := _pick_unit(b)
		if u == &"":
			continue
		var ucost: Dictionary = Defs.unit(u).get("cost", {})
		var is_siege: bool = Defs.unit(u).get("role", &"") == &"siege"
		# once the attack window nears, every other pass the army outranks saving for buildings
		var pending: bool = is_siege and _engine_pending()
		if is_siege:
			_engine_wait = pending
		elif _engine_wait and f.pop_cap - f.pop < 30 and f.pop_cap >= eco.pop_max():
			continue   # at the population ceiling the engine's crew needs the room
		var army_first: bool = Game.time > float(P.attack_t) - 120.0 and _train_flip and not _engine_wait
		if not _affordable(ucost, threatened or is_siege or army_first):
			if is_siege and not threatened:
				# save up for the engine: other spending must leave enough for it (the first
				# engine for as long as it takes, later ones for 90 s at a time)
				if pending:
					_siege_res = ucost.duplicate()
					_siege_res_t = Game.time + 30.0
					if _siege_wait_t < 0.0:
						_siege_wait_t = Game.time
				elif Game.time >= _siege_res_t + 60.0:
					_siege_res = ucost.duplicate()
					_siege_res_t = Game.time + 90.0
				for k in ucost:
					reserve[k] = maxf(float(reserve.get(k, 0.0)), float(ucost[k]))
			continue
		var queued_ok: bool = eco.queue_unit(b, u)
		if is_siege and queued_ok:
			_siege_res = {}
			_siege_res_t = 0.0
			_engine_wait = false
			_ev("queues %s (saved for %d s)" % [u, int(Game.time - _siege_wait_t) if _siege_wait_t >= 0.0 else 0])
			_siege_wait_t = -1.0
	# forge upgrades
	if Game.time > float(P.upgrade_t):
		for b: Building in eco.buildings_of(fid):
			if b.complete and not b.def().get("upgrades", []).is_empty() and b.queue.size() < 2:
				for up in b.def().upgrades:
					if eco.research_reason(b, up) == "" and _affordable(Defs.UPGRADES[up].get("cost", {}), false):
						eco.research(b, up)
						break


func _train_general(keep: Building) -> void:
	var gen: StringName = kit.get(&"general", &"")
	if gen == &"" or Game.time < 600.0 or keep.queue.size() >= 2:
		return
	if eco.unit_count(gen, fid) > 0:
		return
	if _affordable(Defs.unit(gen).get("cost", {}), false):
		eco.queue_unit(keep, gen)


func _affordable(cost: Dictionary, ignore_reserve: bool) -> bool:
	for k in cost:
		var need: float = float(cost[k])
		if not ignore_reserve:
			need += float(reserve.get(k, 0.0))
		if float(f.resources.get(k, 0.0)) < need:
			return false
	return true


func _pick_unit(b: Building) -> StringName:
	var cands: Array = []
	var total := 0.0
	var mix := _enemy_mix()
	var own := _own_mix()
	for u in b.def().get("trains", []):
		var d := Defs.unit(u)
		var role: StringName = d.get("role", &"")
		if role == &"worker" or d.get("general", false):
			continue
		if eco.queue_reason(b, u) != "" and not eco.queue_reason(b, u).begins_with("Need") :
			continue
		var w := 0.0
		if role == &"siege":
			w = _siege_weight(u)
			if w > 0.0 and b.role() == &"workshop":
				# the siege works build engines first; men only when the train is complete
				return _best_siege(b)
		elif role == &"support":
			# healers / priests: a couple accompany the army, never a host of them
			w = 0.6 if _support_count() < (1 if Game.time < 900.0 else 2) else 0.0
		else:
			w = float(WEIGHTS.get(u, 1.0)) * _counter(d, mix)
			if float(own.get(role, 0.0)) > 0.45:
				w *= 0.45
			if d.get("hero", false) and Game.time < 900.0:
				w *= 0.3
		if w <= 0.0:
			continue
		cands.append([u, w])
		total += w
	if cands.is_empty():
		return &""
	var r := randf() * total
	for c in cands:
		r -= float(c[1])
		if r <= 0.0:
			return c[0]
	return cands[-1][0]


func _best_siege(b: Building) -> StringName:
	var best := &""
	var bw := 0.0
	for u in b.def().get("trains", []):
		if Defs.unit(u).get("role", &"") != &"siege":
			continue
		if eco.queue_reason(b, u) != "" and not eco.queue_reason(b, u).begins_with("Need"):
			continue
		var w := _siege_weight(u)
		if w > bw:
			bw = w
			best = u
	return best


func _support_count() -> int:
	var n := 0
	for r in Game.sim.regiments:
		if r.faction == fid and r.alive_count() > 0 and r.role() == &"support":
			n += 1
	for b: Building in eco.buildings_of(fid):
		for e in b.queue:
			if Defs.unit(e.get("unit", &"")).get("role", &"") == &"support":
				n += 1
	return n


func _counter(d: Dictionary, mix: Dictionary) -> float:
	if not P.counter:
		return 1.0
	var m := 1.0
	var role: StringName = d.get("role", &"")
	if float(d.get("bonus_cav", 0.0)) > 0.0:
		m *= 1.0 + 2.0 * float(mix.cav)
	if d.get("horse_fear", false):
		m *= 1.0 + 2.2 * float(mix.horse)
	if role == &"cavalry":
		m *= 1.0 + 1.5 * float(mix.ranged) + float(mix.siege)
		if d.has("missile"):
			m *= 1.0 + 0.8 * float(mix.inf)
	if float(d.get("shield", 0.0)) > 0.0:
		m *= 1.0 + 1.2 * float(mix.ranged)
	if role == &"ranged":
		m *= 1.0 + 1.4 * float(mix.inf)
	if d.get("pierce", false):
		m *= 1.0 + 1.0 * float(mix.inf)
	return m


func _siege_weight(u: StringName) -> float:
	var have: int = eco.unit_count(u, fid)
	match u:
		&"Trebuchet":
			return 6.0 if have < int(P.trebs) and Game.time > 780.0 else 0.0
		&"BatteringRam":
			# rams are wood only: the first engine of every train
			return 8.0 if have < (2 if Game.time > 1200.0 else 1) else 0.0
		&"Mangonel":
			return 2.0 if have < (2 if diff >= 2 else 1) and Game.time > 700.0 else 0.0
		&"SiegeTower":
			return 2.0 if enemy_walls and have < 1 else 0.0
		&"Ballista":
			return 0.8 if have < 1 and Game.time > 900.0 else 0.0
	return 0.0


func _enemy_mix() -> Dictionary:
	var c := {"inf": 0.0, "ranged": 0.0, "cav": 0.0, "horse": 0.0, "siege": 0.0}
	var n := 0.0
	var alive := {}
	for r in Game.sim.regiments:
		alive[r.id] = r
	for id in seen.keys():
		if not alive.has(id):
			seen.erase(id)
			continue
		var d := Defs.unit(seen[id])
		var role: StringName = d.get("role", &"infantry")
		match role:
			&"cavalry":
				c.cav += 1.0
				if Defs.MOUNTS.has(d.get("mount", &"")) and not Defs.MOUNTS[d.mount].get("horse_fear", false):
					c.horse += 1.0
			&"ranged":
				c.ranged += 1.0
			&"siege":
				c.siege += 1.0
			_:
				c.inf += 1.0
		n += 1.0
	if n <= 0.0:
		return {"inf": 0.4, "ranged": 0.25, "cav": 0.3, "horse": 0.2, "siege": 0.05}
	for k in c:
		c[k] = c[k] / n
	return c


func _own_mix() -> Dictionary:
	var c := {}
	var n := 0.0
	for r in Game.sim.regiments:
		if r.faction == fid and r.alive_count() > 0:
			var role := r.role()
			c[role] = float(c.get(role, 0.0)) + 1.0
			n += 1.0
	for k in c:
		c[k] = c[k] / maxf(1.0, n)
	return c


# ===========================================================================
# Strategy: defence and attack waves
# ===========================================================================
static func unit_power(type: StringName) -> float:
	var d := Defs.unit(type)
	if d.get("role", &"") == &"siege":
		return 12.0
	var m := float(d.get("missile", {}).get("damage", 0.0))
	var v := float(d.get("hp", 50.0)) / 60.0 * (float(d.get("attack", 5.0)) + float(d.get("defense", 5.0)) * 0.5 +
		float(d.get("charge", 0.0)) * 0.15 + m * 1.2) / 10.0
	if d.has("mount"):
		v *= 1.3
	return v


static func reg_power(r: Regiment) -> float:
	var scale := Game.setup.army_scale if Game.setup else 1.0
	var n := float(r.alive_count())
	if r.role() != &"siege":
		n /= maxf(0.1, scale)
	return unit_power(r.type) * n * clampf(r.morale + 0.3, 0.3, 1.3)


func power_of(regs: Array) -> float:
	var p := 0.0
	for r: Regiment in regs:
		p += reg_power(r)
	return p


func _my_regs() -> Array[Regiment]:
	var out: Array[Regiment] = []
	for r in Game.sim.regiments:
		if r.faction == fid and r.alive_count() > 0 and not r.shattered:
			out.append(r)
	return out


func _in_wave(r: Regiment) -> bool:
	return int(r.user.get("ai.wave", -1)) >= 0


func _strategy() -> void:
	var regs := _my_regs()
	_update_base_radius()
	_update_threat()
	_update_siege_train(regs)
	_update_waves()
	_unstick_engines(regs)
	var home: Array[Regiment] = []
	for r in regs:
		if not _in_wave(r) and r != scout_reg and r.role() != &"siege":
			home.append(r)
	_update_column(home)
	for i in range(home.size() - 1, -1, -1):
		if _in_wave(home[i]):
			home.remove_at(i)
	if threat_power > 0.0:
		_defend(home)
		return
	# idle home army waits at the staging point
	if Game.time - _home_t > 12.0:
		_home_t = Game.time
		var strays: Array = []
		var post := _army_post()
		for r in home:
			if r.role() == &"support":
				continue
			var heading_there: bool = r.order == Regiment.Order.MOVE and eco.flat(r.order_pos, post) < 60.0
			if eco.flat(r.center, post) > 70.0 and not heading_there and not r.engaged:
				strays.append(r)
		if not strays.is_empty():
			Game.sim.order_move(strays, post, atan2(_enemy_dir().x, _enemy_dir().z))
	if waves.is_empty() and _ready_to_attack(home):
		_launch_wave(home)
	elif not waves.is_empty() and Game.time - _reinf_t > 20.0:
		_reinf_t = Game.time
		_reinforce(home)


func _army_post() -> Vector3:
	## Where the idle field army waits: the staging point early, a forward camp (about a
	## fifth of the way to the enemy) once the attack window opens - waves then start closer.
	if Game.time < float(P.attack_t) * 0.8 or Game.time - under_attack_t < 120.0:
		return staging
	var d := _enemy_dir()
	var dist: float = eco.flat(keep_pos(), _enemy_keep_pos())
	return Game.terrain.ground(keep_pos() + d * clampf(dist * 0.12, 70.0, 190.0))


func _update_base_radius() -> void:
	var kp := keep_pos()
	var r := 70.0
	for b: Building in eco.buildings_of(fid):
		r = maxf(r, eco.flat(b.pos, kp) + b.radius())
	_base_r = r


func _update_threat() -> void:
	var kp := keep_pos()
	# outlying camps do not pull the whole army out to meet every passing wave
	var R := minf(_base_r, 230.0) + 45.0
	var tp := 0.0
	var c := Vector3.ZERO
	for r in Game.sim.regiments:
		if not Game.enemies(r.faction, fid) or r.alive_count() == 0 or r.routing:
			continue
		# engines bombarding from beyond the base are a threat too: sally out against them
		var rr: float = 470.0 if r.role() == &"siege" else R
		if eco.flat(r.center, kp) < rr:
			var p := reg_power(r)
			tp += p
			c += r.center * p
	threat_power = tp
	if tp > 0.0:
		threat_pos = c / tp
		if Game.time - under_attack_t > 60.0 and f.is_player:
			Game.say("Your base is under attack!", fid, threat_pos, &"alert")
		under_attack_t = Game.time


func _defend(home: Array[Regiment]) -> void:
	var defenders: Array = []
	for r in home:
		if r != scout_reg:
			defenders.append(r)
	if not defenders.is_empty():
		Game.sim.ai_command(fid, defenders, &"defend", threat_pos)
	# recall waves that are far away if the base is in real danger
	var hp := power_of(defenders)
	var keep_hurt: bool = f.keep != null and f.keep.alive and f.keep.hp < f.keep.max_hp * 0.6
	if threat_power > hp * 1.2 and (not total_war() or keep_hurt):
		for w in waves:
			if w.state != &"retreat" and eco.flat(w.center, keep_pos()) > 260.0:
				_retreat(w, true)


func _ready_to_attack(home: Array[Regiment]) -> bool:
	var t := Game.time
	# from the second wave on, bring engines: wait up to 4 min for the workshop's first one
	if not tac and wave_count >= 1 and _live_engines(siege_train) == 0 and not _siege_wanted().is_empty() \
			and f.pop < eco.pop_max() - 40:
		if _siege_wait_t0 < 0.0:
			_siege_wait_t0 = t
		if t - _siege_wait_t0 < 240.0:
			return false
	_siege_wait_t0 = -1.0
	if t < float(P.attack_t) and f.pop < f.pop_cap - 4:
		return false
	var pw := 0.0
	var n := 0
	for r in home:
		if r.role() in [&"support", &"siege"] or Defs.unit(r.type).get("general", false):
			continue
		pw += reg_power(r)
		n += 1
	if n < 3:
		return false
	var need := float(P.wave_regs) * 45.0 * (1.0 + 0.3 * mini(wave_count, 5))
	# The AI knows roughly how big the enemy host is (as a scout's estimate would). Early
	# waves are pressure; later ones go only with a clear edge, or all-in at the ceiling -
	# attacking an equal army next to its barracks just feeds it.
	var enemy_pw := _enemy_army_power()
	var ceiling: bool = f.pop >= eco.pop_max() - 40
	if ceiling and pw >= enemy_pw * 0.8:
		return true
	if total_war():
		# the whole host at once: at parity with the enemy, or at the ceiling
		return pw >= need and (pw >= enemy_pw * 0.9 or t - _last_launch_t > 480.0)
	if wave_count == 0 or (style == &"rush" and t < float(P.attack_t) + 900.0):
		return pw >= need or (t > float(P.attack_t) + 300.0 and pw >= need * 0.6)
	if pw >= need and pw >= enemy_pw * 1.25:
		return true
	return t - _last_launch_t > 720.0 and pw >= need and pw >= enemy_pw


func _launch_wave(home: Array[Regiment]) -> void:
	var members: Array[Regiment] = []
	var guard: Array[Regiment] = []
	var cand: Array[Regiment] = []
	for r in home:
		var d := Defs.unit(r.type)
		if d.get("general", false) and Game.time < 1500.0 and diff < 3 and wave_count < 2 \
				and f.pop < eco.pop_max() - 40 and not total_war():
			continue
		cand.append(r)
	cand.sort_custom(func(a: Regiment, b: Regiment) -> bool: return reg_power(a) < reg_power(b))
	var capped: bool = f.pop >= eco.pop_max() - 40 or total_war()
	var guards: int = int(P.guard) if cand.size() >= 5 and wave_count < 3 and not capped else 0
	for r in cand:
		if guard.size() < guards and r.role() == &"infantry":
			guard.append(r)
		else:
			members.append(r)
	# siege engines that have reached the forward point join (with the real sim they form the
	# flanking column instead, see _update_column)
	if not tac:
		for r in siege_train:
			if r.alive_count() > 0:
				members.append(r)
		siege_train.clear()
	if members.is_empty():
		return
	wave_count += 1
	_last_launch_t = Game.time
	var all_in: bool = f.pop >= eco.pop_max() - 40 or total_war()
	var post := _army_post()
	var w := {"id": wave_count, "regs": members, "state": &"gather", "t0": Game.time, "t_order": -100.0,
		"start": power_of(members), "center": post, "post": post, "target": null, "path_t": -100.0, "breach": null,
		"all_in": all_in}
	for r in members:
		r.user["ai.wave"] = wave_count
	waves.append(w)
	var yaw := atan2(_enemy_dir().x, _enemy_dir().z)
	var mobile: Array = []
	for r in members:
		if r.role() != &"siege":
			mobile.append(r)
	Game.sim.order_move(mobile, post, yaw)


const COLUMN_TAG := 9999


func _update_column(home: Array[Regiment]) -> void:
	## When the field armies lock up mid-map, the engines and a small escort swing wide around
	## the battle line and go for the enemy keep from the flank.
	if Game.time - _column_t < 6.0:
		return
	_column_t = Game.time
	if column.is_empty():
		if not tac or Game.time < float(P.workshop_t) or enemy == null or threat_power > 0.0:
			return
		var eng: Array = []
		for r: Regiment in siege_train:
			if r.siege_engine and r.siege_engine.alive and not _in_wave(r):
				eng.append(r)
		if eng.is_empty():
			return
		var esc: Array = []
		var cands: Array = []
		for r in home:
			if r.role() in [&"infantry", &"cavalry"] and not r.engaged and not Defs.unit(r.type).get("general", false):
				cands.append(r)
		cands.sort_custom(func(a: Regiment, b: Regiment) -> bool: return reg_power(a) > reg_power(b))
		for i in mini(4, cands.size()):
			esc.append(cands[i])
		for r: Regiment in eng + esc:
			r.user["ai.wave"] = COLUMN_TAG
			siege_train.erase(r)
		_column_n += 1
		column = {"eng": eng, "esc": esc, "state": &"flank", "t0": Game.time, "side": 1.0 if _column_n % 2 == 1 else -1.0, "t_order": -100.0}
		_ev("siege column #%d formed: %d engines + %d escorts" % [_column_n, eng.size(), esc.size()])
		return
	var eng2: Array = []
	var epos: Dictionary = column.get("epos", {})
	for r: Regiment in column.eng:
		if r.siege_engine and r.siege_engine.alive:
			eng2.append(r)
			epos[r.get_instance_id()] = [r.siege_engine.pos, r.siege_engine.hp, r.type]
		elif epos.has(r.get_instance_id()):
			var last: Array = epos[r.get_instance_id()]
			var near := {}
			for o in _enemy_regs_near(last[0], 120.0):
				near[o.type] = int(near.get(o.type, 0)) + 1
			_ev("column lost a %s %d m from the enemy keep (%s, hp %d 6 s before); enemies within 120 m: %s" % [last[2], int(eco.flat(last[0], _enemy_keep_pos())), column.state, int(last[1]), str(near)])
			epos.erase(r.get_instance_id())
	column["epos"] = epos
	var esc2: Array = []
	for r: Regiment in column.esc:
		if r.alive_count() > 0 and not r.shattered:
			esc2.append(r)
	# engines finished since the column left trail after it while it is still on the way
	if column.state == &"flank" or column.state == &"muster":
		for r: Regiment in siege_train.duplicate():
			if r.siege_engine and r.siege_engine.alive and not _in_wave(r):
				r.user["ai.wave"] = COLUMN_TAG
				siege_train.erase(r)
				eng2.append(r)
	column.eng = eng2
	column.esc = esc2
	if eng2.is_empty() or Game.time - float(column.t0) > 1500.0 or enemy.keep == null or not enemy.keep.alive:
		var ec := Vector3.ZERO
		for r: Regiment in esc2:
			ec += r.center
		if not esc2.is_empty():
			ec /= float(esc2.size())
		if column.state == &"strike" and not esc2.is_empty() and enemy.keep and enemy.keep.alive \
				and eco.flat(ec, enemy.keep.pos) < 650.0:
			# the engines are gone but the escort stands at the enemy's door: it storms on
			wave_count += 1
			var w := {"id": wave_count, "regs": esc2.duplicate(), "state": &"march", "t0": Game.time, "t_order": -100.0,
				"start": power_of(esc2), "center": ec, "post": ec, "target": null, "path_t": -100.0, "breach": null,
				"all_in": true, "storm": true}
			for r: Regiment in esc2:
				r.user["ai.wave"] = wave_count
			waves.append(w)
			_ev("column escort storms on as wave #%d (%d regiments, %d m from the keep)" % [wave_count, esc2.size(), int(eco.flat(ec, enemy.keep.pos))])
		else:
			for r: Regiment in esc2:
				r.user.erase("ai.wave")
		for r: Regiment in eng2:
			r.user.erase("ai.wave")
		column = {}
		_column_push = false
		return
	# the escort is topped up from home before any wave gets reinforcements: a lone ram is
	# hacked apart by the first guard it meets
	var cap: int = 6 if column.state == &"flank" else 10
	if esc2.size() < cap and threat_power <= 0.0:
		var keep_n: int = 0 if total_war() else int(P.guard)
		var spare: Array = []
		for r in home:
			if r.role() in [&"support", &"siege"] or r.engaged or r == scout_reg:
				continue
			if Defs.unit(r.type).get("general", false) and not total_war():
				continue
			spare.append(r)
		spare.sort_custom(func(a: Regiment, b: Regiment) -> bool: return reg_power(a) > reg_power(b))
		var add: Array = []
		for i in range(keep_n, spare.size()):
			if esc2.size() + add.size() >= cap:
				break
			add.append(spare[i])
		if not add.is_empty():
			var c0 := Vector3.ZERO
			for r: Regiment in eng2:
				c0 += r.center
			c0 /= float(eng2.size())
			for r: Regiment in add:
				r.user["ai.wave"] = COLUMN_TAG
				esc2.append(r)
			Game.sim.order_move(add, Game.terrain.ground(c0), 0.0, -1.0, true)
	var kp := keep_pos()
	var ek := _enemy_keep_pos()
	var axis: Vector3 = ek - kp
	axis.y = 0.0
	axis = axis.normalized()
	var perp := Vector3(axis.z, 0.0, -axis.x) * float(column.side)
	var flank: Vector3 = Game.terrain.clamp_to_map(kp.lerp(ek, 0.5) + perp * 320.0, 60.0)
	var c := Vector3.ZERO
	for r: Regiment in eng2:
		c += r.center
	c /= float(eng2.size())
	if OS.get_cmdline_user_args().has("--ai-debug") and Game.time - float(column.get("dbg_t", -100.0)) > 45.0:
		column["dbg_t"] = Game.time
		for r: Regiment in eng2:
			var e: SiegeEngine = r.siege_engine
			var pth: PackedVector3Array = e.user.get("sim.path", PackedVector3Array())
			var g = Game.sim.get("grid")
			var blk: int = int(g.block[g.cell_of(e.pos.x, e.pos.z)]) if g else -1
			var crew_n := 0
			var crew_m := []
			if e.crew:
				var al: Array = e.crew.alive_soldiers()
				crew_n = al.size()
				for s in al:
					var m = s.get("mode")
					if not (m in crew_m):
						crew_m.append(m)
			if pth.size() > 0 and int(e.user.get("sim.path_i", 0)) < pth.size():
				var wpx: Vector3 = pth[int(e.user.get("sim.path_i", 0))]
				var fwx := Vector3(sin(e.yaw), 0, cos(e.yaw))
				var ahead := []
				for dd: float in [0.3, 0.8, 1.5, 2.5]:
					var qq: Vector3 = e.pos + fwx * dd
					ahead.append(int(g.block[g.cell_of(qq.x, qq.z)]))
				var ring := ""
				for k in 8:
					var aa := TAU * k / 8.0
					var qq: Vector3 = e.pos + Vector3(sin(aa), 0, cos(aa)) * 1.6
					ring += str(int(g.block[g.cell_of(qq.x, qq.z)]))
				print("COLDBG2 F%d pos=(%.1f,%.1f) yaw=%.2f want=%.2f wp=(%.1f,%.1f) ahead=%s ring=%s clear=%s path=%s" % [fid, e.pos.x, e.pos.z, wrapf(e.yaw, -PI, PI), atan2(wpx.x - e.pos.x, wpx.z - e.pos.z), wpx.x, wpx.z, str(ahead), ring, str(_grid_clear(g, e.pos, wpx)), str(pth.slice(0, 4))])
			print("COLDBG F%d %s pos=(%d,%d) ord=%d ob=%s path=%d/%d blocked=%.0f blk=%d crew=%d modes=%s dest=%s" % [fid, e.type, int(e.pos.x), int(e.pos.z), int(r.order), r.order_building.type if r.order_building else &"-", int(e.user.get("sim.path_i", 0)), pth.size(), float(e.user.get("sim.blocked", 0.0)), blk, crew_n, str(crew_m), str(e.user.get("sim.dest", Vector3.INF))])
	if column.state == &"flank":
		var dfl: float = eco.flat(c, flank)
		# no progress for a minute (blocked ground, stuck path) or long enough: strike now
		if dfl < float(column.get("best", INF)) - 10.0:
			column["best"] = dfl
			column["prog_t"] = Game.time
		var stalled: bool = Game.time - float(column.get("prog_t", Game.time)) > 60.0
		if dfl < 70.0 or stalled or Game.time - float(column.t0) > 900.0:
			column.state = &"muster"
			column["t_muster"] = Game.time
			column.t_order = -100.0
			_ev("siege column musters (%s) %d m from the enemy keep" % ["flank reached" if dfl < 70.0 else ("stalled" if stalled else "timeout"), int(eco.flat(c, ek))])
		elif Game.time - float(column.t_order) > 20.0:
			column.t_order = Game.time
			var fw: Vector3 = Game.terrain.ground(flank)
			Game.sim.order_move(eng2, fw, atan2(axis.x, axis.z), -1.0, true)
			if not esc2.is_empty():
				Game.sim.order_move(esc2, Game.terrain.ground(c.lerp(fw, 0.15)), atan2(axis.x, axis.z))
		return
	var epw: float = power_of(esc2)
	if column.state == &"muster":
		# the escort gathers at the engines until it can beat the guard of the enemy keep
		var need: float = maxf(220.0, _enemy_power_near(ek, 350.0) * 0.9)
		if epw >= need or Game.time - float(column.t_muster) > 150.0:
			column.state = &"strike"
			column.t_order = -100.0
			_ev("siege column strikes %d m from the enemy keep: %d engines, escort %d/%d power" % [int(eco.flat(c, ek)), eng2.size(), int(epw), int(need)])
		elif Game.time - float(column.t_order) > 20.0:
			column.t_order = Game.time
			if not esc2.is_empty():
				Game.sim.ai_command(fid, esc2, &"defend", c)
		return
	# strike: engines roll (at a run) to their stand-off point, then go to work on the keep;
	# the escort keeps defenders off them, and the field army turns on the keep as well
	var tgt: Building = enemy.keep
	_column_push = eco.flat(c, tgt.pos) < 650.0
	# approach: the escort marches with the engines (25 m ahead of them, forced march while
	# fresh; regiments already fighting are left to it) and the engines wait whenever less than
	# half of the escort's men are within 100 m of them (2 min at a time, then 30 s on).
	# Assault (last 260 m): the escort attacks at the keep and the engines go in.
	var en := 0.0
	var near_men := 0.0
	for r: Regiment in esc2:
		en += float(r.alive_count())
		if eco.flat(r.center, c) < 100.0:
			near_men += float(r.alive_count())
	var dk_e: float = eco.flat(c, tgt.pos)
	var to_k: Vector3 = tgt.pos - c
	to_k.y = 0.0
	to_k = to_k.normalized()
	var behind := 0.0
	# enemy engines in range of the column are what wears rams down on the way in: the escort's
	# horse (or, with no horse, a third of it) rides them down
	var hunt: Array = []
	var prey: Regiment = null
	var pd := 320.0
	for o in _enemy_regs_near(c, 320.0):
		if o.role() == &"siege" and o.siege_engine and o.siege_engine.alive and eco.flat(o.center, c) < pd:
			pd = eco.flat(o.center, c)
			prey = o
	if prey:
		for r: Regiment in esc2:
			if r.role() == &"cavalry":
				hunt.append(r)
		if hunt.is_empty():
			for i in range(0, esc2.size(), 3):
				hunt.append(esc2[i])
		if Game.time - float(column.get("hunt_t", -100.0)) > 15.0:
			column["hunt_t"] = Game.time
			Game.sim.ai_command(fid, hunt, &"attack", prey.center)
	if dk_e > 260.0:
		if en > 0.0 and Game.time - float(column.t_order) > 10.0:
			column.t_order = Game.time
			var free: Array = []
			for r: Regiment in esc2:
				if not r.engaged and not (r in hunt):
					free.append(r)
			if not free.is_empty():
				Game.sim.order_move(free, Game.terrain.ground(c + to_k * 25.0), atan2(to_k.x, to_k.z))
				for r: Regiment in free:
					if "quick" in r and float(r.get("fatigue")) < 0.5 and r.role() != &"cavalry":
						r.set("quick", true)
		var covered: bool = en <= 0.0 or near_men >= en * 0.5
		if not covered:
			if not column.has("lag_t"):
				column["lag_t"] = Game.time
			var waited: float = Game.time - float(column.lag_t)
			if waited > 150.0:
				column["lag_t"] = Game.time
			elif waited < 120.0:
				for r: Regiment in eng2:
					if r.order != Regiment.Order.NONE:
						Game.sim.order_halt([r])
				return
		else:
			column.erase("lag_t")
	elif en > 0.0 and (Game.time - float(column.t_order) > 30.0 or not column.get("assault", false)):
		column.t_order = Game.time
		column["assault"] = true
		Game.sim.ai_command(fid, esc2, &"attack", tgt.pos)
	for r: Regiment in eng2:
		var e: SiegeEngine = r.siege_engine
		var rng: float = float(Defs.unit(r.type).get("missile", {}).get("range", 0.0))
		var stand: float = 14.0 if rng <= 0.0 else rng * 0.8
		var want: float = maxf(stand + tgt.radius(), behind)
		var dk: float = eco.flat(tgt.closest_point(e.pos), e.pos)
		if dk > maxf(stand + 50.0, want + 15.0):
			var dir: Vector3 = e.pos - tgt.pos
			dir.y = 0.0
			var dest: Vector3 = Game.terrain.ground(tgt.pos + dir.normalized() * (want + 10.0))
			if r.order != Regiment.Order.MOVE or eco.flat(r.order_pos, dest) > 20.0:
				Game.sim.order_move([r], dest, atan2(-dir.x, -dir.z), -1.0, true)
		elif (behind <= 0.0 or rng > 0.0) and (r.order_building != tgt or r.order != Regiment.Order.ATTACK):
			Game.sim.order_attack_building([r], tgt)


func _reinforce(home: Array[Regiment]) -> void:
	## Fresh regiments at home march to join the wave in the field (the guard stays).
	var w: Dictionary = waves[0]
	if w.state == &"retreat" or w.state == &"gather":
		return
	var avail: Array[Regiment] = []
	for r in home:
		if r.role() == &"support" or r.engaged or r == scout_reg:
			continue
		if Defs.unit(r.type).get("general", false) and wave_count < 2:
			continue
		avail.append(r)
	var keep_n: int = int(P.guard) if wave_count < 3 and not total_war() else 0
	# engines waiting at home roll out to the wave too (without the sim's tactical layer)
	var eng: Array = []
	for r: Regiment in siege_train:
		if not tac and r.siege_engine and r.siege_engine.alive and not _in_wave(r):
			eng.append(r)
	if not eng.is_empty():
		var jl: Array = w.get("join", [])
		for r: Regiment in eng:
			r.user["ai.wave"] = int(w.id)
			jl.append(r)
			siege_train.erase(r)
		w["join"] = jl
		_move_joiners(w, eng)
	if avail.size() < keep_n + 2:
		return
	# Men are not fed into a mid-map grinder one regiment at a time (they would be beaten in
	# detail): they join a wave that is storming the enemy base or clearly winning, and only
	# as a body worth a quarter of the wave.
	var wpw := power_of(w.regs)
	var winning: bool = _enemy_power_near(w.center, 260.0) < wpw * 0.5
	var spare := 0.0
	for i in range(keep_n, avail.size()):
		spare += reg_power(avail[i])
	# a body worth a quarter of the wave always goes (half of it before the late game unless the
	# wave is storming or winning): never let an army idle at home while the wave bleeds
	var body: float = 0.25 if (w.state == &"siege" or winning or total_war()) else 0.5
	if spare < wpw * body:
		return
	avail.sort_custom(func(a: Regiment, b: Regiment) -> bool: return reg_power(a) < reg_power(b))
	var joined: Array = []
	var join: Array = w.get("join", [])
	for i in range(keep_n, avail.size()):
		var r := avail[i]
		r.user["ai.wave"] = int(w.id)
		join.append(r)
		joined.append(r)
	w["join"] = join
	if not joined.is_empty():
		_move_joiners(w, joined)


func _move_joiners(w: Dictionary, regs: Array) -> void:
	## Reinforcements march (forced while fresh) to a point just behind the wave.
	var c: Vector3 = w.center
	var back := (staging - c)
	back.y = 0.0
	var dst: Vector3 = Game.terrain.ground(c + back.normalized() * minf(40.0, back.length()))
	Game.sim.order_move(regs, dst, atan2(-back.x, -back.z))
	for r: Regiment in regs:
		if "quick" in r and float(r.get("fatigue")) < 0.45 and r.role() != &"cavalry":
			r.set("quick", true)


func _update_joiners(w: Dictionary) -> void:
	var join: Array = w.get("join", [])
	if join.is_empty():
		return
	var still: Array = []
	var arrived := false
	for r: Regiment in join:
		if r.alive_count() <= 0 or r.shattered:
			continue
		if eco.flat(r.center, w.center) < 110.0 or (r.engaged and eco.flat(r.center, w.center) < 250.0):
			w.regs.append(r)
			w.start = float(w.start) + reg_power(r)
			arrived = true
		else:
			still.append(r)
	w["join"] = still
	if arrived:
		w.erase("cmd_pos")   # re-issue the wave goal so the newcomers get it too
	if not still.is_empty() and Game.time - float(w.get("join_t", -100.0)) > 15.0:
		w["join_t"] = Game.time
		_move_joiners(w, still)


func _update_siege_train(regs: Array[Regiment]) -> void:
	## Engines are slow: as soon as they are built they trundle to a forward point and wait.
	for r in regs:
		if r.role() != &"siege" or _in_wave(r) or r in siege_train:
			continue
		_test_engine_hp(r)
		siege_train.append(r)
		var fwd_pt := _forward_point()
		Game.sim.order_move([r], fwd_pt + Vector3(randf_range(-20, 20), 0, randf_range(-20, 20)), atan2(_enemy_dir().x, _enemy_dir().z), -1.0, true)
	for i in range(siege_train.size() - 1, -1, -1):
		if siege_train[i].alive_count() == 0 and (siege_train[i].siege_engine == null or not siege_train[i].siege_engine.alive):
			siege_train.remove_at(i)


## Late game the AI stops trading armies: waves fight to the finish, everyone (general,
## guard) marches, and the stream of reinforcements never stops - a mirrored AI-vs-AI game
## or a turtling player is decided instead of grinding forever.
func total_war() -> bool:
	return Game.time >= float(P.get("total_war_t", 1500.0))


func _enemy_army_power() -> float:
	var pw := 0.0
	for r in Game.sim.regiments:
		if Game.enemies(r.faction, fid) and r.alive_count() > 0 and not r.routing and r.role() != &"siege":
			pw += reg_power(r)
	return pw


func _live_engines(regs: Array) -> int:
	var n := 0
	for r: Regiment in regs:
		if r.role() == &"siege" and r.siege_engine and r.siege_engine.alive:
			n += 1
	return n


func _forward_point() -> Vector3:
	## Engines wait just behind the army post, under its protection.
	return Game.terrain.ground(_army_post() - _enemy_dir() * 35.0)


func _enemy_keep_pos() -> Vector3:
	if enemy and enemy.keep and enemy.keep.alive:
		return enemy.keep.pos
	return enemy.start_pos if enemy else Vector3.ZERO


func _update_waves() -> void:
	for i in range(waves.size() - 1, -1, -1):
		var w: Dictionary = waves[i]
		var regs: Array = []
		for r: Regiment in w.regs:
			if r.alive_count() > 0 or (r.siege_engine and r.siege_engine.alive):
				if not r.shattered:
					regs.append(r)
		w.regs = regs
		if regs.is_empty():
			# the main body is gone: joiners become the home army again
			for r: Regiment in w.get("join", []):
				r.user.erase("ai.wave")
			waves.remove_at(i)
			continue
		# centre of the main body (stragglers far behind do not drag it back)
		var prev: Vector3 = w.center
		var c := Vector3.ZERO
		var cn := 0.0
		for pass_i in 2:
			for r: Regiment in regs:
				if pass_i == 0 and eco.flat(r.center, prev) > 220.0:
					continue
				var k := float(maxi(1, r.alive_count()))
				c += r.center * k
				cn += k
			if cn > 0.0:
				break
		w.center = c / cn
		if w.state != &"retreat":
			_update_joiners(w)
		var pw := power_of(regs)
		# all-in waves (army at the population ceiling) fight on much longer
		var thr: float = WAVE_RETREAT * (0.45 if w.get("all_in", false) else 1.0)
		if w.state != &"retreat" and w.state != &"gather":
			# retreat only when actually losing: a wave that won its clash presses on
			var ep := _enemy_power_near(w.center, 220.0)
			var beaten: bool = pw < float(w.start) * thr and ep > pw * 0.8
			var outmatched: bool = ep > pw * 1.6 and pw < float(w.start) * 0.6
			if total_war():
				beaten = pw < float(w.start) * 0.2 and ep > pw * 1.2
				outmatched = false
			if beaten or outmatched:
				_retreat(w, false)
				continue
		match w.state:
			&"gather":
				var ready := true
				for r: Regiment in regs:
					if r.role() != &"siege" and eco.flat(r.center, w.get("post", staging)) > 60.0:
						ready = false
						break
				if ready or Game.time - float(w.t0) > 45.0:
					w.state = &"march"
			&"march":
				_wave_march(w)
			&"engage":
				_wave_engage(w)
			&"siege":
				_wave_siege(w)
			&"retreat":
				if eco.flat(w.center, staging) < 90.0 or Game.time - float(w.t0) > 150.0:
					for r: Regiment in regs + w.get("join", []):
						r.user.erase("ai.wave")
					waves.remove_at(i)


func _enemy_regs_near(pos: Vector3, radius: float) -> Array[Regiment]:
	var out: Array[Regiment] = []
	for r in Game.sim.regiments:
		if Game.enemies(r.faction, fid) and r.alive_count() > 0 and not r.routing and eco.flat(r.center, pos) < radius:
			out.append(r)
	return out


func _enemy_power_near(pos: Vector3, radius: float) -> float:
	return power_of(_enemy_regs_near(pos, radius))


func _wave_march(w: Dictionary) -> void:
	var target := _primary_target(w)
	var tpos := target.pos if target else _enemy_keep_pos()
	var foes := _enemy_regs_near(w.center, 170.0)
	if not foes.is_empty():
		w.state = &"engage"
		_wave_engage(w)
		return
	if eco.flat(w.center, tpos) < (380.0 if _wave_long_range(w) else 210.0):
		w.state = &"siege"
		_wave_siege(w)
		return
	if Game.time - float(w.t_order) < MARCH_EVERY:
		return
	w.t_order = Game.time
	var dir: Vector3 = tpos - w.center
	dir.y = 0.0
	var dist := dir.length()
	dir = dir / maxf(1.0, dist)
	var mobile: Array = []
	var engines: Array = []
	for r: Regiment in w.regs:
		(engines if r.role() == &"siege" else mobile).append(r)
	if tac:
		# never yank a fighting wave around
		for r: Regiment in mobile:
			if r.engaged:
				return
		# the siege train sets the pace: wait for engines lagging behind
		for r: Regiment in engines:
			if eco.flat(r.center, w.center) > 130.0 and eco.flat(r.center, tpos) > eco.flat(w.center, tpos):
				if engines.size() > 0 and not w.has("wait_eng"):
					w["wait_eng"] = Game.time
				if Game.time - float(w.get("wait_eng", Game.time)) < 150.0:
					Game.sim.order_move([r], Game.terrain.ground(w.center - dir * 40.0), atan2(dir.x, dir.z), -1.0, true)
					return
		w.erase("wait_eng")
		var yaw2 := atan2(dir.x, dir.z)
		if dist > 380.0 and _enemy_regs_near(w.center, 320.0).is_empty():
			# long legs: forced march (sim `quick`) while fresh, short halts to get the wind back
			var fat := 0.0
			var fn := 0
			for r: Regiment in mobile:
				if r.role() != &"cavalry":
					fat += r.fatigue
					fn += 1
			fat /= maxf(1.0, fn)
			if w.has("rest_t"):
				if fat > 0.15 and Game.time - float(w.rest_t) < 45.0:
					return
				w.erase("rest_t")
				w.erase("move_pos")
			elif fat > 0.6:
				w["rest_t"] = Game.time
				Game.sim.order_halt(mobile)
				return
			var wp3: Vector3 = Game.terrain.ground(w.center + dir * minf(dist - 300.0, 220.0))
			var lastm: Vector3 = w.get("move_pos", Vector3.INF)
			if lastm != Vector3.INF and eco.flat(lastm, w.center) > 70.0 and Game.time - float(w.get("move_t", 0.0)) < 30.0:
				return   # still on the way to the last leg's end
			w["move_pos"] = wp3
			w["move_t"] = Game.time
			Game.sim.order_move(mobile, wp3, yaw2, -1.0, false)
			for r: Regiment in mobile:
				if "quick" in r and r.fatigue < 0.6 and r.role() != &"cavalry":
					r.set("quick", true)
			w.erase("cmd_pos")
			if not engines.is_empty():
				Game.sim.order_move(engines, Game.terrain.ground(wp3 - dir * 60.0), yaw2, -1.0, true)
			return
		# closing in: attack-move, the sim's tactical layer engages whatever it meets
		var wp2: Vector3 = Game.terrain.ground(w.center + dir * clampf(dist - 120.0, 30.0, 240.0))
		_wave_cmd(w, mobile, wp2, 45.0)
		if not engines.is_empty():
			Game.sim.order_move(engines, Game.terrain.ground(wp2 - dir * 60.0), yaw2, -1.0, true)
		return
	var step := minf(dist - 150.0, 160.0)
	var wp: Vector3 = Game.terrain.ground(w.center + dir * maxf(step, 20.0))
	var yaw := atan2(dir.x, dir.z)
	# march briskly while far away, walk the last stretch to arrive fresh
	Game.sim.order_move(mobile, wp, yaw, -1.0, dist > 420.0)
	if not engines.is_empty():
		Game.sim.order_move(engines, wp - dir * 50.0, yaw, -1.0, true)


func _wave_cmd(w: Dictionary, regs: Array, pos: Vector3, moved: float) -> void:
	## ai_command only when the goal really changed (the sim resets its tactical state on
	## every command), plus for members that lost their goal (new recruits, manual orders).
	var last: Vector3 = w.get("cmd_pos", Vector3.INF)
	var fresh: bool = last == Vector3.INF or eco.flat(last, pos) > moved or Game.time - float(w.get("cmd_t", -100.0)) > 40.0
	if fresh:
		w["cmd_pos"] = pos
		w["cmd_t"] = Game.time
		Game.sim.ai_command(fid, regs, &"attack", pos)
		return
	var lost: Array = []
	for r: Regiment in regs:
		if r.get("ai_goal") == &"":
			lost.append(r)
	if not lost.is_empty():
		Game.sim.ai_command(fid, lost, &"attack", last)


func _wave_engage(w: Dictionary) -> void:
	var foes := _enemy_regs_near(w.center, 300.0 if tac else 240.0)
	if foes.is_empty():
		w.state = &"march"
		w.t_order = -100.0
		w.erase("eng_t0")
		return
	if not w.has("eng_t0"):
		w["eng_t0"] = Game.time
	if Game.time - float(w.t_order) < 4.0:
		return
	w.t_order = Game.time
	# a grinding stalemate that we are not winning: pull back and come again bigger
	if not total_war() and Game.time - float(w.eng_t0) > 300.0 and power_of(w.regs) < power_of(foes) * 0.9:
		_retreat(w, false)
		return
	var c := Vector3.ZERO
	var pw := 0.0
	for r in foes:
		var p := reg_power(r)
		c += r.center * p
		pw += p
	c /= maxf(0.01, pw)
	var fighters: Array = []
	var engines: Array = []
	for r: Regiment in w.regs:
		(engines if r.role() == &"siege" else fighters).append(r)
	if tac:
		_wave_cmd(w, fighters, c, 50.0)
	else:
		Game.sim.ai_command(fid, fighters, &"attack", c)
	# long-range engines keep pounding the objective while the men fight
	var target := _primary_target(w)
	if target and not engines.is_empty():
		var bombard: Array = []
		var rest: Array = []
		for r: Regiment in engines:
			var rng: float = float(Defs.unit(r.type).get("missile", {}).get("range", 0.0))
			if rng >= 200.0 and eco.flat(r.center, target.pos) < rng + 260.0:
				bombard.append(r)
			else:
				rest.append(r)
		if not bombard.is_empty():
			for r: Regiment in bombard:
				if r.order_building != target or r.order != Regiment.Order.ATTACK:
					Game.sim.order_attack_building([r], target)
		engines = rest
	if not engines.is_empty():
		var back: Vector3 = w.center - (c - w.center).normalized() * 60.0
		Game.sim.order_move(engines, Game.terrain.ground(back), atan2(c.x - back.x, c.z - back.z))


func _primary_target(w: Dictionary) -> Building:
	if enemy == null:
		return null
	var keep_ok := enemy.keep and enemy.keep.alive
	# the keep needs engines (or a broken defence); otherwise burn the economy around it
	var storm := false
	for w2: Dictionary in waves:
		if w2.get("storm", false) and w2.state != &"retreat":
			storm = true
	var go_keep: bool = _wave_has_siege(w) or _column_push or storm or (keep_ok and enemy.keep.hp < enemy.keep.max_hp * 0.6)
	if not go_keep and keep_ok and int(w.id) >= int(P.keep_wave):
		go_keep = _enemy_power_near(enemy.keep.pos, 300.0) < power_of(w.regs) * 0.3
	if go_keep and keep_ok:
		return enemy.keep
	# economic raid: farms, camps, houses, then military, nearest to the wave
	var best: Building = null
	var bs := INF
	for b: Building in eco.buildings_of(enemy.id):
		var pri := 1.0
		match b.role():
			&"farm", &"camp":
				pri = 0.6
			&"house":
				pri = 0.8
			&"barracks", &"range", &"stable", &"workshop":
				pri = 1.0
			&"keep":
				pri = 2.2
			&"wall", &"gate":
				continue
			_:
				pri = 1.4
		var s: float = eco.flat(b.pos, w.center) * pri
		if s < bs:
			bs = s
			best = b
	return best if best else (enemy.keep if keep_ok else null)


func _wave_long_range(w: Dictionary) -> bool:
	for r: Regiment in w.regs:
		if r.role() == &"siege" and r.siege_engine and r.siege_engine.alive \
				and float(Defs.unit(r.type).get("missile", {}).get("range", 0.0)) >= 250.0:
			return true
	return false


func _wave_has_siege(w: Dictionary) -> bool:
	for r: Regiment in w.regs:
		if r.role() == &"siege":
			return true
	return false


func _wave_siege(w: Dictionary) -> void:
	var foes := _enemy_regs_near(w.center, 150.0)
	if not foes.is_empty() and _enemy_power_near(w.center, 150.0) > 15.0:
		w.state = &"engage"
		_wave_engage(w)
		return
	var target := _primary_target(w)
	if target == null:
		# nothing left to burn: hunt remaining soldiers
		var any := _enemy_regs_near(w.center, 2000.0)
		if not any.is_empty():
			Game.sim.ai_command(fid, w.regs, &"attack", any[0].center)
		return
	if eco.flat(w.center, target.pos) > (460.0 if _wave_long_range(w) else 320.0):
		w.state = &"march"
		return
	if Game.time - float(w.t_order) < 6.0:
		return
	w.t_order = Game.time
	if tac and not enemy_walls and _wave_has_siege(w):
		_siege_with_engines(w, target)
		return
	# walls in the way? breach the nearest piece on the line
	var primary := target
	if enemy_walls and Game.time - float(w.path_t) > 10.0:
		w.path_t = Game.time
		w.breach = _blocking_wall(w.center, target)
	var br: Building = w.get("breach")
	if br and br.alive:
		primary = br
	if tac:
		# the sim's tactical layer picks gates/walls for rams and towers, buildings near the
		# goal for engines and men; we only steer the goal (breach first, then the target)
		_wave_cmd(w, w.regs, primary.pos, 20.0)
		return
	# towers shooting at us come first for engines and archers
	var tower := _nearest_enemy_tower(w.center, 170.0)
	var secondary := _nearest_enemy_building(w.center, primary)
	var i := 0
	for r: Regiment in w.regs:
		var role := r.role()
		var tb: Building = primary
		if role == &"siege":
			tb = tower if tower and r.type != &"BatteringRam" else primary
		elif role == &"ranged":
			tb = tower if tower else primary
		elif role == &"cavalry" and secondary:
			tb = secondary
		elif i % 3 == 2 and secondary and primary == target:
			tb = secondary
		i += 1
		if r.order_building != tb or r.order != Regiment.Order.ATTACK:
			Game.sim.order_attack_building([r], tb)


func _siege_with_engines(w: Dictionary, target: Building) -> void:
	## Trebuchets/mangonels bombard the target from range, rams go for it; the men form a
	## screen between the engines and the enemy base until the target is cracked (or the
	## defenders are gone), then everyone storms.
	var fighters: Array = []
	var rams: Array = []
	var my_pw := 0.0
	for r: Regiment in w.regs:
		if r.role() == &"siege":
			if not (r.siege_engine and r.siege_engine.alive):
				continue
			if float(Defs.unit(r.type).get("missile", {}).get("range", 0.0)) > 0.0:
				if r.order_building != target or r.order != Regiment.Order.ATTACK:
					Game.sim.order_attack_building([r], target)
			else:
				rams.append(r)
		else:
			fighters.append(r)
			my_pw += reg_power(r)
	var defenders := _enemy_power_near(target.pos, 280.0)
	var cracked: bool = target.hp < target.max_hp * 0.5
	var storm: bool = cracked or defenders < my_pw * 0.35 or fighters.is_empty()
	var dir: Vector3 = w.center - target.pos
	dir.y = 0.0
	dir = dir.normalized() if dir.length() > 1.0 else -_enemy_dir()
	var screen: Vector3 = Game.terrain.ground(target.pos + dir * 220.0)
	for r: Regiment in rams:
		if storm:
			if r.order_building != target or r.order != Regiment.Order.ATTACK:
				Game.sim.order_attack_building([r], target)
		elif eco.flat(r.center, screen) > 40.0 and r.order != Regiment.Order.MOVE:
			Game.sim.order_move([r], Game.terrain.ground(screen + dir * 25.0), atan2(-dir.x, -dir.z))
	if fighters.is_empty():
		return
	_wave_cmd(w, fighters, target.pos if storm else screen, 20.0 if storm else 30.0)


func _blocking_wall(from: Vector3, target: Building) -> Building:
	var path: PackedVector3Array = Game.nav.find_path(from, target.pos, fid) if Game.nav else PackedVector3Array()
	if not path.is_empty():
		var end := path[path.size() - 1]
		if eco.flat(target.closest_point(end), end) < 14.0:
			return null
	# nearest wall-kit piece to the straight line from the wave to the target
	var best: Building = null
	var bd := INF
	var ab := target.pos - from
	ab.y = 0.0
	var L2 := maxf(1.0, ab.length_squared())
	for b: Building in eco.buildings_of(enemy.id):
		if not b.is_wall():
			continue
		var ap: Vector3 = b.pos - from
		ap.y = 0.0
		var t := clampf(ap.dot(ab) / L2, 0.0, 1.0)
		var d: float = (ap - ab * t).length() + eco.flat(b.pos, from) * 0.15
		if b.role() == &"gate":
			d -= 12.0
		if d < bd:
			bd = d
			best = b
	return best


func _nearest_enemy_tower(pos: Vector3, radius: float) -> Building:
	var best: Building = null
	var bd := radius
	for b: Building in eco.buildings_of(enemy.id):
		if b.complete and b.def().has("tower") and b.role() != &"keep":
			var d: float = eco.flat(b.pos, pos)
			if d < bd:
				bd = d
				best = b
	return best


func _nearest_enemy_building(pos: Vector3, not_this: Building) -> Building:
	var best: Building = null
	var bd := 260.0
	for b: Building in eco.buildings_of(enemy.id):
		if b == not_this or b.is_wall():
			continue
		var d: float = eco.flat(b.pos, pos)
		if d < bd:
			bd = d
			best = b
	return best


func _retreat(w: Dictionary, defend_home: bool) -> void:
	w.state = &"retreat"
	w.t0 = Game.time
	for r: Regiment in w.get("join", []):
		r.user.erase("ai.wave")
	w["join"] = []
	var regs: Array = w.regs
	Game.sim.ai_command(fid, regs, &"retreat", staging)
	if defend_home:
		for r: Regiment in regs:
			r.user.erase("ai.wave")
		waves.erase(w)


# ===========================================================================
# Scouting
# ===========================================================================
func _scout() -> void:
	var mine := _my_regs()
	var kp := keep_pos()
	for e in Game.sim.regiments:
		if not Game.enemies(e.faction, fid) or e.alive_count() == 0:
			continue
		if seen.has(e.id):
			continue
		var vis: bool = eco.flat(e.center, kp) < _base_r + 200.0
		if not vis:
			for r in mine:
				if eco.flat(r.center, e.center) < 260.0:
					vis = true
					break
		if vis:
			seen[e.id] = e.type
	if not enemy_walls and enemy:
		for b: Building in eco.buildings_of(enemy.id):
			if b.is_wall() and b.def().has("prop"):
				for r in mine:
					if eco.flat(r.center, b.pos) < 320.0:
						enemy_walls = true
						break
			if enemy_walls:
				break
	# scouting run with light horse
	if scout_reg and (scout_reg.alive_count() == 0 or scout_reg.routing):
		scout_reg.user.erase("ai.scout")
		scout_reg = null
	if scout_reg:
		if eco.flat(scout_reg.center, scout_pt) < 50.0 or Game.time - scout_t > 150.0:
			for e in _enemy_regs_near(scout_pt, 320.0):
				seen[e.id] = e.type
			if enemy:
				for b: Building in eco.buildings_of(enemy.id):
					if b.is_wall() and b.def().has("prop") and eco.flat(b.pos, scout_pt) < 350.0:
						enemy_walls = true
			Game.sim.order_move([scout_reg], staging, 0.0, -1.0, true)
			scout_reg.user.erase("ai.scout")
			scout_reg = null
		return
	if Game.time > 240.0 and Game.time - scout_t > 210.0 and threat_power <= 0.0:
		var best: Regiment = null
		for r in mine:
			if r.role() == &"cavalry" and not _in_wave(r) and not Defs.unit(r.type).get("general", false):
				if best == null or unit_power(r.type) < unit_power(best.type):
					best = r
		if best:
			scout_reg = best
			scout_t = Game.time
			best.user["ai.scout"] = true
			var ek := _enemy_keep_pos()
			scout_pt = Game.terrain.ground(ek - _enemy_dir() * 230.0 + _enemy_dir().cross(Vector3.UP) * randf_range(-120, 120))
			Game.sim.order_move([best], scout_pt, atan2(_enemy_dir().x, _enemy_dir().z), -1.0, true)


# ===========================================================================
# Log
# ===========================================================================
func describe() -> String:
	var regs := _my_regs()
	var home := 0
	for r in regs:
		if not _in_wave(r):
			home += 1
	var ws := []
	for w in waves:
		ws.append("%s#%d %d/%d d=%d" % [w.state, w.id, int(power_of(w.regs)), int(w.start), int(eco.flat(w.center, _enemy_keep_pos()))])
	var mix := _enemy_mix()
	return "AI F%d %s %s/%s column=%s regs=%d home=%d waves=%d %s threat=%d siege_train=%d seen inf%.0f%% rng%.0f%% cav%.0f%% walls=%s reserve=%s unstuck=%d/%d wish=%s" % [
		fid, f.culture, P.name, String(style) + ("/total-war" if total_war() else ""),
		("-" if column.is_empty() else "%s:%d+%d@%d" % [column.state, column.eng.size(), column.esc.size(),
			int(eco.flat(column.eng[0].center, _enemy_keep_pos())) if not column.eng.is_empty() else -1]), regs.size(), home, wave_count, str(ws), int(threat_power), siege_train.size(),
		mix.inf * 100.0, mix.ranged * 100.0, mix.cav * 100.0, str(enemy_walls), str(reserve.keys()), _unstuck, _nudged, ",".join(_last_wish.slice(0, 4).map(func(it: Dictionary) -> String: return String(it.type) + ("!" if it.get("important", false) else "") + ("x" if float(_spot_fail.get(it.type, -1.0)) > Game.time else "")))]
