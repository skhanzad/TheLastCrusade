extends CommandApi
## The general's-eye view: RTS camera, selection, orders, building placement, HUD,
## pause/victory screens and the hand-over to embodiment.
## Keeps every CommandApi signature; honours --cam (fixed camera, input disabled).
##
## Selection is shown on the ground only (rings under the men's feet, markers.gd); the
## crowd is never tinted. Orders (see ui/hud/help.gd for the full key map):
##   right-click move / attack · right-drag battle line (wheel cycles the layout)
##   Alt + right-drag paint the direction of attack (route around, then charge)
##   Ctrl + right-drag paint a march path · Ctrl + right-click attack-move
##   Shift queues (numbered waypoint pennants) · hold Tab for the command wheel
##   double-click a man to take the field as him (camera swoops down into his eyes)

const Style = preload("res://ui/style.gd")
const Settings = preload("res://ui/settings.gd")
const RtsCamera = preload("res://ui/rts_camera.gd")
const Picking = preload("res://ui/picking.gd")
const Markers = preload("res://ui/markers.gd")
const Orders = preload("res://ui/orders.gd")
const Placement = preload("res://ui/placement.gd")
const Hud = preload("res://ui/hud/hud.gd")
const PauseMenu = preload("res://ui/pause_menu.gd")
const EndScreen = preload("res://ui/end_screen.gd")
const UiProf = preload("res://ui/ui_prof.gd")

const SPEEDS := [0.5, 1.0, 2.0, 4.0]
const ATTACK_COLOR := Color(1.0, 0.34, 0.16, 0.95)
const SWOOP_TIME := 0.6
const ROSTER_SCRIPT := "res://ui/roster.gd"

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
var cinematic := false
var edge_scroll := true
var show_banners := true
var zoom_speed := 1.0
var invert_zoom := false
var fixed_cam := false
var me := 0
## battle-line brush layout (index into Orders.LAYOUTS); the wheel cycles it while dragging
var line_layout := 0
## last orders given through the gestures (tests read these)
var last_gesture := {}

var _lmb_down := false
var _lmb_start := Vector2.ZERO
var _lmb_double := false
var _box := false
var _rmb_down := false
var _rmb_start := Vector2.ZERO
var _rmb_ground := Vector3.INF
var _rmb_double := false
var _rmb_mode := &"line"            ## &"line" | &"attack" (Alt) | &"path" (Ctrl)
var _rmb_ctrl := false
var _rdrag := false
var _rdrag_end := Vector3.INF
var _attack_foe: Regiment           ## Alt-drag that started on an enemy
var _stroke := PackedVector3Array() ## Ctrl-drag raw stroke
var _ghost_t := 0.0
var _mmb_down := false
var _hover_t := 0.0
var _sel_t := 0.0
var _viz_t := 0.0
var _ring_sig := -1
var _loose: Array[Soldier] = []     ## soldiers spawned without a regiment (workers, civilians)
var _loose_t := 0.0
var _flash := {}                    ## Regiment -> seconds left of the red target rings
var _hover_rings: Regiment
var _hover_enemy := false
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
var _roster: Node
var _embodied: Soldier
var _swoop := {}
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
	zoom_speed = float(Settings.get_value("game", "zoom_speed", 1.0))
	invert_zoom = bool(Settings.get_value("game", "invert_zoom", false))
	if rig:
		rig.speed_mult = float(Settings.get_value("game", "camera_speed", 1.0))
		rig.zoom_to_cursor = bool(Settings.get_value("game", "zoom_to_cursor", true))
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
	markers.bind_terrain()
	markers.set_ring_colors(ring_color(me), Color(0.96, 0.94, 0.88, 0.9), ring_color(_enemy_faction()))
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


func _enemy_faction() -> int:
	for f in Game.factions:
		if Game.enemies(f.id, me):
			return f.id
	return -1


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
	_rebuild_rings()
	_viz_t = 0.0
	follow_selected = false
	cinematic = false
	rig.follow = Callable()
	rig.orbit_speed = 0.0
	Game.selection_changed.emit()
	if hud:
		hud.on_selection_changed()


func deselect(r: Regiment) -> void:
	if r in selected:
		selected.erase(r)
		r.selected = false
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


## Ground-ring colour of a faction: its banner colour, lifted so it reads on grass and sand.
func ring_color(faction_id: int) -> Color:
	var f := Game.faction(faction_id)
	if f == null:
		return Color(1.0, 0.3, 0.2)
	var c := f.color
	return Color.from_hsv(c.h, clampf(c.s * 0.9 + 0.05, 0.0, 1.0), 1.0)


func player_color() -> Color:
	var f := Game.player()
	return f.color if f else Color.WHITE


func _rebuild_rings() -> void:
	if markers == null:
		return
	var list: Array[Soldier] = []
	for r in selected:
		for s in r.soldiers:
			if s.alive:
				list.append(s)
	for w in selected_workers:
		if w.alive:
			list.append(w)
	markers.set_selection(list, ring_color(me))
	_ring_sig = list.size()


## Hover rings (fainter) and the red rings of regiments just ordered to be attacked.
func _refresh_highlights() -> void:
	if markers == null:
		return
	var hr: Regiment = hover_regiment if _embodied == null and not (hover_regiment in selected) else null
	if hr != _hover_rings:
		_hover_rings = hr
		_hover_enemy = hr != null and Game.enemies(hr.faction, me)
		markers.set_hover(hr.alive_soldiers() if hr else ([] as Array[Soldier]), _hover_enemy)
	var tl: Array[Soldier] = []
	for r in _flash:
		tl.append_array((r as Regiment).alive_soldiers())
	markers.set_targets(tl)


## Red dashed rings under a regiment for a moment (it was just ordered to be attacked).
func flash_target(r: Regiment) -> void:
	if r == null:
		return
	_flash[r] = 1.6
	_refresh_highlights()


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
		_rebuild_rings()
		Game.selection_changed.emit()
		hud.on_selection_changed()
	elif _ring_sig > 64 and markers.selection_ring_count() > 0:
		# compact the ring list once a quarter of the marked men have fallen
		var alive := 0
		for r in selected:
			alive += r.alive_count()
		alive += selected_workers.size()
		if alive < _ring_sig * 3 / 4:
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


## Select a regiment and keep the camera on it (double-click its card).
func follow_regiment(r: Regiment) -> void:
	if r == null or r.alive_count() == 0:
		return
	set_selection([r], [], null, false)
	focus(r.center, clampf(rig.height_target, 25.0, 70.0))
	follow_selected = true
	rig.follow = func() -> Vector3:
		return r.center if r.alive_count() > 0 else Vector3.INF
	hud.toast("Following %s" % r.name)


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
	if not _swoop.is_empty():
		_swoop_step(delta)
	elif enabled and not fixed_cam:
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
	if not _flash.is_empty():
		var expired := false
		for r in _flash.keys():
			_flash[r] -= delta
			if _flash[r] <= 0.0:
				_flash.erase(r)
				expired = true
		if expired:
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
			_update_drag_preview()
	else:
		_viz_t -= delta
		if _viz_t <= 0.0:
			_viz_t = 0.1
			_update_order_viz()
	if hud.wheel.is_open():
		hud.wheel.point(mouse_pos())
	if placement.active:
		placement.on_mouse(mouse_pos())
	markers.set_building(selected_building, hover_building if not placement.active else null, ring_color(me) if selected_building == null or selected_building.faction == me else ring_color(selected_building.faction))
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
	if edge_scroll and not _mmb_down and not _box and not _rdrag and DisplayServer.window_is_focused() and not hud.wheel.is_open():
		var mp := mouse_pos()
		var sz := get_viewport().get_visible_rect().size
		if Rect2(Vector2.ZERO, sz).grow(1.0).has_point(mp):
			if mp.x <= 3.0: mv.x -= 1.0
			elif mp.x >= sz.x - 4.0: mv.x += 1.0
			if mp.y <= 3.0: mv.y += 1.0
			elif mp.y >= sz.y - 4.0: mv.y -= 1.0
	if mv != Vector2.ZERO and (follow_selected or cinematic):
		follow_selected = false
		cinematic = false
		rig.follow = Callable()
	rig.pan(mv.limit_length(1.0), delta, Input.is_key_pressed(KEY_SHIFT))
	var rot := 0.0
	if not ctrl and not focus_ui:
		if Input.is_action_pressed(&"rts_rot_left"): rot += 1.0
		if Input.is_action_pressed(&"rts_rot_right"): rot -= 1.0
	if rot != 0.0:
		cinematic = false
	rig.rotate(rot, delta)


func _update_hover() -> void:
	var mp := mouse_pos()
	var over_ui := get_viewport().gui_get_hovered_control() != null
	var hr: Regiment = null
	var hb: Building = null
	if not over_ui and not _box and not placement.active and not hud.wheel.is_open():
		hr = Picking.pick_regiment(camera, mp, Picking.ANY)
		if hr == null:
			hb = Picking.pick_building(camera, mp, _ground(mp))
	if hr != hover_regiment:
		hover_regiment = hr
		_refresh_highlights()
	hover_building = hb
	_update_cursor()
	_update_contact_preview()
	if _box:
		var rect := Rect2(_lmb_start, Vector2.ZERO).expand(mp).abs()
		hud.set_box(rect, Picking.regiments_in_rect(camera, rect, Picking.OWN).size())


## Faint charge arrows and a contact marker while an enemy is under the cursor.
func _update_contact_preview() -> void:
	var lines := markers.hover_lines
	var foe := hover_regiment
	var regs: Array[Regiment] = []
	if foe and not _rdrag and not _box:
		# regiments already sent against this enemy keep their own arrows (order viz)
		for r in alive_selected():
			if not _committed_against(r, foe):
				regs.append(r)
	if foe == null or not Game.enemies(foe.faction, me) or regs.is_empty() or _rdrag or _box:
		if lines.n > 0:
			lines.clear()
			hud.overlay.contacts.clear()
		return
	lines.begin()
	var w := _line_w()
	var fr := Orders.radius_of(foe)
	var c := Vector3.ZERO
	var slow := 99.0
	for i in mini(regs.size(), 16):
		var r := regs[i]
		var to := Orders.flat(foe.center - r.center)
		var d := to.length()
		if d < 1.0:
			continue
		var dir := to / d
		var tip := foe.center - dir * minf(fr * 0.8, d * 0.5)
		lines.add(PackedVector3Array([r.center + dir * minf(Orders.radius_of(r) * 0.6, d * 0.3), tip]), w * 1.2, Color(ATTACK_COLOR, 0.7), Markers.L_CHARGE, minf(6.0 + w * 2.0, d * 0.3), w * 3.0)
		c += r.center
		slow = minf(slow, float(r.def().get("run", 3.5)))
	lines.commit()
	c /= maxf(1.0, mini(regs.size(), 16))
	var approach := Orders.flat(foe.center - c)
	var dist := maxf(0.0, approach.length() - fr)
	hud.overlay.contacts = [{"pos": foe.center, "text": Orders.side_name(foe, approach.normalized()) if approach.length() > 1.0 else "",
		"sub": "%s · ≈ %d s" % [foe.name, int(dist / maxf(0.5, slow))]}]


func _committed_against(r: Regiment, foe: Regiment) -> bool:
	if r.order_regiment == foe and (r.order == Regiment.Order.ATTACK or r.order == Regiment.Order.CHARGE):
		return true
	for e in r.queued_orders:
		if e.get("regiment") == foe:
			return true
	return false


func _line_w() -> float:
	return clampf(rig.height * 0.011, 0.55, 5.0)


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
# Standing orders of the selection: routes, queued waypoints, attack arrows
# =============================================================================
func _update_order_viz() -> void:
	var lines := markers.paths
	var ov = hud.overlay
	lines.begin()
	ov.flags.clear()
	var regs := alive_selected()
	if regs.is_empty() or _embodied != null:
		lines.commit()
		return
	var w := _line_w()
	var col := ring_color(me)
	var shown := 0
	for r in regs:
		if shown >= 24:
			break
		shown += 1
		var from := r.center
		var n := 0
		var vias: Array = r.user.get("ui.vias", [])
		match r.order:
			Regiment.Order.MOVE, Regiment.Order.GARRISON:
				var dest := r.order_pos
				if Orders.flat(dest - from).length() > 4.0:
					var pts := PackedVector3Array([from])
					var via := _via_for(vias, dest)
					if via.size() > 0:
						pts.append_array(via)
					elif r.path.size() > 0 and r.path_i < r.path.size():
						for i in range(r.path_i, r.path.size()):
							pts.append(r.path[i])
					pts.append(dest)
					lines.add(pts, w, Color(col, 0.9), Markers.L_MOVE)
					n += 1
					ov.flags.append({"pos": dest, "n": n if not r.queued_orders.is_empty() else 0, "color": col})
				from = dest
			Regiment.Order.ATTACK, Regiment.Order.CHARGE, Regiment.Order.FIRE_AT:
				var tgt := r.order_regiment
				if tgt and tgt.alive_count() > 0:
					from = _attack_arrow(lines, r, from, tgt.center, Orders.radius_of(tgt), w)
				elif r.order_building and r.order_building.alive:
					from = _attack_arrow(lines, r, from, r.order_building.closest_point(from), 0.0, w)
		for e: Dictionary in r.queued_orders:
			n += 1
			var o: int = e.order
			if o == Regiment.Order.MOVE or o == Regiment.Order.GARRISON:
				var p: Vector3 = e.pos
				var pts := PackedVector3Array([from])
				pts.append_array(_via_for(vias, p))
				pts.append(p)
				lines.add(pts, w * 0.8, Color(col, 0.8), Markers.L_QUEUE)
				ov.flags.append({"pos": p, "n": n, "color": col})
				from = p
			elif o == Regiment.Order.ATTACK or o == Regiment.Order.CHARGE:
				var t: Regiment = e.regiment
				var b: Building = e.building
				if t and t.alive_count() > 0:
					from = _attack_arrow(lines, r, from, t.center, Orders.radius_of(t), w)
				elif b and b.alive:
					from = _attack_arrow(lines, r, from, b.closest_point(from), 0.0, w)
	lines.commit()


func _via_for(vias: Array, dest: Vector3) -> PackedVector3Array:
	for e: Dictionary in vias:
		if (e.pos as Vector3).is_equal_approx(dest):
			return e.pts
	return PackedVector3Array()


func _attack_arrow(lines: Markers.Lines, _r: Regiment, from: Vector3, target: Vector3, target_r: float, w: float) -> Vector3:
	var to := Orders.flat(target - from)
	var d := to.length()
	if d < 3.0:
		return from
	var dir := to / d
	var tip := target - dir * minf(target_r * 0.7, d * 0.5)
	lines.add(PackedVector3Array([from, tip]), w * 1.6, ATTACK_COLOR, Markers.L_ATTACK, minf(5.0 + w * 3.0, d * 0.35), w * 4.2)
	return tip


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
		&"rts_roster": [KEY_F2], &"rts_banners": [KEY_F3], &"rts_follow": [KEY_T],
		&"rts_speed_up": [KEY_EQUAL, KEY_KP_ADD], &"rts_speed_down": [KEY_MINUS, KEY_KP_SUBTRACT],
		&"rts_wheel": [KEY_TAB], &"rts_cinematic": [KEY_O],
		&"rts_form_line": [KEY_Z], &"rts_form_column": [KEY_X], &"rts_form_wedge": [KEY_V],
		&"rts_stance": [KEY_K],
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
	if not enabled or hud == null or camera == null or not _swoop.is_empty():
		return
	if e is InputEventKey and not e.pressed and (e as InputEventKey).physical_keycode == KEY_TAB:
		if hud.wheel.is_open():
			_wheel_release()
			get_viewport().set_input_as_handled()
		return
	if e is InputEventMouseButton:
		var wb := e as InputEventMouseButton
		if wb.button_index == MOUSE_BUTTON_WHEEL_UP or wb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if not fixed_cam and Engine.get_process_frames() - _reenable_frame > 1:
				var c := get_viewport().gui_get_hovered_control()
				if c == null or not _gui_wants_wheel(c):
					if wb.pressed:
						_wheel_event(wb)
					get_viewport().set_input_as_handled()
			return
	elif e is InputEventMagnifyGesture:
		var mg := e as InputEventMagnifyGesture
		if mg.factor > 0.0 and not fixed_cam:
			wheel_zoom(log(mg.factor) / -log(RtsCamera.NOTCH), _zoom_point(mg.position))
			get_viewport().set_input_as_handled()
		return
	elif e is InputEventPanGesture:
		var pg := e as InputEventPanGesture
		var c2 := get_viewport().gui_get_hovered_control()
		if not fixed_cam and (c2 == null or not _gui_wants_wheel(c2)):
			# two-finger swipe: vertical zooms, sideways turns the view
			if absf(pg.delta.y) > 0.0:
				wheel_zoom(-pg.delta.y * 0.12, _zoom_point(pg.position))
			if absf(pg.delta.x) > 0.0:
				rig.yaw -= pg.delta.x * 0.012
			get_viewport().set_input_as_handled()
		return
	if e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		if hud.wheel.is_open():
			hud.wheel.point(mm.position)
			return
		if _mmb_down:
			rig.orbit(mm.relative)
			cinematic = false
		if _lmb_down and not _box and not placement.active and mm.position.distance_to(_lmb_start) > 8.0:
			_box = true
		if _box:
			hud.set_box(Rect2(_lmb_start, Vector2.ZERO).expand(mm.position).abs(), -1)
		if _rmb_down and not _rdrag and not alive_selected().is_empty() and mm.position.distance_to(_rmb_start) > 14.0 and _rmb_ground != Vector3.INF:
			_rdrag = true
			_ghost_t = 0.0
			markers.paths.clear()
			hud.overlay.flags.clear()
		if _rdrag and _rmb_mode == &"path":
			_stroke_add(_ground(mm.position))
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
					elif _rmb_ctrl:
						attack_move(_ground(mb.position), mb.shift_pressed)
					else:
						_order_click(mb.position, _rmb_double, mb.shift_pressed)
			MOUSE_BUTTON_MIDDLE:
				_mmb_down = false


func _unhandled_input(e: InputEvent) -> void:
	if not enabled or camera == null or hud == null or not _swoop.is_empty():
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
	if hud.wheel.is_open():
		if mb.button_index == MOUSE_BUTTON_LEFT:
			hud.wheel.point(mb.position)
			_wheel_release()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			hud.wheel.close()
		get_viewport().set_input_as_handled()
		return
	match mb.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			if _wheel_event(mb):
				get_viewport().set_input_as_handled()
		MOUSE_BUTTON_MIDDLE:
			_mmb_down = true
			rig.follow = Callable()
			cinematic = false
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
			_rmb_ctrl = mb.ctrl_pressed
			_rdrag = false
			_rmb_mode = &"attack" if mb.alt_pressed else (&"path" if mb.ctrl_pressed else &"line")
			_attack_foe = null
			_stroke = PackedVector3Array()
			if _rmb_mode == &"attack":
				_attack_foe = Picking.pick_regiment(camera, mb.position, Picking.ENEMY)
			elif _rmb_mode == &"path" and _rmb_ground != Vector3.INF:
				_stroke.append(_rmb_ground)


## Wheel notch (or touchpad fraction): line layout while right-dragging, building rotation
## while placing, otherwise zoom. Returns true when used.
func _wheel_event(mb: InputEventMouseButton) -> bool:
	if hud.wheel.is_open():
		return true
	var dir := 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
	if _rdrag and _rmb_mode == &"line":
		cycle_layout(1 if dir < 0.0 else -1)
	elif placement.active and not mb.ctrl_pressed:
		placement.rotate_step(dir)
	else:
		# factor: high-precision wheels and touchpads send fractions of a notch (0 = unknown)
		var steps := mb.factor if mb.factor > 0.0 else 1.0
		wheel_zoom(dir * minf(steps, 4.0), _zoom_point(mb.position))
	return true


## Zoom by `steps` notches (> 0 in), applying the player's speed and invert settings.
func wheel_zoom(steps: float, screen := Vector2.INF) -> void:
	if rig == null:
		return
	rig.zoom(steps * zoom_speed * (-1.0 if invert_zoom else 1.0), screen)


## Where a zoom is anchored: the cursor over the world (or a floating banner); over the
## minimap and the panels it zooms about the screen centre.
func _zoom_point(p: Vector2) -> Vector2:
	var c := get_viewport().gui_get_hovered_control()
	if c == null or c == hud.banners or hud.banners.is_ancestor_of(c) or c == hud.overlay:
		return p
	return Vector2.INF


## HUD controls that scroll with the wheel keep it; everything else lets the world zoom.
func _gui_wants_wheel(c: Control) -> bool:
	if is_instance_valid(_pause_menu) or (is_instance_valid(_end_screen) and _end_screen.visible):
		return true   # menus own the wheel while open
	var n: Node = c
	while n != null and n != hud:
		if n is ScrollContainer or n is Range or n is ItemList or n is Tree or n is TextEdit or n is OptionButton or n is PopupMenu:
			return true
		if n == hud.help:
			return true
		n = n.get_parent()
	return false


func _key(k: InputEventKey) -> void:
	var code := k.physical_keycode
	# control groups and Ctrl shortcuts first
	if code >= KEY_0 and code <= KEY_9:
		_group_key(code - KEY_0, k.ctrl_pressed, k.shift_pressed)
		return
	if k.ctrl_pressed and code == KEY_A:
		select_all_military()
		return
	if k.ctrl_pressed and code == KEY_F:
		toggle_fire_arrows()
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
		if hud.wheel.is_open():
			hud.wheel.close()
		elif hud.help_visible():
			hud.show_help(false)
		elif _roster_open():
			toggle_roster()
		elif _box or _rdrag:
			_cancel_drags()
		else:
			open_pause_menu()
	elif k.is_action(&"rts_wheel"):
		open_wheel()
		get_viewport().set_input_as_handled()
	elif k.is_action(&"rts_help"):
		hud.show_help(not hud.help_visible())
	elif k.is_action(&"rts_roster"):
		toggle_roster()
	elif k.is_action(&"rts_banners"):
		show_banners = not show_banners
		hud.set_banners_visible(show_banners)
		hud.toast("Banners shown" if show_banners else "Banners hidden")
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
		set_formation(&"loose")
	elif k.is_action(&"rts_form_line"):
		set_formation(&"line")
	elif k.is_action(&"rts_form_column"):
		set_formation(&"column")
	elif k.is_action(&"rts_form_wedge"):
		set_formation(&"wedge")
	elif k.is_action(&"rts_stance"):
		cycle_stance()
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
	elif k.is_action(&"rts_cinematic"):
		toggle_cinematic()


func _cancel_drags() -> void:
	_box = false
	_lmb_down = false
	_rdrag = false
	_rmb_down = false
	_mmb_down = false
	_stroke = PackedVector3Array()
	if hud:
		hud.set_box(Rect2(), -1)
		hud.overlay.hint = ""
		hud.overlay.contacts.clear()
	if markers:
		markers.hide_ghosts()
		markers.drag.clear()


func _click_select(mb: InputEventMouseButton) -> void:
	var p := mb.position
	var add := mb.shift_pressed
	var r := Picking.pick_regiment(camera, p, Picking.OWN)
	if r:
		if _lmb_double and not mb.alt_pressed:
			# double-click a man: take the field as him
			var s := Picking.pick_soldier(camera, p, r.soldiers)
			if s == null:
				s = r.leader if r.leader and r.leader.alive else _nearest_alive(r, _ground(p))
			if s:
				set_selection([r], [], null, false)
				embody_soldier(s)
				return
		if mb.ctrl_pressed and r in selected:
			deselect(r)
		elif mb.alt_pressed:
			select_type_on_screen(r, add)
		else:
			set_selection([r], [], null, add)
		Game.audio.play_ui(&"ui_select")
		return
	var w := Picking.pick_soldier(camera, p, my_workers())
	if w:
		if _lmb_double and not mb.alt_pressed:
			set_selection([], [w], null, false)
			embody_soldier(w)
			return
		if mb.alt_pressed:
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


func _nearest_alive(r: Regiment, p: Vector3) -> Soldier:
	var best: Soldier = null
	var bd := INF
	for s in r.soldiers:
		if s.alive and s.visible:
			var d := s.pos.distance_squared_to(p) if p != Vector3.INF else 0.0
			if d < bd:
				bd = d
				best = s
	return best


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
			_clear_vias(regs, append)
			Game.sim.order_attack(regs, foe, true, append)
			flash_target(foe)
			_voice(&"attack")
			last_gesture = {"kind": &"attack", "foe": foe}
		return
	var b := Picking.pick_building(camera, screen, p)
	if b:
		if Game.enemies(b.faction, me):
			if regs:
				_clear_vias(regs, append)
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


func _clear_vias(regs: Array, append: bool) -> void:
	if append:
		return
	for r: Regiment in regs:
		r.user.erase("ui.vias")


## One regiment's move, keeping its width exactly (the sim scales files by width / natural
## width, so pass the natural width) and attaching painted waypoints when there are any.
func _issue_move(r: Regiment, pos: Vector3, yaw: float, files: int, run: bool, append: bool, route := PackedVector3Array()) -> void:
	if not append:
		r.user.erase("ui.vias")
	files = clampi(files, 1, maxi(1, r.alive_count()))
	r.files = files
	Game.sim.order_move([r], pos, yaw, files * r.spacing + 3.0, run, append)
	if route.size() > 0:
		var dest := r.order_pos
		if append and not r.queued_orders.is_empty():
			dest = (r.queued_orders.back() as Dictionary).pos
		var vias: Array = r.user.get("ui.vias", [])
		vias.append({"pos": dest, "pts": route})
		r.user["ui.vias"] = vias


## Plain right-click: the group keeps its relative layout and turns to face the move.
func _order_move(regs: Array[Regiment], p: Vector3, run: bool, append: bool) -> void:
	var plans := move_plans(regs, p)
	run = run or _run_mode(regs)
	for pl in plans:
		var r: Regiment = pl.reg
		_issue_move(r, pl.pos, pl.yaw, pl.files, run, append)
	markers.show_ghosts(plans)
	markers.fade_ghosts()
	_voice(&"move")
	_viz_t = 0.0
	last_gesture = {"kind": &"move", "plans": plans}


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
	var col := ring_color(me)
	var plans := []
	for r in regs:
		var rel := r.center - c
		rel.y = 0.0
		if regs.size() == 1:
			rel = Vector3.ZERO
		var dest := Game.terrain.ground(Game.terrain.clamp_to_map(p + rot * rel, 8.0))
		plans.append(Orders.plan(r, dest, new_yaw, r.files, col))
	return plans


## Right-drag line a->b: regiments spread along the line, facing perpendicular to it
## (dragging left-to-right on screen makes them face away from the camera).
func line_plans(regs: Array[Regiment], a: Vector3, b: Vector3) -> Array:
	return Orders.line_plans(regs, a, b, line_layout, ring_color(me))


func cycle_layout(step := 1) -> void:
	line_layout = posmod(line_layout + step, Orders.LAYOUTS.size())
	_ghost_t = 0.0
	Game.audio.play_ui(&"ui_click", -8.0)


func _stroke_add(p: Vector3) -> void:
	if p == Vector3.INF:
		return
	if _stroke.is_empty() or Orders.flat(p - _stroke[_stroke.size() - 1]).length() >= 2.5:
		if _stroke.size() < 600:
			_stroke.append(p)


## Alt-drag: which enemy, from which side. Returns [foe, approach, arrow_from, arrow_to].
func _attack_gesture(end: Vector3) -> Array:
	var foe := _attack_foe
	if foe and foe.alive_count() > 0:
		var ap := Orders.flat(foe.center - end)
		if ap.length() < 2.0:
			return [null, Vector3.ZERO, end, end]
		ap = ap.normalized()
		return [foe, ap, end, foe.center - ap * Orders.radius_of(foe) * 0.75]
	var a := _rmb_ground
	var ap2 := Orders.flat(end - a)
	if ap2.length() < 3.0:
		return [null, Vector3.ZERO, a, end]
	ap2 = ap2.normalized()
	var f2 := Picking.pick_regiment(camera, mouse_pos(), Picking.ENEMY)
	if f2 == null:
		# the enemy the stroke runs over (or ends near)
		var best := INF
		for r: Regiment in Game.sim.regiments:
			if not Game.enemies(r.faction, me) or r.alive_count() == 0:
				continue
			var c := Orders.flat(r.center - a)
			var seg := Orders.flat(end - a)
			var t := clampf(c.dot(seg) / maxf(seg.length_squared(), 0.01), 0.0, 1.0)
			var d := c.distance_to(seg * t) - Orders.radius_of(r)
			var score := d - t * 6.0
			if d < 10.0 and score < best:
				best = score
				f2 = r
	if f2 == null:
		return [null, ap2, a, end]
	return [f2, ap2, a, f2.center - ap2 * Orders.radius_of(f2) * 0.75]


func _update_drag_preview() -> void:
	var end := _ground(mouse_pos())
	if end == Vector3.INF:
		return
	_rdrag_end = end
	var regs := alive_selected()
	var w := _line_w()
	var col := ring_color(me)
	var lines := markers.drag
	var ov = hud.overlay
	lines.begin()
	ov.contacts.clear()
	ov.hint_sub = ""
	var plans := []
	match _rmb_mode:
		&"line":
			plans = line_plans(regs, _rmb_ground, end)
			if plans.is_empty():
				plans = move_plans(regs, _rmb_ground)
			lines.add(PackedVector3Array([_rmb_ground, end]), w * 1.1, Color(col, 0.85), Markers.L_BRUSH)
			for pl: Dictionary in plans:
				var r: Regiment = pl.reg
				lines.add(PackedVector3Array([r.center, pl.pos]), w * 0.6, Color(col, 0.45), Markers.L_MOVE)
			ov.hint = "Battle line · %s" % Orders.LAYOUTS[line_layout]
			ov.hint_sub = "%d m  ·  wheel: change layout  ·  Shift: queue" % int(Orders.flat(end - _rmb_ground).length())
			ov.hint_color = col
		&"attack":
			var g := _attack_gesture(end)
			var foe: Regiment = g[0]
			var ap: Vector3 = g[1]
			if foe == null:
				lines.add(PackedVector3Array([g[2], g[3]]), w * 1.6, Color(ATTACK_COLOR, 0.55), Markers.L_ATTACK, 6.0 + w * 2.0, w * 4.0)
				ov.hint = "Direction of attack"
				ov.hint_sub = "draw the arrow over an enemy regiment"
				ov.hint_color = ATTACK_COLOR
			else:
				plans = Orders.flank_plans(regs, foe, ap, col)
				for pl: Dictionary in plans:
					var r: Regiment = pl.reg
					var pts := PackedVector3Array([r.center])
					pts.append_array(pl.route)
					pts.append(pl.pos)
					lines.add(pts, w * 0.9, Color(col, 0.9), Markers.L_MOVE)
				var d := Orders.flat(g[3] - g[2]).length()
				lines.add(PackedVector3Array([g[2], g[3]]), w * 2.4, ATTACK_COLOR, Markers.L_ATTACK, minf(8.0 + w * 3.0, d * 0.45), w * 6.0)
				var side := Orders.side_name(foe, ap)
				ov.contacts = [{"pos": g[3], "text": side, "sub": foe.name}]
				ov.hint = side
				ov.hint_sub = "%d regiment%s swing around, then charge" % [plans.size(), "" if plans.size() == 1 else "s"]
				ov.hint_color = ATTACK_COLOR
		&"path":
			_stroke_add(end)
			var pth := Orders.simplify(_stroke, 1.2)
			if pth.size() >= 2:
				plans = Orders.path_plans(regs, pth, col)
				lines.add(pth, w * 1.3, Color(col, 0.95), Markers.L_PATH, 4.0 + w * 2.0, w * 3.6)
			ov.hint = "March path"
			ov.hint_sub = "%d m  ·  release to march" % int(Orders.path_length(pth))
			ov.hint_color = col
	lines.commit()
	if not plans.is_empty():
		markers.show_ghosts(plans)
	else:
		markers.hide_ghosts()


func _finish_drag(mb: InputEventMouseButton) -> void:
	_rdrag = false
	var regs := alive_selected()
	var end := _ground(mb.position)
	if end == Vector3.INF:
		end = _rdrag_end
	hud.overlay.hint = ""
	hud.overlay.contacts.clear()
	markers.drag.clear()
	if regs.is_empty() or end == Vector3.INF or _rmb_ground == Vector3.INF:
		markers.hide_ghosts()
		return
	var append := mb.shift_pressed
	var run := _rmb_double or _run_mode(regs)
	match _rmb_mode:
		&"attack":
			var g := _attack_gesture(end)
			if g[0] == null:
				markers.hide_ghosts()
				hud.toast("Draw the arrow over an enemy regiment", &"warn")
				Game.audio.play_ui(&"ui_error")
				return
			order_flank(regs, g[0], g[1], append, run)
			return
		&"path":
			_stroke_add(end)
			var pth := Orders.simplify(_stroke, 1.2)
			_stroke = PackedVector3Array()
			if Orders.path_length(pth) < 6.0:
				_order_click(_rmb_start, _rmb_double, append)
				return
			order_path(regs, pth, append, run)
			return
	var plans := line_plans(regs, _rmb_ground, end)
	if plans.is_empty() or _rmb_ground.distance_to(end) < 3.0:
		_order_click(_rmb_start, _rmb_double, append)
		return
	for pl in plans:
		var r: Regiment = pl.reg
		if r.user.get("ui.formation", &"") == &"wedge":
			_apply_formation(r, &"", pl.files)
		_issue_move(r, pl.pos, pl.yaw, pl.files, run, append)
	markers.show_ghosts(plans)
	markers.fade_ghosts()
	_voice(&"move")
	_viz_t = 0.0
	last_gesture = {"kind": &"line", "plans": plans, "layout": line_layout}


## Swing round to `approach` side of the enemy, then attack (queued move + attack).
func order_flank(regs: Array[Regiment], foe: Regiment, approach: Vector3, append := false, run := false) -> Array:
	var plans := Orders.flank_plans(regs, foe, approach, ring_color(me))
	for pl in plans:
		var r: Regiment = pl.reg
		_issue_move(r, pl.pos, pl.yaw, pl.files, run or Orders.is_cav(r), append, pl.route)
		Game.sim.order_attack([r], foe, true, true)
	markers.show_ghosts(plans)
	markers.fade_ghosts()
	flash_target(foe)
	Game.audio.play_ui(&"ui_click")
	var f := Game.player()
	Game.audio.play_ui(&"horn_sultanate" if f and f.culture == &"sultanate" else &"horn_crusader", -16.0)
	hud.toast("%s · %s" % [Orders.side_name(foe, approach), foe.name])
	_viz_t = 0.0
	last_gesture = {"kind": &"flank", "plans": plans, "foe": foe, "approach": approach}
	return plans


## March along a painted path (regiments in column, the leader to its end).
func order_path(regs: Array[Regiment], path: PackedVector3Array, append := false, run := false) -> Array:
	var plans := Orders.path_plans(regs, path, ring_color(me))
	for pl in plans:
		var r: Regiment = pl.reg
		_issue_move(r, pl.pos, pl.yaw, pl.files, run, append, pl.route)
	markers.show_ghosts(plans)
	markers.fade_ghosts()
	_voice(&"move")
	_viz_t = 0.0
	last_gesture = {"kind": &"path", "plans": plans, "path": path}
	return plans


## Advance on a point and fight whatever is there (the sim's tactical AI drives them
## until the next order).
func attack_move(p: Vector3, _append := false) -> void:
	var regs := alive_selected()
	if regs.is_empty() or p == Vector3.INF:
		if not alive_workers().is_empty() and p != Vector3.INF:
			_move_workers(alive_workers(), p)
		return
	_clear_vias(regs, false)
	Game.sim.ai_command(me, regs, &"attack", p)
	_flash_point(p, ATTACK_COLOR)
	markers.flash_area(p, 18.0, ATTACK_COLOR)
	Game.audio.play_ui(&"ui_click")
	hud.toast("Attack-move")
	last_gesture = {"kind": &"attack_move", "pos": p}


## Hold the area around p and engage anything that enters it.
func guard_area(p: Vector3) -> void:
	var regs := alive_selected()
	if regs.is_empty() or p == Vector3.INF:
		return
	_clear_vias(regs, false)
	Game.sim.ai_command(me, regs, &"defend", p)
	markers.flash_area(p, 95.0, ring_color(me))
	Game.audio.play_ui(&"ui_click")
	hud.toast("Guarding the area")
	last_gesture = {"kind": &"guard_area", "pos": p}


# =============================================================================
# Hotkey actions (also used by HUD buttons and the command wheel)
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
		_clear_vias(regs, false)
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


## Ranged regiments among the selection and their fire volleys left.
func fire_arrow_state() -> Dictionary:
	var shooters := 0
	var ammo := 0
	var on := 0
	var able: Array[Regiment] = []
	for r in alive_selected():
		if not Orders.is_ranged(r):
			continue
		shooters += 1
		ammo += r.fire_ammo
		if r.fire_ammo > 0:
			able.append(r)
			if r.fire_arrows:
				on += 1
	return {"shooters": shooters, "ammo": ammo, "on": on, "able": able}


func toggle_fire_arrows() -> void:
	var st := fire_arrow_state()
	var able: Array[Regiment] = st.able
	if st.shooters == 0:
		hud.toast("Select archers or crossbowmen", &"warn")
		Game.audio.play_ui(&"ui_error")
		return
	if able.is_empty():
		hud.toast("No fire arrows left", &"warn")
		Game.audio.play_ui(&"ui_error")
		return
	var on: bool = int(st.on) < able.size()
	Game.sim.set_fire_arrows(able, on)
	if on:
		hud.toast("Fire arrows!  %d volley%s" % [int(st.ammo), "" if int(st.ammo) == 1 else "s"])
		Game.audio.play_ui(&"fire_ignite", -6.0)
	else:
		hud.toast("Plain arrows")
		Game.audio.play_ui(&"ui_click")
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


const STANCE_NAMES := {Regiment.Stance.AGGRESSIVE: "Aggressive", Regiment.Stance.DEFENSIVE: "Defensive",
	Regiment.Stance.SKIRMISH: "Skirmish", Regiment.Stance.HOLD_GROUND: "Guard"}


func stance_name(r: Regiment) -> String:
	return STANCE_NAMES.get(r.stance, "?")


## Aggressive (charge foes that come near) -> Defensive (hold, fight back) -> Skirmish
## (missile troops keep their distance) -> Aggressive.
func cycle_stance() -> void:
	var regs := alive_selected()
	if regs.is_empty():
		return
	var cur: int = regs[0].stance
	var nxt := Regiment.Stance.DEFENSIVE
	match cur:
		Regiment.Stance.AGGRESSIVE:
			nxt = Regiment.Stance.DEFENSIVE
		Regiment.Stance.DEFENSIVE:
			nxt = Regiment.Stance.SKIRMISH
		_:
			nxt = Regiment.Stance.AGGRESSIVE
	for r in regs:
		var st := nxt
		if st == Regiment.Stance.SKIRMISH and not Orders.is_ranged(r):
			st = Regiment.Stance.AGGRESSIVE
		r.stance = st
	hud.toast("Stance: %s" % STANCE_NAMES.get(regs[0].stance, "?"))
	hud.on_selection_changed()


func toggle_loose() -> void:
	set_formation(&"loose")


## Formation presets: &"line", &"column", &"wedge", &"loose" (loose toggles).
func set_formation(kind: StringName) -> void:
	var regs := alive_selected()
	if regs.is_empty():
		return
	if kind == &"loose":
		var on := false
		for r in regs:
			if not r.loose:
				on = true
		for r in regs:
			r.loose = on
			_apply_formation(r, r.user.get("ui.formation", &""), -1)
		hud.toast("Loose formation" if on else "Tight formation")
	else:
		for r in regs:
			r.loose = false
			_apply_formation(r, kind, Orders.formation_files(r, kind))
		hud.toast("Formation: %s" % Orders.FORMATIONS.get(kind, String(kind)))
	Game.audio.play_ui(&"ui_click")
	hud.on_selection_changed()


func formation_of(r: Regiment) -> StringName:
	if r.user.get("ui.formation", &"") == &"wedge":
		return &"wedge"
	var n := maxi(1, r.alive_count())
	if r.files <= Orders.formation_files(r, &"column") + 1 and n > 9:
		return &"column"
	return &"line"


func _apply_formation(r: Regiment, kind: StringName, files: int) -> void:
	var sr: Variant = Game.sim.get("regs") if Game.sim else null
	if sr is Object and (sr as Object).has_method("set_formation"):
		(sr as Object).call("set_formation", r, kind, files)
	else:
		if files > 0:
			r.files = files
		if kind == &"wedge":
			r.user["ui.formation"] = &"wedge"
		else:
			r.user.erase("ui.formation")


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


## Slow cinematic orbit around the selection (or the current view centre).
func toggle_cinematic() -> void:
	cinematic = not cinematic
	if cinematic:
		var c := selection_center()
		if c != Vector3.INF:
			rig.follow = func() -> Vector3:
				var p := selection_center()
				return p if p != Vector3.INF else rig.focus
			rig.height_target = clampf(rig.height_target, 14.0, 70.0)
		rig.orbit_speed = 0.14
		hud.toast("Cinematic orbit · any camera key stops it")
	else:
		rig.orbit_speed = 0.0
		rig.follow = Callable()
		follow_selected = false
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


# =============================================================================
# Embodiment: swoop down into a man's eyes, and back up when leaving
# =============================================================================
func embody_selected() -> void:
	var s: Soldier = null
	var regs := alive_selected()
	if regs:
		var r := regs[0]
		if r.leader and r.leader.alive:
			s = r.leader
		else:
			s = _nearest_alive(r, rig.focus)
	elif alive_workers():
		s = alive_workers()[0]
	if s == null:
		hud.toast("Select a regiment to take the field", &"warn")
		return
	embody_soldier(s)


## Take the field as this man: the camera swoops down behind his shoulder, then the
## avatar takes over from exactly that pose.
func embody_soldier(s: Soldier) -> void:
	if s == null or not s.alive:
		return
	if Game.avatar == null or not Game.avatar.can_embody(s):
		hud.toast("Embodiment is not available for this soldier", &"warn")
		Game.audio.play_ui(&"ui_error")
		return
	if fixed_cam or not enabled:
		if not Game.avatar.embody(s):
			hud.toast("Could not take command of this soldier", &"warn")
		return
	_cancel_drags()
	if hud.wheel.is_open():
		hud.wheel.close()
	_swoop = {"s": s, "t": 0.0, "from": camera.global_transform, "fov": camera.fov}
	markers.set_pick(s)
	Game.audio.play_ui(&"ui_select")
	var r := s.regiment
	hud.toast("Taking the field%s" % (" with the %s" % r.name if r else ""))


## The pose the avatar camera starts from (matches avatar/camera_rig.gd activate()).
static func avatar_pose(s: Soldier) -> Transform3D:
	var mounted := s.is_mounted()
	var piv := s.pos + Vector3.UP * (2.75 if mounted else 1.62)
	var b := Basis(Vector3.UP, s.yaw + PI) * Basis(Vector3.RIGHT, -0.16)
	var local := Vector3(0.7 if mounted else 0.52, 0.08, 4.6 if mounted else 3.1)
	return Transform3D(b, piv + b * local)


func _swoop_step(delta: float) -> void:
	var s: Soldier = _swoop.s
	_swoop.t = float(_swoop.t) + delta
	var k := clampf(float(_swoop.t) / SWOOP_TIME, 0.0, 1.0)
	if s == null or not s.alive:
		_swoop = {}
		markers.set_pick(null)
		rig.blend_from(camera.global_transform, camera.fov, 0.4)
		return
	var e := k * k * (3.0 - 2.0 * k)
	var from: Transform3D = _swoop.from
	var to := avatar_pose(s)
	var xf := from.interpolate_with(to, e)
	# arc: drop late, so the view glides over the ranks before settling behind him
	xf.origin.y = lerpf(from.origin.y, to.origin.y, e * e * (2.0 - e))
	camera.global_transform = xf
	camera.fov = lerpf(float(_swoop.fov), 72.0, e)
	camera.near = lerpf(camera.near, 0.08, e)
	if k >= 1.0:
		_swoop = {}
		markers.set_pick(null)
		if not Game.avatar.embody(s):
			hud.toast("Could not take command of this soldier", &"warn")
			rig.blend_from(camera.global_transform, camera.fov, 0.6)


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


## F2: the unit roster (ui/roster.gd, units module) when it exists.
func toggle_roster() -> void:
	if is_instance_valid(_roster):
		if _roster.has_method("toggle"):
			_roster.call("toggle")
		else:
			_roster.queue_free()
			_roster = null
		return
	if not ResourceLoader.exists(ROSTER_SCRIPT):
		hud.toast("The roster is not available yet", &"warn")
		return
	var sc: Script = load(ROSTER_SCRIPT)
	if sc == null or not sc.can_instantiate():
		return
	var n: Object = sc.new()
	if not (n is Node):
		return
	_roster = n
	if "cmd" in _roster:
		_roster.set("cmd", self)
	hud.root.add_child(_roster)
	if _roster.has_method("open"):
		_roster.call("open")


func _roster_open() -> bool:
	return is_instance_valid(_roster) and _roster is CanvasItem and (_roster as CanvasItem).visible


# =============================================================================
# Command wheel (hold Tab)
# =============================================================================
func wheel_items() -> Array:
	var regs := alive_selected()
	var any := not regs.is_empty()
	var fa := fire_arrow_state()
	var run := _run_mode(regs)
	var fire := true
	var loose := true
	var wedge := true
	for r in regs:
		fire = fire and r.fire_at_will
		loose = loose and r.loose
		wedge = wedge and r.user.get("ui.formation", &"") == &"wedge"
	var stance := "Stance"
	if any:
		stance = "Stance: %s" % STANCE_NAMES.get(regs[0].stance, "?")
	return [
		{"id": &"halt", "label": "Halt", "glyph": "■", "key": "H", "enabled": any},
		{"id": &"run", "label": "Walk" if run else "Run", "glyph": "»", "key": "R", "enabled": any, "active": run},
		{"id": &"attack_move", "label": "Attack-move here", "glyph": "⮞", "key": "Ctrl+RMB", "enabled": any},
		{"id": &"guard_area", "label": "Guard this area", "glyph": "◎", "key": "", "enabled": any},
		{"id": &"fire_arrows", "label": "Fire arrows (%d)" % int(fa.ammo), "glyph": "☄", "key": "Ctrl+F", "enabled": int(fa.ammo) > 0, "active": int(fa.on) > 0},
		{"id": &"hold_fire", "label": "Fire at will" if not fire else "Hold fire", "glyph": "✖", "key": "F", "enabled": any and int(fa.shooters) > 0, "active": not fire},
		{"id": &"stance", "label": stance, "glyph": "⛉", "key": "K", "enabled": any},
		{"id": &"embody", "label": "Take the field", "glyph": "⚔", "key": "B", "enabled": any},
		{"id": &"loose", "label": "Loose", "glyph": "❖", "key": "L", "enabled": any, "active": loose},
		{"id": &"wedge", "label": "Wedge", "glyph": "▲", "key": "V", "enabled": any, "active": wedge},
		{"id": &"column", "label": "Column", "glyph": "▮", "key": "X", "enabled": any},
		{"id": &"line", "label": "Line", "glyph": "▬", "key": "Z", "enabled": any},
	]


func open_wheel() -> void:
	if alive_selected().is_empty():
		hud.toast("Select regiments first", &"warn")
		return
	_cancel_drags()
	hud.wheel.open(mouse_pos(), wheel_items())
	Game.audio.play_ui(&"ui_click", -10.0)


func _wheel_release() -> void:
	var id := hud.wheel.chosen()
	var at: Vector3 = _ground(hud.wheel.center)
	hud.wheel.close()
	if id != &"":
		wheel_command(id, at)


func wheel_command(id: StringName, at := Vector3.INF) -> void:
	match id:
		&"halt": halt()
		&"run": toggle_run()
		&"attack_move": attack_move(at if at != Vector3.INF else selection_center())
		&"guard_area": guard_area(at if at != Vector3.INF else selection_center())
		&"fire_arrows": toggle_fire_arrows()
		&"hold_fire": toggle_fire()
		&"stance": cycle_stance()
		&"embody": embody_selected()
		&"loose": set_formation(&"loose")
		&"wedge": set_formation(&"wedge")
		&"column": set_formation(&"column")
		&"line": set_formation(&"line")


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
	_flash.erase(r)
	if hover_regiment == r:
		hover_regiment = null
	if _hover_rings == r:
		_hover_rings = null
		markers.set_hover([] as Array[Soldier], false)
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
	var was := _embodied
	_embodied = s
	if s:
		_swoop = {}
		set_enabled(false)
		hud.visible = false
		markers.visible = false
		hover_regiment = null
		hud.overlay.clear()
		_refresh_highlights()
		return
	# back to command: start from the third-person camera and rise into the general's view
	set_enabled(true)
	hud.visible = not ((fixed_cam and not Game.flag("hud")) or Game.flag("nohud"))
	markers.visible = true
	var p := was.pos if was else rig.focus
	if Game.avatar and Game.avatar.soldier:
		p = Game.avatar.soldier.pos
	rig.set_focus_now(Game.terrain.ground(p))
	var ac: Camera3D = null
	var cr: Variant = Game.avatar.get("cam") if Game.avatar else null
	if cr is Object and (cr as Object).get("camera") is Camera3D:
		ac = (cr as Object).get("camera")
	if ac and not fixed_cam:
		var fwd := -ac.global_transform.basis.z
		rig.yaw = atan2(-fwd.x, -fwd.z)
		rig.pitch_bias = 0.0
		rig.height = 6.0
		rig.height_target = 34.0
		rig.update(0.0)
		rig.blend_from(ac.global_transform, ac.fov, 0.9)
	else:
		rig.height = 18.0
		rig.height_target = 30.0
	if was and was.regiment and was.regiment.faction == me and was.regiment.alive_count() > 0:
		set_selection([was.regiment], [], null, false)
	hud.toast("Back in command")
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
