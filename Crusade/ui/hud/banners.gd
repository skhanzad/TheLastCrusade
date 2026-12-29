extends Control
## Floating regiment banners in screen space (Total War style): a pennant in the faction
## colour with the unit-type glyph and a strength bar, above every regiment on screen.
## Positions update every frame (one unproject per regiment); content redraws only when
## the state changes. Hidden for regiments right next to the camera. Clickable: LMB
## selects (own), RMB attacks (enemy), double-click flies there. Selected banners glow
## gold; a regiment hovered in the world (or its banner) lights up too.

const UiProf = preload("res://ui/ui_prof.gd")
const Style = preload("res://ui/style.gd")

var hud: Node
var _map := {}          ## Regiment -> Banner
var _free: Array = []
var _sweep := 0.0


class Banner extends Control:
	var r: Regiment
	var layer: Node
	var glyph := ""
	var strength := 1.0
	var key := ""
	var hovered := false
	var enemy := false

	func _ready() -> void:
		size = Vector2(32, 52)
		pivot_offset = Vector2(16, 52)
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_entered.connect(func() -> void:
			hovered = true
			queue_redraw())
		mouse_exited.connect(func() -> void:
			hovered = false
			queue_redraw())

	func _get_tooltip(_at: Vector2) -> String:
		if r == null:
			return ""
		var f := Game.faction(r.faction)
		return "%s\n%s · %d/%d men%s" % [r.name, f.name if f else "", r.alive_count(), r.initial_size, "\nROUTING" if r.routing else ""]

	func _gui_input(e: InputEvent) -> void:
		if not (e is InputEventMouseButton and e.pressed) or r == null:
			return
		var mb := e as InputEventMouseButton
		var cmd: Node = layer.hud.cmd
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.double_click:
				cmd.focus_regiment(r)
			elif r.faction == Game.player_id():
				cmd.set_selection([r], [], null, mb.shift_pressed)
				Game.audio.play_ui(&"ui_select")
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and enemy:
			var regs: Array = cmd.alive_selected()
			if regs:
				Game.sim.order_attack(regs, r, true, mb.shift_pressed)
				cmd.flash_target(r)
				Game.audio.play_ui(&"ui_click")
			accept_event()

	func lit() -> bool:
		return hovered or (layer.hud.cmd.hover_regiment == r)

	func state_key() -> String:
		return "%d|%d|%d|%d|%d|%d" % [int(strength * 20.0), int(r.selected), int(lit()), int(r.routing), int(r.engaged),
			int(fmod(Game.time * 2.5, 1.0) < 0.55) if r.routing else 0]

	func _draw() -> void:
		if r == null:
			return
		var f := Game.faction(r.faction)
		var fc := f.color if f else Color.GRAY
		var islamic := f != null and f.culture == &"sultanate"
		var w := 28.0
		var x0 := 2.0
		var top := 9.0
		var fh := 26.0
		if r.routing:
			var blink := fmod(Game.time * 2.5, 1.0) < 0.55
			fc = fc.lerp(Color(0.95, 0.95, 0.9), 0.7 if blink else 0.35)
		var sel := r.selected
		var metal := Color(0.86, 0.70, 0.36)
		# pole
		draw_line(Vector2(16, top - 4), Vector2(16, 51), Color(0.12, 0.08, 0.05, 0.95), 2.0)
		# Latin gonfanon: a crossbar and a swallowtail; Islamic 'alam: three tongues and a spear finial
		var pts: PackedVector2Array
		if islamic:
			pts = PackedVector2Array([Vector2(x0, top), Vector2(x0 + w, top), Vector2(x0 + w, top + fh + 7),
				Vector2(x0 + w * 0.833, top + fh), Vector2(x0 + w * 0.667, top + fh + 7), Vector2(x0 + w * 0.5, top + fh),
				Vector2(x0 + w * 0.333, top + fh + 7), Vector2(x0 + w * 0.167, top + fh), Vector2(x0, top + fh + 7)])
		else:
			pts = PackedVector2Array([Vector2(x0, top), Vector2(x0 + w, top), Vector2(x0 + w, top + fh + 6),
				Vector2(x0 + w * 0.5, top + fh - 2), Vector2(x0, top + fh + 6)])
		if sel:
			var glow := PackedVector2Array()
			for p in pts:
				glow.append((p - Vector2(16, 24)) * 1.22 + Vector2(16, 24))
			draw_colored_polygon(glow, Color(Style.GOLD_BRIGHT, 0.45))
		draw_colored_polygon(pts, fc.darkened(0.1))
		draw_colored_polygon(PackedVector2Array([pts[0], pts[1], Vector2(x0 + w, top + 8), Vector2(x0, top + 8)]), Color(1, 1, 1, 0.10))
		if islamic:
			# a band of brass at the head of the banner
			draw_rect(Rect2(x0, top + 3, w, 1.5), Color(metal, 0.85))
		var outline := pts.duplicate()
		outline.append(pts[0])
		var hl := lit()
		if hl and not sel:
			var halo := PackedVector2Array()
			for p in pts:
				halo.append((p - Vector2(16, 24)) * 1.14 + Vector2(16, 24))
			draw_colored_polygon(halo, Color(1, 1, 1, 0.22) if not enemy else Color(1.0, 0.35, 0.2, 0.3))
		var bc := Style.GOLD_BRIGHT if sel else (Color(1, 1, 1, 0.95) if hl else Color(metal, 0.9))
		draw_polyline(outline, bc, 2.0 if sel else 1.2, true)
		# finial
		if islamic:
			draw_colored_polygon(PackedVector2Array([Vector2(16, top - 11), Vector2(18.6, top - 5), Vector2(16, top - 2.5), Vector2(13.4, top - 5)]), metal)
			draw_circle(Vector2(16, top - 1.5), 1.8, metal)
		else:
			draw_line(Vector2(x0 - 1, top), Vector2(x0 + w + 1, top), Color(0.12, 0.08, 0.05), 2.0)
			draw_rect(Rect2(15, top - 10, 2, 8), metal)
			draw_rect(Rect2(12.5, top - 7.5, 7, 2), metal)
		# glyph
		var gf := Style.font(&"symbols")
		draw_string(gf, Vector2(x0, top + 20), glyph, HORIZONTAL_ALIGNMENT_CENTER, w, 17, Color(Style.PARCHMENT, 0.95))
		# strength bar
		var by := top + fh + 10.0
		draw_rect(Rect2(x0 - 1, by - 1, w + 2, 6), Color(0, 0, 0, 0.75))
		draw_rect(Rect2(x0, by, w * clampf(strength, 0, 1), 4), Style.BAD.lerp(Style.GOOD, clampf(strength * 1.3 - 0.2, 0, 1)))
		if r.engaged:
			draw_circle(Vector2(x0 + w + 1, top + 1), 7.0, Color(0, 0, 0, 0.8))
			draw_string(gf, Vector2(x0 + w - 6, top + 6), "⚔", HORIZONTAL_ALIGNMENT_CENTER, 14, 11, Style.BAD)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _banner_for(r: Regiment) -> Banner:
	var b: Banner = _map.get(r)
	if b:
		return b
	if _free.is_empty():
		b = Banner.new()
		b.layer = self
		add_child(b)
	else:
		b = _free.pop_back()
	b.r = r
	b.glyph = Style.role_glyph(r.type)
	b.key = ""
	b.enemy = Game.enemies(r.faction, Game.player_id())
	b.visible = true
	_map[r] = b
	return b


func _release(r: Regiment) -> void:
	var b: Banner = _map.get(r)
	if b:
		_map.erase(r)
		b.r = null
		b.visible = false
		_free.append(b)


func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_tick(delta)
	UiProf.add(&"banners", t0)


func _tick(delta: float) -> void:
	if not visible or hud == null or hud.cmd == null or Game.sim == null:
		return
	var cam: Camera3D = hud.cmd.camera
	if cam == null:
		return
	_sweep -= delta
	if _sweep <= 0.0:
		_sweep = 0.5
		for r in _map.keys():
			if r.alive_count() == 0 or not (r in Game.sim.regiments):
				_release(r)
	var vs := size
	var cpos := cam.global_position
	var bounds := Rect2(Vector2(-40, -60), vs + Vector2(80, 120))
	for r: Regiment in Game.sim.regiments:
		if r.faction < 0:
			continue
		var b: Banner = _map.get(r)
		var lift := 3.6 if r.role() == &"cavalry" else 2.6
		var p := r.center + Vector3(0, lift, 0)
		if r.leader and r.leader.alive:
			p = r.leader.pos + Vector3(0, lift + 0.4, 0)
		var dist := cpos.distance_to(p)
		var show := dist > 22.0 and not cam.is_position_behind(p)
		var sp := Vector2.ZERO
		if show:
			sp = cam.unproject_position(p)
			show = bounds.has_point(sp)
		if not show:
			if b and b.visible:
				b.visible = false
			continue
		if b == null:
			b = _banner_for(r)
		b.visible = true
		var k := clampf(1.2 - dist / 1500.0, 0.7, 1.1)
		b.scale = Vector2(k, k)
		b.position = sp - b.pivot_offset
		b.modulate.a = clampf((dist - 22.0) / 30.0, 0.0, 1.0)
		var st := float(r.alive_count()) / maxf(1.0, r.initial_size)
		b.strength = st
		var key := b.state_key()
		if key != b.key:
			b.key = key
			b.queue_redraw()
