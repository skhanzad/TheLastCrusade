extends RefCounted
## Battles, sieges, raids and captures on the campaign map.
## - start(): a battle between parties. With the player it becomes state.encounter (the UI or
##   CampaignBridge answers); otherwise it runs ~3 hours on the map (state.user.battles, others
##   may join) and auto-resolves.
## - auto_resolve(): strength from Defs stats (attack/defense/armor/hp, charge, missiles),
##   terrain (marsh blunts cavalry, favours archers and defenders), walls/towers/engines for
##   sieges, morale and leadership; casualties scale with the margin of victory.
## - apply(): troops, garrison, destroyed/fleeing parties, captured lords, fief capture or
##   siege continuation, renown, loot, prisoners, war weariness; separates the parties.

const Rules = preload("res://campaign/data/fief_rules.gd")
const World = preload("res://campaign/data/world_1187.gd")

const ENGINE_CYCLE := [&"BatteringRam", &"Mangonel", &"SiegeTower", &"Trebuchet", &"Mangonel", &"BatteringRam", &"Trebuchet", &"SiegeTower"]

var sim     ## campaign_sim.gd
var _upm := {}


func _init(s) -> void:
	sim = s


# ------------------------------------------------------------------ strength
func unit_power(u: StringName) -> float:
	if _upm.has(u):
		return _upm[u]
	var d := Defs.unit(u)
	var hp := float(d.get("hp", 60.0))
	var pw := (float(d.get("attack", 5.0)) + float(d.get("defense", 5.0)) * 0.8 + float(d.get("armor", 2.0)) * 1.5) * sqrt(hp / 60.0)
	pw += float(d.get("charge", 0.0)) * (0.6 if d.has("mount") else 0.6)
	if d.get("pierce", false):
		pw *= 1.12
	var m: Dictionary = d.get("missile", {})
	if not m.is_empty():
		pw += float(m.get("damage", 0.0)) * clampf(float(m.get("range", 100.0)) / 100.0, 0.6, 1.5)
	if d.get("heal", {}).size() > 0:
		pw += 4.0
	_upm[u] = pw
	return pw


func _terrain_mult(u: StringName, ter: StringName, defending: bool) -> float:
	var d := Defs.unit(u)
	var cav := d.has("mount")
	var ranged := d.has("missile")
	var m := 1.0
	match ter:
		&"plain", &"desert", &"road":
			if cav:
				m *= 1.15
		&"hills":
			if cav:
				m *= 0.9
			if ranged and defending:
				m *= 1.1
		&"mountain":
			if cav:
				m *= 0.7
		&"forest":
			if cav:
				m *= 0.75
			if ranged:
				m *= 0.85
		&"marsh", &"river":
			# reeds and mud: no charge, horses founder; archers on firm ground shine
			if cav:
				m *= 0.5 if ter == &"marsh" else 0.8
			if ranged:
				m *= 1.15
	if defending and ter in [&"marsh", &"mountain", &"forest", &"hills"]:
		m *= 1.1
	return m


func troops_power(troops: Array, ter: StringName, defending: bool, assault := false) -> float:
	var pw := 0.0
	for t in troops:
		var n := int(t.count) - int(t.get("wounded", 0))
		if n <= 0:
			continue
		var u: StringName = t.unit
		var up := unit_power(u) * _terrain_mult(u, ter, defending)
		if assault and Defs.unit(u).has("mount"):
			up *= 0.55     # horsemen storm walls on foot
		var vet := float(t.get("xp", 0.0)) / maxf(1.0, float(t.count))
		up *= 1.0 + clampf(vet / 600.0, 0.0, 0.2)
		pw += n * up
	return pw


func party_power(p: Party, ter: StringName = &"plain", defending := false, assault := false) -> float:
	if p == null:
		return 0.0
	var pw := troops_power(p.troops, ter, defending, assault)
	pw *= 0.75 + 0.5 * clampf(p.morale, 0.0, 1.0)
	var l: Lord = sim.L(p.leader)
	if l:
		pw *= 1.0 + minf(0.15, l.renown / 8000.0) + 0.03 * int(l.traits.get(&"calculating", 0))
		pw += unit_power(&"DukesLances") * 12.0      # the lord and his household knights
	return pw


## Cached strength for AI decisions (recomputed every quarter day).
func quick_power(p: Party) -> float:
	var st: CampaignState = sim.state
	if st.day - float(p.user.get("pw_t", -9.0)) > 0.25:
		p.user["pw"] = party_power(p, &"plain")
		p.user["pw_t"] = st.day
	return float(p.user["pw"])


func garrison_power(s: Settlement) -> float:
	var pw := troops_power(s.garrison, &"plain", true)
	var mu := &"Spearmen" if s.culture == &"crusader" else &"Ahdath"
	pw += s.militia * unit_power(mu) * 0.65
	pw *= 1.0 + 0.05 * sim.eco.lvl(s, &"temple")
	if int(s.user.get("hungry", 0)) > 0:
		pw *= 0.7
	return pw


func wall_mult(s: Settlement) -> float:
	var eng: Dictionary = s.siege.get("engines", {})
	var breach := minf(0.6, 0.12 * (int(eng.get(&"BatteringRam", 0)) + int(eng.get(&"SiegeTower", 0))))
	var w := 1.0 + 1.5 * s.walls * clampf(s.wall_hp, 0.1, 1.0) * (1.0 - breach)
	w *= 1.0 + 0.08 * sim.eco.lvl(s, &"towers") + 0.05 * sim.eco.lvl(s, &"workshop")
	return w


func siege_defense(s: Settlement) -> float:
	var pw := garrison_power(s)
	for p in sim.state.parties:
		if p.state == &"in_settlement" and p.settlement == s.id:
			pw += party_power(p, &"plain", true)
	return pw * wall_mult(s)


## What the defense is likely to be worth once engines are built and the walls battered:
## the AI weighs sieges by this, and assaults by siege_defense().
func siege_prospect(s: Settlement) -> float:
	var pw := garrison_power(s)
	for p in sim.state.parties:
		if p.state == &"in_settlement" and p.settlement == s.id:
			pw += party_power(p, &"plain", true)
	return pw * (1.0 + 0.55 * s.walls * clampf(s.wall_hp, 0.1, 1.0)) * (1.0 + 0.08 * sim.eco.lvl(s, &"towers"))


func siege_attack(s: Settlement) -> float:
	var pw := 0.0
	for p in siege_parties(s):
		pw += party_power(p, &"plain", false, true)
	return pw


# ------------------------------------------------------------------ battle lifecycle
func _valid(p) -> bool:
	return p != null and not p.user.get("dead", false)


func start(att: Array, def: Array, kind: StringName, sid := -1) -> void:
	var st: CampaignState = sim.state
	att = att.filter(_valid)
	def = def.filter(_valid)
	var town: Settlement = sim.S(sid)
	if att.is_empty() or (def.is_empty() and not (kind == &"siege" and town)):
		return
	var pos: Vector2 = town.pos if town else (def[0] as Party).pos
	_gather(att, def, pos, town, kind)
	for p: Party in att + def:
		_engage(p)
	var enc := {"id": st.next_id(), "kind": kind, "pos": pos, "attackers": _ids(att), "defenders": _ids(def),
		"settlement": sid, "player_side": -1, "day": st.day}
	st.user.stats.battles = int(st.user.stats.get("battles", 0)) + 1
	if _has_lord(att) and (_has_lord(def) or kind == &"siege"):
		st.user.stats.lord_battles = int(st.user.stats.get("lord_battles", 0)) + 1
	var me: Party = sim.player_party()
	if me and (me in att or me in def):
		enc.player_side = 0 if me in att else 1
		st.encounter = enc
		if sim.headless:
			print("CSIM encounter %s at %s: attackers %s vs defenders %s (player side %d)" % [kind, sim.name_near(pos),
				_side_desc(att), _side_desc(def), enc.player_side])
		st.user.stats.player_battles = int(st.user.stats.get("player_battles", 0)) + 1
		sim.encounter_started.emit(enc)
		return
	enc["end"] = st.day + sim.BATTLE_DAYS
	st.user.battles.append(enc)
	sim.battle_started.emit(enc)


func _has_lord(ps: Array) -> bool:
	for p: Party in ps:
		if p.kind == &"lord":
			return true
	return false


func _side_desc(ps: Array) -> String:
	var out := []
	for p: Party in ps:
		out.append("%s [%d]" % [p.name, p.size()])
	return ", ".join(out)


func engines_total(s: Settlement) -> int:
	var n := 0
	var eng: Dictionary = s.siege.get("engines", {})
	for k in eng:
		n += int(eng[k])
	return n


func _ids(a: Array) -> Array:
	var out := []
	for p: Party in a:
		out.append(p.id)
	return out


func parties_of(ids: Array) -> Array:
	var out := []
	for id in ids:
		var p: Party = sim.P(int(id))
		if p:
			out.append(p)
	return out


func _engage(p: Party) -> void:
	if p.state == &"engaged":
		return
	p.user["resume"] = {"state": p.state, "target": p.target.duplicate(), "settlement": p.settlement, "dest": p.dest,
		"do": p.user.get("do", &"move")}
	p.state = &"engaged"
	p.path = PackedVector2Array()


func _fits(q: Party, mine: Array, theirs: Array) -> bool:
	## q would fight on the side of `mine` against `theirs`.
	if q.faction < 0:
		return false
	var friend := false
	for m: Party in mine:
		if sim.hostile(q, m):
			return false
		if m.faction == q.faction or sim.friendly(q.faction, m.faction):
			friend = true
	if not friend:
		return false
	for t: Party in theirs:
		if not sim.hostile(q, t):
			return false
	return not theirs.is_empty()


func _gather(att: Array, def: Array, pos: Vector2, town: Settlement, kind: StringName) -> void:
	var st: CampaignState = sim.state
	for q: Party in st.parties:
		if q in att or q in def or q.kind != &"lord" or q.state == &"engaged" or q.state == &"captive":
			continue
		if sim.is_player_party(q) or sim.calm(q):
			continue
		var side := -1
		var d := q.pos.distance_to(pos)
		if q.army >= 0 and q.army != q.id and d < 25.0:
			var lp: Party = sim.P(q.army)
			if lp in att:
				side = 0
			elif lp in def:
				side = 1
		if side < 0:
			if q.state == &"in_settlement":
				if town and q.settlement == town.id and kind == &"siege" and _fits(q, def, att) or (town and q.settlement == town.id and def.is_empty() and q.faction == town.faction):
					side = 1
			elif q.state == &"besiege":
				if town and kind == &"siege" and int(q.target.get("id", -1)) == town.id and _fits(q, att, def):
					side = 0
			elif d <= sim.JOIN_KM:
				if _fits(q, att, def):
					side = 0
				elif _fits(q, def, att):
					side = 1
		if side == 0:
			att.append(q)
		elif side == 1:
			def.append(q)


func find_battle(id: int) -> Dictionary:
	for b in sim.state.user.get("battles", []):
		if int(b.id) == id:
			return b
	return {}


func join_battle(p: Party, tp: Party) -> void:
	for b in sim.state.user.get("battles", []):
		var side := -1
		if tp.id in b.attackers:
			side = 1
		elif tp.id in b.defenders:
			side = 0
		if side < 0:
			continue
		var mine := parties_of(b.attackers if side == 0 else b.defenders)
		var theirs := parties_of(b.defenders if side == 0 else b.attackers)
		if mine.is_empty() and not _fits_alone(p, theirs):
			return
		if not mine.is_empty() and not _fits(p, mine, theirs):
			# a third party: it simply attacks tp's side
			if not _fits_alone(p, theirs):
				return
		(b.attackers if side == 0 else b.defenders).append(p.id)
		_engage(p)
		return


func _fits_alone(p: Party, theirs: Array) -> bool:
	for t: Party in theirs:
		if not sim.hostile(p, t):
			return false
	return true


## Offer the player to join an AI battle he rides up to. Returns true if an encounter began.
func offer_join(me: Party, b: Dictionary) -> bool:
	var st: CampaignState = sim.state
	var a := parties_of(b.attackers)
	var d := parties_of(b.defenders)
	var side := -1
	if _fits(me, a, d):
		side = 0
	elif _fits(me, d, a):
		side = 1
	if side < 0:
		return false
	st.user.battles.erase(b)
	(b.attackers if side == 0 else b.defenders).append(me.id)
	b["player_side"] = side
	b["join"] = true
	_engage(me)
	st.encounter = b
	st.user.stats.player_battles = int(st.user.stats.get("player_battles", 0)) + 1
	sim.encounter_started.emit(b)
	return true


func tick_battles() -> void:
	var st: CampaignState = sim.state
	var bl: Array = st.user.get("battles", [])
	var i := 0
	while i < bl.size():
		var b: Dictionary = bl[i]
		if st.day >= float(b.get("end", 0.0)):
			bl.remove_at(i)
			apply(b, auto_resolve(b))
			if not st.encounter.is_empty():
				return
		else:
			i += 1
	_check_raids()


# ------------------------------------------------------------------ auto-resolve
func auto_resolve(enc: Dictionary) -> Dictionary:
	var st: CampaignState = sim.state
	var rng: RandomNumberGenerator = sim.rng
	var sides := [parties_of(enc.get("attackers", [])), parties_of(enc.get("defenders", []))]
	var town: Settlement = sim.S(int(enc.get("settlement", -1)))
	var kind: StringName = enc.get("kind", &"field")
	var ter: StringName = sim.map.terrain_at(enc.get("pos", Vector2.ZERO)) if sim.map else &"plain"
	var siege := kind == &"siege" and town != null and town.is_fief()
	var pw := [0.0, 0.0]
	for i in 2:
		for p: Party in sides[i]:
			pw[i] += party_power(p, ter, i == 1, siege and i == 0)
	if siege:
		pw[1] = (pw[1] + garrison_power(town)) * wall_mult(town)
	var a: float = pw[0] * rng.randf_range(0.85, 1.15)
	var d: float = pw[1] * rng.randf_range(0.85, 1.15)
	var win := 0 if a >= d else 1
	var ratio := maxf(a, d) / maxf(1.0, minf(a, d))
	var lose_frac := clampf(0.30 + 0.22 * (ratio - 1.0), 0.30, 0.92)
	var win_frac := clampf(0.28 / pow(ratio, 1.1), 0.03, 0.38)
	if siege:
		if win == 0:
			win_frac = minf(0.5, win_frac * 1.35)
		else:
			lose_frac = clampf(0.22 + 0.15 * (ratio - 1.0), 0.22, 0.65)
	# pursuit by the victors' horsemen
	var cav := 0.0
	var men := 0
	for p: Party in sides[win]:
		cav += sim.mounted_share(p) * p.size()
		men += p.size()
	lose_frac = minf(0.95, lose_frac + 0.08 * cav / maxf(1.0, men))
	var res := {"encounter": enc.get("id", -1), "mode": &"auto", "auto": true, "winner": win, "sides": [],
		"town": town.id if town else -1, "captured_town": siege and win == 0, "terrain": ter}
	for i in 2:
		var frac := win_frac if i == win else lose_frac
		var left := []
		var has_lord := false
		for p: Party in sides[i]:
			if p.leader >= 0:
				has_lord = true
			for e in _casualties(p.troops, frac, i == win):
				left.append({"party": p.id, "unit": e.unit, "count": e.count, "wounded": e.wounded})
		var rl := has_lord and rng.randf() < (0.03 if i == win else 0.15 + 0.35 * frac)
		res.sides.append({"troops_left": left, "retinue_lost": rl})
	if siege:
		var gf := win_frac if win == 1 else lose_frac
		res["garrison_left"] = _casualties(town.garrison, gf, win == 1)
		res["militia_left"] = int(town.militia * clampf(1.0 - gf * 1.2, 0.0, 1.0))
	return res


func _casualties(troops: Array, frac: float, victor: bool) -> Array:
	var total := 0.0
	var raw := 0.0
	for t in troops:
		var h := int(t.count) - int(t.get("wounded", 0))
		total += h
		raw += h * _vuln(t.unit)
	var scale := frac * total / maxf(1.0, raw)
	var out := []
	for t in troops:
		var w0 := int(t.get("wounded", 0))
		var h := int(t.count) - w0
		var lost := clampi(int(round(h * _vuln(t.unit) * scale)), 0, h)
		var wnd := int(round(lost * (0.45 if victor else 0.25)))
		out.append({"unit": t.unit, "count": h - lost + wnd + w0, "wounded": wnd + w0})
	return out


func _vuln(u: StringName) -> float:
	return [1.0, 1.15, 0.95, 0.75][sim.unit_tier(u)]


# ------------------------------------------------------------------ results
func apply(enc: Dictionary, res: Dictionary) -> void:
	var st: CampaignState = sim.state
	var rng: RandomNumberGenerator = sim.rng
	var sides := [parties_of(enc.get("attackers", [])), parties_of(enc.get("defenders", []))]
	var win := int(res.get("winner", 1))
	if win < 0 or win > 1:
		win = 1 - maxi(0, int(enc.get("player_side", 0)))
	var lose := 1 - win
	var town: Settlement = sim.S(int(enc.get("settlement", -1)))
	var kind: StringName = enc.get("kind", &"field")
	var before := [0, 0]
	var after := [0, 0]
	var lost_w := [0.0, 0.0]
	var rsides: Array = res.get("sides", [])
	# ---------------------------------------------------------------- troops
	for i in 2:
		var by := {}
		if i < rsides.size():
			for t in rsides[i].get("troops_left", []):
				var pid := int(t.get("party", -1))
				if not by.has(pid):
					by[pid] = []
				by[pid].append(t)
		for p: Party in sides[i]:
			var bw := _weighted(p.troops)
			before[i] += p.healthy()
			if by.has(p.id):
				p.troops = _merge(p.troops, by[p.id])
			after[i] += p.healthy()
			lost_w[i] += maxf(0.0, bw - _weighted(p.troops))
	# the town's garrison
	if town and town.is_fief() and kind == &"siege":
		var gb := _weighted(town.garrison)
		before[1] += _healthy(town.garrison) + town.militia
		if res.has("garrison_left"):
			town.garrison = _merge(town.garrison, res.garrison_left)
			town.militia = int(res.get("militia_left", town.militia))
		elif win == 1:
			var frac := 0.5 * float(before[0] - after[0]) / maxf(1.0, float(before[0]))
			town.garrison = _merge(town.garrison, _casualties(town.garrison, clampf(frac, 0.05, 0.5), true))
			town.militia = int(town.militia * (1.0 - frac))
		else:
			town.garrison = _merge(town.garrison, _casualties(town.garrison, 0.7, false))
			town.militia = 0
		after[1] += _healthy(town.garrison) + town.militia
		lost_w[1] += maxf(0.0, gb - _weighted(town.garrison))
	var men_lost: int = maxi(0, before[0] - after[0]) + maxi(0, before[1] - after[1])
	st.user.stats.men_lost = int(st.user.stats.get("men_lost", 0)) + men_lost
	# ---------------------------------------------------------------- victors
	var win_lords := []
	var win_power := 0.0
	for p: Party in sides[win]:
		var l: Lord = sim.L(p.leader)
		if l:
			win_lords.append([l, maxf(1.0, quick_power(p))])
			win_power += maxf(1.0, quick_power(p))
		p.morale = minf(1.0, p.morale + 0.12)
		var xpm := clampf(lost_w[lose] / maxf(1.0, float(after[win])) * 40.0, 5.0, 60.0)
		for t in p.troops:
			t.xp = float(t.get("xp", 0.0)) + int(t.count) * xpm
		p.user["pw_t"] = -9.0
	var renown: float = 3.0 + lost_w[lose] * 0.05
	var loot := float(maxi(0, before[lose] - after[lose])) * 2.5
	for e in win_lords:
		var l: Lord = e[0]
		var share: float = float(e[1]) / maxf(1.0, win_power)
		l.renown += renown * share
		l.gold += loot * share
	var captor: Party = null
	for p: Party in sides[win]:
		if p.kind == &"lord" and p.leader >= 0:
			if captor == null or sim.is_player_party(p):
				captor = p
	# prisoners: a share of the beaten men
	if captor:
		var taken := int(maxi(0, before[lose] - after[lose]) * 0.25)
		if taken > 0:
			var u: StringName = (sides[lose][0] as Party).troops[0].unit if not sides[lose].is_empty() and not (sides[lose][0] as Party).troops.is_empty() else &""
			if u != &"":
				sim.add_troops(captor.prisoners, u, taken)
	# ---------------------------------------------------------------- the beaten
	var enemy_c := Vector2.ZERO
	for p: Party in sides[win]:
		enemy_c += p.pos / maxf(1.0, sides[win].size())
	if sides[win].is_empty():
		enemy_c = enc.get("pos", Vector2.ZERO)
	var rl_lose: bool = rsides[lose].get("retinue_lost", false) if lose < rsides.size() else false
	for p: Party in sides[lose]:
		_beaten(p, captor, enemy_c, rl_lose, kind, town)
	# war weariness between the realms
	var wf := _main_faction(sides[win])
	var lf := _main_faction(sides[lose])
	if wf >= 0 and lf >= 0 and wf != lf:
		var f: CampFaction = sim.F(lf)
		var weary: Dictionary = f.user.get("weary", {})
		weary[wf] = float(weary.get(wf, 0.0)) + float(maxi(0, before[lose] - after[lose])) / 400.0
		f.user["weary"] = weary
	# ---------------------------------------------------------------- the place
	if kind == &"siege" and town and town.is_fief():
		if win == 0 and (res.get("captured_town", false) or res.get("auto", false)):
			var ldr: Party = null
			for p: Party in sides[0]:
				if p.kind == &"lord" and (ldr == null or sim.is_player_party(p)):
					ldr = p
			capture(town, ldr.faction if ldr else wf, sim.L(ldr.leader) if ldr else null, sides[0], "storm")
		else:
			# the assault failed: the besiegers stay only if they still outmatch the walls
			var att := 0.0
			for p: Party in sides[0]:
				if not p.user.get("dead", false):
					att += party_power(p, &"plain", false, true)
			if att < siege_prospect(town) * 0.8:
				for p: Party in sides[0]:
					if not p.user.get("dead", false) and p.state == &"besiege":
						leave_siege(p)
	elif kind == &"raid" and town and not town.is_fief():
		for p: Party in sides[1]:
			if p.user.has("militia_of"):
				town.militia = int(p.healthy() * (0.5 if win == 0 else 1.0))
				sim.remove_party(p, false)
		if win == 0:
			for p: Party in sides[0]:
				if not p.user.get("dead", false) and p.leader >= 0:
					_start_raid(p, town)
	# ---------------------------------------------------------------- victors move on
	for p: Party in sides[win]:
		if p.user.get("dead", false):
			continue
		if p.state == &"engaged":
			_resume(p)
		p.user["calm"] = st.day + (0.25 if sim.is_player_party(p) else 0.12)
	# ---------------------------------------------------------------- tell the tale
	var place: String = town.name if town else sim.name_near(enc.get("pos", Vector2.ZERO))
	var wn := _side_name(sides[win])
	var ln := _side_name(sides[lose])
	var me: Party = sim.player_party()
	var mine: bool = me != null and (me in sides[0] or me in sides[1])
	var big: bool = before[0] + before[1] >= 600
	var txt := ""
	var s_: String = "s" if sides[win].size() <= 1 and not wn.begins_with("you") else ""
	match kind:
		&"siege":
			txt = ("%s storm%s %s" % [wn, s_, place]) if win == 0 else ("%s hold%s %s against %s" % ["The garrison" if wn == "the garrison" else wn, s_, place, ln])
		&"raid":
			txt = ("%s scatter%s the militia of %s" % [wn, s_, place]) if win == 0 else ("The militia of %s drive off %s" % [place, ln])
		_:
			txt = "Battle near %s: %s defeat%s %s" % [place, wn, s_, ln]
	txt += " (%d and %d men fall)." % [maxi(0, before[win] - after[win]), maxi(0, before[lose] - after[lose])]
	var good: bool = mine and me in sides[win]
	sim.say(txt, (&"good" if good else &"bad") if mine else &"war", enc.get("pos", Vector2.ZERO), big or mine)


func _beaten(p: Party, captor: Party, enemy_c: Vector2, rl: bool, kind: StringName, town: Settlement) -> void:
	var st: CampaignState = sim.state
	var rng: RandomNumberGenerator = sim.rng
	p.morale = maxf(0.05, p.morale - 0.2)
	p.user["pw_t"] = -9.0
	if p.user.has("militia_of"):
		return     # handled with the raid
	match p.kind:
		&"villagers", &"caravan":
			var gold := p.gold
			var cargo: Dictionary = p.user.get("cargo", {})
			gold += float(cargo.get(&"gold", 0.0))
			var cl: Lord = sim.L(captor.leader) if captor else null
			if cl:
				cl.gold += gold
				captor.food += float(cargo.get(&"food", 0.0)) * 10.0 / maxf(10.0, float(captor.size()))
			if p.kind == &"caravan":
				st.user.stats.caravans_lost = int(st.user.stats.get("caravans_lost", 0)) + 1
			var v: Settlement = sim.S(int(p.user.get("home", -1)))
			if v and p.kind == &"villagers":
				v.user.erase("vparty")
			sim.remove_party(p)
			return
		&"bandit":
			if p.healthy() < 6:
				sim.remove_party(p)
			else:
				_flee(p, enemy_c)
			return
	var l: Lord = sim.L(p.leader)
	var gone := p.healthy() <= 0
	var me: bool = sim.is_player_party(p)
	var chance := 0.6 if gone else (0.5 if rl else 0.1)
	if me:
		chance = 0.85 if gone else (0.4 if rl else 0.0)
	if l and kind == &"siege" and town and p.state == &"engaged" and p.user.get("resume", {}).get("state", &"") == &"in_settlement":
		chance = maxf(chance, 0.7)      # trapped in a stormed town
	var captured := l != null and captor != null and rng.randf() < chance
	if me:
		if captured or gone:
			capture_player(p, captor)
		else:
			_flee(p, enemy_c)
		return
	if captured:
		sim.brain.capture_lord(l, captor)
	if captured or gone:
		# the survivors scatter; some reach the nearest friendly garrison
		var home: Settlement = sim.nearest_fief(p.pos, func(s: Settlement) -> bool: return s.faction == p.faction and s.siege.is_empty())
		if home:
			for t in p.troops:
				var n := int((int(t.count) - int(t.get("wounded", 0))) * 0.5)
				if n > 0:
					sim.add_troops(home.garrison, t.unit, n)
		if l and not captured:
			l.user["wounded_until"] = st.day + 6.0
		sim.remove_party(p)
		return
	if l and rl:
		l.user["wounded_until"] = st.day + 5.0
	_flee(p, enemy_c)


func _flee(p: Party, from: Vector2) -> void:
	var st: CampaignState = sim.state
	if p.state == &"engaged":
		var r: Dictionary = p.user.get("resume", {})
		p.user.erase("resume")
		if r.get("state", &"") == &"besiege":
			var s: Settlement = sim.S(int(r.get("target", {}).get("id", -1)))
			if s:
				p.state = &"besiege"
				p.target = {"kind": &"settlement", "id": s.id}
				leave_siege(p)
		elif r.get("state", &"") == &"in_settlement":
			var s: Settlement = sim.S(int(r.get("settlement", -1)))
			if s and (s.faction == p.faction or sim.friendly(s.faction, p.faction)):
				p.state = &"in_settlement"
				p.settlement = s.id
				p.pos = s.pos
				p.user["calm"] = st.day + 0.3
				return
		p.state = &"idle"
	var away := p.pos - from
	if away.length() < 0.1:
		away = Vector2.from_angle(sim.rng.randf() * TAU)
	p.pos = sim.land_pos(p.pos + away.normalized() * 4.5)
	var home: Settlement = sim.nearest_fief(p.pos, func(s: Settlement) -> bool:
		return (s.faction == p.faction or sim.friendly(s.faction, p.faction)) and s.siege.is_empty() and p.faction >= 0)
	if home and home.pos.distance_to(p.pos) < 120.0 and (home.pos - p.pos).dot(away) > -0.3 * home.pos.distance_to(p.pos):
		sim.go(p, home.pos, home, &"enter")
	else:
		sim.go(p, sim.land_pos(p.pos + away.normalized() * 20.0), null, &"move")
	p.state = &"retreat" if sim.is_player_party(p) == false else &"idle"
	if sim.is_player_party(p) and not sim.autoplay:
		p.state = &"idle"
		p.target = {}
		p.dest = p.pos
	p.user["calm"] = st.day + 0.5
	p.user["think"] = st.day + 0.5


func _resume(p: Party) -> void:
	var st: CampaignState = sim.state
	var r: Dictionary = p.user.get("resume", {})
	p.user.erase("resume")
	p.state = &"idle"
	p.user["think"] = st.day
	var was: StringName = r.get("state", &"idle")
	var tgt: Dictionary = r.get("target", {})
	match was:
		&"besiege":
			var s: Settlement = sim.S(int(tgt.get("id", -1)))
			if s and not s.siege.is_empty() and p.id in s.siege.get("parties", []):
				p.state = &"besiege"
				p.target = tgt
				return
		&"in_settlement":
			var s: Settlement = sim.S(int(r.get("settlement", -1)))
			if s and (s.faction == p.faction or sim.friendly(s.faction, p.faction)):
				p.state = &"in_settlement"
				p.settlement = s.id
				p.pos = s.pos
				return
		&"follow":
			if sim.P(p.army):
				p.state = &"follow"
				return
		&"raid":
			if p.user.has("raid_end"):
				p.state = &"raid"
				return
		&"move":
			if tgt.get("kind") == &"settlement":
				p.state = &"move"
				p.target = tgt
				p.dest = r.get("dest", p.pos)
				p.user["do"] = r.get("do", &"move")
				return
	if sim.is_player_party(p):
		p.target = {}
		p.dest = p.pos


func _merge(old: Array, new_list: Array) -> Array:
	var xp := {}
	var cnt := {}
	for t in old:
		xp[t.unit] = float(xp.get(t.unit, 0.0)) + float(t.get("xp", 0.0))
		cnt[t.unit] = int(cnt.get(t.unit, 0)) + int(t.count)
	var out := []
	for t in new_list:
		var n := int(t.get("count", 0))
		if n <= 0:
			continue
		var u: StringName = StringName(str(t.unit))
		var per := float(xp.get(u, 0.0)) / maxf(1.0, float(cnt.get(u, 1)))
		var merged := false
		for o in out:
			if o.unit == u:
				o.count = int(o.count) + n
				o.wounded = int(o.wounded) + int(t.get("wounded", 0))
				o.xp = float(o.xp) + per * n
				merged = true
		if not merged:
			out.append({"unit": u, "count": n, "wounded": mini(n, int(t.get("wounded", 0))), "xp": per * n})
	return out


func _healthy(troops: Array) -> int:
	var n := 0
	for t in troops:
		n += int(t.count) - int(t.get("wounded", 0))
	return n


func _weighted(troops: Array) -> float:
	var w := 0.0
	for t in troops:
		w += (int(t.count) - int(t.get("wounded", 0))) * float(sim.unit_tier(t.unit))
	return w


func _main_faction(ps: Array) -> int:
	for p: Party in ps:
		if p.faction >= 0:
			return p.faction
	return -1


func _side_name(ps: Array) -> String:
	if ps.is_empty():
		return "the garrison"
	var p: Party = ps[0]
	var l: Lord = sim.L(p.leader)
	var nm := l.name if l else p.name
	if l and l.is_player:
		nm = "you" if ps.size() == 1 else "you and your allies"
	elif ps.size() > 1:
		nm += " and his allies"
	return nm


## Leave the encounter without fighting.
func retreat(enc: Dictionary) -> void:
	var st: CampaignState = sim.state
	var me: Party = sim.player_party()
	var side := int(enc.get("player_side", -1))
	st.encounter = {}
	if me == null:
		return
	var mine: Array = enc.get("attackers", []) if side == 0 else enc.get("defenders", [])
	var theirs := parties_of(enc.get("defenders", []) if side == 0 else enc.get("attackers", []))
	if enc.get("join", false):
		mine.erase(me.id)
		_resume(me)
		me.user["calm"] = st.day + 0.3
		enc.erase("join")
		enc["player_side"] = -1
		enc["end"] = st.day + 0.04
		st.user.battles.append(enc)
		sim.say("You keep your men out of the fight.", &"info", me.pos)
		return
	var kind: StringName = enc.get("kind", &"field")
	var town: Settlement = sim.S(int(enc.get("settlement", -1)))
	if side == 0:
		# we called off our own attack (or assault): nobody is hurt
		for p in parties_of(enc.get("attackers", [])) + theirs:
			if p.state == &"engaged":
				_resume(p)
			p.user["calm"] = st.day + 0.3
		if kind == &"raid":
			for p in theirs:
				if p.user.has("militia_of") and town:
					town.militia += p.healthy()
					sim.remove_party(p, false)
		sim.say("You call off the attack.", &"info", me.pos)
		return
	if kind == &"siege" and town:
		# we leave the walls to the garrison: the assault goes on without us
		mine.erase(me.id)
		_resume(me)
		var res := auto_resolve(enc)
		apply(enc, res)
		if town.faction != me.faction and me.state == &"in_settlement" and me.settlement == town.id:
			me.state = &"idle"
			me.settlement = -1
			me.pos = sim.land_pos(town.pos + Vector2(5, 3))
		me.user["calm"] = st.day + 0.4
		return
	# we were caught: a rearguard buys the escape if they are faster
	var faster := false
	for p in theirs:
		if p.speed > me.speed + 1.0:
			faster = true
	if faster:
		var lost := 0
		for t in me.troops:
			if Defs.unit(t.unit).has("mount"):
				continue
			var n := int((int(t.count) - int(t.get("wounded", 0))) * 0.1)
			t.count = int(t.count) - n
			lost += n
		me.troops = me.troops.filter(func(t: Dictionary) -> bool: return int(t.count) > 0)
		sim.say("Your rearguard holds them off while you escape: %d men are lost." % lost, &"bad", me.pos)
	else:
		sim.say("You slip away before they can close.", &"info", me.pos)
	var c := Vector2.ZERO
	for p in theirs:
		c += p.pos / maxf(1.0, theirs.size())
		if p.state == &"engaged":
			_resume(p)
		p.user["calm"] = st.day + 0.5
		p.target = {}
		if p.state == &"move":
			p.state = &"idle"
	me.state = &"idle"
	me.user.erase("resume")
	var away := me.pos - c
	if away.length() < 0.1:
		away = Vector2(1, 0)
	me.pos = sim.land_pos(me.pos + away.normalized() * 5.0)
	me.dest = me.pos
	me.target = {}
	me.user["calm"] = st.day + 0.5


# ------------------------------------------------------------------ the player taken
func capture_player(p: Party, captor: Party) -> void:
	var st: CampaignState = sim.state
	var l: Lord = sim.L(p.leader)
	p.user.erase("resume")
	p.troops.clear()
	p.prisoners.clear()
	p.army = -1
	p.target = {}
	p.path = PackedVector2Array()
	if captor == null or captor.leader < 0:
		# robbed by bandits and left for dead
		var take := maxf(0.0, l.gold * 0.3)
		l.gold -= take
		p.state = &"captive"
		p.visible = false
		l.user["release_day"] = st.day + 1.0
		sim.say("Your warband is cut down. Robbed of %d gold, you are left for dead." % int(take), &"bad", p.pos, true)
		return
	sim.brain.capture_lord(l, captor)
	p.state = &"captive"
	p.visible = false
	l.user["release_day"] = st.day + sim.rng.randf_range(2.0, 5.0)


# ------------------------------------------------------------------ sieges
func siege_parties(s: Settlement) -> Array:
	var out := []
	if s == null or s.siege.is_empty():
		return out
	for id in s.siege.get("parties", []):
		var p: Party = sim.P(int(id))
		if p == null or int(p.target.get("id", -1)) != s.id:
			continue
		if p.state == &"besiege" or (p.state == &"engaged" and p.user.get("resume", {}).get("state", &"") == &"besiege"):
			out.append(p)
	return out


func begin_siege(p: Party, s: Settlement) -> void:
	var st: CampaignState = sim.state
	if s.siege.is_empty():
		s.siege = {"parties": [p.id], "day_started": st.day, "engines": {}, "progress": 0.0, "faction": p.faction}
		st.user.stats.sieges = int(st.user.stats.get("sieges", 0)) + 1
		var l: Lord = sim.L(p.leader)
		sim.say("%s lays siege to %s." % [l.name if l else p.name, s.name], &"war", s.pos,
			s.kind == &"city" or sim.is_player_party(p) or s.faction == st.player_faction)
		sim.siege_started.emit(s)
	elif not p.id in s.siege.parties:
		var other: Party = null
		for q in siege_parties(s):
			other = q
			break
		if other and sim.hostile(p, other):
			start([p], siege_parties(s), &"field", -1)
			return
		s.siege.parties.append(p.id)
	p.state = &"besiege"
	p.target = {"kind": &"settlement", "id": s.id}
	p.path = PackedVector2Array()
	var dir := (p.pos - s.pos)
	if dir.length() < 0.5:
		dir = Vector2.from_angle(float(p.id % 8) * TAU / 8.0)
	p.pos = sim.land_pos(s.pos + dir.normalized() * 2.5)
	p.user["think"] = st.day + 0.3
	sim.settlement_changed.emit(s)


func leave_siege(p: Party) -> void:
	var s: Settlement = sim.S(int(p.target.get("id", -1)))
	if p.state == &"besiege":
		p.state = &"idle"
	if s == null or s.siege.is_empty():
		return
	s.siege.parties.erase(p.id)
	if siege_parties(s).is_empty():
		lift(s)


func lift(s: Settlement) -> void:
	if s.siege.is_empty():
		return
	for id in s.siege.get("parties", []):
		var p: Party = sim.P(int(id))
		if p and p.state == &"besiege" and int(p.target.get("id", -1)) == s.id:
			p.state = &"idle"
			p.user["think"] = sim.state.day
	s.siege = {}
	sim.say("The siege of %s is lifted." % s.name, &"info", s.pos, s.kind == &"city")
	sim.settlement_changed.emit(s)


func assault(s: Settlement) -> void:
	var st: CampaignState = sim.state
	var att := siege_parties(s)
	if att.is_empty():
		return
	var def := []
	for p in st.parties:
		if p.state == &"in_settlement" and p.settlement == s.id and p.faction == s.faction or (p.state == &"in_settlement" and p.settlement == s.id and sim.friendly(p.faction, s.faction)):
			def.append(p)
	st.user.stats.assaults = int(st.user.stats.get("assaults", 0)) + 1
	start(att, def, &"siege", s.id)


func daily() -> void:
	var st: CampaignState = sim.state
	for s in st.settlements:
		if s.is_fief():
			if not s.siege.is_empty():
				_siege_day(s)
			elif s.wall_hp < 1.0:
				s.wall_hp = minf(1.0, s.wall_hp + 0.04 + 0.05 * sim.eco.lvl(s, &"towers"))


func _siege_day(s: Settlement) -> void:
	var st: CampaignState = sim.state
	var ps := siege_parties(s)
	if ps.is_empty():
		lift(s)
		return
	var men := 0
	var ws := 0
	for p: Party in ps:
		men += p.healthy()
		var l: Lord = sim.L(p.leader)
		if l:
			for fid in l.fiefs:
				var f: Settlement = sim.S(fid)
				if f:
					ws = maxi(ws, sim.eco.lvl(f, &"workshop"))
	var eng: Dictionary = s.siege.get("engines", {})
	var total := 0
	for k in eng:
		total += int(eng[k])
	var prog := float(s.siege.get("progress", 0.0)) + minf(men / 450.0, 1.0) * (1.0 + 0.3 * ws)
	while prog >= 1.0 and total < 10:
		prog -= 1.0
		var e: StringName = ENGINE_CYCLE[total % ENGINE_CYCLE.size()]
		eng[e] = int(eng.get(e, 0)) + 1
		total += 1
	s.siege["progress"] = prog
	s.siege["engines"] = eng
	var bomb := int(eng.get(&"Mangonel", 0)) * 0.025 + int(eng.get(&"Trebuchet", 0)) * 0.06
	s.wall_hp = maxf(0.1, s.wall_hp - bomb / (1.0 + 0.35 * s.walls) + 0.01 * sim.eco.lvl(s, &"towers"))
	# starved into surrender
	var hungry := int(s.user.get("hungry", 0))
	if hungry >= 5 and garrison_power(s) < siege_attack(s) * 1.2:
		st.user.stats.starved = int(st.user.stats.get("starved", 0)) + 1
		var ldr: Party = ps[0]
		sim.say("Starving, the garrison of %s opens its gates." % s.name, &"war", s.pos, true)
		capture(s, ldr.faction, sim.L(ldr.leader), ps, "starve")
	sim.settlement_changed.emit(s)


## A fief changes hands: new realm and lord (granted by the ruler), new garrison from the
## captors, culture, prisoners freed, villages follow.
func capture(s: Settlement, fac: int, by: Lord, captors: Array, how: String) -> void:
	var st: CampaignState = sim.state
	if fac < 0 or s.faction == fac or not sim.fhostile(s.faction, fac):
		return
	if not s.user.has("people"):
		s.user["people"] = s.culture
	var old_f := s.faction
	var old_owner: Lord = sim.L(s.owner)
	if old_owner:
		old_owner.fiefs.erase(s.id)
	# defenders still inside are taken
	for p in st.parties.duplicate():
		if p.state == &"in_settlement" and p.settlement == s.id and sim.fhostile(p.faction, fac):
			var l: Lord = sim.L(p.leader)
			var captor: Party = captors[0] if not captors.is_empty() else null
			if sim.is_player_party(p):
				capture_player(p, captor)
			else:
				if l and captor:
					sim.brain.capture_lord(l, captor)
				sim.remove_party(p)
	var grantee: Lord = sim.brain.grant_fief(s, fac, by)
	s.faction = fac
	s.owner = grantee.id if grantee else -1
	if grantee:
		grantee.fiefs.append(s.id)
	var f: CampFaction = sim.F(fac)
	var new_culture: StringName = f.culture if f else s.culture
	if new_culture != s.culture:
		s.buildings[&"temple"] = maxi(0, sim.eco.lvl(s, &"temple") - 1)
		s.recruits.clear()
		s.user.erase("acc")
	s.culture = new_culture
	s.siege = {}
	s.build_queue.clear()
	s.wall_hp = maxf(0.55, s.wall_hp)
	s.loyalty = 0.3 if s.user.get("people", s.culture) == s.culture else 0.15
	s.user["captured_day"] = st.day
	s.prosperity = maxf(0.1, s.prosperity - 0.1)
	s.militia = 0
	s.user.erase("hungry")
	s.stock[&"food"] = float(s.stock.get(&"food", 0.0)) * 0.4
	s.stock[&"gold"] = 0.0
	# the captors leave a garrison
	s.garrison.clear()
	var need := mini(int(sim.eco.garrison_room(s) * 0.6), 90 if s.kind == &"castle" else 170)
	for p: Party in captors:
		if need <= 0 or p.user.get("dead", false) or p.kind != &"lord":
			continue
		for t in p.troops.duplicate():
			if need <= 0:
				break
			if Defs.unit(t.unit).has("mount"):
				continue
			var n := mini(need, int((int(t.count) - int(t.get("wounded", 0))) * 0.4))
			n = sim.take_troops(p.troops, t.unit, n)
			sim.add_troops(s.garrison, t.unit, n)
			need -= n
		if p.state == &"besiege" or p.state == &"engaged":
			p.state = &"idle"
			p.user.erase("resume")
			p.user["think"] = st.day
	if need > 0:
		var cul := s.culture
		sim.add_troops(s.garrison, &"Spearmen" if cul == &"crusader" else &"Ahdath", need)
	for v in sim.eco.villages_of(s):
		v.faction = fac
		v.owner = s.owner
		v.culture = s.culture
		v.recruits.clear()
	# fame
	for p: Party in captors:
		var l: Lord = sim.L(p.leader)
		if l and not p.user.get("dead", false):
			l.renown += 60.0 if s.kind == &"city" else 30.0
	# bookkeeping
	st.user.stats.captures = int(st.user.stats.get("captures", 0)) + 1
	var cb: Dictionary = st.user.stats.get("captures_by", {})
	var fk := String(f.key) if f else "?"
	cb[fk] = int(cb.get(fk, 0)) + 1
	st.user.stats["captures_by"] = cb
	var old: CampFaction = sim.F(old_f)
	st.user.stats.capture_log.append("%s: %s (%s) %s -> %s" % [st.date_text(), s.name, s.kind,
		String(old.key) if old else "?", fk])
	if old:
		var weary: Dictionary = old.user.get("weary", {})
		weary[fac] = float(weary.get(fac, 0.0)) + (2.0 if s.kind == &"city" else 1.0)
		old.user["weary"] = weary
	var verb := "storm" if how == "storm" else "take"
	sim.say("%s: %s %s %s%s." % [s.name, f.name if f else "?", "storms" if verb == "storm" else "takes",
		s.name, (", granted to %s" % grantee.name) if grantee else ""], &"war", s.pos, true)
	sim.fief_captured.emit(s, fac)
	sim.settlement_changed.emit(s)
	sim.brain.check_eliminated(old_f)


# ------------------------------------------------------------------ raids
func begin_raid(p: Party, v: Settlement) -> void:
	var st: CampaignState = sim.state
	if v.raided_until > st.day:
		if sim.is_player_party(p):
			sim.say("%s has already been plundered." % v.name, &"info", v.pos)
		return
	if v.militia >= 8:
		var mu := &"Spearmen" if v.culture == &"crusader" else &"Ahdath"
		var au := &"Archers" if v.culture == &"crusader" else &"Bowmen"
		var m: Party = sim.new_party(&"villagers", v.faction, -1, v.pos + Vector2(0.4, 0.0),
			[{"unit": mu, "count": int(ceil(v.militia * 0.7))}, {"unit": au, "count": int(v.militia * 0.3)}], "Militia of %s" % v.name)
		m.user["militia_of"] = v.id
		m.user["think"] = st.day + 99999.0
		v.militia = 0
		start([p], [m], &"raid", v.id)
		return
	_start_raid(p, v)


func _start_raid(p: Party, v: Settlement) -> void:
	var st: CampaignState = sim.state
	p.user.erase("resume")
	p.state = &"raid"
	p.target = {"kind": &"settlement", "id": v.id}
	p.pos = v.pos + Vector2(0.8, 0.5)
	p.user["raid_end"] = st.day + 0.6
	var raids: Array = st.user.get("raids", [])
	if not p.id in raids:
		raids.append(p.id)
	st.user["raids"] = raids
	var l: Lord = sim.L(p.leader)
	sim.say("%s is plundering %s." % [l.name if l else p.name, v.name], &"war", v.pos,
		v.faction == st.player_faction or sim.is_player_party(p))


func _check_raids() -> void:
	var st: CampaignState = sim.state
	var raids: Array = st.user.get("raids", [])
	if raids.is_empty():
		return
	for id in raids.duplicate():
		var p: Party = sim.P(int(id))
		if p == null or (p.state != &"raid" and p.state != &"engaged"):
			raids.erase(id)
			if p:
				p.user.erase("raid_end")
			continue
		if p.state == &"raid" and st.day >= float(p.user.get("raid_end", 0.0)):
			raids.erase(id)
			_finish_raid(p)


func _finish_raid(p: Party) -> void:
	var st: CampaignState = sim.state
	var v: Settlement = sim.S(int(p.target.get("id", -1)))
	p.user.erase("raid_end")
	p.state = &"idle"
	p.user["think"] = st.day
	if v == null:
		return
	var loot := 100.0 + 260.0 * v.prosperity + float(v.stock.get(&"gold", 0.0))
	var food := float(v.stock.get(&"food", 0.0)) + 40.0
	v.stock = {&"food": 0.0, &"wood": 0.0, &"stone": 0.0, &"gold": 0.0}
	v.raided_until = st.day + 25.0
	v.prosperity = maxf(0.1, v.prosperity - 0.12)
	sim.eco.recompute(v)
	var l: Lord = sim.L(p.leader)
	if l:
		l.gold += loot
		l.renown += 2.0
	p.gold += loot if l == null else 0.0
	p.food += food * 10.0 / maxf(10.0, float(p.size()))
	st.user.stats.raids = int(st.user.stats.get("raids", 0)) + 1
	var owner: CampFaction = sim.F(v.faction)
	if owner and p.faction >= 0:
		var weary: Dictionary = owner.user.get("weary", {})
		weary[p.faction] = float(weary.get(p.faction, 0.0)) + 0.15
		owner.user["weary"] = weary
	sim.say("%s burns %s and carries off %d gold in plunder." % [l.name if l else p.name, v.name, int(loot)],
		&"good" if sim.is_player_party(p) else &"war", v.pos, sim.is_player_party(p) or v.faction == st.player_faction)
	sim.settlement_changed.emit(v)


# ------------------------------------------------------------------ dev tests
## --campaign-test siege|field|raid|join: put the player straight into that kind of encounter.
func dev_test(kind: StringName) -> void:
	var st: CampaignState = sim.state
	var me: Party = sim.player_party()
	if me == null:
		return
	var l: Lord = sim.L(me.leader)
	var cul := l.culture
	match kind:
		&"siege":
			var s: Settlement = sim.nearest_fief(me.pos, func(x: Settlement) -> bool: return x.kind == &"castle" and sim.fhostile(me.faction, x.faction))
			if s == null:
				return
			sim._exit_place(me)
			me.troops = sim.make_troops(World.COMPS[&"royal" if cul == &"crusader" else &"halqa"], 320, 40.0)
			me.food = 15.0
			me.pos = sim.land_pos(s.pos + Vector2(3, 0))
			begin_siege(me, s)
			s.siege["engines"] = {&"BatteringRam": 1, &"SiegeTower": 1, &"Mangonel": 2}
			s.wall_hp = 0.6
			print("CSIM test siege: %s besieges %s (walls %d, garrison %d)" % [me.name, s.name, s.walls, s.troops_total()])
			assault(s)
		&"field":
			var best: Party = null
			for p in st.parties:
				if p.kind == &"lord" and sim.hostile(me, p) and (best == null or p.pos.distance_to(me.pos) < best.pos.distance_to(me.pos)):
					best = p
			if best == null:
				return
			sim._exit_place(me)
			sim._exit_place(best)
			best.pos = sim.land_pos(me.pos + Vector2(3, 2))
			print("CSIM test field: %s attacks %s" % [best.name, me.name])
			start([best], [me], &"field", -1)
		&"raid":
			var v: Settlement = null
			for x in st.settlements:
				if not x.is_fief() and sim.fhostile(me.faction, x.faction) and (v == null or x.pos.distance_to(me.pos) < v.pos.distance_to(me.pos)):
					v = x
			if v == null:
				return
			sim._exit_place(me)
			v.militia = 30
			me.pos = sim.land_pos(v.pos + Vector2(1, 1))
			print("CSIM test raid: %s raids %s" % [me.name, v.name])
			begin_raid(me, v)
		&"join":
			var friend: Party = null
			var foe: Party = null
			for p in st.parties:
				if p.kind != &"lord" or sim.is_player_party(p):
					continue
				if friend == null and p.faction == me.faction:
					friend = p
				elif foe == null and sim.hostile(me, p):
					foe = p
			if friend == null or foe == null:
				return
			sim._exit_place(me)
			sim._exit_place(friend)
			sim._exit_place(foe)
			friend.pos = sim.land_pos(me.pos + Vector2(4, 0))
			foe.pos = friend.pos + Vector2(1, 0)
			print("CSIM test join: %s fights %s beside you" % [friend.name, foe.name])
			start([foe], [friend], &"field", -1)
			me.user.erase("calm")
