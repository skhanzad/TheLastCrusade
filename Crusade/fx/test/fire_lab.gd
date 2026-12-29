extends Node
## Dev scenarios for fire and destruction, staged inside a normal battle (fx.gd adds this node
## on battle_started when one of the flags is given). Use conquest mode (small armies), e.g.
##
##   tools/godot.sh --resolution 1600x900 -- --mode conquest --time 0.75 --test-fire \
##       --shot D:/.../tools/out/fire/fire.png --shot-at 20 --shots 6 --shot-every 6
##   tools/godot.sh --resolution 1600x900 -- --mode conquest --test-collapse RoyalKeep --view 1
##
## --test-fire            archers with fire arrows shoot a regiment standing in dry grass next
##                        to wooden buildings; the grass catches, the fire runs with the wind.
##   --fire-direct        skip the archers: light the grass at the spot directly
##   --fire-view N        0 behind the archers, 1 side (fire front), 2 high, 3 low close, 4 far,
##                        5 RTS camera at its default zoom (120 m, 57 deg), 6 RTS max zoom-out (760 m, 62 deg)
## --test-collapse TYPE   a TYPE building (Defs BUILDINGS key, default RoyalKeep) is pounded by
##                        boulders through its damage stages, set on fire, then collapses.
##   --collapse-at S      seconds after the fracture model is ready (default 14)
##   --slowmo F           Engine.time_scale F from 0.6 s before the collapse (trailer close-ups)
##   --no-lab-fire        no fire before the collapse
##   --lab-burn           no boulders and no collapse: the building just burns (fire close-ups)
## --test-blaze N         the N buildings nearest the defenders' centre are set alight (siege
##                        mode: a burning town / citadel; bench of a big fire)
##   --view N             0 RTS camera, 1 far (citadel at night), 2 close street level
##   --view N             0 wide, 1 close low (slow-motion shots), 2 high, 3 far, 4 side
## --test-engine          siege engines broken by boulders and fire (breaking apart)
## --lab-orbit            slow camera orbit around the subject
## --nohud                hide the HUD layers

var mode := ""
var spot := Vector3.ZERO
var cam: Camera3D
var t := 0.0
var rng := RandomNumberGenerator.new()
var view := 0
var _ct := -1.0                  ## collapse lab: time the schedule started
var subject: Building
var archers: Array = []
var target: Regiment
var houses: Array[Building] = []
var _done := {}
var _orbit := 0.0
var _eye := Vector3.ZERO
var _at := Vector3.ZERO
var _engines: Array = []
var _last_us := 0
var _fmax := 0.0                  ## worst real frame time (ms) since the last bench line


func _ready() -> void:
	rng.seed = 77
	name = "FireLab"
	if Game.flag("test-fire"):
		mode = "fire"
		view = int(Game.arg("fire-view", "0"))
	elif Game.flag("test-collapse"):
		mode = "collapse"
		view = int(Game.arg("view", "0"))
	elif Game.flag("test-engine"):
		mode = "engine"
		view = int(Game.arg("view", "0"))
	elif Game.flag("test-blaze"):
		mode = "blaze"
		view = int(Game.arg("view", "0"))
	cam = Camera3D.new()
	cam.far = 5000.0
	cam.fov = 55.0
	add_child(cam)
	cam.current = true
	match mode:
		"fire":
			_setup_fire()
		"collapse":
			_setup_collapse()
		"engine":
			_setup_engines()
		"blaze":
			_setup_blaze()
	print("FIRELAB mode=%s spot=%s view=%d" % [mode, spot, view])


# ---------------------------------------------------------------------------
# spot finding
# ---------------------------------------------------------------------------
func _find_spot(min_fuel: float, flat := false) -> Vector3:
	## Off the armies' axis (start slots are on one diagonal): search the other one.
	var half: float = Game.terrain.map_size * 0.5
	var best := Vector3(half * 0.25, 0, -half * 0.25)
	var best_s := -1.0
	for i in 160:
		var a := rng.randf() * TAU
		var r := rng.randf_range(0.0, half * 0.45)
		var c := Vector3(half * 0.22 + cos(a) * r * 0.5, 0.0, -half * 0.22 + sin(a) * r * 0.5)
		if not Game.terrain.in_bounds(c, 120.0):
			continue
		var sc := 0.0
		var ok := true
		for k in 12:
			var q := c + Vector3(rng.randf_range(-30, 30), 0, rng.randf_range(-30, 30))
			if Game.terrain.is_water(q.x, q.z):
				ok = false
				break
			sc += Game.terrain.fuel(q.x, q.z)
			if flat:
				sc -= Game.terrain.slope(q.x, q.z) * 6.0
		if ok and sc > best_s:
			best_s = sc
			best = c
	return Game.terrain.ground(best)


func _look(eye: Vector3, at: Vector3) -> void:
	eye.y = maxf(eye.y, Game.terrain.height(eye.x, eye.z) + 1.4)
	_eye = eye
	_at = at
	cam.look_at_from_position(eye, at)


# ---------------------------------------------------------------------------
# fire
# ---------------------------------------------------------------------------
func _setup_fire() -> void:
	spot = _find_spot(0.8)
	var wind := Vector2(1, 0)
	var atm = Game.terrain.get("atmosphere")
	if atm:
		wind = Vector2(atm.wind.x, atm.wind.y).normalized()
	var wd := Vector3(wind.x, 0, wind.y)
	var side := Vector3(-wd.z, 0, wd.x)
	# the target regiment stands in the grass; the archers are upwind of it
	var from := Game.terrain.ground(spot - wd * 120.0)
	target = Game.sim.spawn_regiment(&"Ahdath" if Defs.UNITS.has(&"Ahdath") else &"MenAtArms", 1, spot, atan2(-wd.x, -wd.z), 40)
	Game.sim.order_halt([target])
	for k in 2:
		var p := Game.terrain.ground(from + side * (k * 24.0 - 12.0))
		var type: StringName = &"Archers" if Defs.UNITS.has(&"Archers") else &"Bowmen"
		var r: Regiment = Game.sim.spawn_regiment(type, 0, p, atan2(wd.x, wd.z), 30)
		r.fire_ammo = 8
		Game.sim.set_fire_arrows([r], true)
		archers.append(r)
	# wooden buildings downwind of the target: the front reaches them
	for k in 3:
		var bp := Game.terrain.ground(spot + wd * (34.0 + k * 6.0) + side * (k * 18.0 - 18.0))
		var bt: StringName = [&"VillageBakehouse", &"HarvestFarm", &"BowyersYard"][k]
		if not Defs.BUILDINGS.has(bt):
			continue
		var b: Building = Game.economy.place(bt, 1, bp, rng.randf() * TAU, true)
		if b:
			houses.append(b)
	_fire_camera()


func _fire_camera() -> void:
	var atm = Game.terrain.get("atmosphere")
	var wind := Vector2(1, 0)
	if atm:
		wind = Vector2(atm.wind.x, atm.wind.y).normalized()
	var wd := Vector3(wind.x, 0, wind.y)
	var side := Vector3(-wd.z, 0, wd.x)
	match view:
		1:
			_look(spot + side * 70.0 + wd * 10.0 + Vector3.UP * 14.0, spot + wd * 18.0 + Vector3.UP * 2.0)
		2:
			_look(spot - wd * 60.0 + side * 40.0 + Vector3.UP * 95.0, spot + wd * 25.0)
		3:
			_look(spot + side * 16.0 - wd * 6.0 + Vector3.UP * 2.2, spot + wd * 6.0 + Vector3.UP * 1.5)
		4:
			_look(spot - wd * 260.0 + side * 200.0 + Vector3.UP * 80.0, spot + wd * 40.0 + Vector3.UP * 10.0)
		5, 6:
			# the game's RTS camera (ui/rts_camera.gd): eye distance 120 m at 57 deg, 760 m at 62 deg
			var dd := 120.0 if view == 5 else 760.0
			var pp := 0.995 if view == 5 else 1.08
			var at := Game.terrain.ground(spot + wd * 22.0)
			var hd := (-wd * 0.8 + side * 0.6).normalized()
			cam.fov = 55.0
			_look(at + hd * dd * cos(pp) + Vector3.UP * dd * sin(pp), at)
		_:
			_look(spot - wd * 150.0 + side * 18.0 + Vector3.UP * 9.0, spot - wd * 20.0 + Vector3.UP * 8.0)


func _step_fire() -> void:
	if _once("order", 1.0):
		if Game.flag("fire-direct"):
			Game.fx.wildfire.ignite_area(spot, 6.0, 1.0)
		else:
			Game.sim.order_attack(archers, target)
	# keep the targets in place (the AI would march them off)
	if target and fmod(t, 3.0) < Game.step(get_process_delta_time()):
		Game.sim.order_halt([target])
	if _once("cam2", 9.0) and Game.flag("fire-recam"):
		view = 1
		_fire_camera()
	if Game.flag("bench") and fmod(t, 4.0) < Game.step(get_process_delta_time()):
		var st: Dictionary = Game.fx.wildfire.stats()
		var ammo := []
		for r: Regiment in archers:
			ammo.append(r.fire_ammo)
		print("FIRELAB t=%.1f wildfire=%s fire_ammo=%s burning_buildings=%d" % [t, st, ammo,
				Game.economy.burning.size() if "burning" in Game.economy else -1])


# ---------------------------------------------------------------------------
# collapse
# ---------------------------------------------------------------------------
func _setup_collapse() -> void:
	spot = _find_spot(0.0, true)
	var type := StringName(Game.arg("test-collapse", "RoyalKeep"))
	if type == &"1" or not Defs.BUILDINGS.has(type):
		type = &"RoyalKeep"
	Game.terrain.flatten(spot, Vector2(24, 24), 0.0)
	spot = Game.terrain.ground(spot)
	subject = Game.economy.place(type, 1, spot, 0.35, true)
	if subject == null:
		push_warning("FIRELAB could not place %s" % type)
		return
	_collapse_camera()


func _collapse_camera() -> void:
	var h := subject.height if subject else 14.0
	var r := subject.radius() if subject else 10.0
	if subject and subject.node:
		# the model's real height (Defs heights are gameplay values)
		var bb := AABB()
		for mi in subject.node.find_children("*", "MeshInstance3D", true, false):
			bb = bb.merge((mi as MeshInstance3D).get_aabb())
		h = maxf(h, bb.end.y)
	var d := maxf(r * 3.2, h * 1.9)
	match view:
		1:
			# low close-up for slow motion: outside the rubble field, looking up
			_look(spot + Vector3(0.78, 0.0, -0.62) * maxf(r * 2.6, h * 1.25) + Vector3.UP * 1.8, spot + Vector3(0, h * 0.42, 0))
		2:
			_look(spot + Vector3(-0.6, 0.0, -0.8) * d * 0.8 + Vector3.UP * h * 2.0, spot + Vector3(0, h * 0.2, 0))
		3:
			_look(spot + Vector3(-0.6, 0.0, -0.8) * d * 2.6 + Vector3.UP * h * 0.9, spot + Vector3(0, h * 0.4, 0))
		4:
			_look(spot + Vector3(1.0, 0.0, -0.15) * d + Vector3.UP * h * 0.35, spot + Vector3(0, h * 0.45, 0))
		_:
			_look(spot + Vector3(-0.6, 0.0, -0.8) * d + Vector3.UP * h * 0.55, spot + Vector3(0, h * 0.45, 0))


func _step_collapse() -> void:
	if subject == null:
		return
	var at := float(Game.arg("collapse-at", "14"))
	var b := subject
	# the schedule starts once the fractured model is loaded (or without it after 8 s)
	if _ct < 0.0:
		if Game.fx.frac.ready_for(b) or t > 8.0:
			_ct = t
			print("FIRELAB frac model ready=%s at t=%.1f" % [Game.fx.frac.ready_for(b), t])
		return
	var t := self.t - _ct
	if Game.flag("slowmo") and _once("slowmo", at - 0.6):
		Engine.time_scale = clampf(float(Game.arg("slowmo", "0.3")), 0.05, 1.0)
	var burn_only := Game.flag("lab-burn")
	# boulders from the trebuchets: they hit the side facing the camera
	for k in 6:
		if not burn_only and _once("boulder%d" % k, 1.5 + k * 1.6) and b.alive:
			var dir := (_eye - spot)
			dir.y = 0.0
			dir = dir.normalized()
			var hp := b.closest_point(spot + dir * 50.0) + Vector3.UP * rng.randf_range(b.height * 0.25, b.height * 0.8)
			hp += Vector3(rng.randf_range(-2, 2), 0, rng.randf_range(-2, 2))
			var dmg := b.max_hp * 0.13
			Game.economy.damage_building(b, dmg, hp, &"crush", 0)
			Game.projectile_impact.emit(&"boulder", hp, 4.0, 0, &"stone")
			Game.fx.debris(hp, 6, 0.45, &"stone", 7.0)
	if _once("fire", 2.0 if burn_only else 7.0) and b.alive and not Game.flag("no-lab-fire"):
		Game.economy.ignite(b, 1.0 if burn_only else 0.6, 0)
	if not burn_only and _once("collapse", at) and b.alive:
		Game.economy.destroy_building(b)
	if Game.flag("bench") and fmod(t, 1.0) < Game.step(get_process_delta_time()):
		print("FIRELAB t=%.1f hp=%.0f stage=%d phys=%.2fms proc=%.2fms worst_frame=%.1fms fps=%d fx=%s" % [t, b.hp, b.damage_stage,
				Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
				_fmax, Engine.get_frames_per_second(), str(Game.fx.stats())])
		_fmax = 0.0


# ---------------------------------------------------------------------------
# blaze: a burning town
# ---------------------------------------------------------------------------
var _blaze: Array = []


func _setup_blaze() -> void:
	var n := int(Game.arg("test-blaze", "12"))
	if n <= 1:
		n = 12
	# burnable buildings only, never a church / mosque (temple, wonder)
	var eco = Game.economy
	var bs: Array = []
	for b: Building in eco.buildings:
		if not b.alive or b.role() in [&"temple", &"wonder"]:
			continue
		if eco.has_method("flammability") and float(eco.flammability(b)) < 0.2:
			continue
		bs.append(b)
	if bs.is_empty():
		return
	# around the defenders' town (faction 1), else all
	var c := Vector3.ZERO
	var cnt := 0
	for b: Building in bs:
		if b.faction == 1:
			c += b.pos
			cnt += 1
	if cnt == 0:
		for b: Building in bs:
			c += b.pos
		cnt = bs.size()
	c /= float(cnt)
	bs.sort_custom(func(a: Building, e: Building) -> bool: return a.pos.distance_squared_to(c) < e.pos.distance_squared_to(c))
	for i in mini(n, bs.size()):
		_blaze.append(bs[i])
	spot = Game.terrain.ground(c)
	var r := 20.0
	for b: Building in _blaze:
		r = maxf(r, b.pos.distance_to(spot))
	match view:
		1:
			_look(spot + Vector3(-0.55, 0.0, -0.83) * (r * 2.0 + 380.0) + Vector3.UP * 60.0, spot + Vector3.UP * 25.0)
		2:
			var b0: Building = _blaze[0]
			var d := maxf(b0.radius() * 2.6, 22.0)
			_look(b0.pos + Vector3(-0.6, 0.0, -0.8) * d + Vector3.UP * 3.0, b0.pos + Vector3.UP * (b0.height * 0.5))
		_:
			_look(spot + Vector3(-0.55, 0.0, -0.83) * (r + 120.0) + Vector3.UP * (r * 0.6 + 70.0), spot)


func _step_blaze() -> void:
	for i in _blaze.size():
		var b: Building = _blaze[i]
		if _once("blaze%d" % i, 1.0 + i * 0.6) and b.alive:
			Game.economy.ignite(b, 1.0, 0)
	if Game.flag("bench") and fmod(t, 2.0) < Game.step(get_process_delta_time()):
		print("FIRELAB blaze t=%.1f fires=%d proc=%.2fms worst_frame=%.1fms fps=%d fx=%s" % [t, Game.fx.fire.count(),
				Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, _fmax, Engine.get_frames_per_second(), str(Game.fx.stats())])
		_fmax = 0.0


# ---------------------------------------------------------------------------
# engines
# ---------------------------------------------------------------------------
func _setup_engines() -> void:
	spot = _find_spot(0.3, true)
	var types := [&"Trebuchet", &"Mangonel", &"BatteringRam", &"SiegeTower", &"Ballista"]
	for k in types.size():
		if not Defs.UNITS.has(types[k]):
			continue
		var p := Game.terrain.ground(spot + Vector3(k * 16.0 - 32.0, 0, 0))
		var r: Regiment = Game.sim.spawn_regiment(types[k], 1, p, 0.0)
		if r and r.siege_engine:
			_engines.append(r.siege_engine)
	_look(spot + Vector3(-10, 14, -48), spot + Vector3(0, 3, 0))


func _step_engines() -> void:
	for k in _engines.size():
		var e: SiegeEngine = _engines[k]
		if _once("eng%d" % k, 3.0 + k * 2.2) and e.alive:
			if k % 2 == 0:
				Game.sim.siege.damage_engine(e, e.max_hp * 3.0, &"crush", 0)
				Game.projectile_impact.emit(&"boulder", e.pos + Vector3.UP, 4.0, 0, &"wood")
			else:
				Game.sim.siege.damage_engine(e, 1.0, &"fire", 0)
				e.fire = 1.0
		if _once("engkill%d" % k, 9.0 + k * 2.2) and e.alive:
			Game.sim.siege.damage_engine(e, e.max_hp * 3.0, &"fire", 0)


# ---------------------------------------------------------------------------
func _once(key: String, at: float) -> bool:
	var tt := t - _ct if mode == "collapse" and _ct >= 0.0 else t
	if tt >= at and not _done.has(key):
		_done[key] = true
		return true
	return false


func _hide_hud(n: Node) -> void:
	for c in n.get_children():
		if c is CanvasLayer and c.name != "ScreenBlood":
			(c as CanvasLayer).visible = false
		_hide_hud(c)


func _process(delta: float) -> void:
	var now_us := Time.get_ticks_usec()
	if _last_us > 0:
		_fmax = maxf(_fmax, (now_us - _last_us) / 1000.0)
	_last_us = now_us
	var dt := Game.step(delta)
	t += dt
	if Game.flag("nohud") and Engine.get_process_frames() % 30 == 0:
		_hide_hud(get_tree().root)
	if cam and not cam.current and not Game.flag("lab-free"):
		cam.current = true
	if Game.flag("lab-orbit") and _at != Vector3.ZERO:
		_orbit += delta * 0.05
		var off := _eye - _at
		off = off.rotated(Vector3.UP, delta * 0.05)
		_eye = _at + off
		cam.look_at_from_position(_eye, _at)
	match mode:
		"fire":
			_step_fire()
		"collapse":
			_step_collapse()
		"engine":
			_step_engines()
		"blaze":
			_step_blaze()
