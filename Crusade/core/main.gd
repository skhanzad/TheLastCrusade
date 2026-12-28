extends Node
## Root of Main.tscn. Shows the main menu (res://ui/menu.tscn when it exists) or, with
## `--battle` / `--mode X` on the command line, jumps straight into a battle.

func _ready() -> void:
	var first := not Game.has_meta("launched")
	Game.set_meta("launched", true)
	if first and Game.flag("campaign"):
		Game.to_campaign.call_deferred()
		return
	if (first and (Game.flag("battle") or Game.flag("mode"))) or not ResourceLoader.exists("res://ui/menu.tscn"):
		Game.setup = null   # Battle builds it from the command line
		get_tree().change_scene_to_file.call_deferred("res://Battle.tscn")
		return
	_menu_audio()
	add_child((load("res://ui/menu.tscn") as PackedScene).instantiate())


func _menu_audio() -> void:
	## Battle.tscn builds its own audio module; the menu needs one for music and UI clicks.
	## It is freed with this scene; Game.start_battle() clears the reference first.
	if Game.stubbed("audio") or not ResourceLoader.exists("res://audio/audio.gd"):
		return
	var a: AudioApi = (load("res://audio/audio.gd") as GDScript).new()
	a.name = "MenuAudio"
	add_child(a)
	Game.audio = a
	a.start()
	a.music(&"menu")
