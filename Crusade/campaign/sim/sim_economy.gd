extends RefCounted
## Fief economy (the Age-of-Empires half): village produce carried to fiefs by villagers,
## fief production and stocks, taxes and wages, construction queues, recruit pools, garrisons,
## troop upgrades, the AI stewards of fiefs, caravan trade.
## Numbers: campaign/data/fief_rules.gd. 1 food = one day's rations for 10 men.

const Rules = preload("res://campaign/data/fief_rules.gd")
const World = preload("res://campaign/data/world_1187.gd")

var sim     ## campaign_sim.gd


func _init(s) -> void:
	sim = s


# ------------------------------------------------------------------ small queries
func lvl(s: Settlement, type: StringName) -> int:
	if type == &"walls":
		return s.walls
	return int(s.buildings.get(type, 0))


func garrison_room(s: Settlement) -> int:
	return int(Rules.GARRISON_ROOM.get(s.kind, 60)) + 60 * lvl(s, &"keep")


func militia_room(s: Settlement) -> int:
	return int(Rules.MILITIA_ROOM.get(s.kind, 20)) + 40 * lvl(s, &"militia")


var _vill := {}
var _vill_state: CampaignState = null
var _vill_n := 0


func villages_of(s: Settlement) -> Array:
	## Villages bound to a fief (bindings never change; cached per campaign state).
	if _vill_state != sim.state or _vill_n != sim.state.settlements.size():
		_vill.clear()
		_vill_state = sim.state
		_vill_n = sim.state.settlements.size()
		for v in sim.state.settlements:
			if v.bound_to >= 0:
				if not _vill.has(v.bound_to):
					_vill[v.bound_to] = []
				_vill[v.bound_to].append(v)
	return _vill.get(s.id, [])


func owner_of(s: Settlement) -> Lord:
	var l: Lord = sim.L(s.owner)
	if l == null:
		var f: CampFaction = sim.F(s.faction)
		l = sim.L(f.ruler) if f else null
	return l


func upkeep_of(troops: Array, garrison := false) -> float:
	var g := 0.0
	for t in troops:
		g += int(t.count) * float(Rules.UPKEEP[sim.unit_tier(t.unit)]) * float(Rules.UPKEEP_CULTURE.get(Defs.unit(t.unit).get("culture", &""), 1.0))
	return g * (0.5 if garrison else 1.0)


func building_name(s: Settlement, type: StringName, level: int) -> String:
	var d: Dictionary = Rules.BUILDINGS.get(type, {})
	var names: Array = d.get("names", {}).get(s.culture, d.get("names", {}).get(&"crusader", []))
	if names.is_empty() or level <= 0:
		return String(type).capitalize()
	return str(names[clampi(level - 1, 0, names.size() - 1)])


# ------------------------------------------------------------------ production and taxes
func recompute(s: Settlement) -> void:
	## Production per day (shown by the UI). Villages: their own yield. Fiefs: own + villages.
	if s.is_fief():
		var pr := _fief_own(s)
		for v in villages_of(s):
			recompute(v)
			for k in v.production:
				pr[k] = float(pr.get(k, 0.0)) + float(v.production[k])
		s.production = pr
	else:
		s.production = _village_yield(s)


func _village_yield(v: Settlement) -> Dictionary:
	var out := {&"food": 0.0, &"wood": 0.0, &"stone": 0.0, &"gold": 0.0}
	if v.raided_until > sim.state.day:
		return out
	var fief: Settlement = sim.S(v.bound_to)
	var farms := lvl(fief, &"farms") if fief else 0
	out[&"food"] = (Rules.VILLAGE_FOOD[0] + Rules.VILLAGE_FOOD[1] * v.prosperity)
	var spec: StringName = v.user.get("spec", &"food")
	for k in Rules.VILLAGE_SPECIAL.get(spec, {}):
		out[k] = float(out.get(k, 0.0)) + float(Rules.VILLAGE_SPECIAL[spec][k]) * (0.6 + 0.8 * v.prosperity)
	out[&"food"] *= 1.0 + 0.2 * farms
	if fief:
		if spec == &"wood":
			out[&"wood"] += 2.0 * lvl(fief, &"lumber")
		elif spec == &"stone":
			out[&"stone"] += 2.0 * lvl(fief, &"quarry")
	return out


func _fief_own(s: Settlement) -> Dictionary:
	var base: Dictionary = Rules.FIEF_PRODUCE.get(s.kind, {})
	var out := {}
	for k in base:
		out[k] = float(base[k]) * (0.6 + 0.8 * s.prosperity)
	out[&"food"] = float(out.get(&"food", 0.0)) * (1.0 + 0.2 * lvl(s, &"farms"))
	out[&"wood"] = float(out.get(&"wood", 0.0)) + 4.0 * lvl(s, &"lumber")
	out[&"stone"] = float(out.get(&"stone", 0.0)) + 3.0 * lvl(s, &"quarry")
	out[&"gold"] = float(out.get(&"gold", 0.0)) + 5.0 * lvl(s, &"mine")
	if not s.siege.is_empty():
		for k in out:
			out[k] = float(out[k]) * 0.3
	return out


func tax_of(s: Settlement) -> float:
	## Gold per day the fief (with its villages) pays its lord, before the realm's share.
	var t: Array = Rules.TAX[s.kind]
	var g := float(t[0]) + float(t[1]) * s.prosperity
	var besieged := not s.siege.is_empty()
	if besieged:
		g *= 0.3
	for v in villages_of(s):
		if v.raided_until <= sim.state.day and not besieged:
			var vt: Array = Rules.TAX[&"village"]
			g += float(vt[0]) + float(vt[1]) * v.prosperity
	var mult := 1.0 + 0.15 * lvl(s, &"market") + 0.05 * lvl(s, &"keep")
	if lvl(s, &"temple") >= 3:
		mult += 0.10
	return g * mult * (0.5 + 0.5 * s.loyalty)


func fief_income(s: Settlement) -> Dictionary:
	if not s.is_fief():
		return {&"gold": 0.0, &"food": float(s.production.get(&"food", 0.0))}
	var tax := tax_of(s) * (1.0 - Rules.REALM_SHARE)
	var gu := upkeep_of(s.garrison, true)
	var eat := (s.troops_total()) / 10.0
	var pr: Dictionary = s.production
	return {&"gold": tax - gu, &"taxes": tax, &"garrison_upkeep": gu, &"food": float(pr.get(&"food", 0.0)) - eat,
		&"wood": float(pr.get(&"wood", 0.0)), &"stone": float(pr.get(&"stone", 0.0)), &"coffers": float(pr.get(&"gold", 0.0)),
		"lines": [["Taxes and rents", tax], ["Garrison wages", -gu]]}


func income_of(l: Lord) -> Dictionary:
	if l == null:
		return {}
	var taxes := 0.0
	var gu := 0.0
	var food := 0.0
	var wood := 0.0
	var stone := 0.0
	var lines := []
	for sid in l.fiefs:
		var s: Settlement = sim.S(sid)
		if s == null:
			continue
		var fi := fief_income(s)
		taxes += float(fi[&"taxes"])
		gu += float(fi[&"garrison_upkeep"])
		food += float(fi[&"food"])
		wood += float(fi[&"wood"])
		stone += float(fi[&"stone"])
		lines.append([s.name, float(fi[&"gold"])])
	var p: Party = sim.P(l.party)
	var pu := upkeep_of(p.troops) if p else 0.0
	var stipend := float(l.user.get("stipend", 0.0))
	lines.append(["Warband wages", -pu])
	if stipend > 0.0:
		lines.append(["Stipend from the realm", stipend])
	var pf := 0.0
	if p and p.state != &"in_settlement":
		pf = -1.0
	return {&"gold": taxes + stipend - gu - pu, &"taxes": taxes, &"upkeep": pu, &"garrison": gu, &"stipend": stipend,
		&"food": food, &"wood": wood, &"stone": stone, &"party_food": pf, "lines": lines}


# ------------------------------------------------------------------ the daily economy
func daily() -> void:
	## The whole day step in one go.
	for c: Callable in daily_steps():
		while not c.call():
			pass


## The day step as slices of about a millisecond (each returns true when finished; call it
## again until then). campaign_sim spreads them over frames so the day boundary costs no
## frame spike. Same order and results as one pass: settlements, lords and realms, parties.
const DAY_CHUNK := 12
var _paid := {}
var _day_list: Array = []
var _day_at := 0


func daily_steps() -> Array[Callable]:
	return [_day_begin, _day_settlements, _day_lords, _day_parties]


func _day_begin() -> bool:
	_paid = {}
	_day_list = sim.state.settlements.duplicate()
	_day_at = 0
	return true


func _day_settlements() -> bool:
	var end := mini(_day_at + DAY_CHUNK, _day_list.size())
	for i in range(_day_at, end):
		var s: Settlement = _day_list[i]
		if s.is_fief():
			_fief_day(s, _paid)
		else:
			_village_day(s)
	_day_at = end
	return _day_at >= _day_list.size()


func _day_lords() -> bool:
	var st: CampaignState = sim.state
	for l in st.lords:
		_lord_day(l, float(_paid.get(l.id, 0.0)))
	# revenues from beyond the map (Egypt and the Jazira for the Sultan; tolls, pilgrims, the
	# Italian trade for the Franks) reach the realm's treasury while it still holds land
	for f in st.factions:
		if not f.eliminated:
			f.treasury += float(f.user.get("revenue", 0.0))
			# the court, alms, embassies and the upkeep of royal castles beyond the map
			if f.treasury > 25000.0:
				f.treasury -= (f.treasury - 25000.0) * 0.02
	_day_list = st.parties.filter(func(p: Party) -> bool: return p.kind == &"lord")
	_day_at = 0
	return true


func _day_parties() -> bool:
	var end := mini(_day_at + DAY_CHUNK * 2, _day_list.size())
	for i in range(_day_at, end):
		var p: Party = _day_list[i]
		if not p.user.get("dead", false):
			_party_day(p)
	_day_at = end
	if _day_at < _day_list.size():
		return false
	_day_list = []
	return true


func _village_day(v: Settlement) -> void:
	recompute(v)
	var fief: Settlement = sim.S(v.bound_to)
	for k in v.production:
		v.stock[k] = minf(float(v.stock.get(k, 0.0)) + float(v.production[k]), 400.0)
	if v.raided_until <= sim.state.day:
		v.prosperity = minf(0.95, v.prosperity + 0.002)
		v.militia = mini(v.militia + 1, 10 + int(v.prosperity * 20.0))
	if fief == null or v.faction != fief.faction:
		v.faction = fief.faction if fief else v.faction
	var total := 0.0
	for k in v.stock:
		total += float(v.stock[k])
	var vp: Party = sim.P(int(v.user.get("vparty", -1)))
	if vp == null and total >= 110.0 and fief and fief.siege.is_empty() and v.raided_until <= sim.state.day:
		_spawn_villagers(v, fief)


func _spawn_villagers(v: Settlement, fief: Settlement) -> void:
	var cul: StringName = v.culture
	var unit: StringName = &"Spearmen" if cul == &"crusader" else &"Ahdath"
	var n := 6 + int(v.prosperity * 10.0)
	var p: Party = sim.new_party(&"villagers", v.faction, -1, v.pos + Vector2(0.6, 0.6),
		[{"unit": unit, "count": n}], "Villagers of %s" % v.name)
	p.user["cargo"] = v.stock.duplicate()
	p.user["home"] = v.id
	p.gold = float(v.stock.get(&"gold", 0.0))
	v.stock = {&"food": 0.0, &"wood": 0.0, &"stone": 0.0, &"gold": 0.0}
	v.user["vparty"] = p.id
	sim.go(p, fief.pos, fief, &"deliver")


func deliver(p: Party, s: Settlement) -> void:
	var st: CampaignState = sim.state
	if p.kind == &"villagers":
		if s.faction == p.faction or sim.friendly(s.faction, p.faction):
			var cargo: Dictionary = p.user.get("cargo", {})
			for k in cargo:
				s.stock[k] = float(s.stock.get(k, 0.0)) + float(cargo[k])
			s.stock[&"food"] = minf(float(s.stock[&"food"]), food_cap(s))
		var v: Settlement = sim.S(int(p.user.get("home", -1)))
		if v:
			v.user.erase("vparty")
		sim.remove_party(p, false)
	elif p.kind == &"caravan":
		sim.brain.caravan_arrived(p, s)
	if st.encounter.is_empty():
		pass


func food_cap(s: Settlement) -> float:
	return float(Rules.FOOD_CAP.get(s.kind, 500.0)) * (1.0 + lvl(s, &"granary"))


func _fief_day(s: Settlement, paid: Dictionary) -> void:
	var st: CampaignState = sim.state
	recompute(s)
	var own := _fief_own(s)
	for k in own:
		s.stock[k] = float(s.stock.get(k, 0.0)) + float(own[k])
	# garrison, militia and lords resting inside eat from the store
	var eaters := s.troops_total()
	var eat := eaters / 10.0
	if not s.siege.is_empty():
		eat *= 1.0 - 0.25 * lvl(s, &"granary")
	s.stock[&"food"] = float(s.stock.get(&"food", 0.0)) - eat
	if s.stock[&"food"] < 0.0:
		s.stock[&"food"] = 0.0
		s.user["hungry"] = int(s.user.get("hungry", 0)) + 1
	else:
		s.user.erase("hungry")
	s.stock[&"food"] = minf(float(s.stock[&"food"]), food_cap(s))
	for k in [&"wood", &"stone"]:
		s.stock[k] = minf(float(s.stock.get(k, 0.0)), 4000.0)
	# taxes to the lord, a share to the realm
	var lord := owner_of(s)
	var tax := tax_of(s)
	var f: CampFaction = sim.F(s.faction)
	if f:
		f.treasury += tax * Rules.REALM_SHARE
	if lord:
		var net := tax * (1.0 - Rules.REALM_SHARE) - upkeep_of(s.garrison, true)
		lord.gold += net
		paid[lord.id] = float(paid.get(lord.id, 0.0)) + net
	# construction (one project at a time; costs were paid when queued)
	if not s.build_queue.is_empty() and s.siege.is_empty():
		var job: Dictionary = s.build_queue[0]
		job.progress = float(job.get("progress", 0.0)) + 1.0 + 0.05 * lvl(s, &"keep")
		if float(job.progress) >= float(job.days):
			s.build_queue.pop_front()
			var type: StringName = job.type
			if type == &"walls":
				s.walls = int(job.level)
				s.wall_hp = 1.0
			s.buildings[type] = int(job.level)
			st.user.stats.built = int(st.user.stats.get("built", 0)) + 1
			var me: bool = s.owner == st.player_lord
			sim.say("%s: the %s is finished." % [s.name, building_name(s, type, int(job.level))],
				&"good" if me else &"info", s.pos)
			sim.settlement_changed.emit(s)
	# recruits, militia, loyalty, prosperity, healing
	if s.siege.is_empty():
		refill(s, 1.0)
		s.militia = mini(militia_room(s), s.militia + 1 + 2 * lvl(s, &"militia"))
		var grow := 0.0015 + 0.001 * lvl(s, &"market")
		if s.user.get("hungry", 0) > 0:
			grow = -0.004
		s.prosperity = clampf(s.prosperity + grow - 0.0005, 0.1, 0.98)
	else:
		s.prosperity = maxf(0.1, s.prosperity - 0.004)
	var target_loy := 0.7 + 0.08 * lvl(s, &"temple")
	var people: StringName = s.user.get("people", s.culture)
	if people != (f.culture if f else s.culture):
		# a conquered people of another faith: unrest, slow to settle
		target_loy -= 0.45 - minf(0.3, (sim.state.day - float(s.user.get("captured_day", sim.state.day))) / 800.0)
		if s.loyalty < 0.3 and s.siege.is_empty():
			_unrest(s, f)
			if s.faction != (f.id if f else -1):
				return
	s.loyalty = move_toward(s.loyalty, clampf(target_loy, 0.1, 1.0), 0.004 + 0.004 * lvl(s, &"temple"))
	for t in s.garrison:
		var w := int(t.get("wounded", 0))
		if w > 0:
			t.wounded = w - int(ceil(w * 0.2 * (1.0 + 0.6 * lvl(s, &"hospital"))))
	# starvation under siege
	if int(s.user.get("hungry", 0)) > 0 and not s.siege.is_empty():
		for t in s.garrison:
			t.count = int(t.count) - int(ceil(int(t.count) * 0.04))
		s.garrison = s.garrison.filter(func(t: Dictionary) -> bool: return int(t.count) > 0)
		s.militia = int(s.militia * 0.92)
	# AI stewardship (AI lords' fiefs, and the player's when set to auto or autoplay)
	if lord and (not lord.is_player or s.user.get("auto", false) or sim.autoplay):
		_steward(s, lord)


func _lord_day(l: Lord, fief_net: float) -> void:
	var st: CampaignState = sim.state
	var p: Party = sim.P(l.party)
	var f: CampFaction = sim.F(l.faction)
	l.user["stipend"] = 0.0
	if p:
		l.gold -= upkeep_of(p.troops)
	# the realm supports poor vassals (and pays its ruler from the treasury)
	if f and not f.eliminated:
		if f.ruler == l.id:
			# the crown's surplus pays money-fiefs to the vassals (through the treasury)
			if l.gold > 6000.0 and not l.is_player:
				var give := (l.gold - 6000.0) * 0.10
				l.gold -= give
				f.treasury += give
			elif l.gold < 1500.0 and f.treasury > 3000.0:
				var take := minf(150.0, f.treasury * 0.01)
				l.gold += take
				f.treasury -= take
				l.user["stipend"] = take
		elif l.captive_of < 0 and l.fiefs.is_empty() and not l.is_player and l.gold < 2500.0 and f.treasury > 500.0:
			# landless lords live on a money-fief (fief-rente) or an iqta' paid by the treasury
			var g: float = minf(f.treasury * 0.004, 45.0 + 15.0 * sim.clan_tier(l))
			l.gold += g
			f.treasury -= g
			l.user["stipend"] = g
		elif l.gold < 300.0 and f.treasury > 300.0 and l.captive_of < 0:
			var g: float = minf(f.treasury * 0.003 + 10.0, 20.0 + 10.0 * sim.clan_tier(l))
			l.gold += g
			f.treasury -= g
			l.user["stipend"] = g
		elif l.gold > 10000.0 and not l.is_player:
			# a rich vassal owes his lord aid for the war
			var aid := (l.gold - 10000.0) * 0.03
			l.gold -= aid
			f.treasury += aid
	# unpaid men desert
	if l.gold < -100.0 and p and p.size() > 10:
		var gone := _desert(p, maxi(1, int(p.size() * 0.04)))
		st.user.stats.deserted = int(st.user.stats.get("deserted", 0)) + gone
		if l.is_player and gone > 0:
			sim.say("Unpaid for days, %d of your men desert." % gone, &"bad", p.pos)
	l.gold = maxf(l.gold, -400.0)
	l.user["fief_net"] = fief_net


func _desert(p: Party, n: int) -> int:
	var gone := 0
	var order := p.troops.duplicate()
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return sim.unit_tier(a.unit) < sim.unit_tier(b.unit))
	for t in order:
		if gone >= n:
			break
		gone += sim.take_troops(p.troops, t.unit, n - gone)
	return gone


func _party_day(p: Party) -> void:
	var st: CampaignState = sim.state
	var inside: Settlement = sim.S(p.settlement) if p.state == &"in_settlement" else null
	# healing: faster in a fief (hospital), Monks / Physicians help in the field
	var support := 0
	for t in p.troops:
		if t.unit == &"Monks" or t.unit == &"Physicians":
			support += int(t.count)
	var rate := 0.10 + minf(0.10, support * 0.005)
	if inside:
		rate = 0.22 * (1.0 + 0.6 * lvl(inside, &"hospital")) + minf(0.1, support * 0.005)
	for t in p.troops:
		var w := int(t.get("wounded", 0))
		if w > 0:
			t.wounded = maxi(0, w - int(ceil(w * rate)))
		t.xp = float(t.get("xp", 0.0)) + int(t.count) * 0.6
	# hunger
	if p.food <= 0.0 and p.size() > 0:
		p.food = 0.0
		p.morale = maxf(0.05, p.morale - 0.08)
		var gone := _desert(p, maxi(1, int(p.size() * 0.03)))
		st.user.stats.deserted = int(st.user.stats.get("deserted", 0)) + gone
		if sim.is_player_party(p) and gone > 0:
			sim.say("Your men are starving: %d slip away in the night." % gone, &"bad", p.pos)
	else:
		p.morale = move_toward(p.morale, 0.7 + (0.1 if p.food > 5.0 else 0.0), 0.04)
	if inside:
		resupply(p, inside)
		var l: Lord = sim.L(p.leader)
		if l and (not l.is_player or sim.autoplay):
			ai_recruit(p, inside, l)
	p.speed = sim.party_speed(p)
	# veterans may be promoted (AI lords; the player chooses with upgrade())
	var lo: Lord = sim.L(p.leader)
	if lo and (not lo.is_player or sim.autoplay):
		for o in upgrade_options(p):
			var n := int(o.ready)
			var cost := float(o.cost[&"gold"])
			n = mini(n, int((lo.gold - 300.0) / maxf(1.0, cost)))
			if n > 0:
				upgrade(p, o.from, o.to, n)
				break
	p.speed = sim.party_speed(p)


func on_enter(p: Party, s: Settlement) -> void:
	resupply(p, s)
	# AI lords sell prisoners to the ransom brokers at once; the player chooses (ransom_prisoners)
	if not p.prisoners.is_empty() and s.faction == p.faction and (not sim.is_player_party(p) or sim.autoplay):
		ransom_prisoners(p, s)
	var lo: Lord = sim.L(p.leader)
	if lo and (not lo.is_player or sim.autoplay):
		ai_recruit(p, s, lo)


## Sell a party's prisoners to the ransom brokers of a friendly city or castle it is in or beside.
## Returns the gold received (0 when refused or no prisoners).
func ransom_prisoners(p: Party, s: Settlement) -> float:
	if p == null or s == null or p.prisoners.is_empty():
		return 0.0
	var me: bool = sim.is_player_party(p)
	if not s.is_fief():
		if me:
			sim.say("There are no ransom brokers in a village.", &"info", s.pos)
		return 0.0
	if s.faction != p.faction and not sim.friendly(s.faction, p.faction):
		if me:
			sim.say("The brokers of %s will not deal with you." % s.name, &"info", s.pos)
		return 0.0
	if not (p.state == &"in_settlement" and p.settlement == s.id) and p.pos.distance_to(s.pos) > 3.0:
		return 0.0
	var g := 0.0
	var n := 0
	for t in p.prisoners:
		g += int(t.count) * (5.0 + 6.0 * sim.unit_tier(t.unit)) * (1.0 + 0.1 * lvl(s, &"market"))
		n += int(t.count)
	p.prisoners.clear()
	var l: Lord = sim.L(p.leader)
	if l:
		l.gold += g
	if me:
		sim.say("Ransom brokers at %s pay %d gold for %d prisoners." % [s.name, int(g), n], &"good", s.pos)
	return g


## Buy `days` of food for a party at a town or village market it is in or beside. Pays the
## market price to the place's lord (free from your own fief's store). Returns days bought.
func buy_food(p: Party, s: Settlement, days: float) -> float:
	if p == null or s == null or days <= 0.0 or p.size() <= 0:
		return 0.0
	var me: bool = sim.is_player_party(p)
	var l: Lord = sim.L(p.leader)
	if sim.fhostile(p.faction, s.faction):
		if me:
			sim.say("%s will not sell food to an enemy." % s.name, &"info", s.pos)
		return 0.0
	if not s.siege.is_empty() or s.raided_until > sim.state.day:
		if me:
			sim.say("%s has no food to spare." % s.name, &"info", s.pos)
		return 0.0
	if not (p.state == &"in_settlement" and p.settlement == s.id) and p.pos.distance_to(s.pos) > 3.0:
		return 0.0
	var per_day := float(p.size()) / 10.0          # stock units a day
	var reserve := (s.troops_total() / 10.0 * 8.0) if s.is_fief() else 20.0
	var have := maxf(0.0, float(s.stock.get(&"food", 0.0)) - reserve)
	var units := minf(days * per_day, have)
	var own := l != null and s.owner == l.id
	var unit_price: float = 0.0 if own else float(prices(s)[&"food"].buy)
	if unit_price > 0.0 and l:
		units = minf(units, maxf(0.0, l.gold) / unit_price)
	if units < 0.5:
		if me:
			sim.say("You cannot buy food at %s (%s)." % [s.name, "no gold" if have >= 0.5 else "the store is empty"], &"info", s.pos)
		return 0.0
	s.stock[&"food"] = float(s.stock[&"food"]) - units
	var cost := units * unit_price
	if l and cost > 0.0:
		l.gold -= cost
		var ow := owner_of(s)
		if ow and ow != l:
			ow.gold += cost
	var got := units / per_day
	p.food += got
	if me:
		sim.say("You buy %.1f days of food at %s for %d gold." % [got, s.name, int(cost)], &"info", s.pos)
	return got


func resupply(p: Party, s: Settlement) -> void:
	if p.kind != &"lord" or p.size() <= 0:
		return
	if s.faction != p.faction and not sim.friendly(s.faction, p.faction):
		return
	var want := maxf(0.0, 12.0 - p.food) * p.size() / 10.0
	var reserve := s.troops_total() / 10.0 * 8.0
	var have := maxf(0.0, float(s.stock.get(&"food", 0.0)) - reserve)
	var take := minf(want, have)
	if take <= 0.0:
		return
	s.stock[&"food"] = float(s.stock[&"food"]) - take
	p.food += take * 10.0 / maxf(1.0, float(p.size()))
	var l: Lord = sim.L(p.leader)
	if l and s.owner != l.id:
		l.gold -= take
		var ow := owner_of(s)
		if ow:
			ow.gold += take


# ------------------------------------------------------------------ construction
## Catalog for the UI: [{type, name, current_name, level, max_level, cost, days, desc, effect,
## ok, reason, queued, progress}]. Seen from `for_lord` (default: the player).
func catalog(s: Settlement, for_lord := -2) -> Array:
	var st: CampaignState = sim.state
	var out := []
	if s == null or not s.is_fief():
		return out
	var lid := st.player_lord if for_lord == -2 else for_lord
	var owner := owner_of(s)
	for type: StringName in Rules.BUILD_ORDER:
		var d: Dictionary = Rules.BUILDINGS[type]
		var cur := lvl(s, type)
		var mx := int(d.max.get(s.kind, 1))
		var queued := 0
		var progress := -1.0
		for i in s.build_queue.size():
			var j: Dictionary = s.build_queue[i]
			if j.type == type:
				queued = maxi(queued, int(j.level))
				if i == 0:
					progress = float(j.get("progress", 0.0)) / maxf(1.0, float(j.days))
		var nxt := maxi(cur, queued) + 1
		var e := {"type": type, "level": cur, "max_level": mx, "current_name": building_name(s, type, cur) if cur > 0 else "",
			"name": building_name(s, type, mini(nxt, mx)), "desc": d.fx, "effect": _effect_text(s, type, mini(nxt, mx)),
			"queued": queued > 0, "progress": progress, "cost": {}, "days": 0.0, "ok": false, "reason": ""}
		if nxt > mx:
			e.reason = "Fully built" if queued == 0 else "Queued to the last level"
			out.append(e)
			continue
		var cost := cost_of(type, nxt)
		e.cost = cost
		e.days = float(d.days) * float(Rules.DAYS_MULT[nxt - 1])
		e.reason = _block_reason(s, type, nxt, cost, owner, lid)
		e.ok = e.reason == ""
		out.append(e)
	return out


func cost_of(type: StringName, level: int) -> Dictionary:
	var d: Dictionary = Rules.BUILDINGS[type]
	var out := {}
	for k in d.cost:
		out[k] = round(float(d.cost[k]) * float(Rules.COST_MULT[clampi(level - 1, 0, 2)]))
	return out


func _block_reason(s: Settlement, type: StringName, level: int, cost: Dictionary, owner: Lord, lid: int) -> String:
	if owner == null or (lid >= 0 and owner.id != lid):
		return "Not your fief"
	if not s.siege.is_empty():
		return "Besieged"
	if s.build_queue.size() >= 3:
		return "Builders busy (3 projects queued)"
	if type != &"keep" and level - 1 > lvl(s, &"keep"):
		return "Needs %s first" % building_name(s, &"keep", level - 1)
	var needs: StringName = Rules.BUILDINGS[type].get("needs", &"")
	if needs != &"" and lvl(s, needs) < level:
		return "Needs %s level %d" % [building_name(s, needs, maxi(1, level)), level]
	for k in cost:
		var have := float(s.stock.get(k, 0.0))
		if k == &"gold":
			have += maxf(0.0, owner.gold)
		if have < float(cost[k]):
			return "Needs %d more %s" % [int(ceil(float(cost[k]) - have)), Defs.RESOURCE_NAMES.get(k, String(k)).to_lower()]
	return ""


func _effect_text(s: Settlement, type: StringName, level: int) -> String:
	match type:
		&"keep":
			return "Garrison room %d, taxes +%d%%%s" % [Rules.GARRISON_ROOM.get(s.kind, 60) + 60 * level, 5 * level,
				", elite troops" if level >= 2 else ""]
		&"walls":
			return "Defenders fight at +%d%% strength" % (60 * level)
		&"towers":
			return "Defending archers +%d%%, faster repairs" % (25 * level)
		&"barracks":
			var unlock := ""
			if level == 2:
				unlock = ", Men-at-Arms" if s.culture == &"crusader" else ", Ghilman"
			elif level == 3:
				unlock = ", Dane-Axe Men" if s.culture == &"crusader" else ", Jandariya"
			return "Infantry recruits +%d%%%s" % [60 * level, unlock]
		&"range":
			return "Archer recruits +%d%%" % (70 * level)
		&"stables":
			if s.culture == &"crusader":
				return ["Mounted Sergeants", "Templar Knights", "Knights +60%"][clampi(level - 1, 0, 2)]
			return ["Turkoman Horse Archers", "Camel Riders and Camel Archers", "Mamluk Cavalry"][clampi(level - 1, 0, 2)]
		&"workshop":
			return "Siege engines +%d%% faster" % (30 * level)
		&"market":
			return "Taxes +%d%%" % (15 * level)
		&"granary":
			return "Food store %d, siege rations -%d%%" % [int(Rules.FOOD_CAP.get(s.kind, 500) * (1 + level)), 25 * level]
		&"farms":
			return "Food +%d%%" % (20 * level)
		&"lumber":
			return "Wood +%d per day" % (4 * level)
		&"quarry":
			return "Stone +%d per day" % (3 * level)
		&"mine":
			return "Coffers +%d gold per day" % (5 * level)
		&"temple":
			return "Loyalty +%.1f%% per day%s" % [0.4 * level, ", taxes +10%" if level >= 3 else ""]
		&"hospital":
			return "Wounded heal +%d%% faster" % (60 * level)
		&"militia":
			return "Militia room %d" % (Rules.MILITIA_ROOM.get(s.kind, 20) + 40 * level)
	return ""


func build(s: Settlement, type: StringName, by_ai := false) -> bool:
	if s == null or not s.is_fief() or not Rules.BUILDINGS.has(type):
		return false
	var owner := owner_of(s)
	var queued := 0
	for j in s.build_queue:
		if j.type == type:
			queued = maxi(queued, int(j.level))
	var nxt := maxi(lvl(s, type), queued) + 1
	var mx := int(Rules.BUILDINGS[type].max.get(s.kind, 1))
	if nxt > mx:
		return false
	var cost := cost_of(type, nxt)
	if _block_reason(s, type, nxt, cost, owner, owner.id if owner else -1) != "":
		return false
	if not by_ai and owner and not owner.is_player:
		return false
	for k in cost:
		var need := float(cost[k])
		var from_stock := minf(need, float(s.stock.get(k, 0.0)))
		s.stock[k] = float(s.stock.get(k, 0.0)) - from_stock
		if k == &"gold" and need > from_stock:
			owner.gold -= need - from_stock
	s.build_queue.append({"type": type, "level": nxt, "progress": 0.0,
		"days": float(Rules.BUILDINGS[type].days) * float(Rules.DAYS_MULT[nxt - 1])})
	sim.settlement_changed.emit(s)
	return true


## Market prices at a fief: {res: {buy, sell}} in gold per unit.
func prices(s: Settlement) -> Dictionary:
	var out := {}
	var m := lvl(s, &"market")
	for k in Rules.PRICE:
		var b := float(Rules.PRICE[k])
		out[k] = {"buy": b * (1.3 - 0.1 * m), "sell": b * (0.5 + 0.05 * m)}
	return out


## Buy (amount > 0) or sell (amount < 0) food/wood/stone for the fief's store with the lord's
## purse. Returns the gold paid (negative when selling), 0 when nothing happened.
func trade(s: Settlement, res: StringName, amount: float, lord: Lord) -> float:
	if s == null or lord == null or not s.is_fief() or not Rules.PRICE.has(res) or amount == 0.0:
		return 0.0
	if owner_of(s) != lord or not s.siege.is_empty():
		return 0.0
	var pr: Dictionary = prices(s)[res]
	if amount > 0.0:
		amount = minf(amount, maxf(0.0, lord.gold) / float(pr.buy))
		if amount < 1.0:
			return 0.0
		var cost := amount * float(pr.buy)
		lord.gold -= cost
		s.stock[res] = float(s.stock.get(res, 0.0)) + amount
		return cost
	var sell := minf(-amount, float(s.stock.get(res, 0.0)))
	if sell < 1.0:
		return 0.0
	s.stock[res] = float(s.stock.get(res, 0.0)) - sell
	var gain := sell * float(pr.sell)
	lord.gold += gain
	return -gain


func cancel_build(s: Settlement, index: int) -> bool:
	if s == null or index < 0 or index >= s.build_queue.size():
		return false
	var j: Dictionary = s.build_queue[index]
	for k2 in s.build_queue:
		if k2.type == j.type and int(k2.level) > int(j.level):
			return false     # cancel the higher level first
	var cost := cost_of(j.type, int(j.level))
	for k in cost:
		s.stock[k] = float(s.stock.get(k, 0.0)) + float(cost[k]) * 0.75
	s.build_queue.remove_at(index)
	sim.settlement_changed.emit(s)
	return true


# ------------------------------------------------------------------ recruitment
func available(s: Settlement, u: StringName) -> String:
	## "" when the fief can raise this unit, else the reason.
	var t: Dictionary = Rules.TROOPS.get(u, {})
	if t.is_empty() or Defs.unit(u).get("culture", &"") != s.culture:
		return "Not raised here"
	var src: StringName = t.src
	if lvl(s, src) < int(t.req):
		return "Needs %s" % building_name(s, src, int(t.req))
	if lvl(s, &"keep") < int(t.keep):
		return "Needs %s" % building_name(s, &"keep", int(t.keep))
	return ""


func refill(s: Settlement, days: float) -> void:
	var st: CampaignState = sim.state
	var acc: Dictionary = s.user.get("acc", {})
	var nv := 0
	for v in villages_of(s):
		if v.raided_until <= st.day:
			nv += 1
	var fo: CampFaction = sim.F(s.faction)
	var levy: float = float(fo.user.get("levy", 1.0)) if fo else 1.0
	for u: StringName in Rules.TROOPS:
		if available(s, u) != "":
			continue
		var t: Dictionary = Rules.TROOPS[u]
		var tier := int(t.tier)
		var src_lvl := lvl(s, t.src)
		var rate := float(Rules.RATE.get(s.kind, 2.0)) * (1.0 + 0.6 * maxi(0, src_lvl - int(t.req)))
		rate *= [1.0, 1.0, 0.45, 0.25][tier]
		if tier == 1:
			rate += Rules.RATE_VILLAGE * nv
		rate *= 0.6 + 0.8 * s.prosperity
		rate *= levy
		if s.user.get("people", s.culture) != s.culture:
			rate *= 0.5   # a conquered people of another faith sends few recruits
		if t.src == &"hospital":
			rate = 0.4 * src_lvl
		var cap := rate * Rules.POOL_DAYS
		var have := _pool(s, u)
		var a := float(acc.get(u, 0.0)) + rate * days
		var add := int(a)
		acc[u] = a - add
		_set_pool(s, u, mini(int(cap), have + add))
	s.user["acc"] = acc


func _pool(s: Settlement, u: StringName) -> int:
	for r in s.recruits:
		if r.unit == u:
			return int(r.count)
	return 0


func _set_pool(s: Settlement, u: StringName, n: int) -> void:
	for r in s.recruits:
		if r.unit == u:
			r.count = n
			return
	s.recruits.append({"unit": u, "count": n})


func price(u: StringName) -> float:
	return float(Rules.TROOPS.get(u, {}).get("gold", 20.0))


## [{unit, name, tier, count, cost: {gold, food} (per man), upkeep, ok, reason}]
func recruit_options(s: Settlement) -> Array:
	var out := []
	if s == null or not s.is_fief():
		return out
	for u: StringName in Rules.TROOPS:
		if Defs.unit(u).get("culture", &"") != s.culture:
			continue
		var why := available(s, u)
		var t: Dictionary = Rules.TROOPS[u]
		out.append({"unit": u, "name": Defs.unit(u).get("name", String(u)), "tier": int(t.tier), "count": _pool(s, u),
			"cost": {&"gold": price(u), &"food": Rules.RECRUIT_FOOD}, "upkeep": Rules.UPKEEP[int(t.tier)],
			"ok": why == "" and _pool(s, u) > 0, "reason": why if why != "" else ("None waiting" if _pool(s, u) <= 0 else "")})
	return out


func can_recruit_at(s: Settlement, p: Party) -> String:
	if s == null or not s.is_fief():
		return "Not a fief"
	if p.pos.distance_to(s.pos) > 3.0 and p.settlement != s.id:
		return "Too far away"
	if s.faction != p.faction and not sim.friendly(s.faction, p.faction):
		return "Not your realm"
	if not s.siege.is_empty():
		return "Besieged"
	var pf: CampFaction = sim.F(p.faction)
	if pf and pf.culture != s.culture:
		return "They will not follow your banner"
	return ""


func recruit(s: Settlement, p: Party, unit: StringName, count: int) -> bool:
	if count <= 0 or can_recruit_at(s, p) != "" or available(s, unit) != "":
		return false
	var l: Lord = sim.L(p.leader)
	if l == null:
		return false
	count = mini(count, _pool(s, unit))
	count = mini(count, sim.party_limit(l) - p.size())
	count = mini(count, int(maxf(0.0, l.gold) / price(unit)))
	if count <= 0:
		return false
	l.gold -= price(unit) * count
	s.stock[&"food"] = maxf(0.0, float(s.stock.get(&"food", 0.0)) - Rules.RECRUIT_FOOD * count)
	_set_pool(s, unit, _pool(s, unit) - count)
	sim.add_troops(p.troops, unit, count)
	sim.state.user.stats.recruited = int(sim.state.user.stats.get("recruited", 0)) + count
	p.speed = sim.party_speed(p)
	sim.settlement_changed.emit(s)
	return true


func ai_recruit(p: Party, s: Settlement, l: Lord) -> void:
	if can_recruit_at(s, p) != "":
		return
	var limit: int = sim.party_limit(l)
	var reserve := upkeep_of(p.troops) * 6.0 + 150.0
	var guard := 0
	while p.size() < limit and l.gold > reserve and guard < 8:
		guard += 1
		var best := &""
		var bscore := -1.0
		for u: StringName in Rules.TROOPS:
			var n := _pool(s, u)
			if n <= 0 or available(s, u) != "":
				continue
			var score: float = float(n) * (1.0 + 0.6 * sim.unit_tier(u)) * sim.rng.randf_range(0.7, 1.3)
			if u == &"Monks" or u == &"Physicians":
				score *= 0.3
			if score > bscore:
				bscore = score
				best = u
		if best == &"":
			break
		var n := mini(_pool(s, best), limit - p.size())
		n = mini(n, int((l.gold - reserve) / price(best)))
		if n <= 0 or not recruit(s, p, best, n):
			break


# ------------------------------------------------------------------ garrisons
func to_garrison(s: Settlement, p: Party, unit: StringName, count: int) -> bool:
	if s == null or not s.is_fief() or s.faction != p.faction or count <= 0:
		return false
	if p.settlement != s.id and p.pos.distance_to(s.pos) > 3.0:
		return false
	var n: int = sim.take_troops(p.troops, unit, count)
	if n <= 0:
		return false
	sim.add_troops(s.garrison, unit, n)
	p.speed = sim.party_speed(p)
	sim.settlement_changed.emit(s)
	return true


func from_garrison(s: Settlement, p: Party, unit: StringName, count: int) -> bool:
	if s == null or not s.is_fief() or s.faction != p.faction or count <= 0:
		return false
	if p.settlement != s.id and p.pos.distance_to(s.pos) > 3.0:
		return false
	var l: Lord = sim.L(p.leader)
	if l and s.owner != l.id and not l.is_player:
		return false
	if l and l.is_player and s.owner != l.id:
		return false
	var n: int = sim.take_troops(s.garrison, unit, count)
	if n <= 0:
		return false
	sim.add_troops(p.troops, unit, n)
	p.speed = sim.party_speed(p)
	sim.settlement_changed.emit(s)
	return true


# ------------------------------------------------------------------ upgrades
func upgrade_options(p: Party) -> Array:
	var out := []
	for t in p.troops:
		var u: StringName = t.unit
		for to: StringName in Rules.TROOPS.get(u, {}).get("up", []):
			var tier := sim.unit_tier(to) as int
			var need := float(Rules.UPGRADE_XP[tier])
			var healthy := int(t.count) - int(t.get("wounded", 0))
			var ready := mini(healthy, int(float(t.get("xp", 0.0)) / maxf(1.0, need)))
			out.append({"from": u, "to": to, "name": Defs.unit(to).get("name", String(to)), "ready": ready,
				"cost": {&"gold": float(Rules.UPGRADE_GOLD[tier])}, "xp_need": need})
	return out


func upgrade(p: Party, from: StringName, to: StringName, count: int) -> bool:
	if not to in Rules.TROOPS.get(from, {}).get("up", []):
		return false
	var l: Lord = sim.L(p.leader)
	var tier: int = sim.unit_tier(to)
	var need := float(Rules.UPGRADE_XP[tier])
	var cost := float(Rules.UPGRADE_GOLD[tier])
	for t in p.troops:
		if t.unit != from:
			continue
		var healthy := int(t.count) - int(t.get("wounded", 0))
		var n := mini(count, mini(healthy, int(float(t.get("xp", 0.0)) / maxf(1.0, need))))
		if l:
			n = mini(n, int(maxf(0.0, l.gold) / maxf(1.0, cost)))
		if n <= 0:
			return false
		t.xp = float(t.xp) - n * need
		t.count = int(t.count) - n
		if int(t.count) <= 0:
			p.troops.erase(t)
		sim.add_troops(p.troops, to, n)
		if l:
			l.gold -= cost * n
		p.speed = sim.party_speed(p)
		return true
	return false


# ------------------------------------------------------------------ AI steward
func _steward(s: Settlement, lord: Lord) -> void:
	var st: CampaignState = sim.state
	# garrison
	var frontier := _frontier(s)
	var target := int(garrison_room(s) * ((0.45 if s.kind == &"city" else 0.6) + (0.25 if frontier else 0.0)
		+ (0.15 if lord.gold > 4000.0 else 0.0)))
	var g := sim.count_men(s.garrison) as int
	var reserve := 250.0 + upkeep_of(s.garrison, true) * 10.0
	# the realm's treasury pays for men on threatened walls when the lord cannot
	var f: CampFaction = sim.F(s.faction)
	if f and f.treasury > 9000.0 and frontier:
		target = maxi(target, int(garrison_room(s) * 0.7))
	if g < target and lord.gold <= reserve and f and f.treasury > 2000.0 and frontier and s.siege.is_empty():
		var u: StringName = Rules.BASIC[s.culture][sim.rng.randi() % 2]
		var n := mini(mini(target - g, 12), _pool(s, u))
		n = mini(n, int((f.treasury - 2000.0) / (price(u) * 2.0)))
		if n > 0:
			f.treasury -= price(u) * n * 2.0
			_set_pool(s, u, _pool(s, u) - n)
			sim.add_troops(s.garrison, u, n)
			g += n
	if g < target and lord.gold > reserve and s.siege.is_empty():
		var want := mini(target - g, 20)
		for u: StringName in Rules.TROOPS:
			if want <= 0:
				break
			var t: Dictionary = Rules.TROOPS[u]
			if int(t.tier) > 2 or available(s, u) != "" or u == &"Monks" or u == &"Physicians":
				continue
			var n := mini(want, _pool(s, u))
			n = mini(n, int((lord.gold - reserve) / price(u)))
			if n > 0:
				lord.gold -= price(u) * n
				_set_pool(s, u, _pool(s, u) - n)
				sim.add_troops(s.garrison, u, n)
				want -= n
	elif g > garrison_room(s) + 20:
		# too many mouths: send the extra home
		for t in s.garrison.duplicate():
			if g <= garrison_room(s):
				break
			var n := mini(int(t.count), g - garrison_room(s))
			sim.take_troops(s.garrison, t.unit, n)
			g -= n
	# construction (a rich lord buys the timber and stone his masons need)
	if s.build_queue.is_empty() and s.siege.is_empty() and lord.gold > 2500.0:
		for k in [&"wood", &"stone"]:
			var short := 700.0 - float(s.stock.get(k, 0.0))
			if short > 50.0:
				trade(s, k, minf(short, lord.gold * 0.1 / 2.6), lord)
	if s.build_queue.is_empty() and s.siege.is_empty() and sim.rng.randf() < 0.5:
		var crown := f != null and f.treasury > 15000.0
		var best := &""
		var bw := 0.0
		var best_cost := 0.0
		for e in catalog(s, lord.id):
			if not e.ok:
				continue
			var w: float = _build_weight(s, e.type, int(e.level) + 1, frontier) * sim.rng.randf_range(0.7, 1.3)
			var gold_cost := float(e.cost.get(&"gold", 0.0))
			if gold_cost > float(s.stock.get(&"gold", 0.0)) + lord.gold * 0.35 and not crown:
				continue
			if w > bw:
				bw = w
				best = e.type
				best_cost = gold_cost
		if best != &"":
			var short := best_cost - float(s.stock.get(&"gold", 0.0)) - lord.gold * 0.35
			if crown and short > 0.0:
				# the crown pays the masons
				f.treasury -= short + 1.0
				lord.gold += short + 1.0
			build(s, best, true)


## Unrest in a conquered fief: a thin garrison may lose the town to its own people, who open the
## gates to the nearest realm of their faith at war with the occupier.
func _unrest(s: Settlement, f: CampFaction) -> void:
	var st: CampaignState = sim.state
	if f == null or sim.state.day - float(s.user.get("captured_day", 0.0)) < 10.0:
		return
	var g := float(sim.count_men(s.garrison))
	var need := float(garrison_room(s)) * 0.35
	if g >= need or sim.rng.randf() > 0.03 * (1.0 - g / need):
		return
	var people: StringName = s.user.get("people", s.culture)
	var best: CampFaction = null
	var bd := INF
	for o in st.factions:
		if o.eliminated or o.culture != people or o.user.get("minor", false) or not sim.fhostile(o.id, f.id):
			continue
		for x in st.settlements:
			if x.is_fief() and x.faction == o.id:
				var d := x.pos.distance_to(s.pos)
				if d < bd:
					bd = d
					best = o
	if best == null or bd > 160.0:
		return
	st.user.stats["revolts"] = int(st.user.stats.get("revolts", 0)) + 1
	sim.say("The people of %s rise against the %s and open the gates to the %s!" % [s.name, f.name, best.name],
		&"war", s.pos, true)
	var dead := mini(int(g), int(g * 0.6) + 2)
	for t in s.garrison.duplicate():
		if dead <= 0:
			break
		var n := mini(int(t.count), dead)
		sim.take_troops(s.garrison, t.unit, n)
		dead -= n
	sim.war.capture(s, best.id, null, [], "revolt")
	s.loyalty = 0.6
	s.militia = militia_room(s)


func _build_weight(s: Settlement, type: StringName, level: int, frontier: bool) -> float:
	var city := s.kind == &"city"
	match type:
		&"keep":
			return 2.6 if level <= 2 else 1.2
		&"walls":
			return 3.0 if frontier else 1.0
		&"towers":
			return 1.6 if frontier else 0.5
		&"barracks":
			return 1.6
		&"range":
			return 1.1
		&"stables":
			return 1.4
		&"workshop":
			return 0.6
		&"market":
			return 2.4 if city else 1.2
		&"granary":
			return 1.4 if frontier else 0.6
		&"farms":
			return 1.8
		&"lumber":
			return 1.6 if float(s.stock.get(&"wood", 0.0)) < 300.0 else 0.6
		&"quarry":
			return 1.6 if float(s.stock.get(&"stone", 0.0)) < 300.0 else 0.6
		&"mine":
			return 1.0
		&"temple":
			return 1.4 if s.loyalty < 0.6 else 0.9
		&"hospital":
			return 0.7
		&"militia":
			return 0.9 if frontier else 0.4
	return 0.5


func _frontier(s: Settlement) -> bool:
	var t := float(s.user.get("front_t", -99.0))
	if sim.state.day - t < 10.0:
		return bool(s.user.get("front", false))
	var front := false
	for o in sim.state.settlements:
		if o.is_fief() and sim.fhostile(s.faction, o.faction) and o.pos.distance_to(s.pos) < 130.0:
			front = true
			break
	s.user["front"] = front
	s.user["front_t"] = sim.state.day
	return front
