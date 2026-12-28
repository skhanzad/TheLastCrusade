class_name AvatarApi
extends Node3D
## CONTRACT for embodiment (res://avatar/avatar.gd must `extends AvatarApi`).
## Mount & Blade style: the player takes over one Soldier (any unit, any rank, on foot,
## on a horse or on a camel). While embodied:
##   s.embodied = true (sim skips its AI steering), s.visible = false (crowd hides the
##   instance; the avatar draws a full skinned model + mount), the avatar writes
##   s.pos / s.yaw / s.anim each frame so the sim, fx and regiment see the body move.
## Combat goes through Game.sim.damage()/fire_projectile() so hits, deaths, blood,
## sounds and morale all behave as for AI soldiers. If the body dies, offer the next
## man in the regiment or return to the command view.
## Runs in _process with process_priority = -15 (input before the sim).
## Base class: cannot embody.

var soldier: Soldier


func start() -> void:
	process_priority = -15


func can_embody(_s: Soldier) -> bool:
	return false


func embody(_s: Soldier) -> bool:
	return false


func release() -> void:
	soldier = null


func is_active() -> bool:
	return soldier != null
