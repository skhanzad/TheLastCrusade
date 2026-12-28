class_name FxApi
extends Node3D
## CONTRACT for visual effects (res://fx/fx.gd must `extends FxApi`).
## Fx REACTS TO GAME SIGNALS on its own (connect them in start()):
##   soldier_hit -> blood spray/mist, soldier_died -> blood pool, gore gibs (with Game.setup.gore),
##   blocked -> sparks, projectile_impact -> dust/splinters/splash/fire, charge_impact -> dust,
##   building_damaged/building_stage_changed -> smoke/fire/cracks, building_destroyed -> collapse.
## Other modules call the methods below only for effects that have no signal.
## Runs in _process with process_priority = 20. Base class: silent no-ops.

func start() -> void:
	process_priority = 20


## Blood spray at a wound. dir = direction of the blow; amount ~ damage/40.
func blood_hit(_pos: Vector3, _dir: Vector3, _amount := 1.0, _kind: StringName = &"blade") -> void:
	pass


## Growing pool decal on the ground (corpses).
func blood_pool(_pos: Vector3, _size := 1.0) -> void:
	pass


## Sever a body part (Soldier.GORE_HEAD / GORE_ARM_R / GORE_ARM_L): sets s.gore, spawns the gib
## with physics, neck/stump fountain. Returns true if performed.
func dismember(_s: Soldier, _part: int, _dir: Vector3) -> bool:
	return false


## Projectile/blow hitting the world: dust, sparks, splinters, water splash by surface/kind.
func impact(_pos: Vector3, _normal: Vector3, _surface: StringName, _kind: StringName, _power := 1.0) -> void:
	pass


## Steel-on-steel or shield block.
func spark(_pos: Vector3, _dir: Vector3) -> void:
	pass


## Dust kicked up (cavalry, collapse, boulder).
func dust(_pos: Vector3, _radius: float, _amount := 1.0) -> void:
	pass


## Naphtha / fire pot / big crash.
func explosion(_pos: Vector3, _radius: float, _fire := false) -> void:
	pass


## Fire that burns until stopped (duration < 0) or for `duration` seconds. Returns an id.
## attach: optional node to follow (siege engine, building node).
func start_fire(_pos: Vector3, _radius: float, _intensity := 1.0, _duration := -1.0, _attach: Node3D = null) -> int:
	return -1


func set_fire(_id: int, _intensity: float) -> void:
	pass


func stop_fire(_id: int) -> void:
	pass


func smoke(_pos: Vector3, _size: float, _duration: float) -> void:
	pass


## Destruction sequence for a building. Economy calls this from destroy_building() and
## hands over b.node: fx animates the collapse (shake, sink, break, debris, dust, fire,
## leave rubble/ruin) and frees the node when done. Base: frees immediately.
func collapse(b: Building) -> void:
	if b.node:
		b.node.queue_free()
		b.node = null


## Flying debris chunks with physics. material_hint: &"stone" &"wood" &"plaster" &"mud".
func debris(_pos: Vector3, _count: int, _size: float, _material_hint: StringName, _force: float) -> void:
	pass


## Arrow/bolt stuck in the ground, a shield or a body (attach = victim; follows the corpse).
func stick_arrow(_pos: Vector3, _dir: Vector3, _attach: Soldier = null) -> void:
	pass


## Camera shake scaled by distance to the active camera.
func shake(_pos: Vector3, _strength: float) -> void:
	pass


## Physical ragdoll for a nearby death. Return true if handled (the fx module then sets
## s.visible = false and draws the ragdoll itself until it settles).
func ragdoll(_s: Soldier, _impulse: Vector3) -> bool:
	return false


## Blood splatter on the screen (embodied player hit or close gore).
func screen_blood(_amount: float) -> void:
	pass


func stats() -> Dictionary:
	return {}
