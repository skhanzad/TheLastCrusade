extends Node
## Scripted UI test, run inside a battle:  -- --mode field --ui-test orders
##                                         -- --mode conquest --ui-test build
## Simulates real input events (canvas coordinates via Viewport.push_input) for box
## select, right-drag battle lines, attack orders, hotkeys, building placement, wall drag
## and training, checks the results, saves screenshots to tools/out/ui/ and quits.
## Prints UI_TEST PASS/FAIL lines and UI_TEST_DONE fails=N.

const OUT := "res://tools/out/ui/"

var cmd: Node
var fails := 0
var _shots := DisplayServer.get_name() != "headless"


func _ready() -> void:
	_run.call_deferred()


func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _check(ok: bool, what: String) -> void:
	print("UI_TEST %s %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		fails += 1


func _shot(name: String) -> void:
	if not _shots:
		return
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var p := ProjectSettings.globalize_path(OUT + name + ".png")
	img.save_png(p)
	print("UI_SHOT ", p)


func _proj(p: Vector3) -> Vector2:
	return (cmd.camera as Camera3D).unproject_position(p)


func _mouse(button: int, pos: Vector2, pressed: bool, shift := false, dbl := false) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button as MouseButton
	e.position = pos
	e.global_position = pos
	e.pressed = pressed
	e.shift_pressed = shift
	e.double_click = dbl
	cmd.test_mouse = pos
	get_viewport().push_input(e, true)


func _move(pos: Vector2, rel := Vector2.ZERO) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.global_position = pos
	e.relative = rel
	cmd.test_mouse = pos
	get_viewport().push_input(e, true)


func _drag(button: int, a: Vector2, b: Vector2, steps := 8, shot := "") -> void:
	_mouse(button, a, true)
	await get_tree().process_frame
	for i in steps:
		var p := a.lerp(b, float(i + 1) / steps)
		_move(p, (b - a) / steps)
		await get_tree().process_frame
	await _wait(0.15)
	if shot != "":
		await _shot(shot)
	_mouse(button, b, false)
	await get_tree().process_frame


func _key(code: Key, ctrl := false) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.ctrl_pressed = ctrl
	e.pressed = true
	Input.parse_input_event(e)
	await get_tree().process_frame
	var u := e.duplicate() as InputEventKey
	u.pressed = false
	Input.parse_input_event(u)
	await get_tree().process_frame


func _run() -> void:
	while not Game.running:
		await get_tree().process_frame
	await _wait(1.0)
	match Game.arg("ui-test", "orders"):
		"build":
			await _test_build()
		"zoom":
			await _test_zoom()
		_:
			await _test_orders()
	print("UI_TEST_DONE fails=%d" % fails)
	get_tree().quit(0)


# -----------------------------------------------------------------------------
func _test_orders() -> void:
	var mine: Array = cmd.my_regiments()
	_check(mine.size() > 0, "player has regiments (%d)" % mine.size())
	if mine.is_empty():
		return
	# box-select around the projected centres of the first few regiments
	var rect := Rect2(_proj(mine[0].center), Vector2.ZERO)
	for i in mini(3, mine.size()):
		rect = rect.expand(_proj(mine[i].center))
	rect = rect.grow(30.0)
	await _drag(MOUSE_BUTTON_LEFT, rect.position, rect.end, 6)
	await _wait(0.2)
	_check(cmd.selected.size() >= 1, "box select picked %d regiments" % cmd.selected.size())
	# click select a single regiment on a soldier's body
	var r0: Regiment = mine[0]
	var body := _proj(r0.soldiers[0].pos + Vector3.UP * 1.0)
	_mouse(MOUSE_BUTTON_LEFT, body, true)
	await get_tree().process_frame
	_mouse(MOUSE_BUTTON_LEFT, body, false)
	await _wait(0.1)
	_check(cmd.selected.size() == 1 and cmd.selected[0] == r0, "click on a body selects its regiment (got %s, wanted %s)" % [cmd.selected[0].name if cmd.selected.size() > 0 else "none", r0.name])
	# Ctrl+A
	await _key(KEY_A, true)
	_check(cmd.selected.size() == mine.size(), "Ctrl+A selects the whole army (%d/%d)" % [cmd.selected.size(), mine.size()])
	# select 4 and draw a battle line ahead of them
	cmd.set_selection(mine.slice(0, mini(4, mine.size())), [], null, false)
	var c: Vector3 = cmd.selection_center()
	var f := Game.player()
	var fwd := Vector3(sin(f.start_yaw), 0, cos(f.start_yaw))
	var right := Vector3(-fwd.z, 0, fwd.x)
	var a: Vector3 = Game.terrain.ground(c + fwd * 45.0 - right * 70.0)
	var b: Vector3 = Game.terrain.ground(c + fwd * 45.0 + right * 70.0)
	var sa := _proj(a)
	var sb := _proj(b)
	# drag from screen-left to screen-right
	if sa.x > sb.x:
		var t := sa
		sa = sb
		sb = t
	await _drag(MOUSE_BUTTON_RIGHT, sa, sb, 10, "ui_drag")
	await _wait(0.1)
	var ok := true
	for r: Regiment in cmd.selected:
		if r.order != Regiment.Order.MOVE:
			ok = false
	_check(ok, "right-drag gives MOVE orders")
	var near := true
	for r: Regiment in cmd.selected:
		var a2 := Vector2(a.x, a.z)
		var d2 := (Vector2(b.x, b.z) - a2).normalized()
		var o2 := Vector2(r.order_pos.x, r.order_pos.z) - a2
		var line_d := absf(o2.cross(d2))
		if line_d > 6.0:
			near = false
	_check(near, "regiments placed on the drawn line")
	await _wait(0.4)
	await _shot("ui_orders")
	# attack the nearest enemy regiment by right-clicking a body
	var foe: Regiment = null
	var bd := 1e9
	for r: Regiment in Game.sim.regiments:
		if Game.enemies(r.faction, Game.player_id()) and r.alive_count() > 0:
			var d2: float = r.center.distance_squared_to(c)
			if d2 < bd:
				bd = d2
				foe = r
	if foe:
		cmd.focus(foe.center, 60.0)
		await _wait(1.2)
		var s := foe.alive_soldiers()[0]
		var p := _proj(s.pos + Vector3.UP * 1.1)
		_mouse(MOUSE_BUTTON_RIGHT, p, true)
		await get_tree().process_frame
		_mouse(MOUSE_BUTTON_RIGHT, p, false)
		await _wait(0.2)
		var att := true
		for r: Regiment in cmd.selected:
			if r.order != Regiment.Order.ATTACK or r.order_regiment != foe:
				att = false
		_check(att, "right-click on an enemy orders ATTACK")
		await _shot("ui_attack")
	# hotkeys
	await _key(KEY_H)
	var halted := true
	for r: Regiment in cmd.selected:
		if r.order == Regiment.Order.ATTACK:
			halted = false
	_check(halted, "H halts")
	await _key(KEY_G)
	_check((cmd.selected[0] as Regiment).stance == Regiment.Stance.HOLD_GROUND, "G sets guard")
	await _key(KEY_R)
	_check(bool((cmd.selected[0] as Regiment).user.get("ui.run", false)), "R toggles run")
	await _key(KEY_1, true)
	cmd.clear_selection()
	await _key(KEY_1)
	_check(cmd.selected.size() == mini(4, mine.size()), "control group 1 recall")
	await _key(KEY_B)
	await _wait(0.3)
	print("UI_TEST INFO embodied=", Game.avatar.is_active() if Game.avatar else false)
	if Game.avatar and Game.avatar.is_active():
		await _shot("ui_embodied")
		Game.avatar.release()
		await _wait(0.3)
		_check(cmd.enabled, "command re-enabled after release")
	await _key(KEY_F1)
	await _wait(0.2)
	await _shot("ui_help")
	await _key(KEY_F1)
	await _key(KEY_SPACE)
	_check(Game.paused, "Space pauses")
	await _wait(0.2)
	await _shot("ui_paused")
	await _key(KEY_SPACE)
	_check(not Game.paused, "Space resumes")


func _test_zoom() -> void:
	var mine: Array = cmd.my_regiments()
	if mine.is_empty():
		return
	cmd.set_selection([mine[1 % mine.size()]], [], null, false)
	var r: Regiment = mine[1 % mine.size()]
	cmd.rig.set_focus_now(Game.terrain.ground(r.center + Vector3(0, 0, 0)))
	cmd.rig.height_target = 4.0
	cmd.rig.height = 4.0
	cmd.rig.yaw = r.facing + PI + 0.5
	await _wait(1.5)
	await _shot("ui_ground")
	cmd.rig.height_target = 22.0
	await _wait(1.5)
	await _shot("ui_close")
	cmd.rig.height_target = 600.0
	await _wait(2.5)
	await _shot("ui_high")
	_check(cmd.camera.global_position.y > Game.terrain.height(cmd.camera.global_position.x, cmd.camera.global_position.z), "camera above ground")


func _test_build() -> void:
	var ws: Array = cmd.my_workers()
	_check(ws.size() > 0, "player has workers (%d)" % ws.size())
	if ws.is_empty():
		return
	cmd.set_selection([], ws, null, false)
	await _wait(1.5)   # let thumbnails render
	await _shot("ui_build_menu")
	var f := Game.player()
	var barracks: StringName = &"PikeBarracks" if f.culture == &"crusader" else &"CitadelBarracks"
	f.add(&"wood", 2000.0)
	f.add(&"stone", 2000.0)
	f.add(&"gold", 2000.0)
	f.add(&"food", 2000.0)
	var before: int = Game.economy.buildings.size()
	var wood_before: float = f.resources[&"wood"]
	cmd.start_placement(barracks)
	_check(cmd.placement.active, "placement starts")
	var fwd := Vector3(sin(f.start_yaw), 0, cos(f.start_yaw))
	var right := Vector3(-fwd.z, 0, fwd.x)
	var spot: Vector3 = Game.terrain.ground(f.start_pos + fwd * 34.0 + right * 22.0)
	cmd.focus(spot, 70.0)
	await _wait(1.5)
	var sp := _proj(spot)
	_move(sp)
	for i in 6:
		await get_tree().process_frame
	cmd.placement.on_mouse(sp)
	await _wait(0.2)
	await _shot("ui_place")
	var tries := 0
	while not cmd.placement.valid and tries < 8:
		tries += 1
		spot = Game.terrain.ground(spot + right * 14.0)
		sp = _proj(spot)
		cmd.test_mouse = sp
		cmd.placement.on_mouse(sp)
		cmd.placement._validate(cmd.placement._pos)
		await get_tree().process_frame
	_mouse(MOUSE_BUTTON_LEFT, sp, true)
	await get_tree().process_frame
	_mouse(MOUSE_BUTTON_LEFT, sp, false)
	await _wait(0.2)
	_check(Game.economy.buildings.size() == before + 1, "barracks placed (%s)" % cmd.placement.reason)
	_check(f.resources[&"wood"] < wood_before, "cost spent")
	_check(not cmd.placement.active, "placement ends after one (no shift)")
	# wall drag
	var wall: StringName = Defs.CULTURES[f.culture].wall
	cmd.start_placement(wall)
	var wa: Vector3 = Game.terrain.ground(f.start_pos - fwd * 30.0 - right * 25.0)
	var wb: Vector3 = Game.terrain.ground(f.start_pos - fwd * 30.0 + right * 25.0)
	var n0: int = Game.economy.buildings.size()
	cmd.focus((wa + wb) * 0.5, 75.0)
	await _wait(1.5)
	_move(_proj(wa))
	await get_tree().process_frame
	await _drag(MOUSE_BUTTON_LEFT, _proj(wa), _proj(wb), 8, "ui_wall")
	await _wait(0.2)
	_check(Game.economy.buildings.size() > n0 + 3, "wall drag placed %d segments" % (Game.economy.buildings.size() - n0))
	# keep panel + train
	if f.keep:
		cmd.select_building(f.keep)
		cmd.focus(f.keep.pos, 70.0)
		await _wait(1.2)
		var q0: int = f.keep.queue.size()
		cmd.train(f.keep, Defs.CULTURES[f.culture].worker)
		await _wait(0.3)
		_check(f.keep.queue.size() == q0 + 1, "train queues a worker")
		await _shot("ui_building")
