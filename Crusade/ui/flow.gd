extends RefCounted
## Screen flow between the main menu and battles. All static.
## Usage: const Flow = preload("res://ui/flow.gd"); Flow.start_battle(setup)

const MENU_SCENE := "res://ui/menu.tscn"
const Loading = preload("res://ui/loading.gd")


static func _tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


static func _reset_state() -> void:
	Game.running = false
	Game.paused = false
	Game.time_scale = 1.0


## Show the loading screen and switch to the Battle scene.
static func start_battle(setup: BattleSetup) -> void:
	_reset_state()
	Loading.show_for(setup)
	Game.start_battle(setup)


## Restart the current battle with the same setup.
static func restart() -> void:
	var s: BattleSetup = null
	if Game.setup:
		s = Game.setup.duplicate(true) as BattleSetup
	if s == null:
		s = BattleSetup.conquest()
	start_battle(s)


static func to_menu() -> void:
	# battles fought for the grand campaign return to the campaign map (leaving early = defeat)
	if CampaignBridge.active():
		CampaignBridge.finish(Game.winner if not Game.running else -1)
		return
	_reset_state()
	var t := _tree()
	if t:
		t.change_scene_to_file(MENU_SCENE)


static func quit() -> void:
	_reset_state()
	var t := _tree()
	if t:
		t.quit(0)
