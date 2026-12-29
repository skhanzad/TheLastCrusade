extends Node3D
## Root of Battle.tscn. Builds the modules in a fixed order, falling back to the API
## base class when a module script is missing or stubbed (`--stub sim,fx`).
## Owned by the integrator.

static func modules() -> Dictionary:
	return {
		"terrain": ["res://world/world.gd", TerrainApi],
		"crowd": ["res://render/crowd.gd", CrowdApi],
		"fx": ["res://fx/fx.gd", FxApi],
		"audio": ["res://audio/audio.gd", AudioApi],
		"sim": ["res://sim/sim.gd", SimApi],
		"economy": ["res://rts/economy.gd", EconomyApi],
		"avatar": ["res://avatar/avatar.gd", AvatarApi],
		"command": ["res://ui/command.gd", CommandApi],
	}


func _ready() -> void:
	var setup: BattleSetup = Game.setup if Game.setup else _setup_from_args()
	Game.begin(setup, self)
	await _build(setup)


static func _setup_from_args() -> BattleSetup:
	var mode := Game.arg("mode", "conquest")
	var s: BattleSetup = BattleSetup.quick_field(float(Game.arg("scale", "1"))) if mode == "field" else BattleSetup.conquest()
	s.mode = StringName(mode)
	s.seed = int(Game.arg("seed", str(s.seed)))
	s.biome = StringName(Game.arg("biome", String(s.biome)))
	s.map_size = float(Game.arg("size", str(s.map_size)))
	s.army_scale = float(Game.arg("scale", str(s.army_scale)))
	if Game.args.has("time"):
		s.time_of_day = float(Game.arg("time"))
	if Game.flag("nogore"):
		s.gore = false
	if Game.args.has("side"):
		# --side crusader|sultanate|0|1: which side the player commands
		var want := String(Game.arg("side"))
		for i in s.sides.size():
			var sd: Dictionary = s.sides[i]
			var mine := want == str(i) or want == String(sd.get("culture", &""))
			sd["player"] = mine
			sd["ai"] = not mine
	return s


var _prefetched: PackedStringArray = []
var _vsync_restore := -1


func _restore_vsync() -> void:
	if _vsync_restore >= 0:
		DisplayServer.window_set_vsync_mode(_vsync_restore as DisplayServer.VSyncMode)
		_vsync_restore = -1


func _exit_tree() -> void:
	_restore_vsync()   # left while still loading


func _prefetch(setup: BattleSetup) -> void:
	## Setup perf: compile the module scripts and load the soldier models on loader threads
	## while the terrain builds (about 1.7 s of script compiling and GLB loading overlapped).
	## `--no-prefetch` turns it off.
	if Game.flag("no-prefetch"):
		return
	var paths: PackedStringArray = []
	for key: String in modules():
		if key != "terrain" and not Game.stubbed(key):
			paths.append(modules()[key][0])
	if not Game.stubbed("crowd"):
		# the bodies the crowd will bake (same choice as crowd._wanted_models: units of the
		# cultures in play); a wrong guess only costs a load
		var cultures := []
		for sd: Dictionary in setup.sides:
			cultures.append(sd.get("culture", &"crusader"))
		var models: Array[StringName] = []
		for k in Defs.UNITS:
			var d: Dictionary = Defs.UNITS[k]
			if d.get("culture", &"") in cultures or d.get("culture", &"") == &"any":
				for m in [d.get("model", &""), d.get("leader_model", &"")] + d.get("alt_models", []):
					if m != &"" and Defs.MODELS.has(m) and not (m in models):
						models.append(m)
		for c in cultures:
			for f in ["crew_model", "banner_model"]:
				var m: StringName = Defs.CULTURES.get(c, {}).get(f, &"")
				if m != &"" and not (m in models):
					models.append(m)
		for m in models:
			for p in [Defs.model_path(m), Defs.far_model_path(m)]:
				if not (p in paths):
					paths.append(p)
	for p in paths:
		if ResourceLoader.exists(p) and ResourceLoader.load_threaded_request(p, "", true) == OK:
			_prefetched.append(p)


func _release_prefetch() -> void:
	## Drops this node's hold on the prefetched resources (each request needs one get).
	for p in _prefetched:
		if ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			ResourceLoader.load_threaded_get(p)
	_prefetched.clear()


func _module(key: String) -> Node:
	var entry: Array = modules()[key]
	var path: String = entry[0]
	var node: Node
	var t0 := Time.get_ticks_msec()
	if not Game.stubbed(key) and ResourceLoader.exists(path):
		var script: Script
		var i := _prefetched.find(path)
		if i >= 0:
			_prefetched.remove_at(i)
			script = ResourceLoader.load_threaded_get(path) as Script
		if script == null:
			script = load(path)
		if script and script.can_instantiate():
			node = script.new()
		else:
			push_error("Module %s failed to load, using stub" % path)
	var t1 := Time.get_ticks_msec()
	if node == null:
		node = (entry[1] as GDScript).new()
		print("MODULE %s: stub" % key)
	node.name = key.capitalize()
	add_child(node)
	if node.get_script() != entry[1]:
		print("MODULE %s: %s (load %d ms, ready %d ms)" % [key, path, t1 - t0, Time.get_ticks_msec() - t1])
	return node


func _build(setup: BattleSetup) -> void:
	var t0 := Time.get_ticks_msec()
	# Setup perf: the build yields a frame about 45 times (loading screen); with vsync each
	# costs a full refresh, so loading runs unsynced and the player's mode comes back after.
	var vsync := DisplayServer.window_get_vsync_mode()
	if vsync != DisplayServer.VSYNC_DISABLED and not Game.flag("load-vsync"):
		_vsync_restore = vsync
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Game.loading_progress.emit("Shaping the land", 0.05)
	await get_tree().process_frame
	Game.terrain = _module("terrain")
	if Game.terrain.has_method(&"warm_scripts"):
		Game.terrain.call(&"warm_scripts")   # compile its scripts before the loader threads take the GDScript lock
	_prefetch(setup)
	await Game.terrain.build(setup)
	print("TIMING terrain %d ms" % (Time.get_ticks_msec() - t0))

	Game.loading_progress.emit("Charting roads", 0.45)
	await get_tree().process_frame
	Game.nav = NavGrid.new()
	Game.nav.setup(setup.map_size, 4.0)
	Game.nav.bake_from_terrain(Game.terrain)
	print("TIMING nav %d ms" % (Time.get_ticks_msec() - t0))

	Game.loading_progress.emit("Mustering the hosts", 0.6)
	await get_tree().process_frame
	Game.crowd = _module("crowd")
	Game.fx = _module("fx")
	Game.audio = _module("audio")
	Game.sim = _module("sim")
	Game.economy = _module("economy")
	Game.avatar = _module("avatar")
	Game.command = _module("command")
	var tm := Time.get_ticks_msec()
	var parts := {}
	await Game.crowd.start()
	parts["crowd"] = Time.get_ticks_msec() - tm
	_release_prefetch()
	for key in ["fx", "audio", "sim", "economy", "avatar", "command"]:
		tm = Time.get_ticks_msec()
		(Game.get(key) as Node).call(&"start")
		parts[key] = Time.get_ticks_msec() - tm
	print("TIMING modules %d ms %s" % [Time.get_ticks_msec() - t0, parts])

	Game.loading_progress.emit("Raising banners", 0.85)
	await get_tree().process_frame
	Game.economy.setup_battle(setup)
	print("TIMING setup %d ms  soldiers=%d regiments=%d buildings=%d" % [
		Time.get_ticks_msec() - t0, Game.sim.soldiers.size(), Game.sim.regiments.size(), Game.economy.buildings.size()])
	await _prewarm_materials()

	_restore_vsync()
	Game.loading_progress.emit("", 1.0)
	Game.running = true
	Game.battle_started.emit(setup)
	print("BATTLE_READY mode=%s biome=%s seed=%d" % [setup.mode, setup.biome, setup.seed])
	if Game.args.has("dump-nodes"):
		_dump_nodes(Game.arg("dump-nodes"))
	# Dev: `--campaign-return-after S` leaves a campaign battle after S game seconds (or when it
	# ends) and returns to the campaign map with the result (headless bridge tests).
	if Game.args.has("campaign-return-after") and CampaignBridge.active():
		var limit := float(Game.arg("campaign-return-after", "60"))
		Game.battle_ended.connect(func(_w: int) -> void: CampaignBridge.finish.call_deferred(Game.winner), CONNECT_ONE_SHOT)
		while is_inside_tree() and Game.running and Game.time < limit:
			await get_tree().process_frame
		if is_inside_tree() and Game.running and CampaignBridge.active():
			print("CAMPAIGN_RETURN time=%.1f" % Game.time)
			CampaignBridge.finish(-1)


# --- dev: frame-time monitor (`--bench` or `--hitch`) ---------------------------------
# Prints HITCH lines for frames over 25 ms (with pipeline compiles and sim time, to tell
# shader compiles from GC or sim spikes) and a FRAMES summary every 10 s (avg, 1% low, max).
var _ft := PackedFloat32Array()
var _ft_t := 0.0
var _hitches := 0
var _pipe_prev := 0


func _process(delta: float) -> void:
	if not Game.running or not (Game.flag("bench") or Game.flag("hitch")):
		return
	var ms := delta * 1000.0
	_ft.append(ms)
	var pipes := 0
	for k in [RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH,
			RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW,
			RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION]:
		pipes += RenderingServer.get_rendering_info(k)
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	if ms > 25.0 and _ft.size() > 3 and _hitches < 60:
		_hitches += 1
		# cpu = main-thread process + physics; gpu = viewport render time (previous frame)
		print("HITCH t=%.1f frame=%.1f ms pipelines+%d sim=%.1f ms cpu=%.1f gpu=%.1f" % [Game.time, ms, pipes - _pipe_prev,
			(Game.sim.get(&"sim_us") if Game.sim and Game.sim.get(&"sim_us") != null else 0.0) / 1000.0,
			(Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0,
			RenderingServer.viewport_get_measured_render_time_gpu(vp)])
	_pipe_prev = pipes
	_ft_t += delta
	if _ft_t >= 10.0:
		var sorted := _ft.duplicate()
		sorted.sort()
		var n := sorted.size()
		var sum := 0.0
		var over := 0
		for v in sorted:
			sum += v
			if v > 25.0:
				over += 1
		# 1% low = average fps over the slowest 1% of frames
		var k := maxi(1, n / 100)
		var slow := 0.0
		for i in range(n - k, n):
			slow += sorted[i]
		print("FRAMES n=%d avg=%.2f ms p99=%.2f ms max=%.1f ms 1%%low=%.0f fps over25=%d pipelines=%d" % [n, sum / n,
			sorted[mini(n - 1, int(n * 0.99))], sorted[n - 1], 1000.0 / (slow / k), over, pipes])
		_ft.clear()
		_ft_t = 0.0


## Perf: compile the shaders of effects that first appear mid-battle (collapse sections and
## rubble, debris, damage overlay, flames, fire cards, dust, decals) behind the loading screen:
## every spatial shader in fx/shaders and assets/buildings/look, plus the materials the fx module
## built at start, is drawn for two frames on a tiny quad and a one-instance MultiMesh (both
## render variants, shadow pass included) in front of the camera. Off with `--no-prewarm`;
## skipped headless.
func _prewarm_materials() -> void:
	if Game.flag("no-prewarm") or DisplayServer.get_name() == "headless":
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var t0 := Time.get_ticks_msec()
	var mats: Array[Material] = []
	var seen := {}
	for dir in ["res://fx/shaders", "res://assets/buildings/look"]:
		for f in DirAccess.get_files_at(dir):
			if not f.ends_with(".gdshader"):
				continue
			var sh := load(dir.path_join(f)) as Shader
			if sh and sh.get_mode() == Shader.MODE_SPATIAL:
				var sm := ShaderMaterial.new()
				sm.shader = sh
				_prewarm_add(sm, mats, seen)
	if Game.fx:
		_prewarm_collect(Game.fx, mats, seen, 0)
	var holder := Node3D.new()
	holder.name = "Prewarm"
	add_child(holder)
	holder.global_transform = Transform3D(cam.global_basis, cam.global_position - cam.global_basis.z * 4.0)
	var quad := QuadMesh.new()
	quad.size = Vector2(0.05, 0.05)
	for i in mats.size():
		var off := Vector3((i % 16 - 8) * 0.06, (i / 16 - 2) * 0.06, 0.0)
		var mi := MeshInstance3D.new()
		mi.mesh = quad
		mi.material_override = mats[i]
		mi.position = off
		holder.add_child(mi)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = quad
		mm.instance_count = 1
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = mats[i]
		mmi.position = off + Vector3(0.0, 0.0, -0.1)
		holder.add_child(mmi)
	var pipes := _pipelines()
	await get_tree().process_frame
	await get_tree().process_frame
	holder.queue_free()
	print("PREWARM %d materials, %d pipelines compiled, %d ms" % [mats.size(), _pipelines() - pipes, Time.get_ticks_msec() - t0])


func _prewarm_add(m: Material, mats: Array[Material], seen: Dictionary) -> void:
	if m == null or seen.has(m.get_instance_id()) or mats.size() >= 256:
		return
	seen[m.get_instance_id()] = true
	if m is ShaderMaterial:
		var sh := (m as ShaderMaterial).shader
		if sh == null or sh.get_mode() != Shader.MODE_SPATIAL:
			return
	elif not (m is BaseMaterial3D):
		return   # particle process and canvas materials are not drawn on meshes
	mats.append(m)


func _prewarm_collect(n: Node, mats: Array[Material], seen: Dictionary, depth: int) -> void:
	## Materials held in script variables (single, arrays, dictionaries) and on geometry.
	for p in n.get_property_list():
		if not (int(p.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var v = n.get(p.name)
		if v is Material:
			_prewarm_add(v, mats, seen)
		elif v is Array or v is Dictionary:
			for e in (v.values() if v is Dictionary else v):
				if e is Material:
					_prewarm_add(e, mats, seen)
	if n is GeometryInstance3D:
		_prewarm_add((n as GeometryInstance3D).material_override, mats, seen)
	if depth < 2:
		for c in n.get_children():
			_prewarm_collect(c, mats, seen, depth + 1)


func _pipelines() -> int:
	var total := 0
	for k in [RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH,
			RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW,
			RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION]:
		total += RenderingServer.get_rendering_info(k)
	return total


## Dev: `--dump-nodes <abs.json>` writes every resource node, keep and map size (layout checks).
func _dump_nodes(path: String) -> void:
	var out := {"size": Game.terrain.map_size if Game.terrain else 0.0, "nodes": [], "buildings": []}
	for n: ResourceNode in Game.resource_nodes:
		out.nodes.append([String(n.kind), snappedf(n.pos.x, 0.1), snappedf(n.pos.z, 0.1), n.amount])
	for b: Building in (Game.economy.buildings if Game.economy else []):
		out.buildings.append([String(b.type), b.faction, snappedf(b.pos.x, 0.1), snappedf(b.pos.z, 0.1)])
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(out))
		print("DUMP_NODES %d -> %s" % [out.nodes.size(), path])
