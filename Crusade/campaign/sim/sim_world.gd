extends RefCounted
## Builds a new campaign (May 1187) from campaign/data/world_1187.gd: realms, lords, fiefs and
## villages placed with map.geo_to_map(), garrisons, warbands, the player's lord and castle.

const World = preload("res://campaign/data/world_1187.gd")
const Rules = preload("res://campaign/data/fief_rules.gd")


static func new_stats() -> Dictionary:
	return {"battles": 0, "player_battles": 0, "sieges": 0, "assaults": 0, "starved": 0, "captures": 0,
		"captures_by": {}, "raids": 0, "lords_captured": 0, "ransoms": 0, "wars": 0, "truces": 0,
		"caravans": 0, "caravans_lost": 0, "caravans_done": 0, "bandits": 0, "stuck": 0, "armies": 0,
		"built": 0, "recruited": 0, "men_lost": 0, "fever": 0, "capture_log": [], "deserted": 0}


static func build(sim, opts: Dictionary) -> CampaignState:
	var st := CampaignState.new()
	st.seed = int(opts.get("seed", 1187))
	st.options = opts.duplicate()
	st.day = 0.0
	sim.state = st
	sim.rng.seed = hash(st.seed * 7919 + 17)
	var rng: RandomNumberGenerator = sim.rng
	st.user["stats"] = new_stats()
	st.user["battles"] = []
	st.user["events_done"] = []
	# ---------------------------------------------------------------- realms
	var fid := {}
	for i in World.REALMS.size():
		var r: Dictionary = World.REALMS[i]
		var f := CampFaction.new()
		f.id = i
		f.key = r.key
		f.name = r.name
		f.culture = r.culture
		f.color = r.color
		f.banner = r.banner
		f.treasury = float(r.get("treasury", 2000.0))
		f.user["minor"] = bool(r.get("minor", false))
		f.user["revenue"] = float(r.get("revenue", 0.0))
		f.user["levy"] = float(r.get("levy", 1.0))
		st.factions.append(f)
		fid[r.key] = i
	for i in World.REALMS.size():
		var r: Dictionary = World.REALMS[i]
		var f := st.factions[i]
		var allies: Array = []
		for k in r.get("allies", []):
			allies.append(int(fid[k]))
		f.user["allies"] = allies
		f.user["war_since"] = {}
		for k in r.get("war", []):
			var other := int(fid[k])
			if not other in f.at_war:
				f.at_war.append(other)
			f.user.war_since[other] = -30.0
	# ---------------------------------------------------------------- the player's choice
	var pkey := StringName(str(opts.get("faction", "jerusalem")))
	if opts.has("faction_id"):
		var fi := int(opts.faction_id)
		if fi >= 0 and fi < st.factions.size():
			pkey = st.factions[fi].key
	if not fid.has(pkey) or bool(World.REALMS[fid[pkey]].get("minor", false)):
		pkey = &"jerusalem"
	var pfac := int(fid[pkey])
	var as_ruler := StringName(str(opts.get("start", "lord"))) == &"ruler"
	var home_key: StringName = World.PLAYER_START.get(pkey, &"")
	# ---------------------------------------------------------------- lords
	var lid := {}
	for key in World.LORDS:
		var d: Dictionary = World.LORDS[key]
		var l := Lord.new()
		l.id = st.next_id()
		l.key = key
		l.name = d.name
		l.title = d.title
		l.faction = int(fid[d.realm])
		l.culture = st.factions[l.faction].culture
		l.model = d.get("model", &"Knight")
		l.renown = float(d.get("renown", 100))
		l.gold = float(d.get("gold", 1000))
		for t in d.get("traits", {}):
			l.traits[t] = int(d.traits[t])
		l.user["men"] = int(d.get("men", 100))
		l.user["comp"] = d.get("comp", &"crusader")
		sim.add_lord(l)
		lid[key] = l.id
	for i in World.REALMS.size():
		st.factions[i].ruler = int(lid[World.REALMS[i].ruler])
	var player: Lord = null
	if as_ruler:
		player = sim.L(st.factions[pfac].ruler)
		var pn := str(opts.get("player_name", ""))
		if pn != "":
			player.name = pn
	else:
		player = Lord.new()
		player.id = st.next_id()
		player.key = &"player"
		player.faction = pfac
		player.culture = st.factions[pfac].culture
		player.name = str(opts.get("player_name", ""))
		if player.name == "":
			player.name = World.PLAYER_NAMES[player.culture]
		player.model = &"Knight" if player.culture == &"crusader" else &"Faris"
		player.renown = 30.0
		player.gold = 1500.0 - 300.0 * clampi(int(opts.get("difficulty", 1)) - 1, -1, 2)
		player.traits = {&"valor": 0, &"mercy": 0, &"honor": 0, &"calculating": 0}
		player.user["men"] = 52
		player.user["comp"] = &"start_crusader" if player.culture == &"crusader" else &"start_sultanate"
		sim.add_lord(player)
	player.is_player = true
	st.player_lord = player.id
	st.player_faction = pfac
	st.factions[pfac].is_player = true
	# ---------------------------------------------------------------- fiefs and villages
	var sid := {}
	for d: Dictionary in World.FIEFS:
		var holder: Lord = sim.L(int(lid[d.lord]))
		if not as_ruler and d.key == home_key:
			holder = player
		var s := _settlement(sim, st, d.name, d.key, d.kind, float(d.lat), float(d.lon), holder)
		s.walls = int(d.walls)
		s.prosperity = float(d.pros)
		s.population = int(d.pop)
		s.loyalty = 0.75
		var b := {&"keep": int(d.keep), &"walls": s.walls, &"barracks": 1}
		if s.kind == &"city":
			b.merge({&"range": 1, &"market": 1, &"temple": 1, &"farms": 1, &"militia": 1, &"stables": 1})
		else:
			b.merge({&"temple": 1 if s.culture == &"crusader" else 0})
		for k in d.get("b", {}):
			b[k] = int(d.b[k])
		s.buildings = b
		var big := s.kind == &"city"
		s.stock = {&"food": 900.0 if big else 420.0, &"wood": 260.0 if big else 140.0,
			&"stone": 240.0 if big else 120.0, &"gold": 200.0 if big else 70.0}
		var room: int = sim.eco.garrison_room(s)
		var gn := int(room * (0.55 if big else 0.70) * (0.8 + 0.3 * s.prosperity))
		if holder == player and not as_ruler:
			gn = 45
		s.garrison = sim.make_troops(World.COMPS[&"garrison_" + String(s.culture)], gn, 20.0)
		s.militia = int(sim.eco.militia_room(s) * 0.7)
		st.settlements.append(s)
		sid[d.key] = s.id
		holder.fiefs.append(s.id)
		for v: Array in d.v:
			var vs := _settlement(sim, st, v[0], StringName(String(v[0]).to_lower().replace(" ", "_")), &"village",
				float(v[1]), float(v[2]), holder)
			vs.bound_to = s.id
			vs.prosperity = clampf(s.prosperity + rng.randf_range(-0.1, 0.1), 0.2, 0.95)
			vs.population = rng.randi_range(250, 900)
			vs.user["spec"] = v[3]
			if v[3] == &"fish":
				vs.user["marsh"] = true
			vs.militia = rng.randi_range(10, 24)
			vs.stock = {&"food": 20.0, &"wood": 0.0, &"stone": 0.0, &"gold": 0.0}
			st.settlements.append(vs)
	sim.reindex()
	for s in st.settlements:
		if s.is_fief():
			sim.eco.refill(s, 10.0)
			sim.eco.recompute(s)
		else:
			sim.eco.recompute(s)
	# ---------------------------------------------------------------- warbands
	for l in st.lords:
		var men := int(l.user.get("men", 0))
		if men <= 0:
			continue
		if not l.is_player:
			men = int(men * float(World.REALMS[l.faction].get("levy", 1.0)))
		var home: Settlement = sim.S(l.fiefs[0]) if not l.fiefs.is_empty() else null
		if home == null:
			var rl: Lord = sim.L(st.factions[l.faction].ruler)
			home = sim.S(rl.fiefs[0]) if rl and not rl.fiefs.is_empty() else null
		var pos: Vector2 = home.pos if home else sim.map.geo_to_map(33.0, 36.0)
		var comp: Dictionary = World.COMPS.get(l.user.get("comp", &"crusader"), World.COMPS[l.culture])
		var p: Party = sim.new_party(&"lord", l.faction, l.id, pos + Vector2(rng.randf_range(-2, 2), rng.randf_range(-2, 2)),
			sim.make_troops(comp, men, 60.0 if not l.is_player else 20.0), _party_name(l))
		p.food = rng.randf_range(9.0, 14.0)
		p.morale = 0.75
		if l.is_player and home:
			sim.enter_settlement(p, home)
		l.user.erase("men")
	_title_player(sim, st, player, as_ruler)
	# ---------------------------------------------------------------- the land stirs
	for i in 8:
		sim.brain.spawn_bandits()
	sim.brain.events()
	return st


static func _settlement(sim, st: CampaignState, nm: String, key: StringName, kind: StringName, lat: float, lon: float, holder: Lord) -> Settlement:
	var s := Settlement.new()
	s.id = st.next_id()
	s.name = nm
	s.key = key
	s.kind = kind
	s.lat = lat
	s.lon = lon
	s.owner = holder.id
	s.faction = holder.faction
	s.culture = st.factions[holder.faction].culture
	var p: Vector2 = sim.map.geo_to_map(lat, lon) if sim.map else Vector2(lon * 93.3, -lat * 110.6)
	s.pos = sim.land_pos(p)
	return s


static func _party_name(l: Lord) -> String:
	return "%s's warband" % l.name if l.culture == &"crusader" else "%s's askar" % l.name


static func _title_player(sim, st: CampaignState, l: Lord, as_ruler: bool) -> void:
	if as_ruler or l.fiefs.is_empty():
		return
	var s: Settlement = sim.S(l.fiefs[0])
	l.title = ("Lord of %s" if l.culture == &"crusader" else "Emir of %s") % s.name
	var p: Party = sim.P(l.party)
	if p:
		p.name = _party_name(l)
