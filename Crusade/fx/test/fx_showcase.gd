extends Node
## FX showcase: runs the real battle (Battle.tscn, conquest mode, modules as available) and
## stages a scripted sequence around a fixed spot so screenshots and benchmarks repeat:
## melee with gore, arrow volleys sticking in men and ground, a charge, boulders, a fire pot,
## a burning barracks that collapses, a wall that collapses into its ruin, sparks.
##
## Run (window):  tools/godot.sh --resolution 1600x900 res://fx/test/fx_showcase.tscn -- \
##                  --view 0 --shot D:/myGame/TheLastCrusade/Crusade/tools/out/fx/show.png --shot-at 8 --shots 4 --shot-every 3
## Run (bench):   tools/godot.sh --headless res://fx/test/fx_showcase.tscn -- --quit-after 40 --bench
## --view N: 0 overview, 1 melee close-up, 2 buildings, 3 far (smoke columns), 4 low embodied-like, 5 fire close-up,
##            6 fire from farther, 7 ground marks (crater, scorch, charge)
## --night  : time of day 0.9     --nohud: hide the game HUD for clean shots

var spot := Vector3.ZERO
var cam: Camera3D
var t := 0.0
var started := false
var rng := RandomNumberGenerator.new()
var regs: Array[Regiment] = []
var barracks: Building
var house: Building
var walls: Array[Building] = []
var view := 0
var _kills := 0
var _next_kill := 1.5
var _next_volley := 1.0
var _done := {}


func _ready() -> void:
	rng.seed = 5
	view = int(Game.arg("view", "0"))
	var s := BattleSetup.conquest()
	s.mode = &"conquest"
	s.seed = int(Game.arg("seed", "1187"))
	s.map_size = 1024.0
	s.time_of_day = 0.9 if Game.flag("night") else float(Game.arg("time", "0.42"))
	s.day_cycle = false
	s.gore = not Game.flag("nogore")
	Game.setup = s
	Game.battle_started.connect(_on_started)
	add_child((load("res://Battle.tscn") as PackedScene).instantiate())


func _on_started(_s: BattleSetup) -> void:
	spot = Game.terrain.ground(Vector3(float(Game.arg("sx", "0")), 0, float(Game.arg("sz", "0"))))
	cam = Camera3D.new()
	cam.far = 4000.0
	add_child(cam)
	cam.current = true
	_place_camera()
	# environment: make sure glow is on for the HDR fire (world normally owns this)
	if Game.terrain.environment and Game.terrain.environment.environment:
		var env := Game.terrain.environment.environment
		if Game.flag("nomsaa"):
			get_viewport().msaa_3d = Viewport.MSAA_DISABLED
		if Game.flag("novfog"):
			env.volumetric_fog_enabled = false
		if not env.glow_enabled:
			env.glow_enabled = true
			env.glow_intensity = 0.6
			env.glow_bloom = 0.05
	# two regiments facing each other
	var a := Game.sim.spawn_regiment(&"MenAtArms", 0, spot + Vector3(-4.5, 0, 0), PI * 0.5, 24)
	var b := Game.sim.spawn_regiment(&"Ghilman", 1, spot + Vector3(4.5, 0, 0), -PI * 0.5, 24)
	var c := Game.sim.spawn_regiment(&"Axemen", 0, spot + Vector3(-4.5, 0, -12), PI * 0.5, 20)
	var d := Game.sim.spawn_regiment(&"Ahdath", 1, spot + Vector3(4.5, 0, -12), -PI * 0.5, 20)
	regs = [a, b, c, d]
	Game.sim.order_attack([a], b)
	Game.sim.order_attack([b], a)
	Game.sim.order_attack([c], d)
	Game.sim.order_attack([d], c)
	# buildings
	barracks = Game.economy.place(&"PikeBarracks", 1, spot + Vector3(14, 0, 26), 0.3, true)
	house = Game.economy.place(&"VillageBakehouse", 1, spot + Vector3(-20, 0, 28), -0.4, true)
	walls = Game.economy.place_wall(&"KingdomWall", 0, spot + Vector3(-12, 0, 44), spot + Vector3(12, 0, 44), true)
	started = true
	print("SHOWCASE spot=%s view=%d" % [spot, view])


func _place_camera() -> void:
	var eye: Vector3
	var at: Vector3
	match view:
		1:
			eye = spot + Vector3(-1.5, 2.2, -7.5)
			at = spot + Vector3(1.5, 0.9, 0)
		2:
			eye = spot + Vector3(-6, 9, -6)
			at = spot + Vector3(2, 5, 30)
		3:
			eye = spot + Vector3(-260, 70, -330)
			at = spot + Vector3(0, 25, 20)
		4:
			eye = spot + Vector3(-7.5, 1.7, -3.5)
			at = spot + Vector3(2, 1.2, 0)
		5:
			eye = spot + Vector3(-6, 4, 10)
			at = spot + Vector3(-20, 5, 28)
		6:
			# same axis as view 5, twice as far
			eye = spot + Vector3(8, 6, -8)
			at = spot + Vector3(-20, 5, 28)
		7:
			# ground marks: boulder crater, fire-pot scorch, charge churn
			eye = spot + Vector3(4, 24, 0)
			at = spot + Vector3(3, 0, -16)
		_:
			eye = spot + Vector3(-22, 16, -30)
			at = spot + Vector3(0, 2, 10)
	eye.y = maxf(eye.y, Game.terrain.height(eye.x, eye.z) + 1.5)
	cam.look_at_from_position(eye, at)


## --nohud: hide every CanvasLayer except the fx screen-blood layer (clean screenshots).
func _hide_hud(n: Node) -> void:
	for c in n.get_children():
		if c is CanvasLayer and c.name != "ScreenBlood":
			(c as CanvasLayer).visible = false
		_hide_hud(c)


func _alive_in(r: Regiment) -> Soldier:
	var al: Array[Soldier] = []
	for s in r.soldiers:
		if s.alive:
			al.append(s)
	return al[rng.randi() % al.size()] if al.size() > 0 else null


func _once(key: String, at: float) -> bool:
	if t >= at and not _done.has(key):
		_done[key] = true
		return true
	return false


func _process(delta: float) -> void:
	if not started:
		return
	t += Game.step(delta)
	if Game.flag("nohud") and Engine.get_process_frames() % 30 == 0:
		_hide_hud(get_tree().root)
	if cam and not cam.current:
		cam.current = true
	# scripted kills (guaranteed gore near the camera): alternate kinds
	if t >= _next_kill and _kills < 40:
		_next_kill = t + rng.randf_range(0.25, 0.6)
		var r: Regiment = regs[rng.randi() % 2] if rng.randf() < 0.7 else regs[2 + rng.randi() % 2]
		var foe: Regiment = regs[(regs.find(r) + (1 if regs.find(r) % 2 == 0 else -1))]
		var v := _alive_in(r)
		var k := _alive_in(foe)
		if v and k:
			var kinds := [&"chop", &"blade", &"chop", &"pierce", &"blunt", &"blade"]
			var kind: StringName = kinds[_kills % kinds.size()]
			var dir := (v.pos - k.pos)
			dir.y = 0
			dir = dir.normalized() if dir.length() > 0.1 else Vector3.RIGHT
			if _kills % 3 == 0:
				Game.sim.damage(v, 6.0, k, dir, kind)
			Game.sim.damage(v, 400.0, k, dir, kind)
			if _kills % 4 == 1 and not v.alive:
				Game.fx.dismember(v, Soldier.GORE_HEAD, dir)
			_kills += 1
	# arrow volleys: sticking in men, shields and the ground
	if t >= _next_volley and t < 30.0:
		_next_volley = t + 2.0
		var src := spot + Vector3(-60, 20, -10)
		for i in 24:
			var tgt := spot + Vector3(rng.randf_range(-8, 8), 0, rng.randf_range(-16, 4))
			tgt.y = Game.terrain.height(tgt.x, tgt.z)
			var dir := (tgt - src).normalized() + Vector3(0, -0.6, 0)
			var hit: Soldier = null
			for s in Game.sim.query(tgt, 0.9):
				hit = s
				break
			if hit:
				var hp := hit.pos + Vector3(rng.randf_range(-0.15, 0.15), rng.randf_range(0.9, 1.5), rng.randf_range(-0.15, 0.15))
				Game.sim.damage(hit, 8.0, null, dir.normalized(), &"arrow")
				Game.fx.stick_arrow(hp, dir.normalized(), hit)
			else:
				Game.fx.stick_arrow(tgt, dir.normalized())
				Game.projectile_impact.emit(&"arrow", tgt, 0.0, 0, Game.terrain.surface(tgt.x, tgt.z))
	# steel on steel
	if fmod(t, 0.7) < Game.step(delta) and t < 30.0:
		var s := _alive_in(regs[0])
		var a := _alive_in(regs[1])
		if s and a:
			Game.blocked.emit(s, a, (s.pos + a.pos) * 0.5 + Vector3.UP * 1.3)
	if _once("fire", 0.5) and barracks and barracks.node:
		barracks.fire = 1.0
		barracks.user["fx_test_fire"] = Game.fx.start_fire(barracks.pos + Vector3.UP * 6.0, 6.0, 1.0, -1.0, barracks.node)
	if _once("house_fire", 1.0) and house and house.node:
		Game.fx.start_fire(house.pos + Vector3.UP * 5.0, 5.0, 0.8, -1.0, house.node)
	if _once("stage", 2.0) and barracks:
		Game.building_stage_changed.emit(barracks, 1)
	if _once("charge", 2.5):
		Game.charge_impact.emit(regs[1], spot + Vector3(2, 0, -6), 30.0)
	if _once("boulder1", 3.0):
		var p := spot + Vector3(9, 0, -22)
		p.y = Game.terrain.height(p.x, p.z)
		Game.projectile_impact.emit(&"boulder", p, 4.0, 1, Game.terrain.surface(p.x, p.z))
	if _once("hoof", 3.5):
		# churned ground trail (what galloping cavalry leaves; generated decal set only)
		for k in 5:
			var p := spot + Vector3(-6.0 + k * 2.6, 0, -12.0 + k * 0.8)
			p.y = Game.terrain.height(p.x, p.z)
			Game.fx.decals.ground_mark(p, 4.0, randf() * TAU)
	if _once("firepot", 4.0):
		var p := spot + Vector3(-9, 0, -24)
		p.y = Game.terrain.height(p.x, p.z)
		Game.fx.explosion(p, 4.0, true)
	if _once("boulder2", 5.5):
		var p := spot + Vector3(16, 0, -6)
		p.y = Game.terrain.height(p.x, p.z)
		Game.projectile_impact.emit(&"stone", p, 3.0, 1, Game.terrain.surface(p.x, p.z))
	if _once("stage2", 6.0) and barracks:
		Game.building_stage_changed.emit(barracks, 2)
	if _once("collapse", float(Game.arg("collapse-at", "9"))) and barracks and barracks.alive:
		Game.economy.destroy_building(barracks)
	if _once("wall", float(Game.arg("collapse-at", "9")) + 2.0) and walls.size() > 1 and walls[1].alive:
		Game.economy.destroy_building(walls[1])
	if _once("crush", 7.0):
		var v := _alive_in(regs[2])
		if v:
			Game.sim.damage(v, 600.0, null, Vector3.RIGHT, &"crush")
	if Game.flag("bench") and fmod(t, 5.0) < Game.step(delta):
		print("SHOWCASE t=%.1f fx=%s" % [t, str(Game.fx.stats())])
