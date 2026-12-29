extends Node
## Scripted UI test, run inside a battle:  -- --mode field --ui-test orders
##                                         -- --mode conquest --ui-test build
##                                         -- --mode field --sim-clash --ui-test controls [--side sultanate]
## Simulates real input events (canvas coordinates via Viewport.push_input) for box
## select, right-drag battle lines, attack orders, hotkeys, building placement, wall drag
## and training, checks the results, saves screenshots to tools/out/ui/ and quits.
## Prints UI_TEST PASS/FAIL lines and UI_TEST_DONE fails=N.

const OUT := "res://tools/out/ui/"
const OUT_CONTROLS := "res://tools/out/controls/"

var cmd: Node
var fails := 0
var _shots := DisplayServer.get_name() != "headless"
var _out := OUT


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
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	var p := ProjectSettings.globalize_path(_out + name + ".png")
	img.save_png(p)
	print("UI_SHOT ", p)


func _proj(p: Vector3) -> Vector2:
	return (cmd.camera as Camera3D).unproject_position(p)


func _mouse(button: int, pos: Vector2, pressed: bool, shift := false, dbl := false, ctrl := false, alt := false) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button as MouseButton
	e.position = pos
	e.global_position = pos
	e.pressed = pressed
	e.shift_pressed = shift
	e.ctrl_pressed = ctrl
	e.alt_pressed = alt
	e.double_click = dbl
	if button == MOUSE_BUTTON_WHEEL_UP or button == MOUSE_BUTTON_WHEEL_DOWN:
		e.factor = 1.0
	cmd.test_mouse = pos
	get_viewport().push_input(e, true)


func _move(pos: Vector2, rel := Vector2.ZERO) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.global_position = pos
	e.relative = rel
	cmd.test_mouse = pos
	get_viewport().push_input(e, true)


func _drag(button: int, a: Vector2, b: Vector2, steps := 8, shot := "", ctrl := false, alt := false, shift := false) -> void:
	_mouse(button, a, true, shift, false, ctrl, alt)
	await get_tree().process_frame
	for i in steps:
		var p := a.lerp(b, float(i + 1) / steps)
		_move(p, (b - a) / steps)
		await get_tree().process_frame
	await _wait(0.15)
	if shot != "":
		await _shot(shot)
	_mouse(button, b, false, shift, false, ctrl, alt)
	await get_tree().process_frame


## Press at pts[0], move through the rest, release at the last point.
func _stroke(button: int, pts: Array, shot := "", ctrl := false, alt := false, shift := false, sub := 3) -> void:
	_mouse(button, pts[0], true, shift, false, ctrl, alt)
	await get_tree().process_frame
	for i in range(1, pts.size()):
		var a: Vector2 = pts[i - 1]
		var b: Vector2 = pts[i]
		for k in sub:
			_move(a.lerp(b, float(k + 1) / sub), (b - a) / sub)
			await get_tree().process_frame
	await _wait(0.2)
	if shot != "":
		await _shot(shot)
	_mouse(button, pts[pts.size() - 1], false, shift, false, ctrl, alt)
	await get_tree().process_frame


func _keyev(code: Key, pressed: bool, ctrl := false) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.ctrl_pressed = ctrl
	e.pressed = pressed
	Input.parse_input_event(e)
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
		"controls":
			_out = OUT_CONTROLS
			await _test_controls()
		"rings":
			_out = OUT_CONTROLS
			await _test_rings()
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
	await _wait(1.0)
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


const OUT_ZOOM := "res://tools/out/controls/zoom/"


## Zoom round (-- --mode siege --ui-test zoom): wheel sweeps at the centre, the corners
## and near the horizon, measuring how far the ground point under the cursor drifts (px),
## the largest frame-to-frame eye move (fraction of the eye distance, per 1/60 s), pitch
## steps (degrees per 1/60 s) and the
## worst frame time; then frame sequences zooming into a regiment from 300 m to the
## ground and over a keep and a wall (tools/out/controls/zoom/).
func _test_zoom() -> void:
	_out = OUT_ZOOM
	var mine: Array = cmd.my_regiments()
	if mine.is_empty():
		_check(false, "player has regiments")
		return
	var r: Regiment = mine[mini(2, mine.size() - 1)]
	cmd.clear_selection()
	var vs := get_viewport().get_visible_rect().size
	var safe := Rect2(vs.x * 0.06, vs.y * 0.16, vs.x * 0.66, vs.y * 0.58)
	var yaw: float = r.facing + PI + 0.4
	var spots := {"centre": safe.get_center(), "top_left": safe.position, "top_right": Vector2(safe.end.x, safe.position.y),
		"bottom_left": Vector2(safe.position.x, safe.position.y + safe.size.y * 0.72), "bottom_right": safe.end}
	var worst := {"drift": 0.0, "jump": 0.0, "pitch": 0.0, "dt": 0.0}
	for k: String in spots:
		for dir in [1, -1]:
			await _zoom_view(r.center, 160.0 if dir > 0 else 22.0, yaw)
			var rec := await _zoom_burst(spots[k], 9, dir, 0.045)
			print("UI_TEST INFO zoom %s %s anchored=%s drift=%.1f px (end %.1f) eye_jump=%.3f pitch_step=%.2f deg/frame60 worst_dt=%.1f ms" % [
				k, "in " if dir > 0 else "out", rec.anchored, rec.drift, rec.end_drift, rec.jump, rec.pitch, rec.dt * 1000.0])
			for m in worst:
				worst[m] = maxf(worst[m], rec[m])
	# over the minimap (and other panels) the wheel still zooms, about the screen centre
	await _zoom_view(r.center, 160.0, yaw)
	var mm: Control = cmd.hud.minimap
	var h0: float = cmd.rig.height_target
	var mc := mm.get_global_rect().get_center()
	_move(mc)
	await _wait(0.1)
	for i in 4:
		_mouse(MOUSE_BUTTON_WHEEL_UP, mc, true)
		_mouse(MOUSE_BUTTON_WHEEL_UP, mc, false)
		await get_tree().process_frame
	_check(cmd.rig.height_target < h0 * 0.8, "the wheel zooms over the minimap (%.0f -> %.0f m)" % [h0, cmd.rig.height_target])
	# near the horizon: must fall back to a centre zoom (the focus may not lurch away)
	await _zoom_view(r.center, 9.0, yaw)
	var f0: Vector3 = cmd.rig.focus
	var hz := await _zoom_burst(Vector2(vs.x * 0.5, vs.y * 0.17), 6, 1, 0.045)
	var lurch := Vector2(cmd.rig.focus.x - f0.x, cmd.rig.focus.z - f0.z).length()
	print("UI_TEST INFO zoom horizon anchored=%s focus_shift=%.1f m eye_jump=%.3f pitch_step=%.2f deg" % [hz.anchored, lurch, hz.jump, hz.pitch])
	worst.jump = maxf(worst.jump, hz.jump)
	worst.pitch = maxf(worst.pitch, hz.pitch)
	print("UI_TEST INFO zoom worst: drift %.1f px, eye jump %.3f of distance, pitch step %.2f deg, frame %.1f ms" % [worst.drift, worst.jump, worst.pitch, worst.dt * 1000.0])
	_check(worst.drift <= 3.0, "zoom keeps the ground under the cursor (worst drift %.1f px)" % worst.drift)
	_check(lurch <= 6.0, "zoom near the horizon stays centred (focus moved %.1f m)" % lurch)
	_check(worst.jump <= 0.35, "no eye jumps while zooming (worst %.3f of distance per frame)" % worst.jump)
	_check(worst.pitch <= 4.0, "no pitch pops while zooming (worst %.2f deg per frame)" % worst.pitch)
	# frames: into a regiment from 300 m down to the men
	await _zoom_view(r.center, 250.0, yaw)
	var mid: Soldier = r.alive_soldiers()[int(r.alive_count() * 0.5)]
	var seq := await _zoom_frames(_proj(mid.pos), 30, "regiment")
	print("UI_TEST INFO zoom regiment 300 m -> ground: eye %.1f m above ground at the end, drift %.1f px, eye_jump %.3f" % [seq.low, seq.drift, seq.jump])
	_check(seq.low < 4.0, "zoom reaches the men (eye %.1f m above the ground)" % seq.low)
	_check(seq.inside == 0, "camera never inside terrain or buildings")
	# over a keep and a wall
	var keep: Building = null
	var wall: Building = null
	for b: Building in Game.economy.buildings if Game.economy else []:
		if not b.alive or not b.complete:
			continue
		if b.is_wall():
			if wall == null or b.height > wall.height:
				wall = b
		elif keep == null or b.height > keep.height:
			keep = b
	for pair in [["keep", keep], ["wall", wall]]:
		var b: Building = pair[1]
		if b == null:
			print("UI_TEST INFO zoom: no %s on this map" % pair[0])
			continue
		await _zoom_view(b.pos, 140.0, yaw)
		var q := await _zoom_frames(_proj(b.pos + Vector3.UP * b.height * 0.6), 30, pair[0])
		# then pan across it low down
		var rec := await _zoom_pan(2.2)
		print("UI_TEST INFO zoom %s (%.0f m tall): lowest eye %.1f m above ground, inside=%d, eye_jump %.3f, pan eye_jump %.3f pitch_step %.2f deg inside=%d" % [
			pair[0], b.height, q.low, q.inside, q.jump, rec.jump, rec.pitch, rec.inside])
		_check(q.inside == 0 and rec.inside == 0, "camera stays out of the %s" % pair[0])
		_check(rec.jump <= 0.35 and rec.pitch <= 4.0, "smooth over the %s (jump %.3f, pitch %.2f deg)" % [pair[0], rec.jump, rec.pitch])


func _zoom_view(p: Vector3, h: float, yaw: float) -> void:
	var rig = cmd.rig
	rig.follow = Callable()
	rig.orbit_speed = 0.0
	rig.pitch_bias = 0.0
	rig.set_focus_now(Game.terrain.ground(p))
	rig.height = h
	rig.height_target = h
	rig.yaw = yaw
	_move(get_viewport().get_visible_rect().size * 0.5)
	await _wait(0.7)


func _cam_pitch() -> float:
	var f := -(cmd.camera as Camera3D).global_transform.basis.z
	return rad_to_deg(asin(clampf(f.y, -1.0, 1.0)))


func _inside(e: Vector3) -> bool:
	if e.y < Game.terrain.height(e.x, e.z) + 0.2:
		return true
	if Game.economy:
		for b: Building in Game.economy.buildings:
			if b.alive and b.contains(e) and e.y < b.pos.y + b.height:
				return true
	return false


## Send `notches` wheel notches at S (dir 1 = in) and sample every frame until settled.
func _zoom_burst(S: Vector2, notches: int, dir: int, interval: float) -> Dictionary:
	var cam: Camera3D = cmd.camera
	_move(S)
	await _wait(0.15)
	var A: Vector3 = cmd._ground(S)
	var o := cam.project_ray_origin(S)
	var d := cam.project_ray_normal(S)
	var anchored := A != Vector3.INF and d.y < -0.06 and o.distance_to(A) <= 2.5 * float(cmd.rig.dist)
	var rec := {"anchored": anchored, "drift": 0.0, "end_drift": 0.0, "jump": 0.0, "pitch": 0.0, "dt": 0.0, "inside": 0}
	var prev := cam.global_position
	var prev_p := _cam_pitch()
	var t_prev := Time.get_ticks_usec()
	var sent := 0
	var t := 0.0
	var next_t := 0.0
	var settle := 0.0
	while settle < 0.8:
		if sent < notches and t >= next_t:
			var btn := MOUSE_BUTTON_WHEEL_UP if dir > 0 else MOUSE_BUTTON_WHEEL_DOWN
			_mouse(btn, S, true)
			_mouse(btn, S, false)
			sent += 1
			next_t = t + interval
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		var dt := (now - t_prev) / 1000000.0
		t_prev = now
		t += dt
		if sent >= notches:
			settle += dt
		rec.dt = maxf(rec.dt, dt)
		var e := cam.global_position
		var k60 := (1.0 / 60.0) / maxf(dt, 0.004)
		rec.jump = maxf(rec.jump, e.distance_to(prev) / maxf(float(cmd.rig.dist), 1.0) * k60)
		prev = e
		var pp := _cam_pitch()
		rec.pitch = maxf(rec.pitch, absf(pp - prev_p) * k60)
		prev_p = pp
		if _inside(e):
			rec.inside += 1
		if anchored and not cam.is_position_behind(A):
			var dr := _proj(A).distance_to(S)
			rec.drift = maxf(rec.drift, dr)
			rec.end_drift = dr
	return rec


## Zoom in at S with a frame grab every two notches.
func _zoom_frames(S: Vector2, notches: int, name: String) -> Dictionary:
	var cam: Camera3D = cmd.camera
	_move(S)
	await _wait(0.15)
	var A: Vector3 = cmd._ground(S)
	var out := {"low": INF, "drift": 0.0, "jump": 0.0, "inside": 0}
	var prev := cam.global_position
	for i in notches:
		_mouse(MOUSE_BUTTON_WHEEL_UP, S, true)
		_mouse(MOUSE_BUTTON_WHEEL_UP, S, false)
		var tp := Time.get_ticks_usec()
		for _f in 6:
			await get_tree().process_frame
			var now := Time.get_ticks_usec()
			var k60 := (1.0 / 60.0) / maxf((now - tp) / 1000000.0, 0.004)
			tp = now
			var e := cam.global_position
			out.jump = maxf(out.jump, e.distance_to(prev) / maxf(float(cmd.rig.dist), 1.0) * k60)
			prev = e
			if _inside(e):
				out.inside += 1
		if i % 2 == 1:
			await _shot("%s_%02d" % [name, i / 2])
	await _wait(0.6)
	var e2 := cam.global_position
	out.low = e2.y - Game.terrain.height(e2.x, e2.z)
	if A != Vector3.INF and not cam.is_position_behind(A):
		out.drift = _proj(A).distance_to(S)
	return out


## Hold W at a low zoom for `secs`, sampling eye moves (collision smoothness).
func _zoom_pan(secs: float) -> Dictionary:
	var cam: Camera3D = cmd.camera
	var rec := {"jump": 0.0, "pitch": 0.0, "inside": 0}
	var prev := cam.global_position
	var prev_p := _cam_pitch()
	await _keyev(KEY_W, true)
	var t0 := Time.get_ticks_usec()
	var tp := Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < int(secs * 1000000.0):
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		var k60 := (1.0 / 60.0) / maxf((now - tp) / 1000000.0, 0.004)
		tp = now
		var e := cam.global_position
		rec.jump = maxf(rec.jump, e.distance_to(prev) / maxf(float(cmd.rig.dist), 1.0) * k60)
		prev = e
		var pp := _cam_pitch()
		rec.pitch = maxf(rec.pitch, absf(pp - prev_p) * k60)
		prev_p = pp
		if _inside(e):
			rec.inside += 1
	await _keyev(KEY_W, false)
	return rec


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


# -----------------------------------------------------------------------------
# Controls round: ground rings, Alt-drag attack direction, Ctrl-drag path, battle-line
# brush layouts, Shift queue, command wheel, formations, fire arrows, attack-move,
# double-click embodiment and the camera's return. Screenshots go to tools/out/controls/.
func _view(p: Vector3, h: float, yaw: float, settle := 0.8) -> void:
	var rig = cmd.rig
	rig.follow = Callable()
	rig.orbit_speed = 0.0
	rig.set_focus_now(Game.terrain.ground(p))
	rig.height = h
	rig.height_target = h
	rig.yaw = yaw
	rig.pitch_bias = 0.0
	await _wait(settle)


## Frame world points inside the open part of the screen (clear of the cards, the
## context panel, the minimap and the top bar); raises the camera until they fit.
func _frame(pts: Array, h: float, yaw: float) -> bool:
	var c := Vector3.ZERO
	for p: Vector3 in pts:
		c += p
	c /= maxf(1.0, pts.size())
	var vs := get_viewport().get_visible_rect().size
	var safe := Rect2(vs.x * 0.05, vs.y * 0.14, vs.x * 0.68, vs.y * 0.62)
	for _i in 7:
		await _view(c, h, yaw, 0.5)
		var ok := true
		var bb := Rect2()
		for k in pts.size():
			var sp := _proj(pts[k])
			bb = Rect2(sp, Vector2.ZERO) if k == 0 else bb.expand(sp)
			if not safe.has_point(sp) or (cmd.camera as Camera3D).is_position_behind(pts[k]):
				ok = false
		if ok:
			# centre the points in the safe area
			var off := safe.get_center() - bb.get_center()
			if off.length() > 40.0:
				var g: Vector3 = cmd._ground(get_viewport().get_visible_rect().get_center() - off)
				if g != Vector3.INF:
					await _view(g, h, yaw, 0.5)
			return true
		h *= 1.3
	print("UI_TEST INFO could not frame the gesture on screen")
	return false


func _centroid(regs: Array) -> Vector3:
	var c := Vector3.ZERO
	for r: Regiment in regs:
		c += r.center
	return c / maxf(1.0, regs.size())


func _is_cav(r: Regiment) -> bool:
	return cmd.Orders.is_cav(r)


func _is_ranged(r: Regiment) -> bool:
	return cmd.Orders.is_ranged(r)


func _test_controls() -> void:
	var pf := Game.player()
	var side := "s_" if pf and pf.culture == &"sultanate" else "c_"
	var mine: Array = cmd.my_regiments()
	var foes: Array = []
	for r: Regiment in Game.sim.regiments:
		if Game.enemies(r.faction, Game.player_id()) and r.alive_count() > 0 and r.siege_engine == null:
			foes.append(r)
	var mc := _centroid(mine)
	foes.sort_custom(func(a: Regiment, b: Regiment) -> bool: return a.center.distance_squared_to(mc) < b.center.distance_squared_to(mc))
	_check(mine.size() >= 4 and foes.size() >= 1, "armies present (%d mine, %d foes)" % [mine.size(), foes.size()])
	if mine.size() < 4 or foes.is_empty():
		return
	var fc := _centroid(foes.slice(0, mini(6, foes.size())))
	var fwd := _flat(fc - mc).normalized()
	var right := Vector3(-fwd.z, 0, fwd.x)
	var yaw_behind := atan2(fwd.x, fwd.z) + PI
	var foot := mine.filter(func(r: Regiment) -> bool: return not _is_cav(r) and not _is_ranged(r) and r.siege_engine == null)
	var cav := mine.filter(func(r: Regiment) -> bool: return _is_cav(r))
	var shots := mine.filter(func(r: Regiment) -> bool: return _is_ranged(r) and not _is_cav(r))
	if foot.size() < 3:
		foot = mine.slice(0, 3)

	# 1. selection rings under the feet, no body tint
	var sel4: Array = foot.slice(0, mini(4, foot.size()))
	cmd.set_selection(sel4, [], null, false)
	var men := 0
	for r: Regiment in sel4:
		men += r.alive_count()
	await _view(_centroid(sel4) - fwd * 6.0, 30.0, yaw_behind + 0.35)
	_check(cmd.markers.selection_ring_count() == men, "ground rings under %d selected men (%d)" % [men, cmd.markers.selection_ring_count()])
	var tinted := 0
	if Game.crowd and "_reg_hl" in Game.crowd:
		tinted = (Game.crowd.get("_reg_hl") as Dictionary).size()
	_check(tinted == 0, "no regiment body tint (%d tinted)" % tinted)
	await _shot(side + "sel_rings")
	await _view((sel4[0] as Regiment).center - fwd * 3.0, 7.0, yaw_behind + 0.6)
	await _shot(side + "sel_rings_close")

	# 2. hovering an enemy: faint red rings, charge arrows and a contact marker
	var foe: Regiment = foes[0]
	await _view(mc.lerp(foe.center, 0.55), 95.0, yaw_behind)
	var fsol: Soldier = foe.alive_soldiers()[int(foe.alive_count() * 0.5)]
	_move(_proj(fsol.pos + Vector3.UP * 1.0))
	await _wait(0.35)
	_check(cmd.hover_regiment == foe, "hovering an enemy body (contact preview)")
	await _shot(side + "hover_contact")

	# 3. Alt + right-drag: draw the arrow into the enemy's back -> swing round, rear charge
	# the most isolated of the near foes, so the arrow cannot end on a neighbour
	var lone: Regiment = foe
	var best_gap := -1.0
	for i in mini(8, foes.size()):
		var c: Regiment = foes[i]
		var gap := INF
		for o: Regiment in foes:
			if o != c:
				gap = minf(gap, c.center.distance_to(o.center))
		if gap > best_gap:
			best_gap = gap
			lone = c
	foe = lone
	var strikers: Array = cav.slice(0, mini(2, cav.size())) if cav.size() > 0 else foot.slice(0, 2)
	cmd.set_selection(strikers, [], null, false)
	var ff := Vector3(sin(foe.facing), 0, cos(foe.facing))
	var a3: Vector3 = Game.terrain.ground(foe.center - ff * 55.0)
	var b3: Vector3 = foe.center
	await _frame([a3, b3, foe.center + ff * 12.0], 90.0, yaw_behind)
	var pa := _proj(a3)
	var mid_s: Soldier = foe.alive_soldiers()[int(foe.alive_count() * 0.5)]
	var pb := _proj(mid_s.pos + Vector3.UP * 0.9)
	# press on the enemy and pull the arrow out to the side to strike from (his rear)
	await _stroke(MOUSE_BUTTON_RIGHT, [pb, pb.lerp(pa, 0.4), pb.lerp(pa, 0.8), pa], side + "attack_dir", false, true)
	await _wait(0.1)
	var flank_ok := true
	for r: Regiment in strikers:
		var q: Array = r.queued_orders
		var att: bool = q.size() >= 1 and int(q[q.size() - 1].order) == Regiment.Order.ATTACK and q[q.size() - 1].regiment == foe
		if r.order != Regiment.Order.MOVE or not att:
			flank_ok = false
	print("UI_TEST INFO alt-drag %s -> %s, gesture %s, orders %s" % [pa, pb, cmd.last_gesture.get("kind", &""), str(strikers.map(func(r: Regiment) -> String: return "%d+%d" % [r.order, r.queued_orders.size()]))])
	_check(flank_ok, "Alt-drag queues move + attack for %d regiments" % strikers.size())
	var lg: Dictionary = cmd.last_gesture
	_check(lg.get("kind", &"") == &"flank" and lg.get("foe") == foe, "Alt-drag gives a flank gesture on the arrow's enemy (%s)" % (lg.foe.name if lg.get("foe") else "none"))
	var rear := String(cmd.Orders.side_name(foe, lg.get("approach", Vector3.ZERO))) if lg.has("approach") else ""
	_check(rear == "Rear charge", "arrow along the enemy's facing reads as a rear charge (%s)" % rear)
	# a route must swing round the enemy whenever the straight line would cut through him
	var routed := true
	for pl: Dictionary in lg.get("plans", []):
		var r: Regiment = pl.reg
		var from := _flat(r.center)
		var to := _flat(pl.pos)
		var seg := to - from
		var t := clampf(_flat(foe.center - from).dot(seg) / maxf(seg.length_squared(), 0.01), 0.0, 1.0)
		var clear: bool = _flat(foe.center).distance_to(from + seg * t) > cmd.Orders.radius_of(foe) + 2.0
		if not clear and (pl.route as PackedVector3Array).is_empty():
			routed = false
	_check(routed, "flank routes swing round the enemy where needed")
	await _wait(1.6)
	var follows := true
	for r: Regiment in strikers:
		if r.order != Regiment.Order.MOVE or r.path.size() < 2:
			follows = false
	_check(follows, "the sim marches the flank route (anchor path %d pts)" % (strikers[0] as Regiment).path.size())
	await _shot(side + "attack_route")

	# 4. Ctrl + right-drag: paint a march path
	var walker: Regiment = foot[foot.size() - 1]
	cmd.set_selection([walker], [], null, false)
	var c0 := walker.center
	var wp: Array = [c0 + fwd * 12.0, c0 + fwd * 30.0, c0 + fwd * 42.0 + right * 14.0, c0 + fwd * 48.0 + right * 38.0, c0 + fwd * 62.0 + right * 52.0]
	var gw: Array = []
	for p: Vector3 in wp:
		gw.append(Game.terrain.ground(p))
	await _frame(gw, 70.0, yaw_behind)
	var sp: Array = []
	for p: Vector3 in wp:
		sp.append(_proj(Game.terrain.ground(p)))
	await _stroke(MOUSE_BUTTON_RIGHT, sp, side + "path", true, false, false, 4)
	await _wait(0.1)
	var end: Vector3 = Game.terrain.ground(wp[wp.size() - 1])
	_check(walker.order == Regiment.Order.MOVE and Vector2(walker.order_pos.x - end.x, walker.order_pos.z - end.z).length() < 8.0, "Ctrl-drag marches to the end of the painted path")
	_check(walker.user.has("ui.vias") or walker.path.size() >= 3, "painted waypoints handed to the sim")
	await _wait(1.4)
	_check(walker.path.size() >= 4, "the regiment follows the painted path (%d pts)" % walker.path.size())
	await _shot(side + "path_march")

	# 5. battle-line brush, cavalry on the wings (wheel while dragging)
	var line_regs: Array = foot.slice(0, mini(3, foot.size())) + cav.slice(0, mini(2, cav.size()))
	cmd.set_selection(line_regs, [], null, false)
	var lc := _centroid(line_regs) + fwd * 35.0
	var a5: Vector3 = Game.terrain.ground(lc - right * 75.0)
	var b5: Vector3 = Game.terrain.ground(lc + right * 75.0)
	await _frame([a5, b5, Game.terrain.ground(lc - fwd * 20.0)], 90.0, yaw_behind)
	var s5 := _proj(a5)
	var e5 := _proj(b5)
	if s5.x > e5.x:
		var tmp := s5
		s5 = e5
		e5 = tmp
	cmd.line_layout = 0
	_mouse(MOUSE_BUTTON_RIGHT, s5, true)
	await get_tree().process_frame
	for i in 5:
		_move(s5.lerp(e5, (i + 1) / 10.0))
		await get_tree().process_frame
	_mouse(MOUSE_BUTTON_WHEEL_DOWN, s5.lerp(e5, 0.5), true)
	await get_tree().process_frame
	for i in range(5, 10):
		_move(s5.lerp(e5, (i + 1) / 10.0))
		await get_tree().process_frame
	await _wait(0.2)
	await _shot(side + "line_brush")
	_mouse(MOUSE_BUTTON_RIGHT, e5, false)
	await _wait(0.1)
	_check(cmd.line_layout == 1, "wheel during the drag cycles the layout (%d)" % cmd.line_layout)
	var moved := true
	for r: Regiment in line_regs:
		if r.order != Regiment.Order.MOVE:
			moved = false
	print("UI_TEST INFO line %s -> %s, gesture %s, orders %s" % [s5, e5, cmd.last_gesture.get("kind", &""), str(line_regs.map(func(r: Regiment) -> int: return r.order))])
	_check(moved, "battle line gives MOVE orders")
	if cav.size() > 0 and foot.size() > 0:
		var ld := _flat(b5 - a5).normalized()
		var cav_x := []
		var foot_x := []
		for r: Regiment in line_regs:
			var x := _flat(r.order_pos - a5).dot(ld)
			if _is_cav(r):
				cav_x.append(x)
			else:
				foot_x.append(x)
		var wings := true
		for x in cav_x:
			if x > foot_x.min() and x < foot_x.max():
				wings = false
		_check(wings, "cavalry placed on the wings")
	await _wait(0.6)
	await _shot(side + "line_orders")

	# 6. Shift queue with numbered pennants
	cmd.set_selection([walker], [], null, false)
	var q0 := walker.center
	var qp: Array = [q0 + fwd * 20.0 - right * 20.0, q0 + fwd * 40.0, q0 + fwd * 25.0 + right * 30.0]
	var gq: Array = [Game.terrain.ground(q0)]
	for p: Vector3 in qp:
		gq.append(Game.terrain.ground(p))
	await _frame(gq, 60.0, yaw_behind)
	for i in qp.size():
		var p2 := _proj(Game.terrain.ground(qp[i]))
		_mouse(MOUSE_BUTTON_RIGHT, p2, true, i > 0)
		await get_tree().process_frame
		_mouse(MOUSE_BUTTON_RIGHT, p2, false, i > 0)
		await _wait(0.12)
	_check(walker.queued_orders.size() == 2, "Shift queues waypoints (%d queued)" % walker.queued_orders.size())
	await _wait(0.4)
	await _shot(side + "queue")

	# 7. command wheel: hold Tab, point at Wedge, release
	cmd.set_selection(line_regs, [], null, false)
	await _view(_centroid(line_regs), 60.0, yaw_behind, 0.5)
	var mid := get_viewport().get_visible_rect().size * 0.5
	_move(mid)
	await get_tree().process_frame
	await _keyev(KEY_TAB, true)
	_check(cmd.hud.wheel.is_open(), "Tab opens the command wheel")
	var items: Array = cmd.wheel_items()
	var wi := -1
	for i in items.size():
		if items[i].id == &"wedge":
			wi = i
	var ang := TAU * wi / items.size()
	_move(mid + Vector2(sin(ang), -cos(ang)) * 100.0)
	await _wait(0.25)
	await _shot(side + "wheel")
	await _keyev(KEY_TAB, false)
	await _wait(0.1)
	var wedged := true
	for r: Regiment in line_regs:
		if r.user.get("ui.formation", &"") != &"wedge":
			wedged = false
	_check(not cmd.hud.wheel.is_open() and wedged, "releasing Tab on Wedge forms wedges")
	await _wait(1.5)
	await _view(_centroid(line_regs), 34.0, yaw_behind + 0.4, 0.6)
	await _shot(side + "wedge")
	await _key(KEY_Z)
	var lined := true
	for r: Regiment in line_regs:
		if r.user.has("ui.formation") or r.files != cmd.Orders.formation_files(r, &"line"):
			lined = false
	_check(lined, "Z forms a line")
	await _key(KEY_X)
	_check((line_regs[0] as Regiment).files == cmd.Orders.formation_files(line_regs[0], &"column"), "X forms a column")

	# 8. fire arrows (Ctrl+F)
	var archers := shots.filter(func(r: Regiment) -> bool: return r.fire_ammo > 0)
	if archers.is_empty():
		print("UI_TEST INFO no archers with fire arrows in this army (Defs fire_arrows)")
	else:
		cmd.set_selection(archers, [], null, false)
		await _key(KEY_F, true)
		var lit := true
		for r: Regiment in archers:
			if not r.fire_arrows:
				lit = false
		_check(lit, "Ctrl+F lights fire arrows (%d volleys)" % int(cmd.fire_arrow_state().ammo))
		await _view(_centroid(archers), 40.0, yaw_behind, 0.5)
		await _shot(side + "fire_arrows")
		await _key(KEY_F, true)
		_check(not (archers[0] as Regiment).fire_arrows, "Ctrl+F again: plain arrows")

	# 9. attack-move (Ctrl + right-click)
	cmd.set_selection(foot.slice(0, 2), [], null, false)
	var amw: Vector3 = Game.terrain.ground(_centroid(foot.slice(0, 2)) + fwd * 60.0)
	await _frame([amw, Game.terrain.ground(_centroid(foot.slice(0, 2)))], 60.0, yaw_behind)
	var am := _proj(amw)
	_mouse(MOUSE_BUTTON_RIGHT, am, true, false, false, true)
	await get_tree().process_frame
	_mouse(MOUSE_BUTTON_RIGHT, am, false, false, false, true)
	await _wait(0.2)
	var goal: Variant = (foot[0] as Regiment).get("ai_goal")
	_check(goal == &"attack", "Ctrl+right-click attack-moves (ai_goal=%s)" % str(goal))

	# 10. double-click a soldier: swoop down and take the field as him
	var er: Regiment = foot[1 % foot.size()]
	cmd.clear_selection()
	var es: Soldier = er.alive_soldiers()[mini(er.alive_count() - 1, int(er.files * 0.5))]
	await _frame([es.pos, es.pos + Vector3.UP * 1.7], 18.0, yaw_behind + 0.3)
	var ep := _proj(es.pos + Vector3.UP * 1.0)
	print("UI_TEST INFO embody target %s at %s (picked %s)" % [er.name, ep, str(cmd.Picking.pick_regiment(cmd.camera, ep, cmd.Picking.OWN))])
	_mouse(MOUSE_BUTTON_LEFT, ep, true)
	await get_tree().process_frame
	_mouse(MOUSE_BUTTON_LEFT, ep, false)
	await _wait(0.12)
	_mouse(MOUSE_BUTTON_LEFT, ep, true, false, true)
	await get_tree().process_frame
	_mouse(MOUSE_BUTTON_LEFT, ep, false)
	await _wait(0.3)
	await _shot(side + "embody_swoop")
	await _wait(0.9)
	var act: bool = Game.avatar != null and Game.avatar.is_active()
	_check(act and Game.avatar.soldier.regiment == er, "double-click embodies a man of that regiment")
	if act:
		await _wait(0.6)
		await _shot(side + "embodied")
		Game.avatar.release()
		await _wait(0.3)
		await _shot(side + "return_blend")
		await _wait(1.3)
		_check(cmd.enabled and cmd.camera.current, "command camera back after release")
		_check(cmd.selected.size() == 1 and cmd.selected[0] == er, "his regiment is selected on return")
		await _shot(side + "returned")
	# the Field Manual (F1) lists the new controls
	await _key(KEY_F1)
	await _wait(0.4)
	_check(cmd.hud.help.visible, "F1 opens the Field Manual")
	await _shot(side + "help")
	await _key(KEY_F1)


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


## Ring cost: select the whole army (run with --scale 2 for ~1,500 men and --ui-prof),
## let it march so every ring moves, and report the markers' share of the frame.
func _test_rings() -> void:
	await _key(KEY_A, true)
	var men := 0
	for r: Regiment in cmd.selected:
		men += r.alive_count()
	_check(cmd.markers.selection_ring_count() == men, "%d rings for %d selected men" % [cmd.markers.selection_ring_count(), men])
	var f := Game.player()
	var fwd := Vector3(sin(f.start_yaw), 0, cos(f.start_yaw))
	var c: Vector3 = cmd.selection_center()
	var p := _proj(Game.terrain.ground(c + fwd * 60.0))
	_mouse(MOUSE_BUTTON_RIGHT, p, true)
	await get_tree().process_frame
	_mouse(MOUSE_BUTTON_RIGHT, p, false)
	var t0 := Time.get_ticks_usec()
	var frames := 0
	while Time.get_ticks_usec() - t0 < 6000000:
		await get_tree().process_frame
		frames += 1
	print("UI_TEST INFO %d frames in 6 s with %d rings" % [frames, men])
	await _shot("rings_all")
	await _key(KEY_F1)
	await _wait(0.4)
	await _shot("help_" + String(Game.player().culture))
	await _key(KEY_F1)
