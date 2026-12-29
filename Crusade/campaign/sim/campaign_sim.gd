extends CampaignSimApi
## Grand-campaign simulation: Mount & Blade II: Bannerlord x Age of Empires, the Levant from
## 1 May 1187. This script owns time, movement, encounters and the player's orders, and
## delegates to helpers:
##   sim_world.gd    new campaign from campaign/data/world_1187.gd
##   sim_economy.gd  fiefs: production, taxes, wages, construction, recruit pools, upgrades
##   sim_ai.gd       AI lords, armies, caravans, villagers, bandits, diplomacy, ransoms, events
##   sim_battle.gd   battles (AI and the player's), auto-resolve, results, sieges, raids, captures
##   sim_save.gd     save/load the whole CampaignState as JSON
## Contract: campaign/CAMPAIGN.md (the "Sim additions" section lists what this module adds).
## Dev flags: --campaign-test siege|field|raid|join, --campaign-autoplay (the player's lord is
## run by the AI; implied by --campaign-days), --csim-verbose (print every map event),
## --csim-stress N (spawn N extra bandit parties to measure tick cost).

const Rules = preload("res://campaign/data/fief_rules.gd")
const WorldGen = preload("res://campaign/sim/sim_world.gd")
const Eco = preload("res://campaign/sim/sim_economy.gd")
const Brain = preload("res://campaign/sim/sim_ai.gd")
const War = preload("res://campaign/sim/sim_battle.gd")
const Store = preload("res://campaign/sim/sim_save.gd")

signal battle_started(b: Dictionary)          ## an AI battle began (also listed in state.user.battles)
signal siege_started(s: Settlement)
signal fief_captured(s: Settlement, by_faction: int)

const ENGAGE_KM := 1.8          ## parties closer than this fight (plus the distance covered this step)
const JOIN_KM := 7.0            ## free lords this close to a new battle join their side
const OFFER_KM := 9.0           ## the player is offered to join battles this close
const BATTLE_DAYS := 0.12       ## an AI battle lasts ~3 hours on the map (so others can join)
const SPEED_FOOT := 27.0        ## km/day, an infantry warband
const SPEED_HORSE := 38.0       ## km/day, an all-mounted warband
const CLAN_TIERS := [0.0, 50.0, 150.0, 350.0, 700.0, 1200.0, 2000.0]

var rng := RandomNumberGenerator.new()
var eco: Eco
var brain: Brain
var war: War
var autoplay := false
var headless := false
var verbose := false
var _pi := {}                   ## id -> Party (caches; CampaignState lookups are linear)
var _li := {}
var _si := {}
var _pending_test: StringName = &""
var _perf := {"ticks": 0, "usec": 0, "max": 0, "days": 0}


func _init() -> void:
	eco = Eco.new(self)
	brain = Brain.new(self)
	war = War.new(self)


# ------------------------------------------------------------------ lifecycle
## opts: {faction: &"jerusalem"|&"tripoli"|&"antioch"|&"ayyubids", player_name, seed,
## difficulty 0..3, army_scale, start: &"lord" (default, one castle) | &"ruler"}.
func new_campaign(opts: Dictionary) -> CampaignState:
	var s := WorldGen.build(self, opts)
	return s


func start(s: CampaignState) -> void:
	state = s
	_day_i = int(s.day)
	_dq.clear()
	reindex()
	var rs := str(s.user.get("rng_state", ""))
	if rs != "":
		rng.seed = int(str(s.user.get("rng_seed", "0")))
		rng.state = int(rs)
	else:
		rng.seed = hash(s.seed * 7919 + 17)
	headless = Game.args.has("campaign-days")
	autoplay = headless or Game.args.has("campaign-autoplay")
	_cbench = Game.args.has("cbench")
	if Game.args.has("campaign-speed"):
		speed = float(Game.arg("campaign-speed", "1"))
		_cb_speed = speed
	verbose = Game.args.has("csim-verbose")
	if not s.user.has("stats"):
		s.user["stats"] = WorldGen.new_stats()
	if not s.user.has("battles"):
		s.user["battles"] = []
	for p in s.parties:
		p.speed = party_speed(p)
	var test := Game.arg("campaign-test", "")
	if test != "" and not s.user.get("test_done", false):
		s.user["test_done"] = true
		_pending_test = StringName(test)   # staged on the first tick, once the root listens
	if Game.args.has("csim-stress") and not s.user.get("stress_done", false):
		s.user["stress_done"] = true
		brain.stress(int(Game.arg("csim-stress", "60")))
	if Game.args.has("csim-units"):
		for u: StringName in Rules.TROOPS:
			var t: Dictionary = Rules.TROOPS[u]
			print("CSIM unit %-13s tier %d gold %3d power %5.1f power/gold %.2f upkeep %.2f" % [
				u, int(t.tier), int(t.gold), war.unit_power(u), war.unit_power(u) / float(t.gold), eco.upkeep_of([{"unit": u, "count": 1}])])
	if headless:
		print("CSIM start day=%.1f factions=%d fiefs=%d villages=%d lords=%d parties=%d player=%s (%s) autoplay=%s" % [
			s.day, s.factions.size(), _count_kind(true), _count_kind(false), s.lords.size(), s.parties.size(),
			s.player().name if s.player() else "-", s.faction(s.player_faction).name if s.faction(s.player_faction) else "-",
			str(autoplay)])


## --campaign-test api: exercise the player-facing calls once and print what they did.
func _api_test() -> void:
	var me := player_party()
	var l := L(state.player_lord)
	var home := S(me.settlement) if me.state == &"in_settlement" else nearest_fief(me.pos, func(x: Settlement) -> bool: return x.faction == me.faction)
	me.food = 2.0
	var g0 := l.gold
	var got := buy_food(me, home, 5.0)
	print("CSIM api buy_food own fief: %.2f days, gold %.0f -> %.0f, food %.2f" % [got, g0, l.gold, me.food])
	var town: Settlement = nearest_fief(me.pos, func(x: Settlement) -> bool: return x.faction == me.faction and x.owner != l.id and x.kind == &"city")
	_exit_place(me)
	me.pos = town.pos + Vector2(1.0, 0.0)
	g0 = l.gold
	got = buy_food(me, town, 4.0)
	print("CSIM api buy_food at %s: %.2f days, gold %.0f -> %.0f" % [town.name, got, g0, l.gold])
	add_troops(me.prisoners, &"Ahdath" if me.faction != 3 else &"Spearmen", 12)
	g0 = l.gold
	var rg := ransom_prisoners(me, town)
	print("CSIM api ransom_prisoners: %.0f gold (%.0f -> %.0f), left %d" % [rg, g0, l.gold, count_men(me.prisoners)])
	var n0 := me.size()
	var u: StringName = me.troops[0].unit
	var d := dismiss(me, u, 3)
	print("CSIM api dismiss %s: %d (men %d -> %d)" % [u, d, n0, me.size()])
	var friend: Party = null
	for q in state.parties:
		if q != me and q.kind == &"lord" and q.faction == me.faction and q.state != &"in_settlement":
			friend = q
			break
	if friend:
		follow(me, friend)
		for i in 24:
			tick(1.0 / 48.0)
			if not state.encounter.is_empty():
				break
		print("CSIM api follow %s: state %s, distance %.2f km, target %s" % [friend.name, me.state, me.pos.distance_to(friend.pos), str(me.target)])


func _count_kind(fief: bool) -> int:
	var n := 0
	for st in state.settlements:
		if st.is_fief() == fief:
			n += 1
	return n


func _exit_tree() -> void:
	if state and Game.args.has("csim-save") and not state.user.get("battle_pending", false):
		var ok := save(Game.arg("csim-save", "csim_test"))
		print("CSIM saved %s day=%.2f ok=%s" % [Game.arg("csim-save", "csim_test"), state.day, str(ok)])
	if headless and state and not state.user.get("battle_pending", false):
		brain.report(true)
		if _perf.ticks > 0:
			print("CSIM perf ticks=%d avg=%.3f ms max=%.2f ms parties=%d over16ms=%d over50ms=%d daily_avg=%.2f ms worst: %s" % [_perf.ticks,
				float(_perf.usec) / _perf.ticks / 1000.0, float(_perf.max) / 1000.0, state.parties.size(),
				int(_perf.get("over16", 0)), int(_perf.get("over50", 0)),
				float(_perf.get("daily_us", 0)) / maxf(1.0, float(_perf.days if _perf.days > 0 else _day_i)) / 1000.0,
				str(_perf.get("worst", "-"))])
			var nd := maxf(1.0, float(_day_i))
			print("CSIM perf daily: economy %.2f ms, sieges %.2f ms, ai %.2f ms" % [
				float(_perf.get("eco_us", 0)) / nd / 1000.0, float(_perf.get("war_us", 0)) / nd / 1000.0, float(_perf.get("ai_us", 0)) / nd / 1000.0])


# ------------------------------------------------------------------ lookups
func reindex() -> void:
	_pi.clear()
	_li.clear()
	_si.clear()
	for p in state.parties:
		_pi[p.id] = p
	for l in state.lords:
		_li[l.id] = l
	for s in state.settlements:
		_si[s.id] = s


func P(id: int) -> Party:
	return _pi.get(id)


func L(id: int) -> Lord:
	return _li.get(id)


func S(id: int) -> Settlement:
	return _si.get(id)


func F(id: int) -> CampFaction:
	if id < 0 or id >= state.factions.size():
		return state.faction(id)
	var f := state.factions[id]
	return f if f.id == id else state.faction(id)


func add_party(p: Party) -> void:
	state.parties.append(p)
	_pi[p.id] = p
	p.speed = party_speed(p)


func add_lord(l: Lord) -> void:
	state.lords.append(l)
	_li[l.id] = l


## Remove a party from the map (destroyed, disbanded, delivered). Frees its captives.
func remove_party(p: Party, destroyed := true) -> void:
	if p.user.get("dead", false):
		return
	if is_player_party(p):
		return     # the player's warband is never removed (see war.capture_player)
	p.user["dead"] = true
	state.parties.erase(p)
	_pi.erase(p.id)
	for lid in p.user.get("lords", []):
		var cl := L(int(lid))
		if cl and cl.captive_of == p.id:
			brain.release_lord(cl, "%s escapes captivity as his captors scatter." % cl.name)
	var l := L(p.leader)
	if l and l.party == p.id:
		l.party = -1
		if not l.is_player and l.captive_of < 0:
			l.user["respawn"] = state.day + rng.randf_range(3.0, 7.0)
	if p.state == &"besiege":
		war.leave_siege(p)
	for q in state.parties:
		if q.army == p.id:
			q.army = -1
			if q.state == &"follow":
				q.state = &"idle"
		if q.target.get("kind") == &"party" and int(q.target.get("id", -1)) == p.id:
			q.target = {}
			if q.state == &"move":
				q.state = &"idle"
			q.user["think"] = state.day
	if destroyed:
		party_destroyed.emit(p)


func is_player_party(p: Party) -> bool:
	return p != null and p.leader >= 0 and p.leader == state.player_lord


func player_party() -> Party:
	var l := L(state.player_lord)
	return P(l.party) if l else null


# ------------------------------------------------------------------ relations
func fhostile(a: int, b: int) -> bool:
	if a == b:
		return false
	if a < 0 or b < 0:
		return true      # bandits fight everyone (two bandit bands do not: same id -1)
	var f := F(a)
	return f != null and f.is_enemy(b)


func hostile(a: Party, b: Party) -> bool:
	if a == null or b == null or a == b:
		return false
	if a.faction < 0 and b.faction < 0:
		return false
	return fhostile(a.faction, b.faction)


func friendly(a: int, b: int) -> bool:
	## Same realm or allied realms (crusader states). Used for entering fiefs and helping.
	if a == b:
		return a >= 0
	if a < 0 or b < 0:
		return false
	var f := F(a)
	return f != null and int(b) in f.user.get("allies", [])


func calm(p: Party) -> bool:
	return state.day < float(p.user.get("calm", -1.0))


# ------------------------------------------------------------------ helpers for parties
func new_party(kind: StringName, faction: int, leader: int, pos: Vector2, troops: Array, nm: String) -> Party:
	var p := Party.new()
	p.id = state.next_id()
	p.kind = kind
	p.faction = faction
	p.leader = leader
	p.name = nm
	p.pos = pos
	p.dest = pos
	p.food = 10.0
	p.morale = 0.7
	for t in troops:
		if int(t.count) > 0:
			p.troops.append({"unit": t.unit, "count": int(t.count), "wounded": int(t.get("wounded", 0)), "xp": float(t.get("xp", 0.0))})
	p.user["think"] = state.day + rng.randf_range(0.0, 0.2)
	add_party(p)
	var l := L(leader)
	if l:
		l.party = p.id
	return p


## Troops from a composition template: [{unit, count, wounded, xp}]
func make_troops(comp: Dictionary, men: int, xp_per_man := 0.0) -> Array:
	var out := []
	var left := men
	var keys := comp.keys()
	for i in keys.size():
		var u: StringName = keys[i]
		var n := left if i == keys.size() - 1 else int(round(men * float(comp[u])))
		n = clampi(n, 0, left)
		left -= n
		if n > 0:
			out.append({"unit": u, "count": n, "wounded": 0, "xp": xp_per_man * n})
	return out


func add_troops(list: Array, unit: StringName, count: int, wounded := 0, xp := 0.0) -> void:
	if count <= 0:
		return
	for t in list:
		if t.unit == unit:
			t.count = int(t.count) + count
			t.wounded = int(t.get("wounded", 0)) + wounded
			t.xp = float(t.get("xp", 0.0)) + xp
			return
	list.append({"unit": unit, "count": count, "wounded": wounded, "xp": xp})


## Remove up to `count` men of `unit` (healthy first); returns how many were removed.
func take_troops(list: Array, unit: StringName, count: int) -> int:
	for t in list:
		if t.unit == unit:
			var n := mini(count, int(t.count))
			var frac := float(n) / maxf(1.0, float(t.count))
			var healthy := int(t.count) - int(t.get("wounded", 0))
			var w_taken := maxi(0, n - healthy)
			t.xp = float(t.get("xp", 0.0)) * (1.0 - frac)
			t.count = int(t.count) - n
			t.wounded = maxi(0, int(t.get("wounded", 0)) - w_taken)
			if int(t.count) <= 0:
				list.erase(t)
			return n
	return 0


func count_men(list: Array) -> int:
	var n := 0
	for t in list:
		n += int(t.count)
	return n


func mounted_share(p: Party) -> float:
	var n := 0
	var m := 0
	for t in p.troops:
		n += int(t.count)
		if Defs.unit(t.unit).has("mount"):
			m += int(t.count)
	return float(m) / maxf(1.0, float(n))


## Travel speed in km/day before terrain (roads/hills/marsh come from map.speed_factor).
func party_speed(p: Party) -> float:
	var v := SPEED_FOOT
	match p.kind:
		&"caravan":
			v = 24.0
		&"villagers":
			v = 19.0
		_:
			var n := p.size()
			if n <= 0:
				return SPEED_FOOT
			v = lerpf(SPEED_FOOT, SPEED_HORSE, pow(mounted_share(p), 1.4))
			v *= 1.0 - 0.25 * float(n - p.healthy()) / float(n)
			v *= 1.0 - clampf((n - 120) / 1600.0, 0.0, 0.15)
			if p.kind == &"lord" and p.food <= 0.0:
				v *= 0.8
	return v


func party_limit(l: Lord) -> int:
	## Bannerlord-style: clan tier from renown, fiefs and rulership raise the warband limit.
	if l == null:
		return 0
	var n := 60 + 40 * clan_tier(l)
	for sid in l.fiefs:
		var s := S(sid)
		if s:
			n += 60 if s.kind == &"city" else 20
	var f := F(l.faction)
	if f and f.ruler == l.id:
		n += 200
	if f and not l.is_player:
		n = int(n * float(f.user.get("levy", 1.0)))
	return n


func clan_tier(l: Lord) -> int:
	var t := 0
	for i in CLAN_TIERS.size():
		if l.renown >= CLAN_TIERS[i]:
			t = i
	return t


func unit_tier(u: StringName) -> int:
	return int(Rules.TROOPS.get(u, {}).get("tier", 1))


func say(text: String, kind: StringName, pos := Vector2.ZERO, important := false) -> void:
	state.log.append({"day": state.day, "text": text, "kind": kind, "pos": pos})
	if state.log.size() > 400:
		state.log = state.log.slice(state.log.size() - 300)
	message.emit(text, kind, pos)
	if verbose or (headless and important):
		print("CSIM [%s] %s" % [state.date_text(), text])


func nearest_fief(pos: Vector2, pred: Callable) -> Settlement:
	var best: Settlement = null
	var bd := INF
	for s in state.settlements:
		if s.is_fief() and pred.call(s):
			var d := s.pos.distance_squared_to(pos)
			if d < bd:
				bd = d
				best = s
	return best


func name_near(pos: Vector2) -> String:
	var best: Settlement = null
	var bd := INF
	for s in state.settlements:
		var d := s.pos.distance_squared_to(pos)
		if d < bd:
			bd = d
			best = s
	return best.name if best else "the Holy Land"


func land_pos(p: Vector2) -> Vector2:
	## Nearest passable point (spiral search), for spawns and positions off the coast.
	if map == null or map.speed_factor(p) > 0.0:
		return p
	for r in [2.0, 4.0, 7.0, 11.0, 16.0, 24.0, 35.0, 50.0]:
		for k in 12:
			var q: Vector2 = p + Vector2.from_angle(TAU * k / 12.0) * r
			if map.speed_factor(q) > 0.0:
				return q
	return p


# ------------------------------------------------------------------ time
func _process(delta: float) -> void:
	if _cbench:
		_bench_frame(delta)
		if _cb_speed > 0.0 and speed <= 0.0:
			speed = _cb_speed   # dev: keep running through the UI's pauses
	if state == null or speed <= 0.0 or not state.encounter.is_empty() or state.user.get("battle_pending", false):
		return
	tick(minf(delta, 0.1) / DAY_SECONDS * speed)


# dev: --cbench (frame times on the live map) and --campaign-speed F (start at that speed)
var _cbench := false
var _cb := PackedFloat32Array()
var _cb_t := 0.0
var _cb_tick_max := 0
var _cb_speed := 0.0


func _bench_frame(delta: float) -> void:
	_cb.append(delta * 1000.0)
	_cb_t += delta
	if _cb_t < 5.0:
		return
	var n := _cb.size()
	var sum := 0.0
	var over := 0
	var mx := 0.0
	for v in _cb:
		sum += v
		mx = maxf(mx, v)
		if v > 16.7:
			over += 1
	print("CBENCH day=%.2f speed=%.0f frames=%d avg=%.2f ms max=%.1f ms over16=%d tick_max=%.2f ms (%s)" % [
		state.day if state else 0.0, speed, n, sum / maxf(1.0, n), mx, over, _cb_tick_max / 1000.0, str(_perf.get("worst", "-"))])
	_cb.clear()
	_cb_t = 0.0
	_cb_tick_max = 0
	_perf.max = 0


func tick(days: float) -> void:
	if state == null or days <= 0.0 or not state.encounter.is_empty():
		return
	if _pending_test != &"":
		var t := _pending_test
		_pending_test = &""
		if t == &"api":
			_api_test()
		else:
			war.dev_test(t)
		return
	var t0 := Time.get_ticks_usec()
	state.day += days
	var plist := state.parties.duplicate()
	for p: Party in plist:
		if not p.user.get("dead", false):
			_move(p, days)
	var t1 := Time.get_ticks_usec()
	for p: Party in plist:
		if p.user.get("dead", false) or not state.encounter.is_empty():
			continue
		if state.day >= float(p.user.get("think", 0.0)) and (autoplay or not is_player_party(p)):
			var tt := Time.get_ticks_usec()
			var st0 := p.state
			brain.think(p)
			tt = Time.get_ticks_usec() - tt
			if tt > 30000 and headless:
				print("CSIM slow think %.1f ms: %s (%s) %s -> %s goal=%s" % [tt / 1000.0, p.name, p.kind, st0, p.state, str(p.user.get("goal"))])
	var t2 := Time.get_ticks_usec()
	if state.encounter.is_empty():
		_contacts(days)
	if state.encounter.is_empty():
		war.tick_battles()
	var t3 := Time.get_ticks_usec()
	if int(state.day) != _day_i and state.encounter.is_empty():
		_day_i = int(state.day)
		_daily()
	if not _dq.is_empty():
		# headless runs the whole day step at once (same results as before slicing)
		_run_daily(-1 if headless else DAY_BUDGET_US)
	var t4 := Time.get_ticks_usec()
	var us := t4 - t0
	_perf.ticks += 1
	_perf.usec += us
	_perf.daily_us = int(_perf.get("daily_us", 0)) + (t4 - t3)
	if us > 16000:
		_perf.over16 = int(_perf.get("over16", 0)) + 1
	if us > 50000:
		_perf.over50 = int(_perf.get("over50", 0)) + 1
	_cb_tick_max = maxi(_cb_tick_max, us)
	if us > int(_perf.max):
		_perf.max = us
		_perf.worst = "move %.1f think %.1f contacts %.1f daily %.1f ms (day %.2f)" % [
			(t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (t3 - t2) / 1000.0, (t4 - t3) / 1000.0, state.day]


## The day step is queued as slices ([perf key, Callable -> bool done]) and run within
## DAY_BUDGET_US per frame, so the day boundary (about 20 ms of economy, sieges and AI) never
## lands in a single frame. Order and results are those of one pass; a new day, a save or
## an encounter finishes the pending slices first.
const DAY_BUDGET_US := 3000
var _dq: Array = []


func _daily() -> void:
	if not _dq.is_empty():
		_run_daily(-1)
	for c: Callable in eco.daily_steps():
		_dq.append(["eco_us", c])
	_dq.append(["war_us", func() -> bool:
		war.daily()
		return true])
	_dq.append(["ai_us", func() -> bool:
		brain.daily()
		return true])
	_dq.append(["ai_us", _daily_end.bind(_day_i)])


func _run_daily(budget_us: int) -> void:
	var t0 := Time.get_ticks_usec()
	while not _dq.is_empty():
		var e: Array = _dq[0]
		var ts := Time.get_ticks_usec()
		var done: bool = (e[1] as Callable).call()
		var te := Time.get_ticks_usec()
		_perf[e[0]] = int(_perf.get(e[0], 0)) + te - ts
		if done:
			_dq.pop_front()
		if budget_us >= 0 and te - t0 >= budget_us and state.encounter.is_empty():
			break


func _daily_end(day: int) -> bool:
	_check_stuck()
	state.user["rng_state"] = str(rng.state)
	state.user["rng_seed"] = str(rng.seed)
	if headless and day > 0 and day % 30 == 0:
		brain.report(false)
	day_passed.emit(day)
	return true


func _check_stuck() -> void:
	## A party ordered to move that made no headway for a day gets a fresh route or order.
	for p in state.parties:
		if p.state != &"move" and p.state != &"retreat" and p.state != &"follow":
			p.user.erase("stuck_at")
			continue
		var last: Vector2 = p.user.get("stuck_at", Vector2.INF)
		p.user["stuck_at"] = p.pos
		if p.target.get("kind") == &"party" or p.state == &"follow":
			continue
		if last != Vector2.INF and last.distance_to(p.pos) < 0.5 and p.pos.distance_to(p.dest) > 2.0:
			state.user.stats.stuck = int(state.user.stats.get("stuck", 0)) + 1
			if Game.args.has("csim-stuck"):
				print("CSIM stuck %s kind=%s state=%s pos=%s dest=%s far=%.1f path=%d/%d terr=%s dterr=%s do=%s" % [p.name, p.kind,
					p.state, p.pos, p.dest, p.pos.distance_to(p.dest), p.path_i, p.path.size(),
					map.terrain_at(p.pos) if map else &"?", map.terrain_at(p.dest) if map else &"?", p.user.get("do", "")])
			p.pos = land_pos(p.pos)
			p.path = PackedVector2Array()
			p.user["repath"] = -1.0
			if not is_player_party(p) or autoplay:
				p.state = &"idle"
				p.target = {}
				p.user["think"] = state.day


# ------------------------------------------------------------------ movement
func _move(p: Party, d: float) -> void:
	if p.kind == &"lord" and p.state != &"in_settlement" and p.state != &"captive":
		p.food -= d
	if p.state != &"move" and p.state != &"follow" and p.state != &"retreat":
		return
	var goal := p.dest
	var tp: Party = null
	if p.state == &"follow":
		var lp := P(p.army)
		if lp == null or lp == p or lp.user.get("dead", false):
			p.army = -1
			p.state = &"idle"
			p.user["think"] = state.day
			return
		var off := Vector2.from_angle(float(p.id % 12) * TAU / 12.0) * (1.2 + float(p.id % 3) * 0.6)
		goal = lp.pos + off
	elif p.target.get("kind") == &"party":
		tp = P(int(p.target.get("id", -1)))
		if tp == null or tp.state == &"in_settlement" or tp.state == &"captive" or tp.user.get("dead", false):
			if p.target.get("follow", false) and is_player_party(p) and tp != null and tp.state == &"in_settlement":
				say("%s rides into %s." % [tp.name, S(tp.settlement).name if S(tp.settlement) else "a town"], &"info", tp.pos)
			p.target = {}
			p.state = &"idle"
			p.user["think"] = state.day
			return
		goal = tp.pos
		if p.target.get("follow", false):
			var keep := 3.0 if hostile(p, tp) else 1.5
			var away := p.pos - tp.pos
			if away.length() <= keep + 0.3:
				return
			goal = tp.pos + away.normalized() * keep
	var sf := _terrain_factor(p)
	var v := p.speed
	if p.army == p.id:
		v = minf(v, float(p.user.get("army_speed", v)))
	var step := v * sf * d
	if p.state == &"follow" and p.pos.distance_to(goal) < 0.6:
		return
	if _steer(p, goal, step, tp != null):
		if p.state == &"follow" or tp != null:
			return
		_arrive(p)


func _terrain_factor(p: Party) -> float:
	var last: Vector2 = p.user.get("sfp", Vector2.INF)
	if last == Vector2.INF or last.distance_squared_to(p.pos) > 9.0:
		p.user["sfp"] = p.pos
		var sf := 1.0
		var ter: StringName = &"plain"
		if map:
			sf = map.speed_factor(p.pos)
			ter = map.terrain_at(p.pos)
		if sf <= 0.0:
			sf = 0.35     # never freeze on an impassable cell: walk out of it
		if ter == &"marsh" and p.speed > SPEED_FOOT:
			sf *= SPEED_FOOT / p.speed    # horses and camels lose their pace in the reeds
		p.user["sf"] = sf
		p.user["ter"] = ter
	return float(p.user.get("sf", 1.0))


func _steer(p: Party, goal: Vector2, step: float, chase: bool) -> bool:
	var far := p.pos.distance_to(goal)
	if far <= step:
		p.pos = goal
		p.path = PackedVector2Array()
		return true
	if (far < 10.0 or (chase and far < 25.0)) and _clear(p, goal):
		var nxt := p.pos + (goal - p.pos) / far * step
		if map == null or map.speed_factor(nxt) > 0.0:
			p.pos = nxt
			p.path = PackedVector2Array()
			return false
	var n := p.path.size()
	var stale := n < 2 or p.path_i >= n or p.path[n - 1].distance_to(goal) > maxf(3.0, far * 0.15)
	if stale and (state.day >= float(p.user.get("repath", -1.0)) or n < 2 or p.path_i >= n):
		p.path = map.find_path(p.pos, goal) if map else PackedVector2Array([p.pos, goal])
		n = p.path.size()
		p.path_i = 1 if n > 0 and p.path[0].distance_to(p.pos) < 0.5 else 0
		p.user["repath"] = state.day + 0.25
	if n < 2 or p.path_i >= n:
		if _clear(p, goal):
			p.pos += (goal - p.pos) / far * step
			return false
		# the route ended short of a goal inside marsh or water (find_path snaps the goal to the
		# nearest open cell): close enough counts as arrived; otherwise ask for a fresh route
		if n >= 2 and far < 8.0:
			return true
		p.user["repath"] = -1.0
		return false
	var rem := step
	while rem > 0.0 and p.path_i < n:
		var wp := p.path[p.path_i]
		var dd := p.pos.distance_to(wp)
		if dd <= rem:
			p.pos = wp
			rem -= dd
			p.path_i += 1
		else:
			p.pos += (wp - p.pos) / dd * rem
			rem = 0.0
	if p.pos.distance_to(goal) <= 0.5:
		p.pos = goal
		return true
	return false


func _clear(p: Party, goal: Vector2) -> bool:
	## Straight line to the goal crosses no sea, lake or marsh (cached ~1 campaign hour).
	if map == null or not map.has_method("line_clear"):
		return true
	var key := Vector4(p.pos.x, p.pos.y, goal.x, goal.y)
	var c: Array = p.user.get("lc", [])
	if c.size() == 3 and state.day - float(c[0]) < 0.04 and (c[1] as Vector4).distance_to(key) < 1.0:
		return bool(c[2])
	var ok: bool = map.line_clear(p.pos, goal)
	p.user["lc"] = [state.day, key, ok]
	return ok


## Send a party somewhere. intent: &"move" &"enter" &"besiege" &"raid" &"deliver" &"patrol" ...
func go(p: Party, pos: Vector2, s: Settlement = null, intent: StringName = &"move") -> void:
	if p.state == &"in_settlement" or p.state == &"besiege" or p.state == &"raid":
		_exit_place(p)
	p.target = {"kind": &"settlement", "id": s.id} if s else {}
	p.dest = s.pos if s else pos
	p.user["do"] = intent
	p.path = PackedVector2Array()
	p.path_i = 0
	p.state = &"move"


func chase(p: Party, t: Party) -> void:
	if p.state == &"in_settlement" or p.state == &"besiege" or p.state == &"raid":
		_exit_place(p)
	p.target = {"kind": &"party", "id": t.id}
	p.dest = t.pos
	p.user["do"] = &"engage"
	p.path = PackedVector2Array()
	p.path_i = 0
	p.state = &"move"


func _exit_place(p: Party) -> void:
	if p.state == &"in_settlement":
		var s := S(p.settlement)
		p.settlement = -1
		if s:
			p.pos = s.pos + Vector2.from_angle(rng.randf() * TAU) * 0.8
	elif p.state == &"besiege":
		war.leave_siege(p)
	elif p.state == &"raid":
		p.user.erase("raid_end")
	p.state = &"idle"


func _arrive(p: Party) -> void:
	var intent: StringName = p.user.get("do", &"move")
	var s := S(int(p.target.get("id", -1))) if p.target.get("kind") == &"settlement" else null
	p.state = &"idle"
	p.path = PackedVector2Array()
	p.user["think"] = state.day
	if s == null:
		p.target = {}
		return
	match intent:
		&"deliver":
			eco.deliver(p, s)
		&"besiege":
			if s.is_fief() and fhostile(p.faction, s.faction):
				war.begin_siege(p, s)
			elif s.is_fief() and not fhostile(p.faction, s.faction) and (friendly(p.faction, s.faction) or s.faction == p.faction):
				enter_settlement(p, s)
		&"raid":
			if not s.is_fief() and fhostile(p.faction, s.faction):
				war.begin_raid(p, s)
		_:
			if s.is_fief() and (s.faction == p.faction or friendly(p.faction, s.faction) or not fhostile(p.faction, s.faction)) and s.siege.is_empty():
				enter_settlement(p, s)
			elif s.is_fief() and not s.siege.is_empty() and (s.faction == p.faction or friendly(p.faction, s.faction)):
				# break into a besieged friendly fief only by fighting the besiegers
				var b := P(int(s.siege.get("parties", [-1])[0])) if not s.siege.get("parties", []).is_empty() else null
				if b and hostile(p, b) and is_player_party(p) == false:
					chase(p, b)
			elif is_player_party(p) and s.is_fief():
				say("The gates of %s are shut against you." % s.name, &"info", s.pos)


func enter_settlement(p: Party, s: Settlement) -> void:
	p.state = &"in_settlement"
	p.settlement = s.id
	p.pos = s.pos
	p.target = {"kind": &"settlement", "id": s.id}
	p.path = PackedVector2Array()
	eco.on_enter(p, s)


func _contacts(d: float) -> void:
	for p: Party in state.parties.duplicate():
		if p.user.get("dead", false) or p.target.get("kind") != &"party" or p.target.get("follow", false):
			continue
		if p.state != &"move" or calm(p):
			continue
		var tp := P(int(p.target.get("id", -1)))
		if tp == null or not hostile(p, tp) or calm(tp):
			continue
		var r := ENGAGE_KM + (p.speed + tp.speed) * d * 0.6
		if p.pos.distance_to(tp.pos) > r:
			continue
		match tp.state:
			&"engaged":
				war.join_battle(p, tp)
			&"in_settlement", &"captive":
				p.target = {}
				p.state = &"idle"
			&"besiege":
				var sv := S(int(tp.target.get("id", -1)))
				var defs: Array = war.siege_parties(sv) if sv else [tp]
				start_battle([p], defs, &"field", -1)
			_:
				start_battle([p], [tp], &"field", -1)
		if not state.encounter.is_empty():
			return
	var me := player_party()
	if me and not calm(me) and me.state != &"engaged" and me.state != &"captive" and me.state != &"in_settlement":
		for b in state.user.get("battles", []):
			if me.pos.distance_to(b.pos) < OFFER_KM:
				if war.offer_join(me, b):
					return


## Begin a battle. att/def: Arrays of Party. Battles with the player become state.encounter
## (time pauses, the UI answers); the others run ~3 hours on the map and auto-resolve.
func start_battle(att: Array, def: Array, kind: StringName, sid := -1) -> void:
	war.start(att, def, kind, sid)


# ------------------------------------------------------------------ player orders
func move_to(p: Party, pos: Vector2) -> void:
	if p.army >= 0 and p.army != p.id:
		leave_army(p)
	go(p, pos, null, &"move")


func engage(p: Party, target: Party) -> void:
	if target == null or target == p:
		return
	if p.army >= 0 and p.army != p.id:
		leave_army(p)
	chase(p, target)


func enter(p: Party, s: Settlement) -> void:
	if s == null:
		return
	if p.army >= 0 and p.army != p.id:
		leave_army(p)
	if p.state == &"in_settlement" and p.settlement == s.id:
		return
	if p.pos.distance_to(s.pos) < 1.0 and p.state != &"besiege":
		p.target = {"kind": &"settlement", "id": s.id}
		p.user["do"] = &"enter"
		_arrive(p)
		return
	go(p, s.pos, s, &"enter")


## Ride to a hostile fief and lay siege; calling it again on the fief you besiege orders the assault.
func besiege(p: Party, s: Settlement) -> void:
	if s == null:
		return
	if p.state == &"besiege" and int(p.target.get("id", -1)) == s.id:
		assault(p, s)
		return
	if not fhostile(p.faction, s.faction):
		say("You are not at war with the lord of %s." % s.name, &"info", s.pos)
		return
	go(p, s.pos, s, &"besiege")


## Storm a fief the party is besieging (encounter kind &"siege").
func assault(p: Party, s: Settlement) -> bool:
	if s == null or p.state != &"besiege" or int(p.target.get("id", -1)) != s.id:
		return false
	war.assault(s)
	return true


func raid(p: Party, s: Settlement) -> void:
	if s == null or s.is_fief():
		besiege(p, s)
		return
	if not fhostile(p.faction, s.faction):
		say("%s is not an enemy village." % s.name, &"info", s.pos)
		return
	go(p, s.pos, s, &"raid")


func leave(p: Party) -> void:
	if p.army >= 0 and p.army != p.id:
		leave_army(p)
	_exit_place(p)
	p.target = {}
	p.dest = p.pos


## Follow an army leader of the same realm (the player answering a marshal's summons).
func join_army(p: Party, leader: Party) -> bool:
	if leader == null or leader == p or leader.faction != p.faction:
		return false
	if p.state == &"in_settlement" or p.state == &"besiege":
		_exit_place(p)
	p.army = leader.id
	p.state = &"follow"
	p.target = {}
	if leader.army != leader.id:
		leader.army = leader.id
	say("%s joins the army of %s." % [p.name, leader.name], &"info", p.pos)
	return true


## Shadow another party outside an army: keep 1.5 km behind a friend, 3 km behind a foe (no
## battle unless it turns on you). Ends when the target enters a settlement or vanishes.
func follow(p: Party, target: Party) -> void:
	if target == null or target == p:
		return
	if p.army >= 0 and p.army != p.id:
		leave_army(p)
	if p.state == &"in_settlement" or p.state == &"besiege" or p.state == &"raid":
		_exit_place(p)
	p.target = {"kind": &"party", "id": target.id, "follow": true}
	p.dest = target.pos
	p.user["do"] = &"follow"
	p.path = PackedVector2Array()
	p.path_i = 0
	p.state = &"move"


## Send men home. Returns how many left.
func dismiss(p: Party, unit: StringName, n: int) -> int:
	if p == null or n <= 0:
		return 0
	var gone := take_troops(p.troops, unit, n)
	if gone > 0:
		p.speed = party_speed(p)
		p.user["pw_t"] = -9.0
		if is_player_party(p):
			say("%d %s leave your service." % [gone, str(Defs.unit(unit).get("name", String(unit)))], &"info", p.pos)
	return gone


func leave_army(p: Party) -> void:
	if p.army >= 0 and p.army != p.id:
		p.army = -1
		if p.state == &"follow" or p.state == &"besiege":
			_exit_place(p)
		p.state = &"idle"


# ------------------------------------------------------------------ fiefs (sim_economy.gd)
func buildings_for(s: Settlement) -> Array:
	return eco.catalog(s)


func build(s: Settlement, type: StringName) -> bool:
	return eco.build(s, type)


func cancel_build(s: Settlement, index: int) -> bool:
	return eco.cancel_build(s, index)


func recruit_options(s: Settlement) -> Array:
	return eco.recruit_options(s)


func recruit(s: Settlement, p: Party, unit: StringName, count: int) -> bool:
	return eco.recruit(s, p, unit, count)


## Leave men in a fief's garrison / take them out (the party must be inside or beside it).
func to_garrison(s: Settlement, p: Party, unit: StringName, count: int) -> bool:
	return eco.to_garrison(s, p, unit, count)


func from_garrison(s: Settlement, p: Party, unit: StringName, count: int) -> bool:
	return eco.from_garrison(s, p, unit, count)


## [{from, to, name, ready (men with enough xp), cost: {gold}, xp_need}]
func upgrade_options(p: Party) -> Array:
	return eco.upgrade_options(p)


func upgrade(p: Party, from: StringName, to: StringName, count: int) -> bool:
	return eco.upgrade(p, from, to, count)


func income_of(l: Lord) -> Dictionary:
	return eco.income_of(l)


## {gold, food, wood, stone, taxes, garrison_upkeep, lines} for one fief per day.
func fief_income(s: Settlement) -> Dictionary:
	return eco.fief_income(s)


## Buy `days` of food at a town or village market the party is in or beside. Returns days bought.
func buy_food(p: Party, s: Settlement, days: float) -> float:
	return eco.buy_food(p, s, days)


## Sell the party's prisoners at a friendly city or castle. Returns the gold received.
func ransom_prisoners(p: Party, s: Settlement) -> float:
	return eco.ransom_prisoners(p, s)


## Market at a fief: {res: {buy, sell}} gold per unit of food/wood/stone.
func market_prices(s: Settlement) -> Dictionary:
	return eco.prices(s)


## Buy (amount > 0) or sell (amount < 0) food/wood/stone for your fief's store. Returns gold paid
## (negative = earned), 0 if refused (not your fief, besieged, no money/stock).
func trade(s: Settlement, res: StringName, amount: float) -> float:
	return eco.trade(s, res, amount, L(state.player_lord))


## Let the AI steward run a player fief (garrison and construction).
func set_fief_auto(s: Settlement, on: bool) -> void:
	s.user["auto"] = on


# ------------------------------------------------------------------ diplomacy
func declare_war(a: int, b: int) -> void:
	brain.declare_war(a, b, "")


func make_peace(a: int, b: int) -> void:
	brain.make_peace(a, b, "")


# ------------------------------------------------------------------ battles (sim_battle.gd)
func power_of(p: Party) -> float:
	return war.party_power(p, &"plain", false)


func auto_resolve(enc: Dictionary) -> Dictionary:
	return war.auto_resolve(enc)


func apply_result(res: Dictionary) -> void:
	var enc := state.encounter
	if enc.is_empty() or int(enc.get("id", -1)) != int(res.get("encounter", -2)):
		enc = war.find_battle(int(res.get("encounter", -2)))
	if enc.is_empty():
		state.last_result = res
		state.encounter = {}
		encounter_resolved.emit(res)
		return
	war.apply(enc, res)
	state.last_result = res
	if int(state.encounter.get("id", -1)) == int(enc.get("id", -2)):
		state.encounter = {}
	encounter_resolved.emit(res)


func retreat(enc: Dictionary) -> void:
	war.retreat(enc)


# ------------------------------------------------------------------ persistence (sim_save.gd)
func save(path: String) -> bool:
	if state == null:
		return false
	if not _dq.is_empty():
		_run_daily(-1)   # never save half a day
	state.user["rng_state"] = str(rng.state)
	state.user["rng_seed"] = str(rng.seed)
	return Store.save_state(state, _save_path(path))


func load_state(path: String) -> CampaignState:
	return Store.load_state(_save_path(path))


func _save_path(path: String) -> String:
	if path.contains("/") or path.contains("\\"):
		return path
	return "user://saves/%s.json" % path.trim_suffix(".json")
