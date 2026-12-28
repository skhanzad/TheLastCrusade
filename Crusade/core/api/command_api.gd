class_name CommandApi
extends Node
## CONTRACT for the player's general's-eye view (res://ui/command.gd must `extends CommandApi`).
## Owns: RTS camera (ground level to bird's eye), selection (click, box, double-click,
## control groups), orders (right-click move/attack, drag formation width, hotkeys),
## building placement UI (ghost, wall drag), HUD (resources, minimap, regiment cards,
## build/train panels, notifications), pause/settings/victory screens, and the key
## that hands control to the avatar (embody the selected soldier/general).
## This base: WASD/QE/wheel camera, left-click select regiment, right-click move.

var camera: Camera3D
var selected: Array[Regiment] = []
var selected_workers: Array[Soldier] = []
var selected_building: Building
var enabled := true

var _focus := Vector3.ZERO
var _dist := 90.0
var _yaw := 0.0
var _pitch := -0.9


func start() -> void:
	camera = Camera3D.new()
	camera.far = 6000.0
	camera.fov = 55.0
	Game.battle.add_child(camera)
	camera.current = true
	# Factions get their start positions in economy.setup_battle(), after start().
	Game.battle_started.connect(func(_s: BattleSetup) -> void:
		var me := Game.player()
		if me:
			_focus = me.start_pos
			_yaw = me.start_yaw + PI)
	if Game.args.has("cam"):
		var v := Game.arg("cam").split_floats(",")
		if v.size() >= 6:
			camera.global_position = Vector3(v[0], v[1], v[2])
			camera.look_at(Vector3(v[3], v[4], v[5]))
			enabled = false


## Fly the camera to look at pos (distance < 0 keeps the current zoom).
func focus(pos: Vector3, distance := -1.0) -> void:
	_focus = pos
	if distance > 0.0:
		_dist = distance


func select(regs: Array, add := false) -> void:
	if not add:
		for r in selected:
			r.selected = false
		selected.clear()
	for r: Regiment in regs:
		if r not in selected:
			selected.append(r)
			r.selected = true
	Game.selection_changed.emit()


## Enable/disable RTS input and camera (the avatar takes over).
func set_enabled(on: bool) -> void:
	enabled = on
	if on and camera:
		camera.current = true


## Toast message (also listens to Game.message).
func notify(text: String, _pos := Vector3.INF, _kind: StringName = &"info") -> void:
	print("NOTIFY ", text)


func _process(delta: float) -> void:
	if not enabled or camera == null:
		return
	var move := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): move.z -= 1
	if Input.is_key_pressed(KEY_S): move.z += 1
	if Input.is_key_pressed(KEY_A): move.x -= 1
	if Input.is_key_pressed(KEY_D): move.x += 1
	if Input.is_key_pressed(KEY_Q): _yaw += delta * 1.5
	if Input.is_key_pressed(KEY_E): _yaw -= delta * 1.5
	_focus += Basis(Vector3.UP, _yaw) * move * delta * (_dist * 0.8 + 10.0)
	_focus = Game.terrain.ground(Game.terrain.clamp_to_map(_focus))
	var off := Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, _pitch) * Vector3(0, 0, _dist)
	camera.global_position = _focus + off
	camera.look_at(_focus)


func _unhandled_input(e: InputEvent) -> void:
	if not enabled or camera == null:
		return
	if e is InputEventMouseButton and e.pressed:
		match e.button_index:
			MOUSE_BUTTON_WHEEL_UP: _dist = maxf(8.0, _dist * 0.88)
			MOUSE_BUTTON_WHEEL_DOWN: _dist = minf(900.0, _dist * 1.13)
			MOUSE_BUTTON_LEFT:
				var p := _ground_at(e.position)
				var r := Game.sim.regiment_at(p, 6.0) if p != Vector3.INF else null
				select([r] if r and r.faction == Game.player_id() else [], e.shift_pressed)
			MOUSE_BUTTON_RIGHT:
				var p := _ground_at(e.position)
				if p != Vector3.INF and selected:
					var foe := Game.sim.regiment_at(p, 6.0)
					if foe and foe.faction != Game.player_id():
						Game.sim.order_attack(selected, foe)
					else:
						var c: Vector3 = selected[0].center
						Game.sim.order_move(selected, p, atan2(p.x - c.x, p.z - c.z), -1.0, e.double_click)


func _ground_at(screen: Vector2) -> Vector3:
	return Game.terrain.pick(camera.project_ray_origin(screen), camera.project_ray_normal(screen))
