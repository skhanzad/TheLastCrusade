extends CommandApi
## The general's-eye view: RTS camera, selection, orders, building placement, HUD,
## pause/victory screens and the hand-over to embodiment. See ui/README.md.
## Keeps every CommandApi signature; honours --cam (fixed camera, input disabled).

const Style = preload("res://ui/style.gd")
const Settings = preload("res://ui/settings.gd")
const RtsCamera = preload("res://ui/rts_camera.gd")
const Picking = preload("res://ui/picking.gd")
const Markers = preload("res://ui/markers.gd")
const Placement = preload("res://ui/placement.gd")
const Hud = preload("res://ui/hud/hud.gd")
const PauseMenu = preload("res://ui/pause_menu.gd")
const EndScreen = preload("res://ui/end_screen.gd")
const UiProf = preload("res://ui/ui_prof.gd")

const SEL_COLOR := Color(1.0, 0.86, 0.42, 1.0)
const HOVER_COLOR := Color(1.0, 1.0, 1.0, 0.55)
const ENEMY_HOVER := Color(1.0, 0.35, 0.25, 0.6)
const TARGET_COLOR := Color(1.0, 0.12, 0.08, 1.0)
const SPEEDS := [0.5, 1.0, 2.0, 4.0]

## Every regiment ever created this battle (end screen reads it).
var all_regiments: Array[Regiment] = []
var rig: RtsCamera
var hud: Hud
var markers: Markers
var placement: Placement
var hover_regiment: Regiment
var hover_building: Building
var groups := {}                    ## int -> {"regs": Array, "workers": Array, "b": Building}
var follow_selected := false
var edge_scroll := true
var show_banners := true
var fixed_cam := false
var me := 0

var _lmb_down := false
var _lmb_start := Vector2.ZERO
var _lmb_double := false
var _box := false
var _rmb_down := false
var _rmb_start := Vector2.ZERO
var _rmb_ground := Vector3.INF
var _rmb_double := false
var _rdrag := false
var _rdrag_end := Vector3.INF
var _ghost_t := 0.0
var _mmb_down := false
var _hover_t := 0.0
var _sel_t := 0.0
var _loose: Array[Soldier] = []     ## soldiers spawned without a regiment (workers, civilians)
var _loose_t := 0.0
var _highlit := {}                  ## Regiment -> Color currently sent to the crowd
var _flash := {}                    ## Regiment -> seconds left of the red target flash
var _disband_armed := -10.0
var _reenable_frame := -100
var _last_group := -1
var _last_group_t := -10.0
var _idle_i := 0
var _ping_cells := {}
var _last_hit_scan := -10.0
var _last_alert := -100.0
var _pause_menu: Control
var _end_screen: Control
var _embodied: Soldier
var _test_t := -1.0
## Test override for the cursor position (canvas coordinates); INF = real mouse.
var test_mouse := Vector2.INF


# =============================================================================
# Lifecycle
# =============================================================================
func start() -> void:
	process_priority = 0
	camera = Camera3D.new()
	camera.name = "CommandCamera"
	camera.far = 6000.0
	camera.fov = 55.0
	Game.battle.add_child(camera)
	camera.current = true
	rig = RtsCamera.new(camera)
	rig.height = 70.0
	rig.height_target = 70.0
	Game.time_scale = float(Game.arg("timescale", "1.0"))
	_setup_input()
	reload_settings()
	UiProf.enabled = Game.flag("ui-prof")
	markers = Markers.new()
	markers.name = "CommandMarkers"
	Game.battle.add_child(markers)
	placement = Placement.new()
	placement.name = "Placement"
	placement.cmd = self
	Game.battle.add_child(placement)
	hud = Hud.new()
	hud.cmd = self
	add_child(hud)

	Game.battle_started.connect(_on_battle_started)
	Game.battle_ended.connect(_on_battle_ended)
	Game.embodied_changed.connect(_on_embodied)
	Game.message.connect(_on_message)
	Game.regiment_created.connect(_on_regiment_created)
	Game.regiment_destroyed.connect(_on_regiment_destroyed)
	Game.regiment_routing.connect(_on_regiment_routing)
	Game.regiment_rallied.connect(_on_regiment_rallied)
	Game.soldier_spawned.connect(_on_soldier_spawned)
	Game.soldier_hit.connect(_on_soldier_hit)
	Game.building_damaged.connect(_on_building_damaged)
	Game.building_destroyed.connect(_on_building_destroyed)
	Game.building_completed.connect(_on_building_completed)
	Game.unit_trained.connect(_on_unit_trained)

	if Game.args.has("cam"):
		var v := Game.arg("cam").split_floats(",")
		if v.size() >= 6:
			camera.global_position = Vector3(v[0], v[1], v[2])
			camera.look_at(Vector3(v[3], v[4], v[5]))
			enabled = false
			fixed_cam = true
	if (fixed_cam and not Game.flag("hud")) or Game.flag("nohud"):
		hud.visible = false


func reload_settings() -> void:
	edge_scroll = bool(Settings.get_value("game", "edge_scroll", true)) and not Game.args.has("shot")
	show_banners = bool(Settings.get_value("game", "banners", true))
	if rig:
		rig.speed_mult = float(Settings.get_value("game", "camera_speed", 1.0))
	if hud and hud.is_inside_tree():
		hud.set_banners_visible(show_banners)


func _on_battle_started(_s: BattleSetup) -> void:
	me = Game.player_id()
	var f := Game.player()
	if f:
		var fwd := Vector3(sin(f.start_yaw), 0, cos(f.start_yaw))
		var p := f.start_pos
		if Game.setup and Game.setup.mode != &"conquest":
			p = f.start_pos + fwd * 50.0
			var regs := my_regiments()
			if regs:
				var c := Vector3.ZERO
				for r in regs:
					c += r.center
				p = c / regs.size() + fwd * 25.0
			rig.height = 85.0
			rig.height_target = 85.0
		else:
			p = f.start_pos + fwd * 12.0
			rig.height = 58.0
			rig.height_target = 58.0
		rig.set_focus_now(Game.terrain.ground(p))
		rig.yaw = f.start_yaw + PI
		_focus = rig.focus
		_yaw = rig.yaw
	if not fixed_cam:
		rig.update(0.0)
	Settings.apply_graphics(get_viewport())
	Settings.apply_audio()
	hud.on_battle_started()
	if Game.args.has("ui-test-select"):
		_test_t = float(Game.arg("ui-test-select", "1"))
		if _test_t > 30.0 or _test_t < 0.0:
			_test_t = 1.0
	if Game.args.has("ui-test"):
		var T: GDScript = load("res://ui/tests/ui_test.gd")
		if T:
			var n: Node = T.new()
			n.set("cmd", self)
			add_child(n)


# =============================================================================
# Contract
# =============================================================================
## Fly the camera to pos. distance = desired camera height above the target (metres).
func focus(pos: Vector3, distance := -1.0) -> void:
	_focus = pos
	if distance > 0.0:
		_dist = distance
	if rig:
		rig.fly_to(pos, distance)


func select(regs: Array, add := false) -> void:
	set_selection(regs, [], null, add)


func set_enabled(on: bool) -> void:
	enabled = on and not fixed_cam
	if on and camera:
		camera.current = true
		_reenable_frame = Engine.get_process_frames()
	if not on:
		_cancel_drags()
		if placement and placement.active:
			placement.cancel()


func notify(text: String, pos := Vector3.INF, kind: StringName = &"info") -> void:
	if hud:
		hud.log_message(text, me, pos, kind)
	else:
		print("NOTIFY ", text)


# =============================================================================
# Selection
# =============================================================================
func set_selection(regs: Array, workers: Array, b: Building = null, add := false) -> void:
	if not add:
		for r in selected:
			r.selected = false
		selected.clear()
		selected_workers.clear()
		selected_building = null
	for r in regs:
		var rr := r as Regiment
		if rr and rr not in selected and rr.alive_count() > 0:
			selected.append(rr)
			rr.selected = true
	for w in workers:
		var s := w as Soldier
		if s and s.alive and s not in selected_workers:
			selected_workers.append(s)
	if b:
		for r in selected:
			r.selected = false
		selected.clear()
		selected_workers.clear()
		selected_building = b
	elif not regs.is_empty() or not workers.is_empty():
		selected_building = null
	_refresh_highlights()
	_rebuild_rings()
	follow_selected = false
	rig.follow = Callable()
	Game.selection_changed.emit()
	if hud:
		hud.on_selection_changed()


func deselect(r: Regiment) -> void:
	if r in selected:
		selected.erase(r)
		r.selected = false
		_refresh_highlights()
		_rebuild_rings()
		Game.selection_changed.emit()
		if hud:
			hud.on_selection_changed()


func clear_selection() -> void:
	set_selection([], [], null, false)


func has_selection() -> bool:
	return not selected.is_empty() or not selected_workers.is_empty() or selected_building != null


func marker_color() -> Color:
	var c := player_color()
	return Color.from_hsv(c.h, clampf(c.s * 0.85, 0.0, 1.0), clampf(c.v * 1.35 + 0.15, 0.0, 1.0))


func player_color() -> Color:
	var f := Game.player()
	return f.color if f else Color.WHITE


func _rebuild_rings() -> void:
	var list: Array[Soldier] = []
	for r in selected:
		for s in r.soldiers:
			if s.alive:
				list.append(s)
	for w in selected_workers:
		if w.alive:
			list.append(w)
	var c := marker_color()
	markers.set_selection(list, c)


func _refresh_highlights() -> void:
	var want := {}
	if _embodied == null:   # first-person view: no RTS tints on the men around you
		for r in selected:
			want[r] = SEL_COLOR
		if hover_regiment and not want.has(hover_regiment):
			want[hover_regiment] = HOVER_COLOR if hover_regiment.faction == me else ENEMY_HOVER
		for r in _flash:
			want[r] = TARGET_COLOR
	for r in _highlit.keys():
		if not want.has(r):
			Game.crowd.set_regiment_highlight(r, Color.TRANSPARENT)
			_highlit.erase(r)
	for r in want:
		if _highlit.get(r, Color.TRANSPARENT) != want[r]:
			Game.crowd.set_regiment_highlight(r, want[r])
			_highlit[r] = want[r]


func _prune_selection() -> void:
	var changed := false
	for i in range(selected.size() - 1, -1, -1):
		if selected[i].alive_count() == 0:
			selected[i].selected = false
			selected.remove_at(i)
			changed = true
	for i in range(selected_workers.size() - 1, -1, -1):
		if not selected_workers[i].alive:
			selected_workers.remove_at(i)
			changed = true
	if selected_building and not selected_building.alive:
		selected_building = null
		changed = true
	if changed:
		_refresh_highlights()
		Game.selection_changed.emit()
		hud.on_selection_changed()
	_rebuild_rings()


func my_regiments() -> Array[Regiment]:
	var out: Array[Regiment] = []
	if Game.sim == null:
		return out
	for r in Game.sim.regiments:
		if r.faction == me and r.alive_count() > 0:
			out.append(r)
	return out


func my_workers() -> Array[Soldier]:
	var out: Array[Soldier] = []
	for s in _loose:
		if s.alive and s.faction == me and s.regiment == null and s.role == &"worker":
			out.append(s)
	return out


func alive_selected() -> Array[Regiment]:
	var out: Array[Regiment] = []
	for r in selected:
		if r.alive_count() > 0:
			out.append(r)
	return out


func alive_workers() -> Array[Soldier]:
	var out: Array[Soldier] = []
	for s in selected_workers:
		if s.alive:
			out.append(s)
	return out


func selection_center() -> Vector3:
	var c := Vector3.ZERO
	var n := 0
	for r in alive_selected():
		c += r.center
		n += 1
	for s in alive_workers():
		c += s.pos
		n += 1
	if n == 0:
		return selected_building.pos if selected_building else Vector3.INF
	return c / n


func focus_regiment(r: Regiment) -> void:
	if r and r.alive_count() > 0:
		focus(r.center, clampf(rig.height_target, 25.0, 90.0))


func focus_selection() -> void:
	var c := selection_center()
	if c != Vector3.INF:
		focus(c, clampf(rig.height_target, 25.0, 120.0))


func select_all_military() -> void:
	set_selection(my_regiments(), [], null, false)


func select_type_on_screen(r: Regiment, add := false) -> void:
	var vis := get_viewport().get_visible_rect()
	var out: Array = []
	for o in my_regiments():
		if o.type == r.type and Picking.in_rect(camera, o.center + Vector3.UP, vis):
			out.append(o)
	if r not in out:
		out.append(r)
	set_selection(out, [], null, add)


func select_building(b: Building) -> void:
	set_selection([], [], b, false)
	if b and b.faction == me:
		Game.audio.play_ui(&"ui_select")


# =============================================================================
# Frame
# =============================================================================
func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_tick(delta)
	UiProf.add(&"command", t0)
	UiProf.frame()


func _tick(delta: float) -> void:
	if camera == null:
		return
	if enabled and not fixed_cam:
		_camera_input(delta)
		rig.update(delta)
		_focus = rig.focus
		_dist = rig.dist
		_yaw = rig.yaw
		_pitch = rig.pitch
	if not Game.running and Game.winner < 0:
		return
	_loose_t -= delta
	if _loose_t <= 0.0:
		_loose_t = 1.0
		for i in range(_loose.size() - 1, -1, -1):
			if not _loose[i].alive or _loose[i].regiment != null:
				_loose.remove_at(i)
	_sel_t -= delta
	if _sel_t <= 0.0:
		_sel_t = 0.3
		_prune_selection()
	for r in _flash.keys():
		_flash[r] -= delta
		if _flash[r] <= 0.0:
			_flash.erase(r)
			_refresh_highlights()
	if not enabled:
		return
	_hover_t -= delta
	if _hover_t <= 0.0:
		_hover_t = 0.08
		_update_hover()
	if _rdrag:
		_ghost_t -= delta
		if _ghost_t <= 0.0:
			_ghost_t = 0.033
			_update_drag_ghosts()
	if placement.active:
		placement.on_mouse(mouse_pos())
	markers.set_building(selected_building, hover_building if not placement.active else null, player_color().lightened(0.3))
	if _test_t >= 0.0 and Game.time >= _test_t:
		_test_t = -1.0
		var regs := my_regiments()
		set_selection(regs.slice(0, mini(4, regs.size())), [], null, false)
		if regs:
			print("UI_TEST_SELECT ", selected.size(), " regiments")


func _camera_input(delta: float) -> void:
	var mv := Vector2.ZERO
	var ctrl := Input.is_key_pressed(KEY_CTRL)
	var focus_ui := get_viewport().gui_get_focus_owner() is LineEdit
	if not ctrl and not focus_ui:
		if Input.is_action_pressed(&"rts_pan_left"): mv.x -= 1.0
		if Input.is_action_pressed(&"rts_pan_right"): mv.x += 1.0
		if Input.is_action_pressed(&"rts_pan_up"): mv.y += 1.0
		if Input.is_action_pressed(&"rts_pan_down"): mv.y -= 1.0
	if edge_scroll and not _mmb_down and not _box and DisplayServer.window_is_focused():
		var mp := mouse_pos()
		var sz := get_viewport().get_visible_rect().size
		if Rect2(Vector2.ZERO, sz).grow(1.0).has_point(mp):
			if mp.x <= 3.0: mv.x -= 1.0
			elif mp.x >= sz.x - 4.0: mv.x += 1.0
			if mp.y <= 3.0: mv.y += 1.0
			elif mp.y >= sz.y - 4.0: mv.y -= 1.0
	if mv != Vector2.ZERO and follow_selected:
		follow_selected = false
		rig.follow = Callable()
	rig.pan(mv.limit_length(1.0), delta, Input.is_key_pressed(KEY_SHIFT))
	var rot := 0.0
	if not ctrl and not focus_ui:
		if Input.is_action_pressed(&"rts_rot_left"): rot += 1.0
		if Input.is_action_pressed(&"rts_rot_right"): rot -= 1.0
	rig.rotate(rot, delta)


func _update_hover() -> void:
	var mp := mouse_pos()
	var over_ui := get_viewport().gui_get_hovered_control() != null
	var hr: Regiment = null
	var hb: Building = null
	if not over_ui and not _box and not placement.active:
		hr = Picking.pick_regiment(camera, mp, Picking.ANY)
		if hr == null:
			hb = Picking.pick_building(camera, mp, _ground(mp))
	if hr != hover_regiment:
		hover_regiment = hr
		_refresh_highlights()
	hover_building = hb
	_update_cursor()
	if _box:
		var rect := Rect2(_lmb_start, Vector2.ZERO).expand(mp).abs()
		hud.set_box(rect, Picking.regiments_in_rect(camera, rect, Picking.OWN).size())


func _update_cursor() -> void:
	var shape := Input.CURSOR_ARROW
	var have_army := not alive_selected().is_empty()
	var have_workers := not alive_workers().is_empty()
	if placement.active:
		shape = Input.CURSOR_CROSS
	elif hover_regiment and Game.enemies(hover_regiment.faction, me) and have_army:
		shape = Input.CURSOR_CROSS
	elif hover_building and Game.enemies(hover_building.faction, me) and have_army:
		shape = Input.CURSOR_CROSS
	elif hover_regiment or (hover_building and hover_building.faction == me):
		shape = Input.CURSOR_POINTING_HAND
	elif have_workers and Game.economy and _hover_resource():
		shape = Input.CURSOR_POINTING_HAND
	hud.set_cursor(shape)


func _hover_resource() -> bool:
	var p := _ground(mouse_pos())
	return p != Vector3.INF and Game.economy.resource_at(p, 3.0) != null


func mouse_pos() -> Vector2:
	return test_mouse if test_mouse != Vector2.INF else get_viewport().get_mouse_position()


func _ground(screen: Vector2) -> Vector3:
	if Game.terrain == null:
		return Vector3.INF
	return Game.terrain.pick(camera.project_ray_origin(screen), camera.project_ray_normal(screen))


func on_screen(p: Vector3) -> bool:
	return Picking.in_rect(camera, p, get_viewport().get_visible_rect())


# =============================================================================
# Input
# =============================================================================
func _setup_input() -> void:
	var keys := {
		&"rts_pan_up": [KEY_W, KEY_UP], &"rts_pan_down": [KEY_S, KEY_DOWN],
		&"rts_pan_left": [KEY_A, KEY_LEFT], &"rts_pan_right": [KEY_D, KEY_RIGHT],
		&"rts_rot_left": [KEY_Q], &"rts_rot_right": [KEY_E],
		&"rts_run": [KEY_R], &"rts_halt": [KEY_H], &"rts_fire": [KEY_F], &"rts_guard": [KEY_G],
		&"rts_loose": [KEY_L], &"rts_disband": [KEY_DELETE], &"rts_embody": [KEY_B],
		&"rts_home": [KEY_HOME], &"rts_idle_worker": [KEY_PERIOD], &"rts_rotate_ccw": [KEY_COMMA],
		&"rts_pause": [KEY_SPACE, KEY_P], &"rts_menu": [KEY_ESCAPE], &"rts_help": [KEY_F1],
		&"rts_banners": [KEY_F2], &"rts_follow": [KEY_T],
		&"rts_speed_up": [KEY_EQUAL, KEY_KP_ADD], &"rts_speed_down": [KEY_MINUS, KEY_KP_SUBTRACT],
	}
	for a: StringName in keys:
		if not InputMap.has_action(a):
			InputMap.add_action(a)
		InputMap.action_erase_events(a)
		for k in keys[a]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(a, ev)


func _input(e: InputEvent) -> void:
	# drags keep tracking over HUD controls
	if not enabled:
		return
	if e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		if _mmb_down:
			rig.orbit(mm.relative)
		if _lmb_down and not _box and not placement.active and mm.position.distance_to(_lmb_start) > 8.0:
			_box = true
		if _box:
			hud.set_box(Rect2(_lmb_start, Vector2.ZERO).expand(mm.position).abs(), -1)
		if _rmb_down and not _rdrag and not alive_selected().is_empty() and mm.position.distance_to(_rmb_start) > 14.0 and _rmb_ground != Vector3.INF:
			_rdrag = true
			_ghost_t = 0.0
	elif e is InputEventMouseButton and not e.pressed:
		var mb := e as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_LEFT:
				if placement.active:
					placement.on_lmb_release(mb.position, mb.shift_pressed)
				if _lmb_down:
					_lmb_down = false
					if _box:
						_finish_box(mb)
					else:
						_click_select(mb)
			MOUSE_BUTTON_RIGHT:
				if _rmb_down:
					_rmb_down = false
					if _rdrag:
						_finish_drag(mb)
					else:
						_order_click(mb.position, _rmb_double, mb.shift_pressed)
			MOUSE_BUTTON_MIDDLE:
				_mmb_down = false


func _unhandled_input(e: InputEvent) -> void:
	if not enabled or camera == null:
		return
	if Engine.get_process_frames() - _reenable_frame <= 1:
		return   # the key that released the avatar must not open menus here
	if e is InputEventMouseButton and e.pressed:
		_mouse_press(e as InputEventMouseButton)
	elif e is InputEventKey and e.pressed and not e.echo:
		_key(e as InputEventKey)
	elif e is InputEventKey and e.pressed and e.echo and placement.active:
		_key(e as InputEventKey)


func _mouse_press(mb: InputEventMouseButton) -> void:
	match mb.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			var dir := 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
			if placement.active and not mb.ctrl_pressed:
				placement.rotate_step(dir)
			else:
				rig.zoom(dir * maxf(1.0, mb.factor), _ground(mb.position))
			get_viewport().set_input_as_handled()
		MOUSE_BUTTON_MIDDLE:
			_mmb_down = true
			rig.follow = Callable()
		MOUSE_BUTTON_LEFT:
			if placement.active:
				placement.on_lmb_press(mb.position, mb.shift_pressed)
				return
			_lmb_down = true
			_lmb_start = mb.position
			_lmb_double = mb.double_click
			_box = false
		MOUSE_BUTTON_RIGHT:
			if placement.active:
				placement.cancel()
				return
			_rmb_down = true
			_rmb_start = mb.position
			_rmb_double = mb.double_click
			_rmb_ground = _ground(mb.position)
			_rdrag = false


func _key(k: InputEventKey) -> void:
	var code := k.physical_keycode
	# control groups and Ctrl shortcuts first
	if code >= KEY_0 and code <= KEY_9:
		_group_key(code - KEY_0, k.ctrl_pressed, k.shift_pressed)
		return
	if k.ctrl_pressed and code == KEY_A:
		select_all_military()
		return
	if placement.active:
		if k.is_action(&"rts_menu"):
			placement.cancel()
		elif k.is_action(&"rts_idle_worker"):
			placement.rotate_step(-1.0)
		elif k.is_action(&"rts_rotate_ccw"):
			placement.rotate_step(1.0)
		return
	if k.is_action(&"rts_menu"):
		if hud.help_visible():
			hud.show_help(false)
		elif _box or _rdrag:
			_cancel_drags()
		else:
			open_pause_menu()
	elif k.is_action(&"rts_help"):
		hud.show_help(not hud.help_visible())
	elif k.is_action(&"rts_banners"):
		show_banners = not show_banners
		hud.set_banners_visible(show_banners)
	elif k.is_action(&"rts_pause"):
		toggle_pause()
	elif k.is_action(&"rts_speed_up"):
		step_speed(1)
	elif k.is_action(&"rts_speed_down"):
		step_speed(-1)
	elif k.is_action(&"rts_run"):
		toggle_run()
	elif k.is_action(&"rts_halt"):
		halt()
	elif k.is_action(&"rts_fire"):
		toggle_fire()
	elif k.is_action(&"rts_guard"):
		toggle_guard()
	elif k.is_action(&"rts_loose"):
		toggle_loose()
	elif k.is_action(&"rts_disband"):
		disband()
	elif k.is_action(&"rts_embody"):
		# consume B: the avatar also binds it (to leave the body) and would release at once
		get_viewport().set_input_as_handled()
		embody_selected()
	elif k.is_action(&"rts_home"):
		focus_home()
	elif k.is_action(&"rts_idle_worker"):
		next_idle_worker()
	elif k.is_action(&"rts_follow"):
		toggle_follow()


func _cancel_drags() -> void:
	_box = false
	_lmb_down = false
	_rdrag = false
	_rmb_down = false
	_mmb_down = false
	if hud:
		hud.set_box(Rect2(), -1)
	if markers:
		markers.hide_ghosts()


func _click_select(mb: InputEventMouseButton) -> void:
	var p := mb.position
	var add := mb.shift_pressed
	var r := Picking.pick_regiment(camera, p, Picking.OWN)
	if r:
		if mb.ctrl_pressed and r in selected:
			deselect(r)
		elif _lmb_double:
			select_type_on_screen(r, add)
		else:
			set_selection([r], [], null, add)
		Game.audio.play_ui(&"ui_select")
		return
	var w := Picking.pick_soldier(camera, p, my_workers())
	if w:
		if _lmb_double:
			var vis := get_viewport().get_visible_rect()
			set_selection([], Picking.soldiers_in_rect(camera, vis, my_workers()), null, add)
		else:
			set_selection([], [w], null, add)
		Game.audio.play_ui(&"ui_select")
		return
	var b := Picking.pick_building(camera, p, _ground(p))
	if b:
		select_building(b)
		return
	if not add:
		clear_selection()


func _finish_box(mb: InputEventMouseButton) -> void:
	_box = false
	var rect := Rect2(_lmb_start, Vector2.ZERO).expand(mb.position).abs()
	hud.set_box(Rect2(), -1)
	var regs := Picking.regiments_in_rect(camera, rect, Picking.OWN)
	var workers: Array[Soldier] = []
	if regs.is_empty():
		workers = Picking.soldiers_in_rect(camera, rect, my_workers())
	if regs.is_empty() and workers.is_empty():
		if not mb.shift_pressed:
			clear_selection()
		return
	set_selection(regs, workers, null, mb.shift_pressed)
	Game.audio.play_ui(&"ui_select")


func _group_key(n: int, ctrl: bool, shift: bool) -> void:
	if ctrl:
		for r in my_regiments():
			if r.user.get("ui.group", -1) == n and r not in selected:
				r.user.erase("ui.group")
		groups[n] = {"regs": selected.duplicate(), "workers": selected_workers.duplicate(), "b": selected_building}
		for r in selected:
			r.user["ui.group"] = n
		hud.toast("Group %d assigned" % n)
		hud.on_selection_changed()
		return
	if not groups.has(n):
		return
	var g: Dictionary = groups[n]
	var regs: Array = (g.regs as Array).filter(func(r: Regiment) -> bool: return r.alive_count() > 0)
	var ws: Array = (g.workers as Array).filter(func(s: Soldier) -> bool: return s.alive)
	var b: Building = g.b if g.b and (g.b as Building).alive else null
	if regs.is_empty() and ws.is_empty() and b == null:
		return
	set_selection(regs, ws, b if regs.is_empty() and ws.is_empty() else null, shift)
	var now := Time.get_ticks_msec() / 1000.0
	if _last_group == n and now - _last_group_t < 0.45:
		focus_selection()
	_last_group = n
	_last_group_t = now


# =============================================================================
# Orders
# =============================================================================
func _order_click(screen: Vector2, run: bool, append: bool) -> void:
	var regs := alive_selected()
	var workers := alive_workers()
	var p := _ground(screen)
	if regs.is_empty() and workers.is_empty():
		if selected_building and selected_building.faction == me and p != Vector3.INF and Game.economy:
			if selected_building.def().has("trains"):
				Game.economy.set_rally(selected_building, p)
				Game.audio.play_ui(&"ui_click")
		return
	var foe := Picking.pick_regiment(camera, screen, Picking.ENEMY)
	if foe:
		if regs:
			Game.sim.order_attack(regs, foe, true, append)
			markers.mark_target(foe)
			_flash[foe] = 1.2
			_refresh_highlights()
			_voice(&"attack")
		return
	var b := Picking.pick_building(camera, screen, p)
	if b:
		if Game.enemies(b.faction, me):
			if regs:
				Game.sim.order_attack_building(regs, b, append)
				_voice(&"attack")
			return
		if b.faction == me:
			if workers:
				_workers_to_building(workers, b)
			if regs:
				var garrisonable: bool = b.complete and (b.def().has("tower") or b.role() in [&"keep", &"tower", &"gate"])
				if garrisonable:
					for r in regs:
						r.set_order(Regiment.Order.GARRISON, b.pos, b.yaw, null, b, append)
					notify("Garrisoning the %s" % b.def().get("name", "building"), b.pos)
				else:
					_order_move(regs, b.closest_point(selection_center()), run, append)
			return
	if p == Vector3.INF:
		return
	if workers:
		var res: ResourceNode = Game.economy.resource_at(p, 3.5) if Game.economy else null
		if res and res.alive:
			Game.economy.assign_gather(workers, res)
			Game.audio.play_ui(&"ui_click")
			_flash_point(res.pos, Style.RES_COLORS.get(res.kind, Color.WHITE))
		else:
			_move_workers(workers, p)
	if regs:
		_order_move(regs, p, run, append)


func _voice(_kind: StringName) -> void:
	Game.audio.play_ui(&"ui_click")


func _flash_point(p: Vector3, c: Color) -> void:
	markers.show_ghosts([{"pos": p, "yaw": 0.0, "files": 1, "count": 1, "spacing": 3.0, "rank_spacing": 3.0, "color": c}])
	markers.fade_ghosts()


func _workers_to_building(workers: Array[Soldier], b: Building) -> void:
	if not b.complete or b.hp < b.max_hp - 1.0:
		Game.economy.assign_build(workers, b)
		Game.audio.play_ui(&"ui_build")
		return
	if b.role() == &"farm":
		var best: ResourceNode = null
		var bd := 1e9
		for rn in Game.resource_nodes:
			if rn.alive and rn.source == &"farm" and (rn.owner_faction == me or rn.owner_faction < 0):
				var d := rn.pos.distance_squared_to(b.pos)
				if d < bd:
					bd = d
					best = rn
		if best and bd < 60.0 * 60.0:
			Game.economy.assign_gather(workers, best)
			Game.audio.play_ui(&"ui_click")
			return
	_move_workers(workers, b.closest_point(workers[0].pos))


func _move_workers(workers: Array[Soldier], p: Vector3) -> void:
	var n := workers.size()
	var cols := ceili(sqrt(float(n)))
	for i in n:
		var off := Vector3((i % cols - (cols - 1) * 0.5) * 1.6, 0, (i / cols) * 1.6)
		Game.sim.move_soldier(workers[i], Game.terrain.ground(p + off), false)
		workers[i].job = {}
	_flash_point(p, player_color().lightened(0.3))
	Game.audio.play_ui(&"ui_click")


func _run_mode(regs: Array) -> bool:
	for r: Regiment in regs:
		if not r.user.get("ui.run", false):
			return false
	return not regs.is_empty()


## Plain right-click: the group keeps its relative layout and turns to face the move.
func _order_move(regs: Array[Regiment], p: Vector3, run: bool, append: bool) -> void:
	var plans := move_plans(regs, p)
	run = run or _run_mode(regs)
	for pl in plans:
		var r: Regiment = pl.reg
		Game.sim.order_move([r], pl.pos, pl.yaw, pl.files * r.spacing, run, append)
	markers.show_ghosts(plans)
	markers.fade_ghosts()
	_voice(&"move")


func move_plans(regs: Array[Regiment], p: Vector3) -> Array:
	var c := Vector3.ZERO
	var fx := 0.0
	var fz := 0.0
	for r in regs:
		c += r.center
		fx += sin(r.facing)
		fz += cos(r.facing)
	c /= maxf(1.0, regs.size())
	var old_yaw := atan2(fx, fz)
	var to := p - c
	to.y = 0.0
	var new_yaw := old_yaw if to.length() < 10.0 else atan2(to.x, to.z)
	var rot := Basis(Vector3.UP, new_yaw) * Basis(Vector3.UP, -old_yaw)
	var col := marker_color()
	var plans := []
	for r in regs:
		var rel := r.center - c
		rel.y = 0.0
		if regs.size() == 1:
			rel = Vector3.ZERO
		var dest := Game.terrain.ground(Game.terrain.clamp_to_map(p + rot * rel, 8.0))
		var n := r.alive_count()
		plans.append({"reg": r, "pos": dest, "yaw": new_yaw, "files": clampi(r.files, 1, maxi(1, n)), "count": n,
			"spacing": r.spacing, "rank_spacing": r.rank_spacing, "color": col})
	return plans


## Right-drag line a->b: regiments spread along the line, facing perpendicular to it
## (dragging left-to-right on screen makes them face away from the camera).
func line_plans(regs: Array[Regiment], a: Vector3, b: Vector3) -> Array:
	var d := b - a
	d.y = 0.0
	var length := d.length()
	if length < 0.5:
		return []
	var dir := d / length
	var yaw := atan2(dir.z, -dir.x)
	var sorted := regs.duplicate()
	sorted.sort_custom(func(x: Regiment, y: Regiment) -> bool: return (x.center - a).dot(dir) < (y.center - a).dot(dir))
	var gap := 3.0
	var weights := []
	var wsum := 0.0
	for r: Regiment in sorted:
		var w := maxf(1.0, r.alive_count()) * r.spacing
		weights.append(w)
		wsum += w
	var avail := maxf(length - gap * (sorted.size() - 1), 1.0)
	var x := 0.0
	var col := marker_color()
	var plans := []
	for i in sorted.size():
		var r: Regiment = sorted[i]
		var n := maxi(1, r.alive_count())
		var share: float = avail * weights[i] / wsum
		var min_files := mini(n, 2 if r.role() == &"cavalry" else 3)
		var files := clampi(int(round(share / r.spacing)), min_files, n)
		var pos := a + dir * (x + share * 0.5)
		x += share + gap
		pos = Game.terrain.ground(Game.terrain.clamp_to_map(pos, 8.0))
		plans.append({"reg": r, "pos": pos, "yaw": yaw, "files": files, "count": n,
			"spacing": r.spacing, "rank_spacing": r.rank_spacing, "color": col})
	return plans


func _update_drag_ghosts() -> void:
	var end := _ground(mouse_pos())
	if end == Vector3.INF:
		return
	_rdrag_end = end
	var plans := line_plans(alive_selected(), _rmb_ground, end)
	if plans.is_empty():
		plans = move_plans(alive_selected(), _rmb_ground)
	markers.show_ghosts(plans)


func _finish_drag(mb: InputEventMouseButton) -> void:
	_rdrag = false
	var regs := alive_selected()
	var end := _ground(mb.position)
	if end == Vector3.INF:
		end = _rdrag_end
	if regs.is_empty() or end == Vector3.INF or _rmb_ground == Vector3.INF:
		markers.hide_ghosts()
		return
	var plans := line_plans(regs, _rmb_ground, end)
	if plans.is_empty() or _rmb_ground.distance_to(end) < 3.0:
		_order_click(_rmb_start, _rmb_double, mb.shift_pressed)
		return
	var run := _rmb_double or _run_mode(regs)
	for pl in plans:
		var r: Regiment = pl.reg
		r.files = pl.files
		Game.sim.order_move([r], pl.pos, pl.yaw, pl.files * r.spacing, run, mb.shift_pressed)
	markers.show_ghosts(plans)
	markers.fade_ghosts()
	_voice(&"move")


# =============================================================================
# Hotkey actions (also used by HUD buttons)
# =============================================================================
func toggle_run() -> void:
	var regs := alive_selected()
	if regs.is_empty():
		return
	var on := not _run_mode(regs)
	for r in regs:
		r.user["ui.run"] = on
		r.run = on
	hud.toast("Run" if on else "Walk")
	hud.on_selection_changed()


func halt() -> void:
	var regs := alive_selected()
	if regs:
		Game.sim.order_halt(regs)
	for w in alive_workers():
		Game.sim.stop_soldier(w)
		w.job = {}
	if regs or selected_workers:
		hud.toast("Halt!")


func toggle_fire() -> void:
	var regs := alive_selected()
	if regs.is_empty():
		return
	var on := false
	for r in regs:
		if not r.fire_at_will:
			on = true
	for r in regs:
		r.fire_at_will = on
	hud.toast("Fire at will" if on else "Hold fire")
	hud.on_selection_changed()


func toggle_guard() -> void:
	var regs := alive_selected()
	if regs.is_empty():
		return
	var on := false
	for r in regs:
		if r.stance != Regiment.Stance.HOLD_GROUND:
			on = true
	for r in regs:
		if on:
			r.user["ui.prev_stance"] = r.stance
			r.stance = Regiment.Stance.HOLD_GROUND
		else:
			r.stance = r.user.get("ui.prev_stance", Regiment.Stance.AGGRESSIVE)
			if r.stance == Regiment.Stance.HOLD_GROUND:
				r.stance = Regiment.Stance.AGGRESSIVE
	hud.toast("Guard mode" if on else "Guard mode off")
	hud.on_selection_changed()


func toggle_loose() -> void:
	var regs := alive_selected()
	if regs.is_empty():
		return
	var on := false
	for r in regs:
		if not r.loose:
			on = true
	for r in regs:
		r.loose = on
	hud.toast("Loose formation" if on else "Tight formation")
	hud.on_selection_changed()


func disband() -> void:
	var regs := alive_selected()
	if regs.is_empty():
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now - _disband_armed > 2.5:
		_disband_armed = now
		hud.toast("Press Delete again to disband %s" % (regs[0].name if regs.size() == 1 else "%d regiments" % regs.size()), &"warn")
		return
	_disband_armed = -10.0
	for r in regs:
		if Game.sim.has_method("disband"):
			Game.sim.call("disband", r)
		else:
			for s in r.soldiers.duplicate():
				if s.alive and not s.embodied:
					Game.sim.remove_soldier(s)
			if r.alive_count() == 0 and r in Game.sim.regiments:
				Game.sim.regiments.erase(r)
				Game.regiment_destroyed.emit(r)
	notify("Disbanded %d regiment%s" % [regs.size(), "" if regs.size() == 1 else "s"])
	clear_selection()


func toggle_pause() -> void:
	Game.paused = not Game.paused
	hud.set_paused(Game.paused)


func set_speed(s: float) -> void:
	Game.time_scale = clampf(s, 0.25, 4.0)
	if Game.paused:
		Game.paused = false
		hud.set_paused(false)
	hud.on_speed_changed()


func step_speed(dir: int) -> void:
	var i := SPEEDS.find(Game.time_scale)
	if i < 0:
		i = 1
	set_speed(SPEEDS[clampi(i + dir, 0, SPEEDS.size() - 1)])
	hud.toast("Speed ×%s" % str(Game.time_scale))


func focus_home() -> void:
	var f := Game.player()
	if f == null:
		return
	var p := f.keep.pos if f.keep and f.keep.alive else f.start_pos
	focus(p, 55.0)


func toggle_follow() -> void:
	var regs := alive_selected()
	if regs.is_empty() and alive_workers().is_empty():
		follow_selected = false
	else:
		follow_selected = not follow_selected
	if follow_selected:
		rig.follow = func() -> Vector3:
			var c := selection_center()
			return c if c != Vector3.INF else Vector3.INF
		hud.toast("Following")
	else:
		rig.follow = Callable()
		hud.toast("Free camera")


func next_idle_worker() -> void:
	var idle: Array[Soldier] = []
	for s in my_workers():
		if s.job.is_empty() and not s.has_goal and s.state == Soldier.State.IDLE:
			idle.append(s)
	if idle.is_empty():
		hud.toast("No idle workers")
		return
	_idle_i = (_idle_i + 1) % idle.size()
	var w := idle[_idle_i]
	set_selection([], [w], null, false)
	focus(w.pos, clampf(rig.height_target, 20.0, 50.0))


func embody_selected() -> void:
	var s: Soldier = null
	var regs := alive_selected()
	if regs:
		var r := regs[0]
		if r.leader and r.leader.alive:
			s = r.leader
		else:
			var bd := 1e9
			for x in r.soldiers:
				if x.alive:
					var d := x.pos.distance_squared_to(rig.focus)
					if d < bd:
						bd = d
						s = x
	elif alive_workers():
		s = alive_workers()[0]
	if s == null:
		hud.toast("Select a regiment to take the field", &"warn")
		return
	if Game.avatar == null or not Game.avatar.can_embody(s):
		hud.toast("Embodiment is not available for this soldier yet", &"warn")
		Game.audio.play_ui(&"ui_error")
		return
	if not Game.avatar.embody(s):
		hud.toast("Could not take command of this soldier", &"warn")


func start_placement(type: StringName) -> void:
	if alive_workers().is_empty():
		hud.toast("Select workers to build", &"warn")
		return
	placement.begin(type)


func train(b: Building, unit: StringName) -> void:
	if b == null or Game.economy == null:
		return
	var f := Game.faction(b.faction)
	var d := Defs.unit(unit)
	var lim: int = d.get("limit", 0)
	if lim > 0 and unit_count(unit) >= lim:
		hud.toast("Only %d %s allowed" % [lim, d.get("name", unit)], &"warn")
		Game.audio.play_ui(&"ui_error")
		return
	if f and not f.can_afford(d.get("cost", {})):
		hud.toast("Not enough resources for %s" % d.get("name", unit), &"warn")
		Game.audio.play_ui(&"ui_error")
		return
	if Game.economy.queue_unit(b, unit):
		Game.audio.play_ui(&"ui_train")
	else:
		hud.toast("Cannot train %s here now" % d.get("name", unit), &"warn")
		Game.audio.play_ui(&"ui_error")
	hud.on_selection_changed()


func cancel_train(b: Building, index: int) -> void:
	if b and Game.economy:
		Game.economy.cancel_unit(b, index)
		Game.audio.play_ui(&"ui_click")
		hud.on_selection_changed()


func research(b: Building, up: StringName) -> void:
	if Game.economy and Game.economy.research(b, up):
		Game.audio.play_ui(&"ui_train")
	else:
		hud.toast("Cannot research %s now" % Defs.UPGRADES.get(up, {}).get("name", up), &"warn")
		Game.audio.play_ui(&"ui_error")
	hud.on_selection_changed()


## Regiments of a type alive + queued for the player (for "limit").
func unit_count(unit: StringName) -> int:
	var n := 0
	for r in my_regiments():
		if r.type == unit:
			n += 1
	if Game.economy:
		for b in Game.economy.buildings_of(me):
			for q in b.queue:
				if q.get("unit", &"") == unit:
					n += 1
	return n


func building_count(type: StringName) -> int:
	var n := 0
	if Game.economy:
		for b in Game.economy.buildings_of(me):
			if b.type == type:
				n += 1
	return n


func minimap_order(p: Vector3, append := false) -> void:
	var regs := alive_selected()
	if regs:
		_order_move(regs, Game.terrain.ground(p), false, append)
	elif alive_workers():
		_move_workers(alive_workers(), Game.terrain.ground(p))


func open_pause_menu() -> void:
	if is_instance_valid(_pause_menu) or is_instance_valid(_end_screen) and _end_screen.visible:
		return
	_pause_menu = PauseMenu.new()
	hud.add_child(_pause_menu)
	_pause_menu.closed.connect(func() -> void:
		_pause_menu = null
		reload_settings()
		hud.set_paused(Game.paused))


# =============================================================================
# Signals
# =============================================================================
func _on_regiment_created(r: Regiment) -> void:
	all_regiments.append(r)
	if hud:
		hud.mark_cards_dirty()


func _on_regiment_destroyed(r: Regiment) -> void:
	if r in selected:
		deselect(r)
	_highlit.erase(r)
	_flash.erase(r)
	if hover_regiment == r:
		hover_regiment = null
	if hud:
		hud.mark_cards_dirty()
		if r.faction == me and Game.running:
			hud.log_message("%s %s been wiped out" % [r.name, "have"], me, r.center, &"bad")


func _on_regiment_routing(r: Regiment) -> void:
	if not Game.running or hud == null:
		return
	if r.faction == me:
		hud.log_message("%s are fleeing the field!" % r.name, me, r.center, &"bad")
	elif Game.enemies(r.faction, me):
		hud.log_message("The enemy's %s break and run!" % r.name, me, r.center, &"good")


func _on_regiment_rallied(r: Regiment) -> void:
	if Game.running and hud and r.faction == me:
		hud.log_message("%s have rallied" % r.name, me, r.center, &"good")


func _on_soldier_spawned(s: Soldier) -> void:
	if s.regiment == null:
		_loose.append(s)


func _on_soldier_hit(s: Soldier, _attacker: Soldier, _dmg: float, _pos: Vector3, _dir: Vector3, _kind: StringName) -> void:
	if s.faction != me:
		return
	var now := Game.time
	if now - _last_hit_scan < 0.75:
		return
	_last_hit_scan = now
	_attack_ping(s.pos, "Our men are under attack!" if s.regiment else "Our workers are under attack!")


func _on_building_damaged(b: Building, _amount: float, _pos: Vector3, _kind: StringName) -> void:
	if b.faction != me:
		return
	_attack_ping(b.pos, "The %s is under attack!" % b.def().get("name", "building"))


func _attack_ping(p: Vector3, text: String) -> void:
	var now := Game.time
	var cell := Vector2i(floori(p.x / 100.0), floori(p.z / 100.0))
	if now - float(_ping_cells.get(cell, -100.0)) < 12.0:
		return
	_ping_cells[cell] = now
	hud.ping(p, Color(1.0, 0.25, 0.15))
	if now - _last_alert > 20.0 and not on_screen(p):
		_last_alert = now
		hud.log_message(text, me, p, &"attack")
		Game.audio.play_ui(&"bell")


func _on_building_destroyed(b: Building) -> void:
	if b == selected_building:
		clear_selection()
	if Game.running and hud:
		if b.faction == me:
			hud.log_message("Our %s has fallen" % b.def().get("name", "building"), me, b.pos, &"bad")
		elif Game.enemies(b.faction, me) and not b.is_wall():
			hud.log_message("The enemy %s is destroyed" % b.def().get("name", "building"), me, b.pos, &"good")


func _on_building_completed(b: Building) -> void:
	if Game.running and hud and b.faction == me and Game.time > 1.0 and not b.is_wall():
		hud.log_message("%s completed" % b.def().get("name", "Building"), me, b.pos, &"good")
	if b == selected_building and hud:
		hud.on_selection_changed()


func _on_unit_trained(r: Regiment, _b: Building) -> void:
	if r and r.faction == me and hud and Game.running and Defs.unit(r.type).get("role", &"") != &"worker":
		hud.log_message("%s %s ready for battle" % [r.name, "are"], me, r.center, &"good")


func _on_message(text: String, faction_id: int, pos: Vector3, kind: StringName) -> void:
	if hud and (faction_id < 0 or faction_id == me):
		hud.log_message(text, faction_id, pos, kind)


func _on_embodied(s: Soldier) -> void:
	_embodied = s
	if s:
		set_enabled(false)
		hud.visible = false
		markers.visible = false
		hover_regiment = null
		_refresh_highlights()
	else:
		set_enabled(true)
		hud.visible = not ((fixed_cam and not Game.flag("hud")) or Game.flag("nohud"))
		markers.visible = true
		var p := Game.avatar.soldier.pos if Game.avatar and Game.avatar.soldier else rig.focus
		rig.set_focus_now(Game.terrain.ground(p))
		rig.height = 18.0
		rig.height_target = 30.0
		_refresh_highlights()


func _on_battle_ended(winner: int) -> void:
	_cancel_drags()
	if placement.active:
		placement.cancel()
	await get_tree().create_timer(2.5).timeout
	if not is_inside_tree():
		return
	if is_instance_valid(_pause_menu):
		_pause_menu.call("close")
	_end_screen = EndScreen.new()
	hud.add_child(_end_screen)
	_end_screen.call("setup", winner)
	if _end_screen.has_signal("dismissed"):
		_end_screen.connect("dismissed", func() -> void: hud.visible = true)
