class_name CrowdApi
extends Node3D
## CONTRACT for the crowd renderer (res://render/crowd.gd must `extends CrowdApi`).
## Draws every Soldier (and its mount) from its render block: pos, yaw, anim, anim_t0,
## anim_speed, mount_anim*, blood, gore, visible, tint. Corpses keep their final pose.
## Auto-registers through Game.soldier_spawned / Game.soldier_removed.
## Runs in _process with process_priority = 10 (after the sim).
## This base draws faction-coloured capsules (riders get a box mount) as a fallback.

var _mm: MultiMesh
var _mmi: MultiMeshInstance3D
var _list: Array[Soldier] = []


func start() -> void:
	process_priority = 10
	Game.soldier_spawned.connect(register)
	Game.soldier_removed.connect(unregister)
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	var cap := CapsuleMesh.new()
	cap.radius = 0.28
	cap.height = 1.75
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	cap.material = mat
	_mm.mesh = cap
	_mmi = MultiMeshInstance3D.new()
	_mmi.multimesh = _mm
	_mmi.extra_cull_margin = 4000.0
	add_child(_mmi)


func register(s: Soldier) -> void:
	_list.append(s)


func unregister(s: Soldier) -> void:
	_list.erase(s)


## Seconds of a clip for a body model (sim uses it to time strikes/deaths).
func clip_length(_model: StringName, clip: StringName) -> float:
	return {&"Attack1": 1.0, &"Attack2": 0.9, &"Attack3": 1.0, &"Thrust": 0.9, &"Guard": 2.0, &"Block": 0.8, &"Hit": 0.5, &"Death1": 1.4, &"Death2": 1.6,
		&"Shoot": 1.6, &"RideAttack": 1.0, &"RideShoot": 1.6}.get(clip, 1.0)


func mount_clip_length(_mount: StringName, clip: StringName) -> float:
	return {&"Death": 1.8, &"Rear": 1.6}.get(clip, 1.0)


## Approximate world position of a bone at the soldier's current animation time.
## bone: &"Head" &"Neck" &"Hand.R" &"Hand.L" &"Chest" &"Hips" ...
func bone_world(s: Soldier, bone: StringName) -> Vector3:
	var h := 1.0
	match bone:
		&"Head": h = 1.65
		&"Neck": h = 1.5
		&"Chest", &"UpperChest": h = 1.3
		&"Hand.R", &"Hand.L": h = 1.0
		&"Hips": h = 1.0
	if s.is_mounted():
		h += Defs.MOUNTS[s.mount].seat - 0.95
	if not s.alive:
		h = 0.25
	return s.pos + Vector3.UP * h


## A full skinned scene (Skeleton3D + AnimationPlayer with every clip) for the avatar,
## ragdolls and portraits. Caller owns the node.
func make_skinned(model: StringName) -> Node3D:
	var p := Defs.model_path(model)
	if ResourceLoader.exists(p):
		return (load(p) as PackedScene).instantiate()
	return Node3D.new()


func make_mount(mount: StringName) -> Node3D:
	var p := Defs.animal_path(mount)
	if ResourceLoader.exists(p):
		return (load(p) as PackedScene).instantiate()
	return Node3D.new()


## Selection/hover highlight for a regiment (Color.TRANSPARENT clears).
func set_regiment_highlight(_r: Regiment, _color: Color) -> void:
	pass


func stats() -> Dictionary:
	return {"instances": _list.size()}


func _process(_delta: float) -> void:
	if _mm == null:
		return
	var n := _list.size()
	if _mm.instance_count < n:
		_mm.instance_count = maxi(64, n * 2)
	_mm.visible_instance_count = n
	for i in n:
		var s := _list[i]
		var t := Transform3D(Basis(Vector3.UP, s.yaw), s.pos + Vector3.UP * (0.875 + (1.0 if s.is_mounted() else 0.0)))
		if not s.alive:
			t = Transform3D(Basis(Vector3.UP, s.yaw) * Basis(Vector3.RIGHT, PI * 0.5), s.pos + Vector3.UP * 0.3)
		if not s.visible:
			t = t.scaled_local(Vector3.ZERO)
		_mm.set_instance_transform(i, t)
		var c := Defs.culture_color(Game.factions[s.faction].culture) if s.faction >= 0 else Color.GRAY
		if not s.alive:
			c = c.darkened(0.6)
		_mm.set_instance_color(i, c.lerp(Color(0.5, 0, 0), s.blood * 0.6))
