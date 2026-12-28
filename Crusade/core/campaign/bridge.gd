class_name CampaignBridge
extends RefCounted
## Campaign <-> battle seam. An encounter on the campaign map becomes a BattleSetup:
##   &"conquest": each side starts from one castle with the warband that marched there and
##                builds/recruits with a war chest (the RTS battle the game is built around);
##   &"field":    pitched battle with the warbands only;
##   &"siege":    automatic when the encounter is at a walled fief.
## When the battle ends the survivors (and men recruited during the battle) go back to their
## parties and Game returns to the campaign scene, which applies the result.
## Battle faction 0 is always the player's side.

const MILITIA_UNIT := {&"crusader": &"Spearmen", &"sultanate": &"Ahdath"}
const SCENE := "res://Campaign.tscn"
const RETINUE := {&"crusader": &"DukesLances", &"sultanate": &"EmirsAskar"}
const RULER_RETINUE := {&"crusader": &"KingsRetinue", &"sultanate": &"SultansHalqa"}


## UI entry point for the encounter menu: &"conquest" &"field" &"siege" &"auto" &"retreat".
static func choose(enc: Dictionary, mode: StringName) -> void:
	var sim := Game.csim
	if sim == null or Game.campaign == null:
		return
	match mode:
		&"auto":
			sim.apply_result(sim.auto_resolve(enc))
		&"retreat":
			sim.retreat(enc)
		_:
			start_battle(enc, mode)


static func start_battle(enc: Dictionary, mode: StringName) -> void:
	var st := Game.campaign
	if Game.csim:
		Game.csim.save("user://saves/autosave.json")
	var setup := battle_for(enc, mode)
	st.user["battle_pending"] = true
	var Flow = load("res://ui/flow.gd") if ResourceLoader.exists("res://ui/flow.gd") else null
	if Flow:
		Flow.start_battle(setup)
	else:
		Game.start_battle(setup)


## Party ids of the player's side and the enemy side of an encounter.
static func sides_of(enc: Dictionary) -> Array:
	var a: Array = enc.get("attackers", [])
	var d: Array = enc.get("defenders", [])
	return [a, d] if int(enc.get("player_side", 0)) == 0 else [d, a]


static func battle_for(enc: Dictionary, mode: StringName) -> BattleSetup:
	var st := Game.campaign
	var s := BattleSetup.new()
	var pos: Vector2 = enc.get("pos", Vector2.ZERO)
	var town := st.settlement(int(enc.get("settlement", -1)))
	if town and town.is_fief() and mode != &"field" and int(enc.get("siege", 1)) != 0 and enc.get("kind", &"") == &"siege":
		mode = &"siege"
	s.mode = mode
	s.seed = absi(hash(int(enc.get("id", 0)) * 7919 + int(st.day))) % 100000
	s.biome = Game.cmap.biome_at(pos) if Game.cmap else &"levant"
	s.name = _battle_name(st, pos, town, mode)
	s.difficulty = int(st.options.get("difficulty", 1))
	s.army_scale = float(st.options.get("army_scale", 1.0))
	s.map_size = 1536.0 if mode == &"conquest" else 1024.0
	# campaign hour -> battle light (battles happen between dawn and dusk)
	s.time_of_day = clampf(fposmod(st.day, 1.0), 0.27, 0.72)
	s.weather = StringName(st.user.get("weather", &"clear"))
	var parties := sides_of(enc)
	var spawned := [{}, {}]
	var garrison := {}        # town side: garrison men per unit (+ militia under MILITIA_UNIT)
	var militia := [&"", 0]
	var town_side := -1
	s.sides = []
	for i in 2:
		var culture := _side_culture(st, parties[i], town if i == 1 else null)
		var side := {"culture": culture, "player": i == 0, "ai": i != 0, "army": []}
		var army: Array = side.army
		var men := {}
		for pid in parties[i]:
			var p := st.party(pid)
			if p == null:
				continue
			for t in p.troops:
				var n := int(t.count) - int(t.get("wounded", 0))
				if n > 0:
					men[t.unit] = int(men.get(t.unit, 0)) + n
			var l := st.lord(p.leader)
			if l:
				var f := st.faction(l.faction)
				var ret: StringName = (RULER_RETINUE if f and f.ruler == l.id else RETINUE).get(culture, &"")
				if ret != &"":
					army.append({"unit": ret, "count": 1})
		# the defending fief's garrison and militia fight in sieges (and battles at its gates)
		if town and town.is_fief() and _is_town_side(st, parties[i], town, i):
			town_side = i
			for t in town.garrison:
				var gn := int(t.count) - int(t.get("wounded", 0))
				if gn > 0:
					men[t.unit] = int(men.get(t.unit, 0)) + gn
					garrison[t.unit] = int(garrison.get(t.unit, 0)) + gn
			# the townsmen man the walls too
			if town.militia > 0:
				var mu: StringName = MILITIA_UNIT.get(town.culture, &"Spearmen")
				men[mu] = int(men.get(mu, 0)) + town.militia
				militia = [mu, town.militia]
			side["siege_role"] = &"defender"
		elif mode == &"siege":
			side["siege_role"] = &"attacker"
		for u in men:
			var size := Defs.regiment_size(u, s.army_scale)
			var regs := maxi(1, int(round(float(men[u]) / maxf(1.0, size))))
			army.append({"unit": u, "count": regs})
			spawned[i][u] = men[u]
		if mode == &"conquest":
			side["resources"] = _war_chest(st, parties[i], i == 0)
		s.sides.append(side)
	s.campaign_ref = {"encounter": enc, "parties": parties, "men": spawned, "mode": mode,
		"town": town.id if town else -1, "town_side": town_side, "garrison": garrison, "militia": militia}
	return s


static func _is_town_side(st: CampaignState, pids: Array, town: Settlement, i: int) -> bool:
	for pid in pids:
		var p := st.party(pid)
		if p and p.faction == town.faction:
			return true
	return pids.is_empty() and i == 1


static func _side_culture(st: CampaignState, pids: Array, town: Settlement) -> StringName:
	for pid in pids:
		var p := st.party(pid)
		if p:
			var f := st.faction(p.faction)
			if f:
				return f.culture
	if town:
		return town.culture
	return &"sultanate"


static func _war_chest(st: CampaignState, pids: Array, player: bool) -> Dictionary:
	## Conquest battles start with supplies the warband carries plus part of its lord's purse.
	var gold := 150.0
	for pid in pids:
		var p := st.party(pid)
		var l := st.lord(p.leader) if p else null
		if l:
			var take := minf(l.gold * 0.25, 800.0)
			if player:
				l.gold -= take
			gold += take
	return {&"food": 400.0, &"wood": 400.0, &"stone": 200.0, &"gold": gold}


static func _battle_name(st: CampaignState, pos: Vector2, town: Settlement, mode: StringName) -> String:
	if town:
		return ("Siege of %s" if mode == &"siege" else "Battle before %s") % town.name
	var best: Settlement = null
	var bd := INF
	for s in st.settlements:
		var d := s.pos.distance_to(pos)
		if d < bd:
			bd = d
			best = s
	return "Battle near %s" % best.name if best else "Battle in the Holy Land"


# ------------------------------------------------------------------ after the battle
## True while a battle launched from the campaign is running.
static func active() -> bool:
	return Game.campaign != null and Game.setup != null and not Game.setup.campaign_ref.is_empty()


## Collect the outcome of the running battle (call while its modules still exist).
## winner: battle faction id (0 player side) or -1 (left the field: counts as a defeat).
static func collect(winner: int) -> Dictionary:
	var ref: Dictionary = Game.setup.campaign_ref
	var enc: Dictionary = ref.encounter
	var alive := [{}, {}]
	if Game.sim:
		for so: Soldier in Game.sim.soldiers:
			if so.alive and so.faction >= 0 and so.faction < 2 and so.role != &"worker" and so.role != &"civilian":
				alive[so.faction][so.type] = int(alive[so.faction].get(so.type, 0)) + 1
	var player_side := int(enc.get("player_side", 0))
	var res := {"encounter": enc.get("id", -1), "auto": false, "mode": ref.get("mode", &"field"),
		"winner": -1, "sides": [{"troops_left": []}, {"troops_left": []}], "town": ref.get("town", -1)}
	if winner >= 0:
		# battle side -> encounter side (attackers 0, defenders 1)
		res.winner = player_side if winner == 0 else 1 - player_side
	else:
		res.winner = 1 - player_side
	var st := Game.campaign
	for i in 2:
		var enc_side := player_side if i == 0 else 1 - player_side
		var men: Dictionary = ref.men[i]
		var left: Array = res.sides[enc_side].troops_left
		var used := {}
		for pid in ref.parties[i]:
			var p := st.party(pid)
			if p == null:
				continue
			for t in p.troops:
				var u: StringName = t.unit
				var healthy := int(t.count) - int(t.get("wounded", 0))
				var ratio := clampf(float(alive[i].get(u, 0)) / maxf(1.0, float(men.get(u, 0))), 0.0, 1.0)
				var survivors := int(round(healthy * ratio))
				var lost := healthy - survivors
				# about a third of the fallen are wounded, not dead (more for the victors)
				var wounded := int(round(lost * (0.45 if enc_side == res.winner else 0.25)))
				left.append({"party": pid, "unit": u, "count": survivors + wounded + int(t.get("wounded", 0)),
					"wounded": wounded + int(t.get("wounded", 0))})
				used[u] = true
		# men recruited during an RTS battle who survived join the first party of their side
		if not ref.parties[i].is_empty():
			for u in alive[i]:
				var extra := int(alive[i][u]) - int(men.get(u, 0))
				if extra > 0 and not Defs.unit(u).get("hero", false) and Defs.unit(u).get("role", &"") != &"siege":
					left.append({"party": ref.parties[i][0], "unit": u, "count": extra, "wounded": 0})
	# the town's garrison and militia share their unit's survival rate
	var ts := int(ref.get("town_side", -1))
	if ts >= 0:
		var men_t: Dictionary = ref.men[ts]
		var ratio_of := func(u: StringName) -> float:
			return clampf(float(alive[ts].get(u, 0)) / maxf(1.0, float(men_t.get(u, 0))), 0.0, 1.0)
		var town_won: bool = (player_side if ts == 0 else 1 - player_side) == int(res.winner)
		var gl := []
		var gar: Dictionary = ref.get("garrison", {})
		var town_s := st.settlement(int(ref.get("town", -1))) if st else null
		for u in gar:
			var h := int(gar[u])
			var surv := int(round(h * ratio_of.call(u)))
			var wnd := int(round((h - surv) * (0.45 if town_won else 0.25)))
			var w0 := 0
			if town_s:
				for t in town_s.garrison:
					if t.unit == u:
						w0 += int(t.get("wounded", 0))
			gl.append({"unit": u, "count": surv + wnd + w0, "wounded": wnd + w0})
		res["garrison_left"] = gl
		var mil: Array = ref.get("militia", [&"", 0])
		if int(mil[1]) > 0:
			res["militia_left"] = int(round(int(mil[1]) * ratio_of.call(mil[0])))
	# a stormed town changes hands; a lord whose retinue was cut down is taken or wounded
	res["captured_town"] = ref.get("mode", &"") == &"siege" and res.winner == 0 and int(ref.get("town", -1)) >= 0
	for i in 2:
		var hero_alive := false
		for u in alive[i]:
			if Defs.unit(u).get("hero", false):
				hero_alive = true
		res.sides[player_side if i == 0 else 1 - player_side]["retinue_lost"] = not hero_alive
	return res


## Leave the battle and go back to the campaign map with this result.
static func finish(winner: int) -> void:
	var res := collect(winner)
	Game.campaign.user["pending_result"] = res
	Game.campaign.user.erase("battle_pending")
	Game.running = false
	Game.paused = false
	Game.time_scale = 1.0
	Game.to_campaign()
