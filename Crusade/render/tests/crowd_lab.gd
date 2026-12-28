extends Node3D
## Crowd lab: the crowd renderer in isolation (base terrain, no sim).
## tools/godot.sh --resolution 1600x900 res://render/tests/crowd_lab.tscn -- --lab <scenario> [--cam px,py,pz,tx,ty,tz]
##     [--shot D:/abs/out.png --shot-at 3] [--n 4000 --corpses 3000] [--bench] [--quit-after 20]
## Scenarios: models (all 24 bodies), riders (every mount, gaits, falling rider), gore (severed
## parts, blood levels, corpses, deaths), clips (one body, every clip), bench (N marching soldiers
## + corpses with random fighting/deaths; prints CROWD_BENCH lines), api (CPU API self-checks:
## clip lengths, bone_world, make_skinned/make_mount, highlight, hiding; prints API PASS/FAIL).

const Crowd := preload("res://render/crowd.gd")

var scenario := "models"
var moving: Array[Soldier] = []
var _bench_t := 0.0
var _frames := 0
var _rng := RandomNumberGenerator.new()
var cam: Camera3D


func _ready() -> void:
	scenario = Game.arg("lab", "models")
	_rng.seed = 7
	var setup := BattleSetup.quick_field()
	setup.map_size = float(Game.arg("size", "600"))
	Game.setup = setup
	Game.begin(setup, self)
	Game.terrain = TerrainApi.new()
	add_child(Game.terrain)
	await Game.terrain.build(setup)
	cam = Camera3D.new()
	cam.far = 3000.0
	add_child(cam)
	var c := Game.arg("cam", "")
	if c != "":
		var v := c.split_floats(",")
		cam.look_at_from_position(Vector3(v[0], v[1], v[2]), Vector3(v[3], v[4], v[5]))
	else:
		cam.look_at_from_position(Vector3(0, 2.2, 9), Vector3(0, 1.1, 0))
	cam.make_current()
	Game.crowd = Crowd.new()
	if Game.args.has("near"):
		Game.crowd.near_dist = float(Game.arg("near"))
	if Game.args.has("mid"):
		Game.crowd.mid_dist = float(Game.arg("mid"))
	add_child(Game.crowd)
	await Game.crowd.start()
	Game.running = true
	match scenario:
		"models": _models()
		"riders": _riders()
		"gore": _gore()
		"clips": _clips()
		"bench": _bench()
		"api": _api()
	print("LAB %s ready: %s" % [scenario, Game.crowd.stats()])


func _spawn(model: StringName, pos: Vector3, yaw: float, clip: StringName = &"Idle", mount: StringName = &"", faction := 0) -> Soldier:
	var s := Soldier.new()
	s.uid = Game.next_uid()
	s.faction = faction
	s.model = model
	s.mount = mount
	s.pos = Game.terrain.ground(pos)
	s.yaw = yaw
	s.play(clip, 1.0, true)
	if mount != &"":
		s.play_mount(&"Idle", 1.0, true)
	Game.soldier_spawned.emit(s)
	return s


func _models() -> void:
	var keys: Array = Defs.MODELS.keys()
	for i in keys.size():
		var row := i / 12
		var col := i % 12
		_spawn(keys[i], Vector3((col - 5.5) * 1.3, 0, -row * 2.2), 0.0)


func _riders() -> void:
	var gaits := [&"Idle", &"Walk", &"Trot", &"Gallop"]
	var riders := {&"Destrier": &"Knight", &"Courser": &"Faris", &"Camel": &"Bowman"}
	var x := -6.0
	for m: StringName in riders:
		for g in gaits.size():
			var s := _spawn(riders[m], Vector3(x, 0, -g * 3.2), PI * 0.5, &"Ride", m)
			s.play_mount(gaits[g], 1.0, true)
			if g == 3:
				s.play(&"RideAttack", 1.0, true)
		x += 4.5
	# dead rider + dead mount
	var d := _spawn(&"Knight", Vector3(8, 0, 0), PI * 0.5, &"Ride", &"Destrier")
	d.alive = false
	d.death_time = 0.0
	d.play(&"Death1", 1.0, true)
	d.play_mount(&"Death", 1.0, true)


func _gore() -> void:
	var gores := [0, Soldier.GORE_HEAD, Soldier.GORE_ARM_R, Soldier.GORE_ARM_L, Soldier.GORE_HEAD | Soldier.GORE_ARM_R]
	for i in gores.size():
		var s := _spawn(&"Knight" if i % 2 == 0 else &"Faris", Vector3((i - 2) * 1.4, 0, 0), 0.0)
		s.gore = gores[i]
		s.blood = 0.5
	var bloods := [0.0, 0.25, 0.5, 0.75, 1.0]
	for i in bloods.size():
		var s := _spawn(&"Spearguard" if i % 2 else &"Spearman", Vector3((i - 2) * 1.4, 0, -2.5), 0.0)
		s.blood = bloods[i]
	for i in 5:
		var s := _spawn([&"Knight", &"Axeman", &"Faris", &"Bowman", &"AxeGuard"][i], Vector3((i - 2) * 1.6, 0, 2.2), _rng.randf() * TAU)
		s.alive = false
		s.death_time = -50.0
		s.anim_t0 = -50.0
		s.play(&"Death1" if i % 2 else &"Death2", 1.0, true)
		s.anim_t0 = -50.0
		s.blood = 0.4 + 0.15 * i
		s.gore = [Soldier.GORE_HEAD, 0, Soldier.GORE_ARM_R, Soldier.GORE_HEAD, 0][i]


func _clips() -> void:
	var model := StringName(Game.arg("model", "Knight"))
	for i in Defs.HUMAN_CLIPS.size():
		var row := i / 9
		var col := i % 9
		_spawn(model, Vector3((col - 4) * 1.4, 0, -row * 2.5), 0.0, Defs.HUMAN_CLIPS[i])


func _bench() -> void:
	var n := int(Game.arg("n", "4000"))
	var nc := int(Game.arg("corpses", "3000"))
	var mounted_frac := 0.1
	var models: Array = [&"Spearman", &"Knight", &"Axeman", &"Archer", &"Faris", &"Spearguard", &"AxeGuard", &"Bowman", &"StandardBearer", &"AlamBearer"]
	var mounts: Array = [&"Destrier", &"Courser", &"Camel"]
	var side := sqrt(float(n)) * 1.6
	for i in n:
		var m: StringName = models[i % models.size()]
		var mount: StringName = mounts[i % 3] if _rng.randf() < mounted_frac else &""
		var p := Vector3(_rng.randf_range(-side, side), 0, _rng.randf_range(-side, side))
		var s := _spawn(m, p, _rng.randf() * TAU, &"Walk" if mount == &"" else &"Ride", mount, i % 2)
		if mount != &"":
			s.play_mount(&"Trot" if i % 2 else &"Walk", 1.0, true)
		s.user["lab.speed"] = 1.4 if mount == &"" else (4.0 if i % 2 else 1.7)
		s.blood = _rng.randf() * 0.6
		moving.append(s)
	for i in nc:
		var p := Vector3(_rng.randf_range(-side, side), 0, _rng.randf_range(-side, side))
		var mount: StringName = mounts[i % 3] if _rng.randf() < 0.08 else &""
		var s := _spawn(models[i % models.size()], p, _rng.randf() * TAU, &"Death1", mount, i % 2)
		s.alive = false
		s.death_time = -100.0
		s.play(&"Death1" if i % 2 else &"Death2", 1.0, true)
		s.anim_t0 = -100.0
		if mount != &"":
			s.play_mount(&"Death", 1.0, true)
			s.mount_anim_t0 = -100.0
		s.blood = 0.5 + _rng.randf() * 0.5
		s.gore = Soldier.GORE_HEAD if _rng.randf() < 0.1 else 0


func _api() -> void:
	var cr = Game.crowd
	var fails := 0
	var foot := _spawn(&"Knight", Vector3(-1.2, 0, 0), 0.0)
	var rider := _spawn(&"Faris", Vector3(1.5, 0, 0), PI * 0.5, &"Ride", &"Destrier")
	var hidden := _spawn(&"Archer", Vector3(0, 0, -2), 0.0)
	var reg := Regiment.new()
	reg.soldiers = [foot, hidden]
	foot.regiment = reg
	hidden.regiment = reg
	await get_tree().process_frame
	var checks := []
	checks.append(["clip_length Walk > 0", cr.clip_length(&"Knight", &"Walk") > 0.0])
	checks.append(["clip_length unknown model falls back", cr.clip_length(&"NoSuchModel", &"Walk") > 0.0])
	var dw := 1.26
	var am = JSON.parse_string(FileAccess.get_file_as_string("res://assets/animals/manifest.json")) if FileAccess.file_exists("res://assets/animals/manifest.json") else null
	if am is Dictionary and am.get("Destrier") is Dictionary and am.Destrier.get("clips") is Dictionary and am.Destrier.clips.get("Walk") is Dictionary:
		dw = float(am.Destrier.clips.Walk.get("length", dw))
	checks.append(["mount_clip_length Destrier Walk ~%.2f (manifest)" % dw, absf(cr.mount_clip_length(&"Destrier", &"Walk") - dw) < 0.1])
	var head: Vector3 = cr.bone_world(foot, &"Head")
	checks.append(["bone_world Head on foot %s" % head, absf(head.y - foot.pos.y - 1.6) < 0.25 and Vector2(head.x - foot.pos.x, head.z - foot.pos.z).length() < 0.4])
	var rhead: Vector3 = cr.bone_world(rider, &"Head")
	checks.append(["bone_world rider Head %s" % rhead, rhead.y - rider.pos.y > 2.0 and rhead.y - rider.pos.y < 2.8])
	var hand: Vector3 = cr.bone_world(foot, &"Hand.R")
	checks.append(["bone_world Hand.R %s" % hand, hand.distance_to(foot.pos) > 0.3 and hand.distance_to(foot.pos) < 2.0])
	var sk: Node3D = cr.make_skinned(&"Knight")
	var skel := sk.find_children("*", "Skeleton3D", true, false) if sk else []
	var aps := sk.find_children("*", "AnimationPlayer", true, false) if sk else []
	checks.append(["make_skinned has Skeleton3D", skel.size() == 1])
	var loop_ok := true
	if aps.size() > 0:
		var ap: AnimationPlayer = aps[0]
		for n in ap.get_animation_list():
			var an := ap.get_animation(n)
			var want_loop: bool = not (StringName(n) in Defs.ONE_SHOT_CLIPS or StringName(n) in Defs.DEATH_CLIPS)
			if (an.loop_mode != Animation.LOOP_NONE) != want_loop:
				loop_ok = false
	checks.append(["make_skinned loop modes", loop_ok])
	var mk: Node3D = cr.make_mount(&"Camel")
	checks.append(["make_mount Camel", mk != null and mk.find_children("*", "Skeleton3D", true, false).size() == 1])
	if sk:
		sk.free()
	if mk:
		mk.free()
	cr.set_regiment_highlight(reg, Color(1.0, 0.85, 0.2, 1.0))
	hidden.visible = false
	cr._force.append(hidden.render_handle)
	await get_tree().process_frame
	await get_tree().process_frame
	var st: Dictionary = cr.stats()
	checks.append(["stats soldiers == 3 (%d)" % st.soldiers, st.soldiers == 3])
	checks.append(["stats instances == 4 (%d)" % st.instances, st.instances == 4])
	for c in checks:
		print("API %s %s" % ["PASS" if c[1] else "FAIL", c[0]])
		if not c[1]:
			fails += 1
	print("API DONE fails=%d" % fails)


func _process(delta: float) -> void:
	if not Game.running:
		return
	var dt := Game.step(delta)
	if scenario == "bench":
		for s in moving:
			if not s.alive:
				continue
			s.yaw += dt * 0.15
			var spd: float = s.user["lab.speed"]
			s.pos += Vector3(sin(s.yaw), 0, cos(s.yaw)) * spd * dt
			s.pos.y = Game.terrain.height(s.pos.x, s.pos.z)
			if _rng.randf() < 0.002:
				s.play(&"RideAttack" if s.mount != &"" else (&"Attack1" if _rng.randf() < 0.5 else &"Attack2"), 1.0, true)
			elif s.anim != &"Walk" and s.anim != &"Ride" and Game.time - s.anim_t0 > 1.0:
				s.play(&"Ride" if s.mount != &"" else &"Walk")
	if Game.flag("bench"):
		_frames += 1
		_bench_t += delta
		if _bench_t >= 1.0:
			var st: Dictionary = Game.crowd.stats()
			print("CROWD_BENCH fps=%d crowd_ms=%.2f peak_ms=%.2f updates=%d instances=%d batches=%d near=%d mid=%d far=%d draw_calls=%d prims=%d" % [
				Engine.get_frames_per_second(), st.cpu_ms, st.cpu_peak_ms, st.updates, st.instances, st.batches,
				st.near, st.mid, st.far,
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
			_bench_t = 0.0
			_frames = 0
