extends Node
## Autoload "Game": the hub. Shared state, module registry, event bus, test hooks.
## Contract: ARCHITECTURE.md. Owned by the integrator; agents must not edit.

# --------------------------------------------------------------------------
# Event bus. Emit from the module that owns the event; anyone may listen.
# --------------------------------------------------------------------------
signal loading_progress(stage: String, fraction: float)
signal battle_started(setup: BattleSetup)
signal battle_ended(winner: int)
signal soldier_spawned(s: Soldier)
signal soldier_removed(s: Soldier)          ## despawned/cleaned up (renderer drops it)
## Every successful hit on a soldier (melee, missile, crush). dir = travel direction of the blow.
signal soldier_hit(s: Soldier, attacker: Soldier, damage: float, hit_pos: Vector3, dir: Vector3, kind: StringName)
## kind: &"blade" (swords) &"chop" (axes, poleaxes) &"blunt" (maces, staves) &"pierce" (spears, lances)
##       &"arrow" &"bolt" &"crush" (boulders, collapse) &"fire" &"trample" (horses)
## Fx decides gore from kind + damage (e.g. chop/blade killing blows may sever a head).
signal soldier_died(s: Soldier, killer: Soldier, dir: Vector3, kind: StringName)
signal blocked(s: Soldier, attacker: Soldier, pos: Vector3)   ## parry / shield block (sparks, clang)
signal regiment_created(r: Regiment)
signal regiment_destroyed(r: Regiment)
signal regiment_routing(r: Regiment)
signal regiment_rallied(r: Regiment)
signal charge_impact(r: Regiment, pos: Vector3, strength: float)
signal missile_fired(kind: StringName, from: Vector3, to: Vector3, faction: int, count: int)
signal projectile_impact(kind: StringName, pos: Vector3, radius: float, faction: int, surface: StringName)
signal engine_fired(e: SiegeEngine)
signal engine_destroyed(e: SiegeEngine)
signal building_placed(b: Building)
signal building_completed(b: Building)
signal building_damaged(b: Building, amount: float, hit_pos: Vector3, kind: StringName)
signal building_stage_changed(b: Building, stage: int)
signal building_destroyed(b: Building)
signal resource_depleted(node: ResourceNode)
signal resources_changed(faction: int)
signal unit_trained(r: Regiment, b: Building)
signal message(text: String, faction: int, pos: Vector3, kind: StringName)
signal embodied_changed(s: Soldier)         ## null when the player leaves the body
signal selection_changed()

# --------------------------------------------------------------------------
# State
# --------------------------------------------------------------------------
var setup: BattleSetup
var factions: Array[Faction] = []
var resource_nodes: Array[ResourceNode] = []
var time := 0.0                 ## scaled game clock; also pushed to the `game_time` shader global
var time_scale := 1.0
var paused := false
var running := false            ## a battle is live
var winner := -1
var rng := RandomNumberGenerator.new()
var _uid := 0

# Modules (set by Battle). Never null during a battle: missing modules get the API base (stub).
var battle: Node3D
var terrain: TerrainApi
var nav: NavGrid
var sim: SimApi
var crowd: CrowdApi
var fx: FxApi
var audio: AudioApi
var economy: EconomyApi
var command: CommandApi
var avatar: AvatarApi

# Grand campaign (survives scene changes; null outside a campaign). See campaign/CAMPAIGN.md.
var campaign: CampaignState
var cmap: CampaignMapApi        ## set by the Campaign scene while it is open
var csim: CampaignSimApi
var cui: CampaignUiApi

# --------------------------------------------------------------------------
# Command line (user args after `--`)
# --------------------------------------------------------------------------
var args := {}
var _shot_times: Array = []
var _shot_path := ""
var _shot_index := 0
var _wall := 0.0
var _bench_t := 0.0
var _frames := 0


func _ready() -> void:
	process_priority = -1000
	process_mode = Node.PROCESS_MODE_ALWAYS
	_parse_args()
	rng.seed = int(args.get("seed", "1187")) ^ 0x5eed
	if args.has("shot"):
		_shot_path = args.shot
		var at := float(args.get("shot-at", "6"))
		var n := int(args.get("shots", "1"))
		var every := float(args.get("shot-every", "3"))
		for i in n:
			_shot_times.append(at + i * every)


func _parse_args() -> void:
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		var k: String = a[i]
		if k.begins_with("--"):
			k = k.substr(2)
			if k.contains("="):
				var parts := k.split("=", true, 1)
				args[parts[0]] = parts[1]
			elif i + 1 < a.size() and not a[i + 1].begins_with("--"):
				args[k] = a[i + 1]
				i += 1
			else:
				args[k] = "1"
		i += 1


func flag(name: String) -> bool:
	return args.has(name)


func arg(name: String, default := "") -> String:
	return args.get(name, default)


func stubbed(module: String) -> bool:
	## `--stub sim,fx` forces the API base class for those modules (isolation testing).
	return module in arg("stub").split(",", false) or arg("stub") == "all"


func _process(delta: float) -> void:
	if running and not paused:
		time += delta * time_scale
	RenderingServer.global_shader_parameter_set(&"game_time", time)
	_wall += delta
	_frames += 1
	if args.has("bench"):
		var now := Time.get_ticks_usec()
		if _bench_t <= 0.0:
			_bench_t = now
		elif now - _bench_t >= 1000000.0:
			print("BENCH fps=%d frame_ms=%.2f soldiers=%d regiments=%d draw_calls=%d prims=%d" % [
				Engine.get_frames_per_second(), (now - _bench_t) / 1000.0 / maxf(1.0, _frames),
				sim.soldiers.size() if sim else 0, sim.regiments.size() if sim else 0,
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
			_bench_t = now
			_frames = 0
	if running and _shot_index < _shot_times.size() and time >= _shot_times[_shot_index]:
		_take_shot()
	if args.has("quit-after") and _wall >= float(args["quit-after"]):
		print("QUIT_AFTER time=%.1f" % time)
		get_tree().quit(0)


func _take_shot() -> void:
	var img := get_viewport().get_texture().get_image()
	var p := _shot_path
	if _shot_times.size() > 1:
		p = p.get_basename() + "_%02d.png" % _shot_index
	if img:
		img.save_png(p)
		print("SHOT ", p)
	_shot_index += 1
	if _shot_index >= _shot_times.size() and not args.has("keep-running"):
		get_tree().quit(0)

# --------------------------------------------------------------------------
# Battle lifecycle
# --------------------------------------------------------------------------
func start_battle(s: BattleSetup) -> void:
	setup = s
	_clear_modules()
	get_tree().change_scene_to_file("res://Battle.tscn")


## Open the campaign map: a new campaign (state null: the Campaign scene builds one from
## Game.campaign_options) or the given/current one.
var campaign_options := {}
var campaign_load := ""              ## save path the campaign scene loads next (load_campaign)


## Open the campaign scene on a save file (main menu Continue / Load).
func load_campaign(path: String) -> void:
	campaign = null
	campaign_options = {}
	campaign_load = path
	to_campaign()


func start_campaign(state: CampaignState = null, options := {}) -> void:
	campaign_load = ""
	if state != null:
		campaign = state
	elif not options.is_empty():
		campaign = null
		campaign_options = options
	to_campaign()


## Switch to the campaign scene (after a battle CampaignBridge.finish() stores the result in
## campaign.user["pending_result"]; the scene applies it once the simulation is running).
func to_campaign() -> void:
	running = false
	paused = false
	time_scale = 1.0
	setup = null
	_clear_modules()
	cmap = null
	csim = null
	cui = null
	get_tree().change_scene_to_file("res://Campaign.tscn")


## Return to the main menu (pause menu "Quit to menu", end screens). A battle fought for the
## campaign returns to the campaign map instead (leaving early counts as a defeat).
func to_menu() -> void:
	if CampaignBridge.active():
		CampaignBridge.finish(winner if not running else -1)
		return
	cmap = null
	csim = null
	cui = null
	running = false
	paused = false
	time_scale = 1.0
	_clear_modules()
	get_tree().change_scene_to_file("res://Main.tscn")


func _clear_modules() -> void:
	## The current scene (and its modules) is about to be freed: drop every reference
	## so nothing calls into freed nodes while the next scene loads.
	running = false
	battle = null
	terrain = null
	nav = null
	sim = null
	crowd = null
	fx = null
	audio = null
	economy = null
	command = null
	avatar = null


func begin(s: BattleSetup, root: Node3D) -> void:
	## Called by Battle before modules are built.
	setup = s
	battle = root
	time = 0.0
	paused = false
	running = false
	winner = -1
	_uid = 0
	factions.clear()
	resource_nodes.clear()
	for i in s.sides.size():
		var side: Dictionary = s.sides[i]
		var f := Faction.new()
		f.id = i
		f.culture = side.get("culture", &"crusader")
		f.name = Defs.CULTURES[f.culture].name
		f.color = Defs.culture_color(f.culture)
		f.is_player = side.get("player", false) and not flag("autoplay")
		f.is_ai = side.get("ai", false) or flag("autoplay")
		f.resources = (side.get("resources", s.start_resources) as Dictionary).duplicate()
		factions.append(f)


func end_battle(win: int) -> void:
	if not running:
		return
	running = false
	winner = win
	battle_ended.emit(win)
	print("BATTLE_ENDED winner=%d time=%.1f" % [win, time])


func next_uid() -> int:
	_uid += 1
	return _uid


func player() -> Faction:
	for f in factions:
		if f.is_player:
			return f
	return factions[0] if factions else null


func player_id() -> int:
	var p := player()
	return p.id if p else 0


func faction(i: int) -> Faction:
	return factions[i] if i >= 0 and i < factions.size() else null


func enemies(a: int, b: int) -> bool:
	return a >= 0 and b >= 0 and a != b


func step(delta: float) -> float:
	## Scaled, pause-aware delta for module updates.
	return 0.0 if (paused or not running) else minf(delta, 0.1) * time_scale


func say(text: String, faction_id := -1, pos := Vector3.INF, kind: StringName = &"info") -> void:
	message.emit(text, faction_id, pos, kind)


func active_camera() -> Camera3D:
	return get_viewport().get_camera_3d()
