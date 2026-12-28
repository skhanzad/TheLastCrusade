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
