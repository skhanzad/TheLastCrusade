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
	return s


func _module(key: String) -> Node:
	var entry: Array = modules()[key]
	var path: String = entry[0]
	var node: Node
	if not Game.stubbed(key) and ResourceLoader.exists(path):
		var script: Script = load(path)
		if script and script.can_instantiate():
			node = script.new()
		else:
			push_error("Module %s failed to load, using stub" % path)
	if node == null:
		node = (entry[1] as GDScript).new()
		print("MODULE %s: stub" % key)
	else:
		print("MODULE %s: %s" % [key, path])
	node.name = key.capitalize()
	add_child(node)
	return node


func _build(setup: BattleSetup) -> void:
	var t0 := Time.get_ticks_msec()
	Game.loading_progress.emit("Shaping the land", 0.05)
	await get_tree().process_frame
	Game.terrain = _module("terrain")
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
	await Game.crowd.start()
	Game.fx.start()
	Game.audio.start()
	Game.sim.start()
	Game.economy.start()
	Game.avatar.start()
	Game.command.start()
	print("TIMING modules %d ms" % (Time.get_ticks_msec() - t0))

	Game.loading_progress.emit("Raising banners", 0.85)
	await get_tree().process_frame
	Game.economy.setup_battle(setup)
	print("TIMING setup %d ms  soldiers=%d regiments=%d buildings=%d" % [
		Time.get_ticks_msec() - t0, Game.sim.soldiers.size(), Game.sim.regiments.size(), Game.economy.buildings.size()])

	Game.loading_progress.emit("", 1.0)
	Game.running = true
	Game.battle_started.emit(setup)
	print("BATTLE_READY mode=%s biome=%s seed=%d" % [setup.mode, setup.biome, setup.seed])
