extends Node
## --avatar-test: scripted embodiment test. Drives the avatar through real InputEvents
## (InputEventAction / InputEventMouseMotion), checks results through Game signals and
## prints "AVATAR_TEST ..." lines.
##   without --shot: functional test (walk, melee, block, bow, mounted charge, orders, Tab,
##                   death -> next man, release). Prints AVATAR_TEST_SUMMARY pass=N fail=M.
##   with --shot:    showcase timed on Game.time for screenshots at 12/14/16/18 s
##                   (melee wind-up, guard under attack, galloping charge, full bow draw).
##                   --avatar-show melee|mounted|bow|camel holds one scenario for all shots.

var av: Node
var _t := 0.0
var _step := 0
var _wait := 0.0
var _pass := 0
var _fail := 0
var _hits := []
var _missiles := 0
var _blocked := 0
var _done := false
var _held := {}
var _mark := {}
var _show := false
var _show_cues: Array = []
var _god := true                 ## keep the test body alive (stub archers never miss)


func _ready() -> void:
	process_priority = -16
	Game.soldier_hit.connect(func(s: Soldier, a: Soldier, d: float, _p: Vector3, _dir: Vector3, k: StringName) -> void:
		_hits.append({"s": s, "a": a, "d": d, "k": k, "t": Game.time}))
	Game.missile_fired.connect(func(_k: StringName, _f: Vector3, _to: Vector3, _fa: int, _n: int) -> void:
		_missiles += 1)
	Game.blocked.connect(func(_s: Soldier, _a: Soldier, _p: Vector3) -> void: _blocked += 1)
	_show = Game.args.has("shot")
	if _show:
		_build_show()


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------
func press(action: String) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	e.strength = 1.0
	Input.parse_input_event(e)
	_held[action] = true


func release_key(action: String) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = false
	Input.parse_input_event(e)
	_held.erase(action)


func tap(action: String) -> void:
	press(action)
	await get_tree().process_frame
	await get_tree().process_frame
	release_key(action)


func mouse(dx: float, dy: float) -> void:
	var e := InputEventMouseMotion.new()
	e.relative = Vector2(dx, dy)
	e.position = Vector2(800, 450)
	Input.parse_input_event(e)


func check(name: String, ok: bool, info := "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	print("AVATAR_TEST %s %s %s" % ["PASS" if ok else "FAIL", name, info])


func wait(sec: float) -> void:
	var until := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame


func player_regiments(role: StringName = &"", unit: StringName = &"") -> Array:
	var out := []
	for r: Regiment in Game.sim.regiments:
		if r.faction != Game.player_id() or r.alive_count() == 0:
			continue
		if role != &"" and r.role() != role:
			continue
		if unit != &"" and r.type != unit:
			continue
		out.append(r)
	return out


func enemy_target(near: Vector3, infantry := true) -> Soldier:
	var best: Soldier = null
	var bd := INF
	for s: Soldier in Game.sim.soldiers:
		if not Game.enemies(s.faction, Game.player_id()) or s.regiment == null:
			continue
		if infantry and (s.is_mounted() or s.role == &"siege"):
			continue
		var d := s.pos.distance_squared_to(near)
		if d < bd:
			bd = d
			best = s
	return best


## Put the embodied soldier at p facing `at`, camera behind.
func place(p: Vector3, at: Vector3) -> void:
	var g: Vector3 = Game.terrain.ground(p)
	av.pos = g
	var yaw := atan2(at.x - g.x, at.z - g.z)
	av.body_yaw = yaw
	av.cam.yaw = yaw
	av.cam.pitch = -0.12
	av.vel = Vector3.ZERO
	av.soldier.pos = g
	av.soldier.yaw = yaw


func aim_at(target: Vector3) -> void:
	var cam: Camera3D = av.cam.camera
	var o := cam.global_position
	var d := target - o
	av.cam.yaw = atan2(d.x, d.z)
	av.cam.pitch = atan2(d.y, Vector2(d.x, d.z).length())


func hits_by_me(since: float, kinds := []) -> int:
	var n := 0
	for h: Dictionary in _hits:
		if h.t >= since and h.a != null and h.a == av.soldier and (kinds.is_empty() or h.k in kinds):
			n += 1
	return n


## The baseline sim's bow regiments loose all at once and never miss: give the test body
## a deep pool of hit points (it still takes every hit, flinches and bleeds).
func _keep_alive() -> void:
	if not _god or av.soldier == null or not av.soldier.alive or Game.args.has("avatar-mortal"):
		return
	if not av.soldier.user.has("test.max_hp"):
		av.soldier.user["test.max_hp"] = av.soldier.max_hp
	av.soldier.hp = maxf(av.soldier.hp, float(av.soldier.user["test.max_hp"]) * 0.75)
	av.soldier.hp += 4000.0 if av.soldier.hp < 4000.0 else 0.0
	av.soldier.max_hp = maxf(av.soldier.max_hp, av.soldier.hp)


# ---------------------------------------------------------------------------
# functional test
# ---------------------------------------------------------------------------
func _process(delta: float) -> void:
	_t += delta
	_keep_alive()
	if _show:
		_show_tick()
		_keep_alive()
		return
	if _step == 0 and Game.running and _t > 0.5:
		_step = 1
		_run()


func _run() -> void:
	await wait(0.6)
	print("AVATAR_TEST begin mode=%s soldiers=%d sim=%s crowd=%s fx=%s" % [Game.setup.mode, Game.sim.soldiers.size(),
		Game.sim.get_script().resource_path, Game.crowd.get_script().resource_path, Game.fx.get_script().resource_path])
	# ---- foot: embody a sword-and-shield man ----
	var regs := player_regiments(&"", &"MenAtArms")
	if regs.is_empty():
		regs = player_regiments(&"infantry")
	if regs.is_empty():
		regs = player_regiments()
	check("has_player_regiment", not regs.is_empty())
	if regs.is_empty():
		_finish()
		return
	var reg: Regiment = regs[0]
	var me: Soldier = reg.soldiers[mini(3, reg.soldiers.size() - 1)]
	check("can_embody", av.can_embody(me))
	check("embody", av.embody(me))
	check("embodied_flags", me.embodied and not me.visible and av.is_active() and not Game.command.enabled)
	var p0: Vector3 = av.pos
	press("avatar_forward")
	await wait(1.3)
	release_key("avatar_forward")
	await wait(0.3)
	var moved := Vector2(av.pos.x - p0.x, av.pos.z - p0.z).length()
	check("walk_forward", moved > 2.0 and me.pos.distance_to(av.pos) < 0.5, "moved=%.2f anim=%s" % [moved, me.anim])
	# sprint drains stamina
	var st0: float = me.stamina
	press("avatar_forward")
	press("avatar_sprint")
	await wait(1.0)
	release_key("avatar_sprint")
	release_key("avatar_forward")
	check("sprint_stamina", me.stamina < st0, "%.2f -> %.2f" % [st0, me.stamina])
	# ---- melee into the enemy line ----
	var foe := enemy_target(av.pos)
	check("found_enemy", foe != null)
	if foe:
		var mypos: Vector3 = av.pos
		var from: Vector3 = foe.pos + (mypos - foe.pos).normalized() * 1.7
		place(from, foe.pos)
		await wait(0.3)
		var t0 := Game.time
		var dirs := [Vector2(0, -60), Vector2(-60, 0), Vector2(60, 0), Vector2(0, 60), Vector2(60, 0)]
		for i in dirs.size():
			var f2 := enemy_target(av.pos)
			if f2:
				# stand in his path (the real sim marches them on)
				place(f2.pos + f2.forward() * 1.5 + f2.vel * 0.6, f2.pos + f2.vel * 0.6)
			var dv: Vector2 = dirs[i]
			for k in 3:
				mouse(dv.x / 3.0, dv.y / 3.0)
				await get_tree().process_frame
			var seen_dir: int = av.indicated_dir
			var ne: Soldier = Game.sim.nearest_enemy(av.pos, av.soldier.faction, 6.0)
			if ne:
				var rel: Vector3 = ne.pos - av.pos
				print("AVATAR_TEST info swing%d nearest=%.2fm ang=%.0f state=%d anim=%s" % [i, Vector2(rel.x, rel.z).length(),
					rad_to_deg(angle_difference(av.body_yaw, atan2(rel.x, rel.z))), ne.state, ne.anim])
			else:
				print("AVATAR_TEST info swing%d no enemy within 6 m" % i)
			press("avatar_attack")
			await wait(0.45)
			if f2 and f2.alive:
				place(f2.pos + f2.forward() * 1.3 + f2.vel * 0.25, f2.pos + f2.vel * 0.25)
			release_key("avatar_attack")
			await wait(0.6)
			if i == 0:
				check("attack_dir_overhead", seen_dir == 0, "dir=%d" % seen_dir)
		var dealt := hits_by_me(t0)
		check("melee_hits", dealt > 0 or av.melee.blocked_by_enemy > 0, "hits=%d parried=%d swings=%d dmg=%.0f" % [
			dealt, av.melee.blocked_by_enemy, av.melee.swings, av.stats.damage_dealt])
		# ---- guard against blows ----
		var f3 := enemy_target(av.pos)
		var pointed: Array[Soldier] = []
		if f3:
			place(f3.pos + f3.forward() * 1.4 + f3.vel * 0.4, f3.pos)
			# The real sim only lets a regiment pick fights when its centre is near an enemy
			# regiment, so a lone avatar beside a marching column is ignored. Test harness only:
			# point the closest foes at the avatar so the guard is actually exercised.
			if Game.sim.has_method("_set_target"):
				for o: Soldier in Game.sim.soldiers:
					if pointed.size() < 3 and o.alive and o.regiment == f3.regiment and o.pos.distance_to(av.pos) < 5.0:
						Game.sim.call("_set_target", o, me)
						pointed.append(o)
				print("AVATAR_TEST info block: %d foes pointed at the avatar" % pointed.size())
		var taken0: int = av.stats.hits_taken
		var blk0: int = av.stats.blocked
		var tb0 := Game.time
		press("avatar_block")
		var guard_seen := false
		for k in 5:
			await wait(0.5)
			guard_seen = guard_seen or me.user.get("avatar.blocking", false) == true
			if f3 and f3.alive:
				# keep facing the attacker (the guard is directional)
				var fy := atan2(f3.pos.x - av.pos.x, f3.pos.z - av.pos.z)
				av.cam.yaw = fy
				av.body_yaw = fy
			if k == 1:
				for o: Soldier in pointed:
					print("AVATAR_TEST info attacker mode=%s target_me=%s d=%.2f anim=%s state=%d" % [
						str(o.get("mode")), str(o.get("target") == me), o.pos.distance_to(av.pos), o.anim, o.state])
		# (a long stub volley can legitimately break the guard: stamina runs out -> stagger)
		check("block_flag", guard_seen or not me.alive, "guard_broken=%s stamina=%.2f" % [
			str(not me.user.get("avatar.blocking", false)), me.stamina])
		release_key("avatar_block")
		var front := 0
		var other := 0
		for h: Dictionary in _hits:
			if h.s == av.soldier and h.t >= tb0 and h.a != null:
				var src: Vector3 = (h.a as Soldier).pos - av.pos
				if absf(angle_difference(av.body_yaw, atan2(src.x, src.z))) < 1.2 and h.k != &"arrow":
					front += 1
				else:
					other += 1
		var nb: int = av.stats.blocked - blk0
		check("block_effective", (nb > 0 and front <= nb / 2) or (nb == 0 and front == 0 and other == 0),
			"blocked=%d taken_front_melee=%d taken_other=%d" % [av.stats.blocked - blk0, front, other])
	# ---- orders ----
	if av.is_active() and av.soldier.regiment:
		var r: Regiment = av.soldier.regiment
		await tap("avatar_order_follow")
		await wait(1.2)
		check("order_follow", r.order == Regiment.Order.MOVE and r.order_pos.distance_to(av.pos) < 12.0,
			"order=%d dist=%.1f" % [r.order, r.order_pos.distance_to(av.pos)])
		await tap("avatar_order_charge")
		await wait(0.2)
		check("order_charge", r.order == Regiment.Order.ATTACK or r.order == Regiment.Order.CHARGE, "order=%d" % r.order)
		await tap("avatar_order_hold")
		await wait(0.2)
		# Tab: next man
		var before: Soldier = av.soldier
		await tap("avatar_next")
		await wait(0.3)
		check("tab_next_man", av.soldier != before and av.soldier != null and av.soldier.regiment == r and not before.embodied and before.visible)
	# ---- bow ----
	var arch := player_regiments(&"ranged")
	if not arch.is_empty():
		var a: Soldier = (arch[0] as Regiment).soldiers[0]
		check("embody_archer", av.embody(a) and av.ranged)
		var tgt := enemy_target(a.pos)
		if tgt:
			place(tgt.pos + (a.pos - tgt.pos).normalized() * 45.0, tgt.pos)
			await wait(0.4)
			var ammo0: int = a.ammo
			var m0 := _missiles
			var t1 := Game.time
			for k in 3:
				var tg := enemy_target(av.pos)
				aim_at(tg.pos + Vector3.UP * 1.2)
				press("avatar_attack")
				await wait(1.2)
				# lead the target by the flight time (~62 m/s)
				var lead := tg.pos.distance_to(av.pos) / 62.0
				aim_at(tg.pos + tg.vel * lead + Vector3.UP * 1.2)
				await get_tree().process_frame
				release_key("avatar_attack")
				await wait(0.55)
			check("bow_fired", _missiles - m0 >= 2 and a.ammo <= ammo0 - 2, "missiles=%d ammo %d->%d" % [_missiles - m0, ammo0, a.ammo])
			await wait(1.1)
			check("bow_hits", hits_by_me(t1, [&"arrow"]) > 0, "arrow hits=%d" % hits_by_me(t1, [&"arrow"]))
	# ---- mounted charge with the general ----
	var gen: Soldier = null
	for r: Regiment in player_regiments(&"cavalry"):
		if r.def().get("general", false) or gen == null:
			gen = r.leader if r.leader and r.leader.alive else r.soldiers[0]
			if r.def().get("general", false):
				break
	if gen:
		check("embody_mounted", av.embody(gen) and av.soldier.is_mounted() and av.rig.mount_node != null,
			"model=%s mount=%s" % [gen.model, gen.mount])
		var tgt := enemy_target(gen.pos)
		if tgt:
			var r_t: Regiment = tgt.regiment
			var c := r_t.center
			var away := (gen.pos - c)
			away.y = 0
			away = away.normalized()
			place(c + away * 58.0, c)
			await wait(0.3)
			var t2 := Game.time
			for k in 4:
				await tap("avatar_forward")
				await wait(0.15)
			check("gait_gallop", av.gait == 4, "gait=%d" % av.gait)
			var top := 0.0
			var until := Time.get_ticks_msec() + 9000
			while Time.get_ticks_msec() < until and av.motor.charge_hits == 0 and av.is_active() and not av.dead:
				top = maxf(top, av.speed)
				# keep steering at the regiment centre
				var to: Vector3 = r_t.center - av.pos
				var want := atan2(to.x, to.z)
				var diff := angle_difference(av.body_yaw, want)
				if diff > 0.05:
					if not _held.has("avatar_left"): press("avatar_left")
					if _held.has("avatar_right"): release_key("avatar_right")
				elif diff < -0.05:
					if not _held.has("avatar_right"): press("avatar_right")
					if _held.has("avatar_left"): release_key("avatar_left")
				else:
					if _held.has("avatar_left"): release_key("avatar_left")
					if _held.has("avatar_right"): release_key("avatar_right")
				await get_tree().process_frame
			for k in ["avatar_left", "avatar_right"]:
				if _held.has(k):
					release_key(k)
			await wait(0.8)
			check("charge_impact", av.motor.charge_hits > 0 and hits_by_me(t2, [&"trample", &"pierce"]) > 0,
				"top_speed=%.1f charge_hits=%d hits=%d" % [top, av.motor.charge_hits, hits_by_me(t2, [&"trample", &"pierce"])])
			# mounted swing
			var t3 := Game.time
			for k in 2:
				mouse(-50 if k % 2 == 0 else 50, 0)
				await get_tree().process_frame
				press("avatar_attack")
				await wait(0.4)
				release_key("avatar_attack")
				await wait(0.7)
			print("AVATAR_TEST info mounted_swings hits=%d swings=%d" % [hits_by_me(t3), av.melee.swings])
	# ---- death -> next man ----
	if av.is_active():
		var victim: Soldier = av.soldier
		_god = false
		var killer := enemy_target(victim.pos, false)
		Game.sim.kill(victim, killer, Vector3.FORWARD, &"blade")
		await wait(0.3)
		check("death_cam", av.dead and Game.time_scale < 0.9, "time_scale=%.2f" % Game.time_scale)
		await wait(1.6)
		check("slowmo_restored", Game.time_scale > 0.9, "time_scale=%.2f" % Game.time_scale)
		_god = true
		await tap("avatar_jump")
		await wait(0.4)
		check("take_next_man", av.is_active() and not av.dead and av.soldier != victim, "now=%s" % (av.soldier.type if av.soldier else &"none"))
	# ---- release ----
	var last: Soldier = av.soldier
	await tap("avatar_exit")
	await wait(0.3)
	check("release", not av.is_active() and Game.command.enabled and (last == null or (not last.embodied and last.visible)))
	_finish()


func _finish() -> void:
	_done = true
	print("AVATAR_TEST_SUMMARY pass=%d fail=%d hits_dealt=%d kills=%d avatar_cpu_ms=%.3f" % [_pass, _fail,
		av.stats.hits_dealt, av.stats.kills, float(av.stats.get("cpu_ms", 0.0))])
	if not Game.args.has("keep-running"):
		await wait(0.5)
		get_tree().quit(0 if _fail == 0 else 1)


# ---------------------------------------------------------------------------
# screenshot showcase (timed on Game.time)
# ---------------------------------------------------------------------------
func _build_show() -> void:
	var only := Game.arg("avatar-show", "")
	var at := float(Game.arg("shot-at", "12"))
	var every := float(Game.arg("shot-every", "2"))
	if only == "":
		_show_cues = [
			[at - 3.0, "melee_setup"], [at - 0.55, "windup"], [at + 0.3, "strike"],
			[at + every - 1.0, "block"], [at + every * 2.0 - 1.6, "mounted"], [at + every * 2.0 + 0.3, "endrun"],
			[at + every * 3.0 - 1.7, "bow"], [at + every * 3.0 - 1.25, "draw"]]
	else:
		match only:
			"melee": _show_cues = [[at - 3.0, "melee_setup"], [at - 0.55, "windup"]]
			"block": _show_cues = [[at - 3.0, "melee_setup"], [at - 1.0, "block"]]
			"mounted": _show_cues = [[at - 1.6, "mounted"]]
			"camel": _show_cues = [[at - 1.6, "camel"]]
			"bow": _show_cues = [[at - 1.7, "bow"], [at - 1.25, "draw"]]


func _show_tick() -> void:
	if not Game.running:
		return
	while not _show_cues.is_empty() and Game.time >= float(_show_cues[0][0]):
		var cue: String = _show_cues.pop_front()[1]
		print("AVATAR_SHOW %s t=%.2f" % [cue, Game.time])
		call("_cue_" + cue)


func _cue_melee_setup() -> void:
	var regs := player_regiments(&"", &"MenAtArms")
	if regs.is_empty():
		regs = player_regiments(&"infantry")
	var me: Soldier = (regs[0] as Regiment).soldiers[2]
	av.embody(me)
	var foe := enemy_target(me.pos)
	if foe:
		place(foe.pos + (me.pos - foe.pos).normalized() * 1.9, foe.pos)
		av.cam.yaw += 0.35
		av.cam.pitch = -0.1


func _cue_windup() -> void:
	mouse(0, -30)
	mouse(0, -30)
	press("avatar_attack")


func _cue_strike() -> void:
	release_key("avatar_attack")


func _cue_block() -> void:
	mouse(40, 0)
	press("avatar_block")


func _cue_mounted() -> void:
	release_key("avatar_block")
	var gen: Soldier = null
	for r: Regiment in player_regiments(&"cavalry"):
		if r.def().get("general", false):
			gen = r.leader
	if gen == null:
		var cav := player_regiments(&"cavalry")
		if not cav.is_empty():
			gen = (cav[0] as Regiment).soldiers[0]
	if gen == null:
		return
	_mount_run(gen)


func _cue_camel() -> void:
	# camel riders are enemies of the default player: embody one directly (test only)
	for s: Soldier in Game.sim.soldiers:
		if s.mount == &"Camel":
			_mount_run(s)
			return


func _mount_run(rider: Soldier) -> void:
	av.embody(rider)
	var foe := enemy_target(rider.pos)
	if foe == null:
		return
	var c := foe.pos
	var away := rider.pos - c
	away.y = 0
	away = away.normalized().rotated(Vector3.UP, 0.3)
	place(c + away * 30.0, c)
	av.gait = 4
	av.speed = Defs.MOUNTS[rider.mount].gallop * 0.95
	av.cam.yaw += 0.5
	av.cam.pitch = -0.16


func _cue_endrun() -> void:
	pass


func _cue_bow() -> void:
	var arch := player_regiments(&"ranged")
	if arch.is_empty():
		return
	var a: Soldier = (arch[0] as Regiment).soldiers[4]
	av.embody(a)
	var tgt := enemy_target(a.pos)
	if tgt:
		place(tgt.pos + (a.pos - tgt.pos).normalized() * 38.0, tgt.pos)
		aim_at(tgt.pos + Vector3.UP * 1.3)


func _cue_draw() -> void:
	var tgt := enemy_target(av.pos)
	if tgt:
		aim_at(tgt.pos + Vector3.UP * 1.6)
	press("avatar_attack")
