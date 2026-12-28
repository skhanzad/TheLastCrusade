class_name AudioApi
extends Node
## CONTRACT for sound (res://audio/audio.gd must `extends AudioApi`).
## Audio REACTS TO GAME SIGNALS on its own (hits, deaths, blocks, missiles, impacts,
## charges, building damage/collapse, engine fire, messages) with throttling so a
## 3000-man melee is a roar, not 3000 clips. Others call play() for anything else.
## Sound bank names are listed in ARCHITECTURE.md §Audio. Base class: silent.

func start() -> void:
	pass


## 3D one-shot from the named bank (random variation inside). Ignored if too far/too many.
func play(_name: StringName, _pos: Vector3, _volume_db := 0.0, _pitch := 1.0) -> void:
	pass


## Non-positional (UI, stingers).
func play_ui(_name: StringName, _volume_db := 0.0) -> void:
	pass


## Positional loop (fire, mill, ambience). Returns an id for stop_loop.
func loop(_name: StringName, _pos: Vector3, _volume_db := 0.0) -> int:
	return -1


func stop_loop(_id: int) -> void:
	pass


## &"menu" &"peace" &"tension" &"battle" &"victory" &"defeat"
func music(_state: StringName) -> void:
	pass


func set_master_volume(_linear: float) -> void:
	pass


## Re-read volumes and options from user://settings.cfg (settings menu calls this).
func reload_settings() -> void:
	pass
