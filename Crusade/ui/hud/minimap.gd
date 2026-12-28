extends Control
## Minimap: the square battlefield drawn as a diamond inside a round gilt frame, rotated
## so the enemy lies "up". The terrain picture is rendered once from Game.terrain
## (heights, water, surface) progressively over the first second(s), with hillshade and
## forests baked in. Units (regiments as oriented blocks, workers as dots), buildings and
## resources are redrawn at ~6 Hz; the camera frustum and attack pings every frame.
## LMB click/drag jumps the camera, RMB orders the selection there.

const UiProf = preload("res://ui/ui_prof.gd")
const Style = preload("res://ui/style.gd")

const SIZE := 300.0
const RADIUS := 134.0
const RES := 176
const BUILD_BUDGET_US := 600
var _hmin := 0.0
var _hmax := 1.0  # progressive terrain build: keep the HUD under ~1 ms/frame

var hud: Node
var _tex: ImageTexture
var _img: Image
var _heights := PackedFloat32Array()
var _surf: Array[StringName] = []
var _water := PackedByteArray()
var _row := 0
var _phase := 0         ## 0 idle, 1 sampling, 2 colouring, 3 done
var _half := 768.0
var _rot := 0.0
var _scale := 0.1
var _center := Vector2(SIZE, SIZE) * 0.5
var _overlay: Control
var _pings: Array = []  ## [{pos, t, color}]
var _t := 0.0
var _dragging := false
var _frame_tex: Texture2D


func _ready() -> void:
	custom_minimum_size = Vector2(SIZE, SIZE)
	size = Vector2(SIZE, SIZE)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_overlay = Control.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)
	var ring := Style.ui_tex("minimap_" + String(Style.culture)) if Style.culture != &"" else null
	_frame_tex = ring if ring else _make_frame()
	tooltip_text = ""


func on_battle_started() -> void:
	_half = Game.terrain.map_size * 0.5 if Game.terrain else 768.0
	_scale = RADIUS / (_half * sqrt(2.0)) * 0.985
	var f := Game.player()
	var y := f.start_yaw if f else 0.0
	# rotate so the player's forward (towards the enemy) points up the screen
	_rot = -PI * 0.5 - atan2(cos(y), sin(y))
	_img = Image.create(RES, RES, false, Image.FORMAT_RGBA8)
	_img.fill(Color(0.42, 0.36, 0.26))
	_tex = ImageTexture.create_from_image(_img)
	_heights.resize(RES * RES)
	_water.resize(RES * RES)
	_surf.resize(RES * RES)
	_row = 0
	_hmin = INF
	_hmax = -INF
	_phase = 1
	queue_redraw()


# -----------------------------------------------------------------------------
# coordinate transforms
# -----------------------------------------------------------------------------
func w2m(p: Vector3) -> Vector2:
	return _center + Vector2(p.x, p.z).rotated(_rot) * _scale


func m2w(m: Vector2) -> Vector3:
	var v := ((m - _center) / _scale).rotated(-_rot)
	var p := Vector3(v.x, 0, v.y)
	if Game.terrain:
		p = Game.terrain.ground(Game.terrain.clamp_to_map(p, 6.0))
	return p


# -----------------------------------------------------------------------------
# terrain picture (progressive)
# -----------------------------------------------------------------------------
func _build_step() -> void:
	var t := Game.terrain
	if t == null:
		return
	var t0 := Time.get_ticks_usec()
	var cell := _half * 2.0 / RES
	if _phase == 1:
		while _row < RES and Time.get_ticks_usec() - t0 < BUILD_BUDGET_US:
			var z := -_half + (_row + 0.5) * cell
			for i in RES:
				var x := -_half + (i + 0.5) * cell
				var k := _row * RES + i
				var hv := t.height(x, z)
				_heights[k] = hv
				_hmin = minf(_hmin, hv)
				_hmax = maxf(_hmax, hv)
				_water[k] = 1 if t.is_water(x, z) else 0
				_surf[k] = t.surface(x, z) if (i + _row) % 2 == 0 else &""
			_row += 1
		if _row >= RES:
			_row = 0
			_phase = 2
		return
	if _phase == 2:
		var hmin := _hmin
		var hmax := _hmax
		var biome: StringName = Game.setup.biome if Game.setup else &"levant"
		while _row < RES and Time.get_ticks_usec() - t0 < BUILD_BUDGET_US:
			var j := _row
			for i in RES:
				var k := j * RES + i
				var s: StringName = _surf[k]
				if s == &"":
					s = _surf[k - 1] if i > 0 else (_surf[k + 1] if i + 1 < RES else &"grass")
				var h := _heights[k]
				var hx := _heights[k + 1] if i + 1 < RES else h
				var hz := _heights[k + RES] if j + 1 < RES else h
				var hx0 := _heights[k - 1] if i > 0 else h
				var hz0 := _heights[k - RES] if j > 0 else h
				var n := Vector3(hx0 - hx, 2.0 * cell, hz0 - hz).normalized()
				var shade := clampf(n.dot(Vector3(-0.55, 0.65, -0.52).normalized()), 0.0, 1.0)
				var c: Color
				if _water[k] == 1:
					c = Color(0.16, 0.30, 0.36).lerp(Color(0.24, 0.42, 0.46), shade * 0.5)
				else:
					c = _surface_color(s, biome)
					var e := clampf((h - hmin) / maxf(1.0, hmax - hmin), 0.0, 1.0)
					c = c.lerp(Color(0.86, 0.80, 0.66), e * 0.22)
					c = c * (0.62 + shade * 0.62)
					c.a = 1.0
				# parchment wash for the hand-drawn look
				c = c.lerp(Color(0.74, 0.66, 0.50), 0.16)
				_img.set_pixel(i, j, c)
			_row += 1
		if _row >= RES:
			_stamp_forests()
			_phase = 3
		_tex.update(_img)
		queue_redraw()


func _surface_color(s: StringName, biome: StringName) -> Color:
	match s:
		&"grass": return Color(0.44, 0.48, 0.27) if biome != &"desert" else Color(0.60, 0.55, 0.33)
		&"dry": return Color(0.64, 0.56, 0.36)
		&"sand": return Color(0.82, 0.71, 0.50)
		&"rock": return Color(0.55, 0.50, 0.45)
		&"dirt": return Color(0.55, 0.43, 0.30)
		&"road": return Color(0.72, 0.63, 0.47)
		&"mud": return Color(0.38, 0.30, 0.21)
		&"field": return Color(0.66, 0.60, 0.28)
		&"water": return Color(0.18, 0.34, 0.40)
	return Color(0.58, 0.52, 0.36)


func _stamp_forests() -> void:
	var cell := _half * 2.0 / RES
	for rn: ResourceNode in Game.resource_nodes:
		if not rn.alive or rn.kind != &"wood":
			continue
		var i := int((rn.pos.x + _half) / cell)
		var j := int((rn.pos.z + _half) / cell)
		if i < 0 or j < 0 or i >= RES or j >= RES:
			continue
		var c := _img.get_pixel(i, j)
		_img.set_pixel(i, j, c.lerp(Color(0.16, 0.25, 0.12), 0.55))


# -----------------------------------------------------------------------------
# frame
# -----------------------------------------------------------------------------
func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_tick(delta)
	UiProf.add(&"minimap", t0)


func _tick(delta: float) -> void:
	if _phase == 1 or _phase == 2:
		_build_step()
	_t -= delta
	if _t <= 0.0:
		_t = 0.16
		queue_redraw()
	for i in range(_pings.size() - 1, -1, -1):
		_pings[i].t -= delta
		if _pings[i].t <= 0.0:
			_pings.remove_at(i)
	_overlay.queue_redraw()


func ping(pos: Vector3, color: Color) -> void:
	_pings.append({"pos": pos, "t": 3.0, "color": color})
	if _pings.size() > 12:
		_pings.pop_front()


func _make_frame() -> Texture2D:
	## Gilded round frame with a dark bezel, generated once.
	var n := int(SIZE)
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var c := Vector2(n, n) * 0.5
	for y in n:
		for x in n:
			var r := Vector2(x + 0.5, y + 0.5).distance_to(c)
			var col := Color(0, 0, 0, 0)
			if r <= RADIUS + 14.0:
				# bezel (dark lacquer) with gold rings
				var a := clampf(RADIUS + 14.0 - r, 0.0, 1.0)
				col = Color(Style.WOOD.darkened(0.2), a * 0.97)
				var g := absf(r - (RADIUS + 3.0))
				if g < 2.2:
					col = col.lerp(Style.GOLD_BRIGHT.lerp(Style.GOLD, g / 2.2), clampf(2.2 - g, 0, 1))
				var g2 := absf(r - (RADIUS + 11.0))
				if g2 < 1.2:
					col = col.lerp(Style.GOLD_DIM, clampf(1.2 - g2, 0, 1))
				if r < RADIUS + 1.0:
					col = Color(0, 0, 0, 0)
			img.set_pixel(x, y, col)
	# four studs
	for k in 4:
		var ang := PI * 0.25 + k * PI * 0.5
		var sc := c + Vector2(cos(ang), sin(ang)) * (RADIUS + 7.0)
		for y in range(int(sc.y) - 6, int(sc.y) + 7):
			for x in range(int(sc.x) - 6, int(sc.x) + 7):
				var d := Vector2(x + 0.5, y + 0.5).distance_to(sc)
				if d < 5.0:
					var hi := clampf(1.0 - Vector2(x - sc.x + 1.5, y - sc.y + 1.5).length() / 4.5, 0, 1)
					img.set_pixel(x, y, img.get_pixel(x, y).lerp(Style.GOLD_DIM.lerp(Style.GOLD_BRIGHT, hi), clampf(5.0 - d, 0, 1)))
	return ImageTexture.create_from_image(img)


func _draw() -> void:
	# backdrop disc (outside-the-map parchment) and the rotated map diamond
	draw_circle(_center, RADIUS + 1.0, Color(0.20, 0.16, 0.11) if Style.culture == &"" else Style.PANEL.lerp(Color(0.20, 0.16, 0.11), 0.4))
	if _tex:
		draw_set_transform(_center, _rot, Vector2(_scale, _scale))
		draw_texture_rect(_tex, Rect2(-_half, -_half, _half * 2.0, _half * 2.0), false)
		draw_rect(Rect2(-_half, -_half, _half * 2.0, _half * 2.0), Color(0.1, 0.07, 0.04, 0.9), false, 2.0 / _scale)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if not Game.running and Game.winner < 0:
		draw_texture_rect(_frame_tex, Rect2(Vector2.ZERO, Vector2(SIZE, SIZE)), false)
		return
	var me := Game.player_id()
	var sel_col := Style.GOLD_BRIGHT
	# resources (stone, gold, food) as small marks
	for rn: ResourceNode in Game.resource_nodes:
		if not rn.alive or rn.kind == &"wood" or rn.source == &"farm":
			continue
		var c: Color = Style.RES_COLORS.get(rn.kind, Color.WHITE)
		var m := w2m(rn.pos)
		draw_rect(Rect2(m - Vector2(1.5, 1.5), Vector2(3, 3)), c.darkened(0.1))
	# buildings
	if Game.economy:
		for b: Building in Game.economy.buildings:
			if not b.alive:
				continue
			var f := Game.faction(b.faction)
			var col := f.color if f else Color(0.6, 0.55, 0.45)
			var ext := Vector2(maxf(b.size.x * _scale, 3.0), maxf(b.size.y * _scale, 3.0))
			var pts := _quad(b.pos, b.yaw, ext)
			draw_colored_polygon(pts, col.darkened(0.15) if b.complete else Color(col, 0.5))
			var outline := Color(0.95, 0.9, 0.75) if b == hud.cmd.selected_building else Color(0, 0, 0, 0.75)
			pts.append(pts[0])
			draw_polyline(pts, outline, 1.0)
			if f and f.keep == b:
				draw_circle(w2m(b.pos), 2.0, Style.GOLD_BRIGHT)
	# regiments
	if Game.sim:
		var blink := fmod(Game.time * 3.0, 1.0) < 0.5
		for r: Regiment in Game.sim.regiments:
			if r.alive_count() == 0 or r.faction < 0:
				continue
			var f := Game.faction(r.faction)
			var col := f.color.lightened(0.15) if f else Color.GRAY
			if r.routing and blink:
				col = Color(0.95, 0.95, 0.9)
			var ranks := ceilf(float(r.alive_count()) / maxf(1.0, r.files))
			var ext := Vector2(maxf(r.files * r.spacing * _scale, 4.0), maxf(ranks * r.rank_spacing * _scale, 2.5))
			var pts := _quad(r.center, r.facing, ext)
			draw_colored_polygon(pts, col)
			pts.append(pts[0])
			draw_polyline(pts, sel_col if r.selected else Color(0, 0, 0, 0.85), 1.5 if r.selected else 1.0)
		# workers and other loose men of the factions
		for s: Soldier in hud.cmd._loose:
			if not s.alive or s.faction < 0:
				continue
			var f := Game.faction(s.faction)
			var m := w2m(s.pos)
			var col := (f.color.lightened(0.35) if f else Color.GRAY)
			if s in hud.cmd.selected_workers:
				col = sel_col
			draw_rect(Rect2(m - Vector2(1, 1), Vector2(2, 2)), col)
	draw_texture_rect(_frame_tex, Rect2(Vector2.ZERO, Vector2(SIZE, SIZE)), false)


func _quad(p: Vector3, yaw: float, ext: Vector2) -> PackedVector2Array:
	var c := w2m(p)
	# world right/forward of the object projected onto the minimap
	var fx := Vector2(sin(yaw), cos(yaw)).rotated(_rot)
	var rx := Vector2(-cos(yaw), sin(yaw)).rotated(_rot)
	var hx := rx * ext.x * 0.5
	var hz := fx * ext.y * 0.5
	return PackedVector2Array([c - hx - hz, c + hx - hz, c + hx + hz, c - hx + hz])


func _draw_overlay() -> void:
	if Game.terrain == null or hud == null or hud.cmd == null or hud.cmd.rig == null:
		return
	# camera frustum
	var cam: Camera3D = hud.cmd.camera
	var vs := cam.get_viewport().get_visible_rect().size
	var rig = hud.cmd.rig
	var corners := [Vector2(0, vs.y * 0.12), Vector2(vs.x, vs.y * 0.12), Vector2(vs.x, vs.y), Vector2(0, vs.y)]
	var pts := PackedVector2Array()
	var eye: Vector3 = cam.global_position
	for c in corners:
		var g: Vector3 = rig.ground_on_plane(c)
		if g == Vector3.INF:
			var d := cam.project_ray_normal(c)
			d.y = 0.0
			g = eye + d.normalized() * 900.0
		var to := g - eye
		to.y = 0.0
		if to.length() > 1400.0:
			g = eye + to.normalized() * 1400.0
		var m := w2m(g)
		var off := m - _center
		if off.length() > RADIUS:
			m = _center + off.normalized() * RADIUS
		pts.append(m)
	_overlay.draw_colored_polygon(pts, Color(1, 1, 1, 0.07))
	pts.append(pts[0])
	_overlay.draw_polyline(pts, Color(1, 0.97, 0.88, 0.85), 1.5, true)
	_overlay.draw_circle(w2m(rig.focus), 2.0, Color(1, 1, 1, 0.9))
	# pings
	for p in _pings:
		var m := w2m(p.pos)
		var k: float = 1.0 - fmod(p.t, 1.0)
		var col: Color = p.color
		_overlay.draw_arc(m, 4.0 + k * 16.0, 0.0, TAU, 24, Color(col, (1.0 - k) * minf(1.0, p.t)), 2.0, true)
		_overlay.draw_circle(m, 3.0, Color(col, minf(1.0, p.t)))


func _gui_input(e: InputEvent) -> void:
	if not (Game.running or Game.winner >= 0):
		return
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		var inside := mb.position.distance_to(_center) <= RADIUS + 4.0
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed and inside
			if _dragging:
				_jump(mb.position)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and inside:
			hud.cmd.minimap_order(m2w(mb.position), mb.shift_pressed)
			accept_event()
		elif mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			accept_event()
	elif e is InputEventMouseMotion and _dragging:
		_jump((e as InputEventMouseMotion).position)
		accept_event()


func _jump(m: Vector2) -> void:
	var off := m - _center
	if off.length() > RADIUS:
		m = _center + off.normalized() * RADIUS
	hud.cmd.rig.set_focus_now(m2w(m))
