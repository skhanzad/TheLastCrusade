extends RefCounted
## The campaign's minds: AI lords (resupply, patrol, hunt, raid, besiege, relieve, flee),
## marshals and armies, caravans, villagers, bandits, diplomacy (war and truce), captives and
## ransoms, lords returning after defeat, historical events, monthly/yearly reports.

const World = preload("res://campaign/data/world_1187.gd")
const Rules = preload("res://campaign/data/fief_rules.gd")

const MAX_BANDITS := 14

var sim     ## campaign_sim.gd


func _init(s) -> void:
	sim = s


# ------------------------------------------------------------------ dispatch
func think(p: Party) -> void:
	var st: CampaignState = sim.state
	p.user["think"] = st.day + sim.rng.randf_range(0.22, 0.4)
	match p.kind:
		&"lord":
			_lord(p)
		&"caravan":
			_caravan(p)
		&"villagers":
			_villagers(p)
		&"bandit":
			_bandit(p)


func _ter(p: Party) -> StringName:
	return p.user.get("ter", &"plain")


# ------------------------------------------------------------------ lords
func _lord(p: Party) -> void:
	var st: CampaignState = sim.state
	var l: Lord = sim.L(p.leader)
	if l == null or l.captive_of >= 0 or p.state == &"captive" or p.state == &"engaged":
		return
	if p.state == &"retreat" and sim.calm(p):
		return
	if p.state == &"besiege":
		_siege_think(p)
		return
	var power: float = sim.war.quick_power(p)
	if p.state == &"raid":
		var th := _threat(p, power, 15.0)
		if th:
			p.user.erase("raid_end")
			p.state = &"idle"
			_flee(p, th)
		return
	# army member
	if p.army >= 0 and p.army != p.id:
		var lp: Party = sim.P(p.army)
		if lp == null or lp.army != lp.id or lp.user.get("dead", false):
			p.army = -1
			p.state = &"idle"
		elif p.food < 1.5 and lp.food > 4.0:
			_share_food(lp, p)
		elif p.food < 1.0:
			sim.leave_army(p)
			sim.say("%s leaves the army to find food." % l.name, &"info", p.pos)
		else:
			if lp.state == &"besiege" and p.pos.distance_to(lp.pos) < 8.0:
				var s: Settlement = sim.S(int(lp.target.get("id", -1)))
				if s and not s.siege.is_empty():
					sim.war.begin_siege(p, s)
					return
			if p.state != &"follow" and p.state != &"besiege":
				if p.state == &"in_settlement":
					sim._exit_place(p)
				p.state = &"follow"
				p.target = {}
			return
	# danger first
	var threat := _threat(p, power, 24.0)
	if threat and p.state != &"in_settlement":
		_flee(p, threat)
		return
	var limit: int = sim.party_limit(l)
	var n := maxi(1, p.size())
	var hurt := float(p.size() - p.healthy()) / n
	var can_pay: bool = l.gold > 350.0
	var wounded_lord := float(l.user.get("wounded_until", -1.0)) > st.day
	# resting inside a fief
	if p.state == &"in_settlement":
		var s: Settlement = sim.S(p.settlement)
		if s and not s.siege.is_empty():
			_besieged_inside(p, s, power)
			return
		if st.day < float(p.user.get("rest_until", 0.0)) and (hurt > 0.15 or p.food < 8.0 or wounded_lord or (p.healthy() < limit * 0.6 and can_pay)):
			return
	if p.food < 3.0 or hurt > 0.35 or wounded_lord or (p.healthy() < limit * 0.45 and can_pay) or p.healthy() < 15:
		var home := _resupply_fief(p)
		if home:
			if p.state == &"in_settlement" and p.settlement == home.id:
				p.user["rest_until"] = st.day + 1.0
			elif p.target.get("id", -1) != home.id or p.state != &"move":
				sim.go(p, home.pos, home, &"enter")
				p.user["rest_until"] = st.day + 1.5 + hurt * 4.0
				p.user["goal"] = &"resupply"
			return
	if _marshal_think(p, l):
		return
	# opportunities
	var best := _opportunity(p, l, power)
	if best.is_empty():
		_patrol(p, l)
		return
	match best.kind:
		&"hunt", &"relieve":
			var t: Party = best.party
			if not (p.target.get("kind") == &"party" and int(p.target.get("id", -1)) == t.id):
				sim.chase(p, t)
			p.user["goal"] = best.kind
		&"besiege":
			var s: Settlement = best.settlement
			if not (p.state == &"move" and int(p.target.get("id", -1)) == s.id):
				sim.go(p, s.pos, s, &"besiege")
			p.user["goal"] = &"besiege"
		&"raid":
			var v: Settlement = best.settlement
			if not (p.state == &"move" and int(p.target.get("id", -1)) == v.id):
				sim.go(p, v.pos, v, &"raid")
			p.user["goal"] = &"raid"


func _share_food(from: Party, to: Party) -> void:
	var give := minf(from.food - 3.0, 3.0)
	if give <= 0.0:
		return
	from.food -= give * float(to.size()) / maxf(1.0, float(from.size()))
	to.food += give


func _threat(p: Party, power: float, radius: float) -> Party:
	var st: CampaignState = sim.state
	var best: Party = null
	var bp := power * 1.25
	var r2 := radius * radius
	for q in st.parties:
		if q == p or q.state == &"in_settlement" or q.state == &"captive" or q.state == &"engaged":
			continue
		if q.pos.distance_squared_to(p.pos) > r2 or not sim.hostile(p, q):
			continue
		if q.kind == &"villagers" or q.kind == &"caravan":
			continue
		var qp: float = sim.war.quick_power(q)
		# a whole army counts
		if q.army == q.id:
			for m in st.parties:
				if m.army == q.id and m != q and m.pos.distance_squared_to(q.pos) < 100.0:
					qp += sim.war.quick_power(m)
		var coming: bool = q.target.get("kind") == &"party" and int(q.target.get("id", -1)) == p.id
		if qp > bp and (coming or q.pos.distance_squared_to(p.pos) < 100.0 or q.army == q.id):
			best = q
			bp = qp
	return best


func _flee(p: Party, threat: Party) -> void:
	var st: CampaignState = sim.state
	var away := p.pos - threat.pos
	if away.length() < 0.1:
		away = Vector2.from_angle(sim.rng.randf() * TAU)
	var best: Settlement = null
	var bd := INF
	for s in st.settlements:
		if not s.is_fief() or not s.siege.is_empty() or p.faction < 0:
			continue
		if s.faction != p.faction and not sim.friendly(s.faction, p.faction):
			continue
		var d := s.pos.distance_to(p.pos)
		if d > 90.0 or s.pos.distance_to(threat.pos) < d * 0.8:
			continue
		if d < bd:
			bd = d
			best = s
	if best:
		sim.go(p, best.pos, best, &"enter")
	else:
		sim.go(p, sim.land_pos(p.pos + away.normalized() * 22.0), null, &"move")
	p.user["goal"] = &"flee"
	p.user["think"] = st.day + 0.2


func _resupply_fief(p: Party) -> Settlement:
	var st: CampaignState = sim.state
	var l: Lord = sim.L(p.leader)
	var best: Settlement = null
	var bs := -INF
	for s in st.settlements:
		if not s.is_fief() or not s.siege.is_empty():
			continue
		var own := l != null and s.owner == l.id
		if s.faction != p.faction and not sim.friendly(s.faction, p.faction):
			continue
		var d := s.pos.distance_to(p.pos)
		if d > 260.0 and not own:
			continue
		var score := -d / 40.0 + (2.0 if own else 0.0) + (1.0 if s.faction == p.faction else 0.0)
		score += minf(2.0, float(s.stock.get(&"food", 0.0)) / 300.0)
		var pool := 0
		for r in s.recruits:
			pool += int(r.count)
		score += minf(2.0, pool / 60.0)
		if s.culture != sim.F(p.faction).culture:
			score -= 2.0
		if score > bs:
			bs = score
			best = s
	return best


func _besieged_inside(p: Party, s: Settlement, power: float) -> void:
	var besiegers: Array = sim.war.siege_parties(s)
	var bp := 0.0
	for q: Party in besiegers:
		bp += sim.war.quick_power(q)
	var gp: float = sim.war.garrison_power(s) * 0.5
	if power + gp > bp * 1.15 and not besiegers.is_empty():
		var sally := [p]
		for q in sim.state.parties:
			if q != p and q.state == &"in_settlement" and q.settlement == s.id and q.faction == p.faction and not sim.is_player_party(q):
				sally.append(q)
		sim.say("%s sallies out of %s against the besiegers." % [p.name, s.name], &"war", s.pos)
		sim.start_battle(sally, besiegers, &"field", -1)


func _opportunity(p: Party, l: Lord, power: float) -> Dictionary:
	var st: CampaignState = sim.state
	var rng: RandomNumberGenerator = sim.rng
	var valor := float(l.traits.get(&"valor", 0))
	var honor := float(l.traits.get(&"honor", 0))
	var best := {}
	var bs := 0.12
	var hunt_r2 := 70.0 * 70.0
	# hunt enemies, relieve sieges, join battles
	for q in st.parties:
		if q == p or q.state == &"in_settlement" or q.state == &"captive":
			continue
		var d2 := q.pos.distance_squared_to(p.pos)
		if d2 > hunt_r2 or not sim.hostile(p, q):
			continue
		var d := sqrt(d2)
		var qp: float = sim.war.quick_power(q)
		var ratio := qp / maxf(1.0, power)
		var value := 1.0
		match q.kind:
			&"bandit":
				value = 1.3
			&"caravan":
				value = 1.6 - 0.3 * honor
			&"villagers":
				value = 0.7 - 0.2 * honor
			&"lord":
				value = 2.0
		if q.state == &"besiege" and q.faction >= 0:
			var sv: Settlement = sim.S(int(q.target.get("id", -1)))
			if sv and (sv.faction == p.faction or sim.friendly(sv.faction, p.faction)):
				value = 3.5 if sv.owner == l.id else 2.6
				var tot := 0.0
				for b in sim.war.siege_parties(sv):
					tot += sim.war.quick_power(b)
				ratio = tot / maxf(1.0, power)
		if q.state == &"raid":
			value *= 1.8
		if ratio > 0.75 + 0.08 * valor:
			continue
		if q.speed > p.speed + 4.0 and d > 12.0 and q.state == &"move":
			continue
		var sc := value / (1.0 + d / 25.0) * rng.randf_range(0.8, 1.2)
		if sc > bs:
			bs = sc
			best = {"kind": &"hunt", "party": q}
	if p.food < 5.0 or p.healthy() < 60:
		return best
	# sieges (relieve own besieged fiefs from afar too)
	for s in st.settlements:
		if not s.is_fief():
			continue
		var d := s.pos.distance_to(p.pos)
		if d > 260.0:
			continue
		if not s.siege.is_empty() and (s.faction == p.faction or sim.friendly(s.faction, p.faction)) and d > 70.0:
			var tot := 0.0
			var any: Party = null
			for b in sim.war.siege_parties(s):
				tot += sim.war.quick_power(b)
				any = b
			if any and tot < power * 0.9 and sim.hostile(p, any):
				var sc := (3.0 if s.owner == l.id else 2.0) / (1.0 + d / 60.0)
				if sc > bs:
					bs = sc
					best = {"kind": &"relieve", "party": any}
			continue
		if not sim.fhostile(p.faction, s.faction):
			continue
		if sim.F(p.faction).user.get("minor", false):
			continue
		var defense: float = _defense_cached(s)
		var joining := false
		if not s.siege.is_empty():
			var bs0: Array = sim.war.siege_parties(s)
			if not bs0.is_empty() and (bs0[0] as Party).faction == p.faction:
				joining = true
				for b in bs0:
					defense -= sim.war.quick_power(b)
			else:
				continue
		var need := defense * (1.55 - 0.1 * valor)
		if power < need:
			continue
		var sc := (2.6 if s.kind == &"city" else 1.8) / (1.0 + d / 80.0) * (1.3 if joining else 1.0) * rng.randf_range(0.8, 1.2)
		sc *= _fresh(s)
		if sc > bs:
			bs = sc
			best = {"kind": &"besiege", "settlement": s}
	# raids
	for v in st.settlements:
		if v.is_fief() or v.raided_until > st.day or not sim.fhostile(p.faction, v.faction):
			continue
		var d := v.pos.distance_to(p.pos)
		if d > 140.0:
			continue
		var mp: float = v.militia * sim.war.unit_power(&"Spearmen") * 0.8
		if mp > power * 0.5:
			continue
		var sc := (0.55 + 0.5 * v.prosperity) * (1.0 + 0.15 * valor - 0.2 * honor) / (1.0 + d / 40.0) * rng.randf_range(0.7, 1.3)
		if sc > bs:
			bs = sc
			best = {"kind": &"raid", "settlement": v}
	return best


## Freshly taken fiefs are poor prizes for a while: new garrison on alert, country stripped.
func _fresh(s: Settlement) -> float:
	var since: float = sim.state.day - float(s.user.get("captured_day", -999.0))
	return clampf(0.25 + since / 40.0, 0.25, 1.0)


func _defense_cached(s: Settlement) -> float:
	var st: CampaignState = sim.state
	if st.day - float(s.user.get("def_t", -9.0)) > 0.5:
		s.user["def"] = sim.war.siege_prospect(s)
		s.user["def_t"] = st.day
	return float(s.user["def"])


func _patrol(p: Party, l: Lord) -> void:
	var st: CampaignState = sim.state
	var rng: RandomNumberGenerator = sim.rng
	if p.state == &"move" and p.pos.distance_to(p.dest) > 3.0:
		return
	var options := []
	for sid in l.fiefs:
		var s: Settlement = sim.S(sid)
		if s:
			options.append(s)
			for v in sim.eco.villages_of(s):
				options.append(v)
	if options.is_empty():
		for s in st.settlements:
			if s.is_fief() and s.faction == p.faction and s.pos.distance_to(p.pos) < 150.0:
				options.append(s)
	if options.is_empty():
		var c: Settlement = sim.nearest_fief(p.pos, func(s: Settlement) -> bool: return s.faction == p.faction)
		if c:
			options.append(c)
	if options.is_empty():
		return
	var s: Settlement = options[rng.randi() % options.size()]
	if s.is_fief() and rng.randf() < 0.3:
		sim.go(p, s.pos, s, &"enter")
		p.user["rest_until"] = st.day + 1.0
	else:
		sim.go(p, sim.land_pos(s.pos + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(4.0, 14.0)), null, &"patrol")
	p.user["goal"] = &"patrol"


func _siege_think(p: Party) -> void:
	var st: CampaignState = sim.state
	var s: Settlement = sim.S(int(p.target.get("id", -1)))
	if s == null or s.siege.is_empty():
		p.state = &"idle"
		return
	var ps: Array = sim.war.siege_parties(s)
	if ps.is_empty() or ps[0] != p:
		return
	if sim.is_player_party(p) and not sim.autoplay:
		return
	var att: float = sim.war.siege_attack(s)
	var defn: float = sim.war.siege_defense(s)
	var days := st.day - float(s.siege.get("day_started", st.day))
	var hungry := int(s.user.get("hungry", 0))
	# a relief army close by
	var th := _threat(p, att, 18.0)
	if th:
		for q in ps:
			if not sim.is_player_party(q) or sim.autoplay:
				sim.war.leave_siege(q)
				_flee(q, th)
		return
	var ready: bool = (sim.war.engines_total(s) >= s.walls and days >= 1.5 + 2.0 * s.walls) or hungry >= 2
	if ready and (att > defn * 1.25 or (days > 12.0 and att > defn * 0.95) or (hungry >= 2 and att > defn * 0.8)):
		sim.war.assault(s)
	elif (att < sim.war.siege_prospect(s) * 0.8 and days > 2.0) or p.food < 0.5 or days > 40.0:
		for q in ps:
			if not sim.is_player_party(q) or sim.autoplay:
				sim.war.leave_siege(q)
				q.user["think"] = st.day
		sim.say("%s abandons the siege of %s." % [p.name, s.name], &"info", s.pos)


# ------------------------------------------------------------------ armies
func _marshal_think(p: Party, l: Lord) -> bool:
	var st: CampaignState = sim.state
	var f: CampFaction = sim.F(l.faction)
	if f == null:
		return false
	var army: Dictionary = f.user.get("army", {})
	if army.is_empty() or int(army.get("leader", -1)) != p.id:
		return false
	var members := _members(p)
	if army.get("phase", &"gather") == &"gather":
		var rally: Vector2 = army.get("rally", p.pos)
		var all_in := true
		for m: Party in members:
			if m.pos.distance_to(p.pos) > 12.0:
				all_in = false
		if st.day < float(army.since) + 5.0 and not all_in:
			if p.pos.distance_to(rally) > 3.0 and p.state != &"move":
				sim.go(p, rally, null, &"move")
			return true
		army["phase"] = &"campaign"
		f.user["army"] = army
	# campaign
	if p.food < 2.0 or st.day - float(army.since) > 55.0 or members.is_empty() and p.healthy() < 150:
		disband(f, "supplies run low" if p.food < 2.0 else "the campaign season is spent")
		return false
	var power: float = sim.war.quick_power(p)
	for m: Party in members:
		if m.pos.distance_to(p.pos) < 30.0:
			power += sim.war.quick_power(m)
	var tgt: Settlement = sim.S(int(army.get("target", -1)))
	if tgt == null or not sim.fhostile(p.faction, tgt.faction) or _defense_cached(tgt) * 1.15 > power:
		tgt = _army_target(p, power)
		if tgt == null:
			disband(f, "no prize is within reach")
			return false
		army["target"] = tgt.id
		f.user["army"] = army
		sim.say("%s leads the army of the %s against %s." % [l.name, f.name, tgt.name], &"war", p.pos, true)
	if p.state != &"move" or int(p.target.get("id", -1)) != tgt.id:
		sim.go(p, tgt.pos, tgt, &"besiege")
	return true


func _army_target(p: Party, power: float) -> Settlement:
	var st: CampaignState = sim.state
	var best: Settlement = null
	var bs := 0.0
	for s in st.settlements:
		if not s.is_fief() or not sim.fhostile(p.faction, s.faction):
			continue
		if not s.siege.is_empty():
			var bp: Array = sim.war.siege_parties(s)
			if not bp.is_empty() and (bp[0] as Party).faction != p.faction:
				continue
		var d := s.pos.distance_to(p.pos)
		if d > 420.0:
			continue
		var defense := _defense_cached(s)
		if defense * 1.2 > power:
			continue
		var sc := (3.0 if s.kind == &"city" else 2.0) * (1.0 + s.prosperity) / (1.0 + d / 90.0) / (0.5 + defense / maxf(1.0, power))
		sc *= _fresh(s)
		if sc > bs:
			bs = sc
			best = s
	return best


func _members(leader: Party) -> Array:
	var out := []
	for q in sim.state.parties:
		if q.army == leader.id and q != leader:
			out.append(q)
	return out


func disband(f: CampFaction, why: String) -> void:
	var st: CampaignState = sim.state
	var army: Dictionary = f.user.get("army", {})
	var lp: Party = sim.P(int(army.get("leader", -1)))
	for q in st.parties:
		if q.army >= 0 and (lp == null or q.army == lp.id):
			if q.faction != f.id:
				continue
			q.army = -1
			if q.state == &"follow":
				q.state = &"idle"
			q.user["think"] = st.day
	f.user["army"] = {}
	f.user["next_army"] = st.day + sim.rng.randf_range(6.0, 16.0)
	if lp:
		sim.say("The army of %s disbands: %s." % [sim.L(lp.leader).name if sim.L(lp.leader) else f.name, why], &"info", lp.pos)


func _armies() -> void:
	var st: CampaignState = sim.state
	for f in st.factions:
		if f.eliminated or f.user.get("minor", false):
			continue
		var army: Dictionary = f.user.get("army", {})
		if not army.is_empty():
			var lp: Party = sim.P(int(army.get("leader", -1)))
			if lp == null or lp.user.get("dead", false):
				disband(f, "its leader has fallen")
				continue
			var slow := lp.speed
			for m in _members(lp):
				slow = minf(slow, m.speed)
			lp.user["army_speed"] = slow
			continue
		if f.at_war.is_empty() or st.day < float(f.user.get("next_army", 3.0)):
			continue
		form_army(f, null, Vector2.INF)


func form_army(f: CampFaction, marshal: Lord, rally: Vector2) -> void:
	var st: CampaignState = sim.state
	if marshal == null:
		var ruler: Lord = sim.L(f.ruler)
		if ruler and (not ruler.is_player or sim.autoplay) and _available(sim.P(ruler.party), ruler, 0.5):
			marshal = ruler
		else:
			var best: Lord = null
			for l in st.lords:
				if l.faction == f.id and (not l.is_player or sim.autoplay) and _available(sim.P(l.party), l, 0.5):
					if best == null or l.renown > best.renown:
						best = l
			marshal = best
	if marshal == null:
		f.user["next_army"] = st.day + 4.0
		return
	var lp: Party = sim.P(marshal.party)
	if lp == null:
		return
	if lp.state == &"in_settlement" or lp.state == &"besiege":
		sim._exit_place(lp)
	var cands := []
	for l in st.lords:
		if l == marshal or l.faction != f.id or (l.is_player and not sim.autoplay):
			continue
		var q: Party = sim.P(l.party)
		if _available(q, l, 0.45) and q.pos.distance_to(lp.pos) < 320.0:
			cands.append(q)
	cands.sort_custom(func(a: Party, b: Party) -> bool: return a.pos.distance_squared_to(lp.pos) < b.pos.distance_squared_to(lp.pos))
	var n := clampi(cands.size() / 2, 2, 6)
	if cands.size() < 2:
		f.user["next_army"] = st.day + 5.0
		return
	lp.army = lp.id
	for i in mini(n, cands.size()):
		var q: Party = cands[i]
		if q.state == &"in_settlement" or q.state == &"besiege":
			sim._exit_place(q)
		q.army = lp.id
		q.state = &"follow"
		q.target = {}
	var at := rally if rally != Vector2.INF else lp.pos
	# the war chest: the crown pays each lord who answers
	for i in mini(n, cands.size()):
		var ql: Lord = sim.L((cands[i] as Party).leader)
		if ql and f.treasury > 1500.0:
			var chest := minf(300.0, f.treasury * 0.02)
			ql.gold += chest
			f.treasury -= chest
	f.user["army"] = {"leader": lp.id, "phase": &"gather", "since": st.day, "rally": at, "target": -1}
	st.user.stats.armies = int(st.user.stats.get("armies", 0)) + 1
	sim.say("%s summons the lords of the %s to war (%d answer)." % [marshal.name, f.name, mini(n, cands.size())],
		&"war", at, true)
	# the player is summoned too (join_army to answer)
	var pl: Lord = sim.L(st.player_lord)
	if pl and pl.faction == f.id and pl != marshal and not sim.autoplay:
		st.user["summons"] = {"leader": lp.id, "day": st.day}
		sim.say("%s summons you to his army. (Answer from the party screen.)" % marshal.name, &"info", at)


func _available(q: Party, l: Lord, frac: float) -> bool:
	if q == null or l.captive_of >= 0 or q.army >= 0 or q.state == &"engaged" or q.state == &"besiege" or q.state == &"captive":
		return false
	if q.food < 3.0:
		return false
	return q.healthy() >= sim.party_limit(l) * frac and q.healthy() >= 60


# ------------------------------------------------------------------ caravans and villagers
func _caravan(p: Party) -> void:
	var st: CampaignState = sim.state
	var th := _threat(p, sim.war.quick_power(p) * 0.8, 18.0)
	if th:
		_flee(p, th)
		p.user["fled"] = true
		return
	if p.state == &"idle" or (p.state == &"in_settlement"):
		if p.state == &"in_settlement":
			sim._exit_place(p)
		_caravan_next(p)


func _caravan_next(p: Party) -> void:
	var st: CampaignState = sim.state
	var home: Settlement = sim.S(int(p.user.get("home", -1)))
	var legs := int(p.user.get("legs", 0))
	if home == null or home.faction != p.faction:
		sim.remove_party(p, false)
		return
	if legs >= 3:
		if p.pos.distance_to(home.pos) < 2.0:
			sim.remove_party(p, false)
			return
		sim.go(p, home.pos, home, &"deliver")
		return
	var best: Settlement = null
	var bs := -INF
	for s in st.settlements:
		if s.kind != &"city" or not s.siege.is_empty() or s.pos.distance_to(p.pos) < 40.0:
			continue
		if sim.fhostile(p.faction, s.faction):
			continue
		var d := s.pos.distance_to(p.pos)
		if d > 450.0:
			continue
		var sc: float = -absf(d - 220.0) / 60.0 + s.prosperity * 2.0 + sim.rng.randf_range(0.0, 1.5)
		if sc > bs:
			bs = sc
			best = s
	if best == null:
		sim.go(p, home.pos, home, &"deliver")
		p.user["legs"] = 3
		return
	p.user["from"] = p.pos
	sim.go(p, best.pos, best, &"deliver")


func caravan_arrived(p: Party, s: Settlement) -> void:
	var st: CampaignState = sim.state
	var home: Settlement = sim.S(int(p.user.get("home", -1)))
	var from: Vector2 = p.user.get("from", p.pos)
	var d := from.distance_to(s.pos)
	if s != home or d > 30.0:
		var profit := 40.0 + d * 0.7 * (0.6 + s.prosperity)
		var owner: Lord = sim.eco.owner_of(home) if home else null
		if owner:
			owner.gold += profit
		p.gold += profit * 0.2
		s.prosperity = minf(0.98, s.prosperity + 0.004)
		st.user.stats.caravans_done = int(st.user.stats.get("caravans_done", 0)) + 1
	p.user["legs"] = int(p.user.get("legs", 0)) + 1
	p.state = &"idle"
	p.pos = s.pos + Vector2(0.8, 0.0)
	if s == home and int(p.user.legs) >= 3:
		sim.remove_party(p, false)
		return
	_caravan_next(p)


func _spawn_caravans() -> void:
	var st: CampaignState = sim.state
	var per := {}
	for p in st.parties:
		if p.kind == &"caravan":
			per[p.faction] = int(per.get(p.faction, 0)) + 1
	for s in st.settlements:
		if s.kind != &"city" or not s.siege.is_empty() or s.faction < 0:
			continue
		if st.day < float(s.user.get("next_caravan", 0.0)):
			continue
		var cities := 0
		for o in st.settlements:
			if o.kind == &"city" and o.faction == s.faction:
				cities += 1
		if int(per.get(s.faction, 0)) >= cities:
			continue
		s.user["next_caravan"] = st.day + sim.rng.randf_range(7.0, 14.0) / (1.0 + 0.2 * sim.eco.lvl(s, &"market"))
		var cul := s.culture
		var men: int = sim.rng.randi_range(14, 30)
		var p: Party = sim.new_party(&"caravan", s.faction, -1, s.pos + Vector2(1.0, 0.5),
			sim.make_troops(World.COMPS[&"caravan_" + String(cul)], men), "Caravan of %s" % s.name)
		p.gold = 200.0 + 400.0 * s.prosperity
		p.user["home"] = s.id
		p.user["legs"] = 0
		per[s.faction] = int(per.get(s.faction, 0)) + 1
		st.user.stats.caravans = int(st.user.stats.get("caravans", 0)) + 1
		_caravan_next(p)


func _villagers(p: Party) -> void:
	var th := _threat(p, sim.war.quick_power(p) * 0.8, 12.0)
	if th:
		var v: Settlement = sim.S(int(p.user.get("home", -1)))
		if v and v.pos.distance_to(th.pos) > p.pos.distance_to(th.pos):
			sim.go(p, v.pos, null, &"move")
			p.user["think"] = sim.state.day + 0.4
			p.user["fled"] = true
		return
	if p.state == &"idle" or p.user.get("fled", false):
		p.user.erase("fled")
		var v: Settlement = sim.S(int(p.user.get("home", -1)))
		var fief: Settlement = sim.S(v.bound_to) if v else null
		if fief and fief.siege.is_empty() and fief.faction == p.faction:
			sim.go(p, fief.pos, fief, &"deliver")
		else:
			if v:
				for k in p.user.get("cargo", {}):
					v.stock[k] = float(v.stock.get(k, 0.0)) + float(p.user.cargo[k])
				v.user.erase("vparty")
			sim.remove_party(p, false)


# ------------------------------------------------------------------ bandits
func spawn_bandits() -> void:
	var st: CampaignState = sim.state
	var rng: RandomNumberGenerator = sim.rng
	var z: Array = World.BANDIT_ZONES[rng.randi() % World.BANDIT_ZONES.size()]
	var c: Vector2 = sim.map.geo_to_map(float(z[1]), float(z[2])) if sim.map else Vector2.ZERO
	var pos: Vector2 = sim.land_pos(c + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.0, float(z[3]) * 0.7))
	var men := rng.randi_range(14, 55)
	var p: Party = sim.new_party(&"bandit", -1, -1, pos, sim.make_troops(World.COMPS[z[4]], men, 30.0), str(z[5]))
	p.gold = rng.randf_range(60.0, 260.0)
	p.user["zone_c"] = c
	p.user["zone_r"] = float(z[3])
	p.user["expire"] = st.day + rng.randf_range(40.0, 90.0)
	st.user.stats.bandits = int(st.user.stats.get("bandits", 0)) + 1


func _bandit(p: Party) -> void:
	var st: CampaignState = sim.state
	var rng: RandomNumberGenerator = sim.rng
	if st.day > float(p.user.get("expire", 9999.0)) and p.state != &"engaged":
		sim.remove_party(p, false)
		return
	if p.state == &"engaged":
		return
	var power: float = sim.war.quick_power(p)
	var th := _threat(p, power, 18.0)
	if th:
		_flee(p, th)
		return
	var c: Vector2 = p.user.get("zone_c", p.pos)
	var r := float(p.user.get("zone_r", 40.0))
	var best: Party = null
	var bs := 0.0
	for q in st.parties:
		if q == p or q.faction < 0 or q.state == &"in_settlement" or q.state == &"engaged" or q.state == &"captive":
			continue
		var d := q.pos.distance_to(p.pos)
		if d > 35.0 or q.pos.distance_to(c) > r * 1.6:
			continue
		var qp: float = sim.war.quick_power(q)
		if qp > power * 0.75:
			continue
		var sc := (2.0 if q.kind == &"caravan" else (1.5 if q.kind == &"villagers" else 1.0)) / (1.0 + d / 15.0)
		if sc > bs:
			bs = sc
			best = q
	if best:
		if not (p.target.get("kind") == &"party" and int(p.target.get("id", -1)) == best.id):
			sim.chase(p, best)
		return
	if p.state == &"idle" or (p.state == &"move" and p.pos.distance_to(p.dest) < 2.0) or p.target.get("kind") == &"party":
		sim.go(p, sim.land_pos(c + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.0, r)), null, &"move")


## Dev: --csim-stress N adds N bandit bands to measure tick cost at scale.
func stress(n: int) -> void:
	for i in n:
		spawn_bandits()
		var p: Party = sim.state.parties[sim.state.parties.size() - 1]
		p.user["expire"] = 9999.0


# ------------------------------------------------------------------ captives
func capture_lord(l: Lord, captor: Party) -> void:
	var st: CampaignState = sim.state
	if l == null or captor == null:
		return
	l.captive_of = captor.id
	var held: Array = captor.user.get("lords", [])
	held.append(l.id)
	captor.user["lords"] = held
	var cl: Lord = sim.L(captor.leader)
	var mercy := float(cl.traits.get(&"mercy", 0)) if cl else 0.0
	l.user["ransom_day"] = st.day + sim.rng.randf_range(10.0, 30.0) - 3.0 * mercy
	st.user.stats.lords_captured = int(st.user.stats.get("lords_captured", 0)) + 1
	var f: CampFaction = sim.F(l.faction)
	sim.say("%s is taken captive by %s." % [l.name, cl.name if cl else captor.name], &"war", captor.pos,
		(f and f.ruler == l.id) or l.is_player or (cl and cl.is_player))


func release_lord(l: Lord, text: String) -> void:
	var st: CampaignState = sim.state
	var holder: Party = sim.P(l.captive_of)
	if holder:
		var held: Array = holder.user.get("lords", [])
		held.erase(l.id)
	l.captive_of = -1
	l.user.erase("ransom_day")
	if l.is_player:
		_free_player(l)
	elif l.party < 0:
		l.user["respawn"] = st.day + 1.0
	if text != "":
		sim.say(text, &"info", holder.pos if holder else Vector2.ZERO, l.is_player)


func _free_player(l: Lord) -> void:
	var st: CampaignState = sim.state
	var p: Party = sim.P(l.party)
	if p == null:
		return
	l.user.erase("release_day")
	l.captive_of = -1
	var home: Settlement = sim.nearest_fief(p.pos, func(s: Settlement) -> bool: return s.faction == l.faction and s.siege.is_empty())
	if home == null:
		home = sim.nearest_fief(p.pos, func(s: Settlement) -> bool: return sim.friendly(s.faction, l.faction) or s.faction == l.faction)
	var basic: Array = Rules.BASIC[l.culture]
	p.troops = [{"unit": basic[0], "count": 8, "wounded": 0, "xp": 0.0}, {"unit": basic[1], "count": 4, "wounded": 0, "xp": 0.0}]
	p.visible = true
	p.food = 5.0
	p.morale = 0.5
	p.state = &"idle"
	p.user["calm"] = st.day + 0.5
	if home:
		p.pos = home.pos
		sim.enter_settlement(p, home)
	sim.say("You are free again. A dozen loyal men wait for you%s." % ((" at %s" % home.name) if home else ""), &"info", p.pos, true)


func _captives_day() -> void:
	var st: CampaignState = sim.state
	for l in st.lords:
		if l.is_player and l.captive_of < 0 and st.player_party() and st.player_party().state == &"captive":
			if st.day >= float(l.user.get("release_day", 0.0)):
				_free_player(l)
			continue
		if l.captive_of < 0:
			continue
		var holder: Party = sim.P(l.captive_of)
		if holder == null:
			release_lord(l, "")
			continue
		var due := float(l.user.get("ransom_day", st.day))
		if l.is_player:
			due = float(l.user.get("release_day", due))
		if st.day < due:
			continue
		var ransom := 150.0 + l.renown * 1.2
		var f: CampFaction = sim.F(l.faction)
		var paid := minf(ransom, maxf(0.0, l.gold))
		l.gold -= paid
		if paid < ransom and f:
			var rest := minf(ransom - paid, maxf(0.0, f.treasury))
			f.treasury -= rest
			paid += rest
		var cl: Lord = sim.L(holder.leader)
		if cl:
			cl.gold += paid
		st.user.stats.ransoms = int(st.user.stats.get("ransoms", 0)) + 1
		var who := l.name
		release_lord(l, ("Your ransom of %d gold is paid." % int(paid)) if l.is_player else ("%s is ransomed for %d gold." % [who, int(paid)]))
		if cl and cl.is_player:
			sim.say("You receive %d gold in ransom for %s." % [int(paid), who], &"good", holder.pos)


func _respawns() -> void:
	var st: CampaignState = sim.state
	for l in st.lords:
		if l.is_player or l.party >= 0 or l.captive_of >= 0 or not l.alive:
			continue
		if st.day < float(l.user.get("respawn", 0.0)):
			continue
		var home: Settlement = null
		for sid in l.fiefs:
			var s: Settlement = sim.S(sid)
			if s and s.siege.is_empty():
				home = s
				break
		if home == null:
			home = sim.nearest_fief(Vector2.ZERO, func(s: Settlement) -> bool: return s.faction == l.faction and s.siege.is_empty())
		if home == null:
			l.user["respawn"] = st.day + 10.0
			continue
		var basic: Array = Rules.BASIC[home.culture] if l.culture == home.culture else Rules.BASIC[l.culture]
		var p: Party = sim.new_party(&"lord", l.faction, l.id, home.pos,
			[{"unit": basic[0], "count": 14}, {"unit": basic[1], "count": 8}],
			("%s's warband" if l.culture == &"crusader" else "%s's askar") % l.name)
		p.food = 6.0
		sim.enter_settlement(p, home)
		p.user["rest_until"] = st.day + 2.0
		l.user.erase("respawn")
		if l.gold < 300.0:
			l.gold = 300.0


# ------------------------------------------------------------------ realms
func _diplomacy() -> void:
	var st: CampaignState = sim.state
	var rng: RandomNumberGenerator = sim.rng
	var n := st.factions.size()
	for a in n:
		var fa := st.factions[a]
		var weary: Dictionary = fa.user.get("weary", {})
		for k in weary:
			weary[k] = float(weary[k]) * 0.985
		if fa.eliminated:
			continue
		for b in range(a + 1, n):
			var fb := st.factions[b]
			if fb.eliminated or b in fa.user.get("allies", []):
				continue
			var minor: bool = fa.user.get("minor", false) or fb.user.get("minor", false)
			var backbone := (fa.key == &"jerusalem" and fb.key == &"ayyubids") or (fa.key == &"ayyubids" and fb.key == &"jerusalem")
			if fa.is_enemy(b):
				var since := float(fa.user.get("war_since", {}).get(b, 0.0))
				var days := st.day - since
				if days < (120.0 if backbone and since <= 0.0 else 40.0):
					continue
				var w := float(fa.user.get("weary", {}).get(b, 0.0)) + float(fb.user.get("weary", {}).get(a, 0.0))
				var pr := 0.001 + days * 0.00002 + w * 0.003
				if backbone:
					pr *= 0.45
				if minor:
					pr = 0.03
				if rng.randf() < pr:
					make_peace(a, b, "")
			else:
				if st.day < float(fa.truce_until.get(b, -1.0)):
					continue
				var pr := 0.0
				if minor:
					pr = 0.0008
				elif fa.culture != fb.culture:
					pr = 0.07 if backbone else 0.035
				if pr > 0.0 and rng.randf() < pr:
					declare_war(a, b, "")


func declare_war(a: int, b: int, why: String) -> void:
	var st: CampaignState = sim.state
	var fa: CampFaction = sim.F(a)
	var fb: CampFaction = sim.F(b)
	if fa == null or fb == null or a == b or fa.is_enemy(b):
		return
	fa.at_war.append(b)
	fb.at_war.append(a)
	var ws: Dictionary = fa.user.get("war_since", {})
	ws[b] = st.day
	fa.user["war_since"] = ws
	var wb: Dictionary = fb.user.get("war_since", {})
	wb[a] = st.day
	fb.user["war_since"] = wb
	fa.truce_until.erase(b)
	fb.truce_until.erase(a)
	st.user.stats.wars = int(st.user.stats.get("wars", 0)) + 1
	sim.war_declared.emit(a, b)
	sim.say("War! The %s takes up arms against the %s%s." % [fa.name, fb.name, (": " + why) if why != "" else ""], &"war", Vector2.ZERO, true)


func make_peace(a: int, b: int, why: String) -> void:
	var st: CampaignState = sim.state
	var fa: CampFaction = sim.F(a)
	var fb: CampFaction = sim.F(b)
	if fa == null or fb == null or not fa.is_enemy(b):
		return
	fa.at_war.erase(b)
	fb.at_war.erase(a)
	var backbone := (fa.key == &"jerusalem" and fb.key == &"ayyubids") or (fa.key == &"ayyubids" and fb.key == &"jerusalem")
	var until: float = st.day + (sim.rng.randf_range(25.0, 50.0) if backbone else sim.rng.randf_range(50.0, 120.0))
	fa.truce_until[b] = until
	fb.truce_until[a] = until
	var weary: Dictionary = fa.user.get("weary", {})
	weary[b] = 0.0
	weary = fb.user.get("weary", {})
	weary[a] = 0.0
	# sieges, raids and armies between them end
	for s in st.settlements:
		if not s.siege.is_empty() and (int(s.siege.get("faction", -1)) in [a, b]) and (s.faction in [a, b]):
			sim.war.lift(s)
	for p in st.parties:
		if p.state == &"raid" or (p.target.get("kind") == &"party" and sim.P(int(p.target.get("id", -1))) and not sim.hostile(p, sim.P(int(p.target.get("id", -1))))):
			p.state = &"idle"
			p.target = {}
			p.user.erase("raid_end")
			p.user["think"] = st.day
	for f in [fa, fb]:
		var army: Dictionary = f.user.get("army", {})
		if not army.is_empty():
			army["target"] = -1
	st.user.stats.truces = int(st.user.stats.get("truces", 0)) + 1
	sim.peace_made.emit(a, b)
	sim.say("Truce: the %s and the %s lay down their arms until %s%s." % [fa.name, fb.name, _date(until),
		(": " + why) if why != "" else ""], &"info", Vector2.ZERO, true)


func _date(day: float) -> String:
	var keep: float = sim.state.day
	sim.state.day = day
	var t: String = sim.state.date_text()
	sim.state.day = keep
	return t


func grant_fief(s: Settlement, fac: int, capturer: Lord) -> Lord:
	var st: CampaignState = sim.state
	var f: CampFaction = sim.F(fac)
	if f == null:
		return capturer
	var ruler: Lord = sim.L(f.ruler)
	if capturer and capturer.faction == fac:
		if capturer.is_player:
			if (ruler and ruler.id == capturer.id) or capturer.fiefs.size() <= 2 or sim.rng.randf() < 0.5:
				return capturer
		elif capturer.fiefs.size() < 3 and sim.rng.randf() < 0.75:
			return capturer
	var best: Lord = null
	for l in st.lords:
		if l.faction != fac or l.captive_of >= 0 or not l.alive:
			continue
		if l.is_player and sim.rng.randf() < 0.6:
			continue
		if best == null or l.fiefs.size() < best.fiefs.size() or (l.fiefs.size() == best.fiefs.size() and l.renown > best.renown):
			best = l
	if best == null or (best.fiefs.size() >= 3 and ruler):
		best = ruler
	if best and best.is_player:
		sim.say("%s grants you the fief of %s!" % [ruler.name if ruler else f.name, s.name], &"good", s.pos, true)
	return best if best else capturer


func check_eliminated(fid: int) -> void:
	var st: CampaignState = sim.state
	var f: CampFaction = sim.F(fid)
	if f == null or f.eliminated:
		return
	for s in st.settlements:
		if s.is_fief() and s.faction == fid:
			return
	f.eliminated = true
	for o in st.factions:
		if o.is_enemy(fid):
			o.at_war.erase(fid)
	f.at_war.clear()
	var refuge: CampFaction = null
	for a in f.user.get("allies", []):
		var af: CampFaction = sim.F(int(a))
		if af and not af.eliminated:
			refuge = af
			break
	if refuge:
		for l in st.lords:
			if l.faction == fid:
				l.faction = refuge.id
				var p: Party = sim.P(l.party)
				if p:
					p.faction = refuge.id
	sim.say("The %s has fallen: it holds no fortress any more.%s" % [f.name,
		(" Its lords take service with the %s." % refuge.name) if refuge else ""], &"war", Vector2.ZERO, true)


# ------------------------------------------------------------------ the daily round
func daily() -> void:
	var st: CampaignState = sim.state
	events()
	_diplomacy()
	_armies()
	if _count(&"bandit") < MAX_BANDITS and sim.rng.randf() < 0.5:
		spawn_bandits()
	_spawn_caravans()
	_captives_day()
	_respawns()
	_marsh_fever()
	if int(st.day) % 5 == 0:
		_reinforcements()
	_mercenaries()


## Contingents from abroad come to realms that are losing ground (the call to crusade in the
## West; Egyptian and Jaziran contingents for the Sultan): a historically grounded rubber band.
func _reinforcements() -> void:
	var st: CampaignState = sim.state
	var rng: RandomNumberGenerator = sim.rng
	for f in st.factions:
		if f.eliminated or f.user.get("minor", false):
			continue
		var start := int(f.user.get("start_fiefs", 0))
		var now := 0
		for s in st.settlements:
			if s.is_fief() and s.faction == f.id:
				now += 1
		if start <= 0:
			f.user["start_fiefs"] = now
			continue
		var lost := start - now
		var sent := int(f.user.get("reinforced", 0))
		if lost < 1 + sent or sent >= 8 or st.day < float(f.user.get("next_reinf", 15.0)) or rng.randf() > 0.8:
			continue
		var names: Array = World.REINFORCEMENTS.get(f.culture, [])
		var used: Array = st.user.get("reinf_used", [])
		var pick: Array = []
		for e: Array in names:
			if not e[0] in used:
				pick = e
				break
		if pick.is_empty():
			continue
		var port := _arrival(f)
		if port == null:
			continue
		used.append(pick[0])
		st.user["reinf_used"] = used
		f.user["reinforced"] = sent + 1
		f.user["next_reinf"] = st.day + rng.randf_range(15.0, 30.0)
		var men := rng.randi_range(160, 320)
		new_lord(f, str(pick[0]), str(pick[1]), pick[2], pick[3], men, port)
		sim.say(str(pick[4]) % port.name, &"war", port.pos, true)


## A full treasury at war hires men for the realm's lords: Turcopoles, Italian crossbowmen and
## sergeants for the Franks; Turkoman, Kurdish and Bedouin contingents for the Sultan.
func _mercenaries() -> void:
	var st: CampaignState = sim.state
	var rng: RandomNumberGenerator = sim.rng
	for f in st.factions:
		if f.eliminated or f.treasury < 20000.0 or f.at_war.is_empty() or f.user.get("minor", false):
			continue
		var cands := []
		for p in st.parties:
			if p.kind != &"lord" or p.faction != f.id or sim.is_player_party(p) or p.state == &"captive":
				continue
			var l: Lord = sim.L(p.leader)
			if l == null or p.size() > sim.party_limit(l) * 0.8:
				continue
			cands.append(p)
		if cands.is_empty():
			continue
		var p: Party = cands[rng.randi() % cands.size()]
		var l: Lord = sim.L(p.leader)
		var room: int = mini(40, int(sim.party_limit(l)) - p.size())
		var basic: Array = Rules.BASIC[f.culture]
		var hired := 0
		for i in 2:
			var u: StringName = basic[i]
			var n := room / 2
			var cost: float = sim.eco.price(u) * n * 2.0
			if n <= 0 or f.treasury - cost < 15000.0:
				continue
			f.treasury -= cost
			sim.add_troops(p.troops, u, n)
			hired += n
		if hired > 0:
			st.user.stats["hired"] = int(st.user.stats.get("hired", 0)) + hired


func _arrival(f: CampFaction) -> Settlement:
	var st: CampaignState = sim.state
	var best: Settlement = null
	var bs := -INF
	for s in st.settlements:
		if s.kind != &"city" or not s.siege.is_empty():
			continue
		if s.faction != f.id and not sim.friendly(s.faction, f.id):
			continue
		var sc := s.prosperity + (1.0 if s.faction == f.id else 0.0) + (1.5 if s.key in [&"tyre", &"acre", &"tripoli", &"antioch", &"damascus", &"aleppo"] else 0.0)
		if sc > bs:
			bs = sc
			best = s
	return best


func new_lord(f: CampFaction, nm: String, title: String, model: StringName, comp: StringName, men: int, at: Settlement) -> Lord:
	var st: CampaignState = sim.state
	var l := Lord.new()
	l.id = st.next_id()
	l.key = StringName(nm.to_lower().replace(" ", "_"))
	l.name = nm
	l.title = title
	l.faction = f.id
	l.culture = f.culture
	l.model = model
	l.renown = 300.0
	l.gold = 1500.0
	l.traits = {&"valor": 1}
	sim.add_lord(l)
	var p: Party = sim.new_party(&"lord", f.id, l.id, at.pos + Vector2(1.5, 1.0),
		sim.make_troops(World.COMPS.get(comp, World.COMPS[f.culture]), men, 80.0),
		("%s's warband" if f.culture == &"crusader" else "%s's askar") % nm)
	p.food = 12.0
	return l


func _count(kind: StringName) -> int:
	var n := 0
	for p in sim.state.parties:
		if p.kind == kind:
			n += 1
	return n


func _marsh_fever() -> void:
	## Camps pitched in the Hula, Ghab or Amuq marshes sicken (malaria): a few men a day.
	var st: CampaignState = sim.state
	for p in st.parties:
		if p.kind != &"lord" or p.size() < 20:
			continue
		var camped := p.state == &"besiege" or p.state == &"raid" or p.state == &"idle"
		var ter := &"plain"
		if camped and sim.map:
			ter = sim.map.terrain_at(p.pos)
			if ter != &"marsh":
				for k in 4:
					if sim.map.terrain_at(p.pos + Vector2.from_angle(k * TAU / 4.0) * 3.0) == &"marsh":
						ter = &"marsh"
						break
		if ter != &"marsh":
			p.user.erase("marsh_days")
			continue
		var days := int(p.user.get("marsh_days", 0)) + 1
		p.user["marsh_days"] = days
		if days < 2:
			continue
		var sick := maxi(1, int(round(p.healthy() * sim.rng.randf_range(0.004, 0.012))))
		var dead := sick / 2
		for i in sick:
			var t: Dictionary = p.troops[sim.rng.randi() % p.troops.size()]
			if int(t.count) - int(t.get("wounded", 0)) <= 0:
				continue
			if i < dead:
				sim.take_troops(p.troops, t.unit, 1)
				if p.troops.is_empty():
					break
			else:
				t.wounded = int(t.get("wounded", 0)) + 1
		st.user.stats.fever = int(st.user.stats.get("fever", 0)) + sick
		if sim.is_player_party(p) and days % 2 == 0:
			sim.say("Marsh fever spreads through your camp near %s: %d men fall sick, %d die." % [sim.name_near(p.pos), sick, dead],
				&"bad", p.pos)


func events() -> void:
	var st: CampaignState = sim.state
	var done: Array = st.user.get("events_done", [])
	for i in World.EVENTS.size():
		var e: Dictionary = World.EVENTS[i]
		if i in done or st.day < float(e.day):
			continue
		done.append(i)
		if e.kind == &"arrival":
			var rf: CampFaction = null
			for f in st.factions:
				if f.key == e.realm:
					rf = f
			if rf == null or rf.eliminated:
				continue
			var port: Settlement = null
			for s in st.settlements:
				if s.key == e.at and (s.faction == rf.id or sim.friendly(s.faction, rf.id)) and s.siege.is_empty():
					port = s
			if port == null:
				port = _arrival(rf)
			if port == null:
				continue
			new_lord(rf, str(e.name), str(e.title), e.model, e.comp, int(e.men), port)
			sim.say(str(e.text) % port.name, &"war", port.pos, true)
			continue
		var l: Lord = null
		for x in st.lords:
			if x.key == e.lord:
				l = x
		if l == null or l.is_player:
			continue
		var p: Party = sim.P(l.party)
		if p == null:
			continue
		var at: Settlement = null
		for s in st.settlements:
			if s.key == e.get("at", &"-"):
				at = s
		var pos: Vector2 = at.pos if at else (sim.map.geo_to_map(float(e.get("lat", 33.0)), float(e.get("lon", 36.0))) if sim.map else p.pos)
		var f: CampFaction = sim.F(l.faction)
		match e.kind:
			&"raid":
				if at == null or not sim.fhostile(l.faction, at.faction):
					continue
				var v: Settlement = null
				for x in sim.eco.villages_of(at):
					v = x
					break
				sim._exit_place(p)
				p.pos = sim.land_pos(pos + Vector2(22.0, 4.0))
				if v:
					sim.go(p, v.pos, v, &"raid")
					p.user["think"] = st.day + 1.5
			&"muster":
				if f == null or not f.user.get("army", {}).is_empty() or (at and at.faction != l.faction):
					continue
				form_army(f, l, sim.land_pos(pos))
		sim.say(str(e.text), &"war", pos, true)
	st.user["events_done"] = done


# ------------------------------------------------------------------ reports (headless)
func report(final: bool) -> void:
	var st: CampaignState = sim.state
	var s: Dictionary = st.user.get("stats", {})
	var fiefs := {}
	var men := {}
	for x in st.settlements:
		if x.is_fief():
			var f: CampFaction = sim.F(x.faction)
			var k := String(f.key) if f else "?"
			fiefs[k] = int(fiefs.get(k, 0)) + 1
			men[k] = int(men.get(k, 0)) + x.troops_total()
	var kinds := {}
	for p in st.parties:
		kinds[String(p.kind)] = int(kinds.get(String(p.kind), 0)) + 1
		if p.faction >= 0:
			var f: CampFaction = sim.F(p.faction)
			men[String(f.key)] = int(men.get(String(f.key), 0)) + p.size()
	var golds := []
	for l in st.lords:
		if not l.is_player:
			golds.append(l.gold)
	golds.sort()
	var food := []
	for x in st.settlements:
		if x.is_fief():
			food.append(float(x.stock.get(&"food", 0.0)))
	food.sort()
	var wars := []
	for f in st.factions:
		for b in f.at_war:
			if b > f.id:
				wars.append("%s-%s" % [f.key, sim.F(b).key])
	print("CSIM %s day=%d %s battles=%d lord_battles=%d sieges=%d assaults=%d captures=%d %s starved=%d raids=%d lords_captured=%d ransoms=%d armies=%d wars=%s" % [
		"year" if final else "month", int(st.day), st.date_text(), int(s.get("battles", 0)), int(s.get("lord_battles", 0)), int(s.get("sieges", 0)),
		int(s.get("assaults", 0)), int(s.get("captures", 0)), str(s.get("captures_by", {})), int(s.get("starved", 0)),
		int(s.get("raids", 0)), int(s.get("lords_captured", 0)), int(s.get("ransoms", 0)), int(s.get("armies", 0)), str(wars)])
	print("CSIM   fiefs=%s men=%s parties=%s" % [str(fiefs), str(men), str(kinds)])
	var field := {}
	for f in st.factions:
		if f.eliminated:
			continue
		var n := 0
		var fm := 0
		var gold := 0.0
		var free := 0
		for l in st.lords:
			if l.faction != f.id or not l.alive:
				continue
			n += 1
			gold += l.gold
			var p: Party = sim.P(l.party)
			if p:
				fm += p.size()
				free += 1
		field[String(f.key)] = "%d/%d lords %d men %d gold" % [free, n, fm, int(gold)]
	print("CSIM   field=%s" % str(field))
	if golds.size() > 0:
		print("CSIM   lord gold min=%d median=%d max=%d  fief food min=%d median=%d max=%d  treasury=%s" % [
			int(golds[0]), int(golds[golds.size() / 2]), int(golds[-1]), int(food[0]), int(food[food.size() / 2]), int(food[-1]),
			str(st.factions.map(func(f: CampFaction) -> int: return int(f.treasury)))])
	if final:
		print("CSIM   recruited=%d built=%d men_lost=%d deserted=%d caravans=%d done=%d lost=%d bandits=%d fever=%d stuck=%d wars=%d truces=%d" % [
			int(s.get("recruited", 0)), int(s.get("built", 0)), int(s.get("men_lost", 0)), int(s.get("deserted", 0)),
			int(s.get("caravans", 0)), int(s.get("caravans_done", 0)), int(s.get("caravans_lost", 0)), int(s.get("bandits", 0)),
			int(s.get("fever", 0)), int(s.get("stuck", 0)), int(s.get("wars", 0)), int(s.get("truces", 0))])
		var lords := st.lords.duplicate()
		lords.sort_custom(func(a: Lord, b: Lord) -> bool: return a.renown > b.renown)
		var top := []
		for i in mini(6, lords.size()):
			var l: Lord = lords[i]
			var p: Party = sim.P(l.party)
			top.append("%s (%d renown, %d fiefs, %d men, %d gold)" % [l.name, int(l.renown), l.fiefs.size(), p.size() if p else 0, int(l.gold)])
		print("CSIM   top lords: %s" % ", ".join(top))
		for line in s.get("capture_log", []):
			print("CSIM   capture %s" % line)
		var pl: Lord = st.player()
		var pp: Party = st.player_party()
		if pl:
			print("CSIM   player %s: renown %d, gold %d, fiefs %d, men %d, state %s" % [pl.name, int(pl.renown), int(pl.gold),
				pl.fiefs.size(), pp.size() if pp else 0, String(pp.state) if pp else "-"])
