class_name CampaignSimApi
extends Node
## Campaign simulation: time, realms, fiefs (economy, Age-of-Empires style construction,
## recruit pools), lords and their warbands (AI: patrol, raid, besiege, defend, armies),
## diplomacy, encounters, auto-resolve, battle results and save/load.
## Real module: res://campaign/sim/campaign_sim.gd. This base is a small working fallback
## (two realms, a handful of fiefs, straight-line travel, one hostile warband).
## Contract: campaign/CAMPAIGN.md.

signal day_passed(day: int)
signal encounter_started(enc: Dictionary)      ## the player's party met hostiles / was attacked
signal encounter_resolved(result: Dictionary)
signal settlement_changed(s: Settlement)       ## owner, buildings, siege, raid state
signal war_declared(a: int, b: int)
signal peace_made(a: int, b: int)
signal party_destroyed(p: Party)
signal message(text: String, kind: StringName, pos: Vector2)  ## kind: &"info" &"war" &"good" &"bad"

const DAY_SECONDS := 8.0        ## real seconds per campaign day at speed 1
var speed := 1.0                ## 0 paused, 1, 3 (UI speed buttons)
var state: CampaignState
var map: CampaignMapApi
var _day_i := -1


# ------------------------------------------------------------------ lifecycle
## Build a fresh campaign. opts: {faction: &"jerusalem"|&"ayyubids"|..., player_name, seed,
## difficulty 0..3, army_scale}. The player starts as a lord holding ONE castle.
func new_campaign(opts: Dictionary) -> CampaignState:
	var s := CampaignState.new()
	s.seed = int(opts.get("seed", 1187))
	s.options = opts.duplicate()
	var fj := _fac(s, 0, &"jerusalem", "Kingdom of Jerusalem", &"crusader")
	var fa := _fac(s, 1, &"ayyubids", "Ayyubid Sultanate", &"sultanate")
	fj.at_war = [1]
	fa.at_war = [0]
	var sites := [["Jerusalem", &"city", 31.778, 35.235, 0], ["Acre", &"city", 32.927, 35.082, 0],
		["Kerak", &"castle", 31.181, 35.701, 0], ["Montfort", &"castle", 33.044, 35.229, 0],
		["Damascus", &"city", 33.513, 36.292, 1], ["Ajloun", &"castle", 32.326, 35.727, 1],
		["Bethlehem", &"village", 31.705, 35.200, 0], ["Daraa", &"village", 32.618, 36.102, 1]]
	for e in sites:
		var st := Settlement.new()
		st.id = s.next_id()
		st.name = e[0]
		st.key = StringName(String(e[0]).to_lower())
		st.kind = e[1]
		st.lat = e[2]
		st.lon = e[3]
		st.faction = e[4]
		st.culture = s.faction(st.faction).culture
		st.pos = map.geo_to_map(st.lat, st.lon) if map else Vector2(st.lon * 93.3, -st.lat * 110.6)
		st.walls = 2 if st.kind == &"city" else (1 if st.kind == &"castle" else 0)
		st.stock = {&"food": 300.0, &"wood": 200.0, &"stone": 100.0, &"gold": 100.0}
		s.settlements.append(st)
	var fk := StringName(opts.get("faction", &"jerusalem"))
	var fid := int(opts.get("faction_id", 1 if fk in [&"ayyubids", &"sultanate"] else 0))
	var pname := String(opts.get("player_name", ""))
	if pname == "":
		pname = "Sir Hugh" if fid == 0 else "Emir Yusuf"
	var pl := _lord(s, pname, fid)
	pl.is_player = true
	pl.gold = 1000.0
	s.player_lord = pl.id
	s.player_faction = pl.faction
	s.faction(pl.faction).is_player = true
	var home := s.settlements[3] if pl.faction == 0 else s.settlements[5]
	home.owner = pl.id
	pl.fiefs.append(home.id)
	var pp := _party(s, pl, home.pos + Vector2(4, 4), [{"unit": &"Spearmen" if pl.faction == 0 else &"Ahdath", "count": 40},
		{"unit": &"Archers" if pl.faction == 0 else &"Bowmen", "count": 20}])
	var foe := _lord(s, "Raiding emir" if pl.faction == 0 else "Raiding baron", 1 - pl.faction)
	var fp := _party(s, foe, home.pos + Vector2(60, 30), [{"unit": &"Ahdath" if pl.faction == 0 else &"Spearmen", "count": 50},
		{"unit": &"Mamluks" if pl.faction == 0 else &"Knights", "count": 10}])
	fp.dest = pp.pos
	fp.state = &"move"
	fp.target = {"kind": &"party", "id": pp.id}
	return s


## Begin simulating `s` (new or loaded). The scene root calls this after the map is built.
func start(s: CampaignState) -> void:
	state = s
	_day_i = int(s.day)


func _fac(s: CampaignState, i: int, key: StringName, nm: String, culture: StringName) -> CampFaction:
	var f := CampFaction.new()
	f.id = i
	f.key = key
	f.name = nm
	f.culture = culture
	f.color = Defs.culture_color(culture)
	s.factions.append(f)
	return f


func _lord(s: CampaignState, nm: String, fid: int) -> Lord:
	var l := Lord.new()
	l.id = s.next_id()
	l.name = nm
	l.faction = fid
	l.culture = s.faction(fid).culture
	l.model = &"Knight" if l.culture == &"crusader" else &"Faris"
	s.lords.append(l)
	return l


func _party(s: CampaignState, l: Lord, pos: Vector2, troops: Array) -> Party:
	var p := Party.new()
	p.id = s.next_id()
	p.leader = l.id
	p.faction = l.faction
	p.name = "%s's warband" % l.name
	p.pos = pos
	p.dest = pos
	for t in troops:
		p.troops.append({"unit": t.unit, "count": int(t.count), "wounded": 0, "xp": 0.0})
	l.party = p.id
	s.parties.append(p)
	return p


# ------------------------------------------------------------------ time
func _process(delta: float) -> void:
	if state == null or speed <= 0.0 or not state.encounter.is_empty():
		return
	tick(delta / DAY_SECONDS * speed)


## Advance the campaign by `days` (also used headless: `--campaign-days N`).
func tick(days: float) -> void:
	state.day += days
	for p in state.parties:
		if p.state == &"move" or p.state == &"follow":
			if p.state == &"follow" or not p.target.is_empty():
				var tp := state.party(int(p.target.get("id", -1))) if p.target.get("kind") == &"party" else null
				if tp:
					p.dest = tp.pos
			var v := p.dest - p.pos
			var step := 30.0 * days      # km per day
			p.pos = p.dest if v.length() <= step else p.pos + v.normalized() * step
			if p.pos.distance_to(p.dest) < 0.01 and p.target.is_empty():
				p.state = &"idle"
	_check_encounters()
	if int(state.day) != _day_i:
		_day_i = int(state.day)
		day_passed.emit(_day_i)


func _check_encounters() -> void:
	var me := state.player_party()
	if me == null or not state.encounter.is_empty():
		return
	for p in state.parties:
		if p == me or p.faction == me.faction or p.size() <= 0:
			continue
		var f := state.faction(me.faction)
		if f and f.is_enemy(p.faction) and p.pos.distance_to(me.pos) < 2.0:
			state.encounter = {"id": state.next_id(), "kind": &"field", "pos": me.pos,
				"attackers": [p.id], "defenders": [me.id], "settlement": -1, "player_side": 1}
			encounter_started.emit(state.encounter)
			return


# ------------------------------------------------------------------ player orders
func move_to(p: Party, pos: Vector2) -> void:
	p.target = {}
	p.dest = pos
	p.path = map.find_path(p.pos, pos) if map else PackedVector2Array([p.pos, pos])
	p.path_i = 0
	p.state = &"move"


func engage(p: Party, target: Party) -> void:
	p.target = {"kind": &"party", "id": target.id}
	p.state = &"move"


func enter(p: Party, s: Settlement) -> void:
	move_to(p, s.pos)
	p.target = {"kind": &"settlement", "id": s.id}


func besiege(p: Party, s: Settlement) -> void:
	enter(p, s)


func raid(p: Party, s: Settlement) -> void:
	enter(p, s)


func leave(p: Party) -> void:
	p.state = &"idle"
	p.settlement = -1


# ------------------------------------------------------------------ fiefs
## Buildings a fief can construct/upgrade: [{type, name, level, max_level, cost: {res: n}, days, desc, ok: bool, reason}]
func buildings_for(_s: Settlement) -> Array:
	return []


func build(_s: Settlement, _type: StringName) -> bool:
	return false


## Troops on offer: [{unit, count, cost: {gold: n, food: n}}]
func recruit_options(s: Settlement) -> Array:
	var out := []
	for u in Defs.units_of(s.culture):
		var d := Defs.unit(u)
		if d.get("role", &"") in [&"worker", &"hero", &"siege"]:
			continue
		out.append({"unit": u, "count": 20, "cost": {&"gold": 3.0 * float(d.get("size", 20))}})
	return out


func recruit(s: Settlement, p: Party, unit: StringName, count: int) -> bool:
	var l := state.lord(p.leader)
	var cost := 3.0 * count
	if l == null or l.gold < cost:
		return false
	l.gold -= cost
	for t in p.troops:
		if t.unit == unit:
			t.count += count
			return true
	p.troops.append({"unit": unit, "count": count, "wounded": 0, "xp": 0.0})
	settlement_changed.emit(s)
	return true


## Daily income/upkeep summary for a lord: {gold: +n, food: +n, ...}
func income_of(_l: Lord) -> Dictionary:
	return {}


# ------------------------------------------------------------------ encounters and battles
## Strength estimate used by AI and auto-resolve.
func power_of(p: Party) -> float:
	var pw := 0.0
	for t in p.troops:
		var d := Defs.unit(t.unit)
		pw += (int(t.count) - int(t.get("wounded", 0))) * (float(d.get("attack", 5.0)) + float(d.get("defense", 5.0)) + float(d.get("hp", 60.0)) * 0.1)
	return pw


## Resolve an encounter without a battle. Returns a result (format in CAMPAIGN.md).
func auto_resolve(enc: Dictionary) -> Dictionary:
	var sides := [enc.get("attackers", []), enc.get("defenders", [])]
	var pw := [0.0, 0.0]
	for i in 2:
		for pid in sides[i]:
			var p := state.party(pid)
			if p:
				pw[i] += power_of(p)
	var win := 0 if pw[0] * randf_range(0.8, 1.2) >= pw[1] * randf_range(0.8, 1.2) else 1
	var res := {"encounter": enc.get("id", -1), "winner": win, "auto": true, "sides": []}
	for i in 2:
		var loss := 0.15 if i == win else 0.55
		var left := []
		for pid in sides[i]:
			var p := state.party(pid)
			if p == null:
				continue
			for t in p.troops:
				left.append({"party": pid, "unit": t.unit, "count": int(round(t.count * (1.0 - loss)))})
		res.sides.append({"troops_left": left})
	return res


## Apply a battle/auto-resolve result: casualties, captured lords, fled/destroyed parties,
## captured settlement. Clears state.encounter and emits encounter_resolved.
func apply_result(res: Dictionary) -> void:
	for side in res.get("sides", []):
		var by_party := {}
		for t in side.get("troops_left", []):
			var pid := int(t.get("party", -1))
			if not by_party.has(pid):
				by_party[pid] = []
			by_party[pid].append({"unit": t.unit, "count": int(t.count), "wounded": int(t.get("wounded", 0)), "xp": 0.0})
		for pid in by_party:
			var p := state.party(pid)
			if p:
				p.troops = by_party[pid].filter(func(x: Dictionary) -> bool: return int(x.count) > 0)
	for p in state.parties.duplicate():
		if p.size() <= 0 and not p.troops.is_empty() or (p.size() <= 0 and p.leader >= 0 and not state.lord(p.leader).is_player):
			state.parties.erase(p)
			party_destroyed.emit(p)
	state.last_result = res
	state.encounter = {}
	encounter_resolved.emit(res)


## Leave the encounter without fighting (the player's party breaks away; may cost troops).
func retreat(_enc: Dictionary) -> void:
	var me := state.player_party()
	if me:
		me.pos += Vector2(randf_range(-8, 8), randf_range(-8, 8))
	state.encounter = {}


# ------------------------------------------------------------------ persistence
func save(_path: String) -> bool:
	return false


func load_state(_path: String) -> CampaignState:
	return null
